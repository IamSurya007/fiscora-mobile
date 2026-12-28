import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:isar_plus/isar_plus.dart';

import 'package:fiscora/core/constants/app_colors.dart';
import 'package:fiscora/core/constants/app_spacing.dart';
import 'package:fiscora/core/constants/app_text_styles.dart';
import 'package:fiscora/core/sync/collections/conflict_record.dart';
import 'package:fiscora/core/sync/collections/expense_collection.dart';
import 'package:fiscora/core/sync/collections/loan_collection.dart';
import 'package:fiscora/core/sync/collections/investment_collection.dart';
import 'package:fiscora/core/sync/collections/budget_collection.dart';
import 'package:fiscora/core/sync/collections/category_rule_collection.dart';
import 'package:fiscora/core/sync/collections/account_collection.dart';
import 'package:fiscora/core/sync/collections/category_collection.dart';
import 'package:fiscora/core/services/amount_privacy.dart';
import 'package:fiscora/core/sync/conflict_changes.dart';
import 'package:fiscora/core/sync/isar_database.dart';
import 'package:fiscora/core/sync/outbox_operation.dart';
import 'package:fiscora/core/sync/sync_engine.dart';
import 'package:fiscora/core/sync/sync_metadata.dart';
import 'package:fiscora/core/widgets/amount_text.dart';
import 'package:fiscora/core/constants/app_theme.dart';
import 'package:fiscora/core/widgets/app_dialogs.dart';
import 'package:fiscora/core/widgets/app_fields.dart';
import 'package:fiscora/core/widgets/app_sheet.dart';
import 'package:fiscora/core/widgets/page_parts.dart';
import 'package:fiscora/core/widgets/section_card.dart';
import 'package:fiscora/features/categories/services/category_providers.dart';

class ConflictResolutionScreen extends StatefulWidget {
  const ConflictResolutionScreen({super.key});

  @override
  State<ConflictResolutionScreen> createState() => _ConflictResolutionScreenState();
}

class _ConflictResolutionScreenState extends State<ConflictResolutionScreen> {
  late final Stream<List<ConflictRecord>> _conflicts =
      IsarDatabase.instance.isar.conflictRecords.where().watch(fireImmediately: true);
  late final Stream<List<OutboxOperation>> _notSynced = SyncEngine.instance.watchStuckOperations();

