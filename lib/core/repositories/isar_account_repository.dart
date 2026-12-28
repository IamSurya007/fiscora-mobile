import 'package:isar_plus/isar_plus.dart';

import 'package:fiscora/features/accounts/models/account_model.dart';
import 'package:fiscora/core/sync/collections/account_collection.dart';
import 'package:fiscora/core/sync/isar_database.dart';
import 'package:fiscora/core/sync/sync_engine.dart';
import 'package:fiscora/core/sync/sync_metadata.dart';
import 'package:fiscora/core/repositories/i_account_repository.dart';
import 'package:fiscora/core/services/account_balances.dart';

class IsarAccountRepository implements IAccountRepository {
  Isar get _isar => IsarDatabase.instance.isar;

  @override
  Stream<List<Account>> watchAccounts() {
    return _isar.accountCollections
        .where()
        .watch(fireImmediately: true)
        // Not part of the query: that is not told when a record is deleted.
        .map((all) => all.where((r) => !r.isDeleted))
        .map((list) => list.where((a) => !a.isArchived).map((a) => a.toDomain()).toList());
  }

  @override
  Future<List<Account>> getAccounts() async {
    final list = _isar.accountCollections
        .where()
        .isDeletedEqualTo(false)
        .findAll();
    return list.where((a) => !a.isArchived).map((a) => a.toDomain()).toList();
  }

  @override
  Future<Account?> getAccount(String id) async {
    final col = _isar.accountCollections
        .where()
        .clientIdEqualTo(id)
        .findFirst();
    return col?.toDomain();
  }

  @override
  Future<void> addAccount(Account account) async {
    await _isar.writeAsync((isar) {
      final existing = isar.accountCollections
          .where()
          .clientIdEqualTo(account.id)
          .findFirst();
      if (existing != null) return;

      final newId = isar.accountCollections.autoIncrement();
      final col = AccountCollection.fromDomain(
        account,
        syncStatus: SyncStatus.pendingCreate,
        dirty: true,
      )..id = newId;
      // The entered balance is what the user sees now, including any
      // transactions already recorded against this account id.
      if (account.currentBalance != 0) col.balanceAsOf ??= DateTime.now();
      col.openingBalance ??= AccountBalances.openingForTarget(isar, col, account.currentBalance);

      isar.accountCollections.put(col);
      SyncEngine.enqueue(
        isar: isar,
        entityType: 'account',
        clientId: col.clientId,
        operationType: 'create',
        payload: col.toSyncJson(),
      );
    });

    SyncEngine.instance.triggerSync();
  }

  @override
  Future<void> updateAccount(Account account, {double? balance}) async {
    await _isar.writeAsync((isar) {
      final existing = isar.accountCollections
          .where()
          .clientIdEqualTo(account.id)
          .findFirst();

      if (existing != null) {
        if (existing.isDeleted) throw StateError('This account was removed');
        // Name/type/colour edits never touch the balance: a form opened before
        // an SMS import would otherwise write back a stale figure. A balance
        // the user typed is given separately, and saved in the same change.
        final col = AccountCollection.fromDomain(
          account,
          serverId: existing.serverId,
          serverUpdatedAt: existing.serverUpdatedAt,
          syncStatus: existing.serverId == null ? SyncStatus.pendingCreate : SyncStatus.pendingUpdate,
          version: existing.version,
          dirty: true,
        )
          ..id = existing.id
          ..openingBalance = existing.openingBalance
          ..balanceAsOf = existing.balanceAsOf
          ..currentBalance = existing.currentBalance;
        if (balance != null) _setBalance(isar, col, balance);

        isar.accountCollections.put(col);
        SyncEngine.enqueue(
          isar: isar,
          entityType: 'account',
          clientId: col.clientId,
          operationType: existing.serverId == null ? 'create' : 'update',
          payload: col.toSyncJson(),
          cleared: SyncEngine.clearedBy('account', existing.toSyncJson(), col.toSyncJson()),
        );
      }
    });

    SyncEngine.instance.triggerSync();
  }

  /// "Set balance to X" moves the opening balance; the balance stays derived.
  static void _setBalance(Isar isar, AccountCollection account, double balance) => account
    ..openingBalance = AccountBalances.openingForTarget(isar, account, balance)
    ..currentBalance = balance
    ..balanceAsOf = DateTime.now();

