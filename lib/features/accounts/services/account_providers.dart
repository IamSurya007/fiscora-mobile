import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/repositories/i_account_repository.dart';
import '../../expenses/services/expense_providers.dart';
import '../../expenses/services/pending_deletes.dart';
import '../models/account_model.dart';

/// Real-time stream of active accounts.
final accountsStreamProvider = StreamProvider<List<Account>>((ref) {
  final repo = ref.watch(accountRepositoryProvider);
  return repo.watchAccounts();
});

/// Accounts as the lists show them: a transaction waiting to be deleted is
/// already out of the balance, as it is out of the totals.
final visibleAccountsProvider = Provider<AsyncValue<List<Account>>>((ref) {
  final all = ref.watch(accountsStreamProvider);
  final pending = ref.watch(pendingDeletesProvider);
  if (pending.isEmpty) return all;
  final expenses = ref.watch(expensesStreamProvider).valueOrNull ?? const [];
  return all.whenData((list) => [
        for (final a in list)
          a.copyWith(currentBalance: _round2(a.currentBalance - pendingEffect(a, pending, expenses))),
      ]);
});

double _round2(double v) => (v * 100).roundToDouble() / 100;

/// Total liquid balance across non-credit accounts (Bank + Cash + Wallet).
final totalLiquidBalanceProvider = Provider<double>((ref) {
  final accounts = ref.watch(visibleAccountsProvider).valueOrNull ?? [];
  return accounts
      .where((a) => !a.isCreditCard)
      .fold(0.0, (sum, a) => sum + a.currentBalance);
});

/// Total credit card outstanding balance across credit card accounts.
final totalCreditOutstandingProvider = Provider<double>((ref) {
  final accounts = ref.watch(visibleAccountsProvider).valueOrNull ?? [];
  return accounts
      .where((a) => a.isCreditCard)
      .fold(0.0, (sum, a) => sum + a.currentBalance);
});

/// Mutates accounts via [IAccountRepository]. Each method returns whether it
/// was saved, so a form can stay open and say so when it wasn't.
class AccountNotifier extends StateNotifier<AsyncValue<void>> {
  AccountNotifier(this._repo, this._pending) : super(const AsyncValue.data(null));

  final IAccountRepository _repo;

  /// What transactions waiting to be deleted still add to an account. The
  /// balance the user types is without them.
  final double Function(String id) _pending;

  Future<bool> addAccount(Account account) async {
    state = const AsyncValue.loading();
    try {
      await _repo.addAccount(account);
      state = const AsyncValue.data(null);
      return true;
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      return false;
    }
  }

  Future<bool> updateAccount(Account account, {double? balance}) async {
    state = const AsyncValue.loading();
    try {
      await _repo.updateAccount(account, balance: balance == null ? null : balance + _pending(account.id));
      state = const AsyncValue.data(null);
      return true;
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      return false;
    }
  }

  Future<bool> updateAccountBalance(String id, double newBalance) async {
    state = const AsyncValue.loading();
    try {
      await _repo.updateAccountBalance(id, newBalance + _pending(id));
      state = const AsyncValue.data(null);
      return true;
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      return false;
    }
  }

  Future<bool> deleteAccount(String id) async {
    state = const AsyncValue.loading();
    try {
      await _repo.deleteAccount(id);
      state = const AsyncValue.data(null);
      return true;
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      return false;
    }
  }
}

final accountNotifierProvider =
    StateNotifierProvider<AccountNotifier, AsyncValue<void>>((ref) {
  return AccountNotifier(ref.watch(accountRepositoryProvider), (id) {
    final account = (ref.read(accountsStreamProvider).valueOrNull ?? const <Account>[]).where((a) => a.id == id).firstOrNull;
    if (account == null) return 0;
    return pendingEffect(account, ref.read(pendingDeletesProvider), ref.read(expensesStreamProvider).valueOrNull ?? const []);
  });
});