  @override
  Widget build(BuildContext context) {
    return PushedPage(
      title: 'Sync and conflicts',
      body: StreamBuilder<List<OutboxOperation>>(
        stream: _notSynced,
        builder: (context, notSyncedSnap) => StreamBuilder<List<ConflictRecord>>(
          stream: _conflicts,
          builder: (context, snapshot) {
            if (snapshot.hasError || notSyncedSnap.hasError) {
              return PageMessage.error(title: "Couldn't load your changes.", onAction: () => setState(() {}));
            }
            if (!snapshot.hasData || !notSyncedSnap.hasData) return const SkeletonList(hero: false);

            final conflicts = snapshot.data!;
            final notSynced = notSyncedSnap.data!;
            if (conflicts.isEmpty && notSynced.isEmpty) {
              return const PageMessage(
                icon: Icons.cloud_done_outlined,
                title: 'Everything is synced',
                message: 'Your phone and your account match.',
              );
            }

            return ListView(
              padding: EdgeInsets.only(top: 4, bottom: pageEnd(context)),
              children: [
                if (notSynced.isNotEmpty) ...[
                  const _GroupTitle(
                    'Not synced',
                    'These changes are only on this phone. Fix the entry and retry, or discard the change.',
                  ),
                  AppCard(child: CardRows(children: [for (final op in notSynced) _NotSyncedRow(op: op)])),
                  const SizedBox(height: AppSpacing.lg),
                ],
                if (conflicts.isNotEmpty) ...[
                  const _GroupTitle('Conflicts', 'Changed on this phone and somewhere else. Choose which version to keep.'),
                  AppCard(child: CardRows(children: [for (final c in conflicts) _ConflictRow(conflict: c)])),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _GroupTitle extends StatelessWidget {
  final String title;
  final String caption;
  const _GroupTitle(this.title, this.caption);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(header: true, child: Text(title, style: AppTextStyles.labelMedium)),
            const SizedBox(height: 2),
            Text(caption, style: AppTextStyles.caption),
          ],
        ),
      );
}

const _typeNames = {
  'expense': 'Transaction',
  'loan': 'Loan',
  'investment': 'Investment',
  'budget': 'Budget',
  'category_rule': 'Merchant rule',
  'category': 'Category',
  'account': 'Account',
};

String _typeName(String entityType) => _typeNames[entityType] ?? 'Entry';

Map<String, dynamic> _decode(String json) {
  try {
    return jsonDecode(json) as Map<String, dynamic>;
  } catch (_) {
    return const {};
  }
}

/// Merchant or name of a record, then its amount.
List<String> _nameAndAmount(Map<String, dynamic> payload, Money money) {
  final parts = <String>[];
  for (final key in const ['merchant', 'name', 'lenderName', 'category', 'note']) {
    final v = payload[key];
    if (v is String && v.trim().isNotEmpty) {
      parts.add(maskAmountsIn(money.hidden, v.trim()));
      break;
    }
  }
  for (final key in const ['amount', 'principal', 'limit', 'investedAmount', 'currentBalance']) {
    final v = payload[key];
    if (v is num) {
      parts.add(money(v.abs()));
      break;
    }
  }
  return parts;
}

/// A change the server refused (or that failed too many times), with the
/// reason and Retry / Discard.
class _NotSyncedRow extends ConsumerWidget {
  final OutboxOperation op;

  const _NotSyncedRow({required this.op});

  /// The server's reason, unless it is the text of a program error.
  String _reason(bool hidden) {
    final dead = op.outboxStatus == OutboxStatus.dead.name;
    final error = op.lastError ?? '';
    final readable = error.isNotEmpty && !RegExp(r'Exception|Error[: ]|https?:|<html').hasMatch(error);
    if (readable) return maskAmountsIn(hidden, error);
    return dead ? "Your account couldn't be reached after ${op.attemptCount} tries" : 'Your account did not accept this change';
  }

  Future<void> _confirmDiscard(BuildContext context) async {
    final ok = await confirmDialog(
      context,
      title: 'Discard this change?',
      message: op.operationType == 'create'
          ? 'This entry was never saved to your account. Discarding removes it from this phone.'
          : 'Your change is dropped and this entry goes back to the version saved in your account.',
      confirmLabel: 'Discard',
    );
    if (ok) {
      await SyncEngine.instance.discardStuckOperation(op.id);
      // Fetches the server copy back for a record the server already had.
      SyncEngine.instance.triggerSync(immediate: true);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final money = ref.watch(moneyProvider);
    final action = switch (op.operationType) { 'create' => 'New', 'delete' => 'Delete', _ => 'Edit' };
    final title = '${_typeName(op.entityType)} not synced';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppRow(
          leading: const IconBox(icon: Icons.cloud_off_outlined),
          title: title,
          caption: [action, ..._nameAndAmount(_decode(op.payloadJson), money)].join(', '),
          captionLines: 2,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.rowIndent, 0, 16, 0),
          child: Text(_reason(money.hidden), style: AppTextStyles.caption.copyWith(color: AppColors.expenseRed)),
        ),
        Padding(
          padding: const EdgeInsets.only(left: AppSpacing.rowIndent - 12, bottom: 4),
          child: Wrap(
            children: [
              TextButton(
                onPressed: () async {
                  await SyncEngine.instance.retryStuckOperation(op.id);
                  SyncEngine.instance.triggerSync(immediate: true);
                },
                child: const Text('Retry'),
              ),
              TextButton(style: dangerTextButton, onPressed: () => _confirmDiscard(context), child: const Text('Discard')),
            ],
          ),
        ),
      ],
    );
  }
}

class _ConflictRow extends ConsumerWidget {
  final ConflictRecord conflict;

  const _ConflictRow({required this.conflict});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final what = _nameAndAmount(_decode(conflict.localPayloadJson), ref.watch(moneyProvider));
    final deleted = _decode(conflict.serverPayloadJson)['__serverDeleted'] == true;
    return AppRow(
      leading: const IconBox(icon: Icons.sync_problem_outlined),
      title: '${_typeName(conflict.entityType)} changed in two places',
      titleLines: 2,
      caption: [...what, if (deleted) 'deleted on another device'].join(', '),
      captionLines: 2,
      chevron: true,
      onTap: () => showAppSheet(context, (_) => ConflictSheet(conflict: conflict)),
    );
  }
}

/// Shows what differs and asks which version to keep.
class ConflictSheet extends ConsumerStatefulWidget {
  final ConflictRecord conflict;

  const ConflictSheet({super.key, required this.conflict});

  @override
  ConsumerState<ConflictSheet> createState() => _ConflictSheetState();
}

class _ConflictSheetState extends ConsumerState<ConflictSheet> {
  bool _saving = false;
  String? _error;

  ConflictRecord get conflict => widget.conflict;
  Isar get _isar => IsarDatabase.instance.isar;

  String _accountName(String id) {
    final name = _isar.accountCollections.where().clientIdEqualTo(id).findFirst()?.name;
    return name ?? 'Another account';
  }

  @override
  Widget build(BuildContext context) {
    final money = ref.watch(moneyProvider);
    final registry = ref.watch(categoryRegistryProvider);
    final local = _decode(conflict.localPayloadJson);
    final server = _decode(conflict.serverPayloadJson);
    final serverDeleted = server['__serverDeleted'] == true;
    final canKeepLocal = !serverDeleted || SyncEngine.canRestoreAfterRemoteDelete(conflict.entityType, conflict.clientId);
    final changes = conflictChanges(
      conflict.entityType,
      local,
      serverDeleted ? null : server,
      category: (p) => registry.label(
        p['categoryId'] as String? ?? '',
        p['subcategoryId'] as String? ?? '',
        isCredit: (num.tryParse('${p['amount']}') ?? 0) < 0,
      ),
      account: _accountName,
    );
    final stacked = MediaQuery.textScalerOf(context).scale(10) > 12.5 || MediaQuery.sizeOf(context).width < 340;

    return AppSheet(
      title: 'Which version do you want to keep?',
      footer: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_error != null) ...[FormError(_error!), const SizedBox(height: 8)],
          _buttons(stacked, [
            (serverDeleted ? 'Restore mine' : 'Keep this phone', canKeepLocal ? () => _resolve(useLocal: true) : null),
            (serverDeleted ? 'Accept delete' : 'Keep account', () => _resolve(useLocal: false)),
          ]),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PrivateText(_nameAndAmount(local, money).join(', '), style: AppTextStyles.bodyMedium),
          const SizedBox(height: 4),
          Text(
            !serverDeleted
                ? changes.isEmpty
                    ? 'Both versions look the same. Keep either one.'
                    : 'Only what differs is shown.'
                : canKeepLocal
                    ? 'This was deleted on another device, but this device has changes that were never uploaded. '
                        'Restore it to keep your changes as a new entry, or accept the delete.'
                    : 'This was deleted on another device, but this device has changes that were never uploaded. '
                        'It can\'t be restored from here: accept the delete and add it again if you still need it.',
            style: AppTextStyles.label,
          ),
          if (changes.isNotEmpty) ...[
            const SizedBox(height: 12),
            if (serverDeleted)
              for (final c in changes) FactLine(c.label, _shown(money, c.phone, c.amount))
            else ...[
              if (!stacked)
                Row(
                  children: [
                    Expanded(child: Text('This phone', style: AppTextStyles.labelMedium)),
                    const SizedBox(width: 12),
                    Expanded(child: Text('Your account', style: AppTextStyles.labelMedium)),
                  ],
                ),
              for (final c in changes) _change(money, c, stacked),
            ],
          ],
        ],
      ),
    );
  }