  @override
  Future<void> updateAccountBalance(String id, double newBalance) async {
    await _isar.writeAsync((isar) {
      final existing = isar.accountCollections
          .where()
          .clientIdEqualTo(id)
          .findFirst();

      if (existing != null) {
        if (existing.isDeleted) throw StateError('This account was removed');
        _setBalance(isar, existing, newBalance);
        existing.dirty = true;
        existing.syncStatus = existing.serverId == null ? SyncStatus.pendingCreate.name : SyncStatus.pendingUpdate.name;
        existing.updatedAt = DateTime.now().toUtc();

        isar.accountCollections.put(existing);
        SyncEngine.enqueue(
          isar: isar,
          entityType: 'account',
          clientId: id,
          operationType: existing.serverId == null ? 'create' : 'update',
          payload: existing.toSyncJson(),
        );
      }
    });

    SyncEngine.instance.triggerSync();
  }

  @override
  Future<void> adjustAccountBalance(String id, double delta) async {
    if (delta == 0) return;

    await _isar.writeAsync((isar) {
      final existing = isar.accountCollections
          .where()
          .clientIdEqualTo(id)
          .findFirst();

      if (existing != null) {
        existing.openingBalance = (existing.openingBalance ?? existing.currentBalance) + delta;
        existing.currentBalance += delta;
        existing.dirty = true;
        existing.syncStatus = existing.serverId == null ? SyncStatus.pendingCreate.name : SyncStatus.pendingUpdate.name;
        existing.updatedAt = DateTime.now().toUtc();

        isar.accountCollections.put(existing);
        SyncEngine.enqueue(
          isar: isar,
          entityType: 'account',
          clientId: id,
          operationType: existing.serverId == null ? 'create' : 'update',
          payload: existing.toSyncJson(),
        );
      }
    });

    SyncEngine.instance.triggerSync();
  }

  @override
  Future<void> settleImported(
    String accountId, {
    required DateTime at,
    required double amount,
    double? reportedBalance,
  }) async {
    final changed = await _isar.writeAsync((isar) {
      final account = isar.accountCollections
          .where()
          .clientIdEqualTo(accountId)
          .findFirst();
      if (account == null || account.isDeleted) return false;

      final asOf = account.balanceAsOf;
      final effect = account.type == AccountType.credit_card.name ? amount : -amount;
      final opening = account.openingBalance ?? account.currentBalance;
      final double newOpening;
      if (reportedBalance != null && (asOf == null || !at.isBefore(asOf))) {
        newOpening = AccountBalances.openingForTarget(isar, account, reportedBalance, upTo: at);
        account.balanceAsOf = at;
      } else if (asOf != null && !at.isAfter(asOf)) {
        newOpening = opening - effect;
      } else if (account.toDomain().copyWith(currentBalance: _round2(account.currentBalance - effect)).isBalanceUnknown) {
        // Adding up only the captured part of an account's history would show
        // a large negative "balance" that never existed.
        newOpening = opening - effect;
      } else {
        return false;
      }

      final moved = _round2(newOpening - opening) != 0;
      account.openingBalance = _round2(newOpening);
      if (moved) {
        account
          ..dirty = true
          ..syncStatus = account.serverId == null ? SyncStatus.pendingCreate.name : SyncStatus.pendingUpdate.name
          ..updatedAt = DateTime.now().toUtc();
      }
      isar.accountCollections.put(account);
      AccountBalances.recomputeAll(isar);
      if (moved) {
        SyncEngine.enqueue(
          isar: isar,
          entityType: 'account',
          clientId: accountId,
          operationType: account.serverId == null ? 'create' : 'update',
          payload: isar.accountCollections.get(account.id)!.toSyncJson(),
        );
      }
      return moved;
    });
    if (changed) SyncEngine.instance.triggerSync();
  }

  static double _round2(double v) => (v * 100).roundToDouble() / 100;

  @override
  Future<void> deleteAccount(String id) async {
    await _isar.writeAsync((isar) {
      final existing = isar.accountCollections
          .where()
          .clientIdEqualTo(id)
          .findFirst();

      if (existing != null) {
        // Keep a tombstone even if never acknowledged (see deleteExpense).
        existing.isDeleted = true;
        existing.dirty = true;
        existing.syncStatus = SyncStatus.pendingDelete.name;
        existing.updatedAt = DateTime.now().toUtc();
        isar.accountCollections.put(existing);

        SyncEngine.enqueue(
          isar: isar,
          entityType: 'account',
          clientId: id,
          operationType: 'delete',
          payload: {},
        );
      }
    });

    SyncEngine.instance.triggerSync();
  }

  @override
  Future<bool> isRemoved(String id) async {
    final col = _isar.accountCollections.where().clientIdEqualTo(id).findFirst();
    return col?.isDeleted ?? false;
  }

  @override
  Future<void> seedDefaultAccountsIfNeeded() async {
    // Accounts should only be created from SMS parsing or manual user creation.
    return;
  }
}
