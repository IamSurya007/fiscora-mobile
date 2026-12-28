import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../core/providers/repository_providers.dart';
import '../../../../core/sync/sync_engine.dart';
import '../../../../core/utils/dates.dart';
import '../../../../core/widgets/app_dialogs.dart';
import '../../../../core/widgets/app_fields.dart';
import '../../../../core/widgets/app_sheet.dart';
import '../../../../core/widgets/page_parts.dart';
import '../../../expenses/services/pending_deletes.dart';

/// Accounts the user removed, each with a way to bring it back. Closes with
/// true once one was restored.
class RemovedAccountsSheet extends ConsumerStatefulWidget {
  const RemovedAccountsSheet({super.key});

  @override
  ConsumerState<RemovedAccountsSheet> createState() => _RemovedAccountsSheetState();
}

class _RemovedAccountsSheetState extends ConsumerState<RemovedAccountsSheet> {
  List<Map<String, dynamic>>? _accounts;
  bool _failed = false;
  String? _restoring;
  String? _error;

  @override
  void initState() {
    super.initState();
    // Not while the sheet is being built: this may take away an Undo message.
    Future.microtask(_load);
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _failed = false);
    try {
      // Deletes still waiting on this phone, also those that can be undone,
      // have to reach the server first. Later they would take a transaction
      // away again that a restore had just brought back.
      if (!await ref.read(pendingDeletesProvider.notifier).commit() ||
          !await SyncEngine.instance.syncNow() ||
          SyncEngine.instance.hasWaitingDeletes) {
        throw StateError('Not synced');
      }
      final accounts = await ref.read(syncApiClientProvider).removedAccounts();
      if (mounted) setState(() => _accounts = accounts);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _restore(Map<String, dynamic> account) async {
    final name = account['name'] as String? ?? 'Account';
    final ok = await confirmDialog(
      context,
      title: 'Restore $name?',
      message: '${_transactions(account)} deleted with it will come back too. Check the balance afterwards.',
      confirmLabel: 'Restore',
      cancelLabel: 'Cancel',
    );
    if (!ok || !mounted) return;
    setState(() {
      _restoring = account['id'] as String;
      _error = null;
    });
    var synced = false;
    try {
      await ref.read(syncApiClientProvider).restoreAccount(account['id'] as String);
      synced = await SyncEngine.instance.syncNow();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _restoring = null;
        _error = "Couldn't restore $name. Try again.";
      });
      return;
    }
    if (!mounted) return;
    showAppToast(context, synced ? '$name restored' : '$name restored. It will appear after the next sync.');
    Navigator.pop(context, true);
  }

  static String _transactions(Map<String, dynamic> account) {
    final n = (account['transactionCount'] as num?)?.toInt() ?? 0;
    return n == 1 ? '1 transaction' : '${NumberFormat('#,##,##0', 'en_IN').format(n)} transactions';
  }

  @override
  Widget build(BuildContext context) => AppSheet(
        title: 'Removed accounts',
        busy: _restoring != null,
        child: _body(),
      );

  Widget _body() {
    if (_failed) {
      return PageMessage.error(
        title: "Couldn't load removed accounts.",
        message: 'Check your connection.',
        onAction: _load,
        inCard: true,
      );
    }
    final accounts = _accounts;
    if (accounts == null) {
      return const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()));
    }
    if (accounts.isEmpty) {
      return const PageMessage(
        icon: Icons.account_balance_outlined,
        title: 'No removed accounts',
        inCard: true,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_error != null) ...[FormError(_error!), const SizedBox(height: 8)],
        for (final a in accounts)
          AppRow(
            horizontalPadding: 0,
            leading: const IconBox(icon: Icons.account_balance_outlined),
            titleLines: 2,
            captionLines: 2,
            title: a['name'] as String? ?? 'Account',
            caption: [_transactions(a), if (_removedOn(a) case final d?) 'removed $d'].join(', '),
            trailing: TextButton(
              onPressed: _restoring == null ? () => _restore(a) : null,
              child: Text(_restoring == a['id'] ? 'Restoring' : 'Restore'),
            ),
          ),
      ],
    );
  }

  static String? _removedOn(Map<String, dynamic> account) {
    final at = DateTime.tryParse('${account['removedAt']}');
    return at == null ? null : shortDate(at);
  }
}