  String _shown(Money money, String value, bool amount) =>
      amount && value != 'None' ? maskAmount(money.hidden, value) : maskAmountsIn(money.hidden, value);

  /// Neither side is preselected: both buttons look the same.
  Widget _buttons(bool stacked, List<(String, VoidCallback?)> choices) {
    final buttons = [
      for (final (label, onPressed) in choices)
        OutlinedButton(
          style: sheetButton,
          onPressed: _saving ? null : onPressed,
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
    ];
    return stacked
        ? Column(children: [buttons[0], const SizedBox(height: 8), buttons[1]])
        : Row(children: [Expanded(child: buttons[0]), const SizedBox(width: 8), Expanded(child: buttons[1])]);
  }

  Widget _change(Money money, ConflictChange c, bool stacked) {
    final sides = [
      for (final (side, value) in [('This phone', c.phone), ('Your account', c.account)])
        MergeSemantics(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (stacked)
                Text(side, style: AppTextStyles.caption)
              else
                Semantics(label: side, child: const SizedBox.shrink()),
              PrivateText(
                _shown(money, value, c.amount),
                style: AppTextStyles.bodyMedium.copyWith(fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(height: 1, thickness: 1, color: AppColors.borderLight),
          const SizedBox(height: 8),
          Text(c.label, style: AppTextStyles.caption),
          const SizedBox(height: 2),
          if (stacked)
            ...[sides[0], const SizedBox(height: 4), sides[1]]
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [Expanded(child: sides[0]), const SizedBox(width: 12), Expanded(child: sides[1])],
            ),
        ],
      ),
    );
  }

  Future<void> _resolve({required bool useLocal}) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      _apply(useLocal);
    } catch (e) {
      debugPrint('Could not resolve the conflict: $e');
      if (mounted) {
        setState(() {
          _saving = false;
          _error = "Couldn't save your choice. Try again.";
        });
      }
      return;
    }
    if (mounted) Navigator.pop(context);

    // Trigger synchronization to push local resolution or pull updates
    SyncEngine.instance.triggerSync();
  }

  void _apply(bool useLocal) {
    final server = jsonDecode(conflict.serverPayloadJson) as Map<String, dynamic>;

    _isar.write((isar) {
      if (useLocal && server['__serverDeleted'] == true) {
        // The server keeps deleted records deleted: push the local copy as a new record.
        SyncEngine.instance.restoreDeletedAsNew(conflict.entityType, conflict.clientId);
      } else if (useLocal) {
        // Keep local: push it again on top of the server's current version,
        // so the server accepts it instead of reporting the same conflict.
        _setLocalStatus(isar, conflict.entityType, conflict.clientId, SyncStatus.pendingUpdate,
            baseVersion: server['__serverVersion'] as int?);
      } else {
        // Keep server: apply the server's full record (all fields and types).
        SyncEngine.instance.applyConflictServerCopy(conflict.entityType, conflict.clientId, server);
      }

      // Delete the conflict record now that it is resolved
      isar.conflictRecords.delete(conflict.id);
    });
  }

  void _setLocalStatus(Isar isar, String entityType, String clientId, SyncStatus status, {int? baseVersion}) {
    if (entityType == 'expense') {
      final res = isar.expenseCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.syncStatus = status.name;
        if (baseVersion != null) res.version = baseVersion;
        res.dirty = true;
        res.updatedAt = DateTime.now().toUtc();
        isar.expenseCollections.put(res);
        SyncEngine.enqueue(
          isar: isar,
          entityType: entityType,
          clientId: clientId,
          operationType: res.serverId == null ? 'create' : 'update',
          payload: res.toSyncJson(),
          cleared: SyncEngine.allCleared(entityType),
        );
      }
    } else if (entityType == 'loan') {
      final res = isar.loanCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.syncStatus = status.name;
        if (baseVersion != null) res.version = baseVersion;
        res.dirty = true;
        res.updatedAt = DateTime.now().toUtc();
        isar.loanCollections.put(res);
        SyncEngine.enqueue(
          isar: isar,
          entityType: entityType,
          clientId: clientId,
          operationType: res.serverId == null ? 'create' : 'update',
          payload: res.toSyncJson(),
        );
      }
    } else if (entityType == 'investment') {
      final res = isar.investmentCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.syncStatus = status.name;
        if (baseVersion != null) res.version = baseVersion;
        res.dirty = true;
        res.updatedAt = DateTime.now().toUtc();
        isar.investmentCollections.put(res);
        SyncEngine.enqueue(
          isar: isar,
          entityType: entityType,
          clientId: clientId,
          operationType: res.serverId == null ? 'create' : 'update',
          payload: res.toSyncJson(),
        );
      }
    } else if (entityType == 'budget') {
      final res = isar.budgetCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.syncStatus = status.name;
        if (baseVersion != null) res.version = baseVersion;
        res.dirty = true;
        res.updatedAt = DateTime.now().toUtc();
        isar.budgetCollections.put(res);
        SyncEngine.enqueue(
          isar: isar,
          entityType: entityType,
          clientId: clientId,
          operationType: res.serverId == null ? 'create' : 'update',
          payload: res.toSyncJson(),
        );
      }
    } else if (entityType == 'category_rule') {
      final res = isar.categoryRuleCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.syncStatus = status.name;
        if (baseVersion != null) res.version = baseVersion;
        res.dirty = true;
        res.updatedAt = DateTime.now().toUtc();
        isar.categoryRuleCollections.put(res);
        SyncEngine.enqueue(
          isar: isar,
          entityType: entityType,
          clientId: clientId,
          operationType: res.serverId == null ? 'create' : 'update',
          payload: res.toSyncJson(),
        );
      }
    } else if (entityType == 'account' || entityType == 'category') {
      // These were missing, so "Keep local" deleted the conflict and pushed nothing.
      final SyncMetadataMixin? res = entityType == 'account'
          ? isar.accountCollections.where().clientIdEqualTo(clientId).findFirst()
          : isar.categoryCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.syncStatus = status.name;
        if (baseVersion != null) res.version = baseVersion;
        res.dirty = true;
        res.updatedAt = DateTime.now().toUtc();
        final Map<String, dynamic> payload;
        if (res is AccountCollection) {
          isar.accountCollections.put(res);
          payload = res.toSyncJson();
        } else {
          final cat = res as CategoryCollection;
          isar.categoryCollections.put(cat);
          payload = cat.toSyncJson();
        }
        SyncEngine.enqueue(
          isar: isar,
          entityType: entityType,
          clientId: clientId,
          operationType: res.serverId == null ? 'create' : 'update',
          payload: payload,
          cleared: SyncEngine.allCleared(entityType),
        );
      }
    }
  }

}
