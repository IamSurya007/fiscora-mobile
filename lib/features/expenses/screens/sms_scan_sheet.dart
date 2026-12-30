import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart' show openAppSettings;

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_spacing.dart';
import '../../../core/constants/app_text_styles.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/services/amount_privacy.dart';
import '../../../core/services/sms_import_service.dart';
import '../../../core/services/sms_parser_service.dart';
import '../../../core/sync/sync_engine.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/app_controls.dart';
import '../../../core/widgets/app_dialogs.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/page_parts.dart';

enum _ScanPhase { syncing, scanning, denied, failed, done }

/// Finds transactions in the SMS inbox and imports the ones left ticked.
class SmsScanSheet extends ConsumerStatefulWidget {
  /// Replaced in tests.
  final SmsParserService? parser;
  final Future<bool> Function()? sync;
  const SmsScanSheet({super.key, this.parser, this.sync});

  @override
  ConsumerState<SmsScanSheet> createState() => _SmsScanSheetState();
}

class _SmsScanSheetState extends ConsumerState<SmsScanSheet> {
  late final _parser = widget.parser ?? SmsParserService();
  List<ParsedSms> _found = [];
  List<ParsedSms> _allParsed = [];
  Set<int> _selected = {};

  /// Look like something that was already added by hand.
  Set<int> _duplicates = {};
  _ScanPhase _phase = _ScanPhase.syncing;
  bool _blocked = false;
  bool _syncIncomplete = false;

  SmsImportService get _importer => SmsImportService(
        ref.read(expenseRepositoryProvider),
        ref.read(accountRepositoryProvider),
      );

  @override
  void initState() {
    super.initState();
    _scan();
  }

  Future<void> _scan() async {
    setState(() {
      _phase = _ScanPhase.syncing;
      _syncIncomplete = false;
    });

    if (!await _parser.requestPermissions()) {
      final blocked = await _parser.isBlocked();
      if (mounted) {
        setState(() {
          _phase = _ScanPhase.denied;
          _blocked = blocked;
        });
      }
      return;
    }

    // Dedup is checked against local data, so it must be complete first.
    // After a reinstall the local database starts empty and fills from the
    // server; scanning before that finishes would offer every old SMS again.
    bool synced;
    try {
      synced = await (widget.sync ?? SyncEngine.instance.syncNow)().timeout(const Duration(seconds: 90));
    } on TimeoutException {
      synced = false;
    }
    if (!mounted) return;
    setState(() {
      _syncIncomplete = !synced;
      _phase = _ScanPhase.scanning;
    });

    try {
      final parsed = await _parser.scanInbox();
      final fresh = await _importer.filterNew(parsed);
      final maybe = await _importer.possibleDuplicates(fresh);
      _allParsed = parsed;
      if (fresh.isEmpty) await _importer.reconcileBalances(parsed);
      if (!mounted) return;
      setState(() {
        _found = fresh;
        _duplicates = {for (final (i, t) in fresh.indexed) if (maybe.contains(t.dedupKey)) i};
        _selected = {for (var i = 0; i < fresh.length; i++) if (!_duplicates.contains(i)) i};
        _phase = _ScanPhase.done;
      });
    } catch (e) {
      if (kDebugMode) debugPrint('SMS scan failed: $e');
      if (!mounted) return;
      setState(() {
        _found = [];
        _phase = _ScanPhase.failed;
      });
    }
  }

  void _import() {
    if (_selected.isEmpty) return;

    // Oldest first, so balances end on the newest message.
    final chosen = [for (final i in _selected) _found[i]]..sort((a, b) => a.date.compareTo(b.date));
    final allParsed = _allParsed;
    final messenger = ScaffoldMessenger.of(context);
    final importer = _importer;

    // Close at once; the writes run in the background.
    Navigator.pop(context);

    Future.microtask(() async {
      var imported = 0;
      var failed = 0;
      for (final txn in chosen) {
        try {
          // Only parsed fields leave the phone; the SMS text itself is not stored.
          final saved = await importer.import(txn, note: 'Imported from SMS');
          if (saved != null) imported++;
        } catch (e) {
          debugPrint('SMS import failed for one message: $e');
          failed++;
        }
      }
      try {
        await importer.reconcileBalances(allParsed);
      } catch (e) {
        debugPrint('Balance update after the scan failed: $e');
      }

      final skipped = chosen.length - imported - failed;
      toastOn(
        messenger,
        failed > 0
            ? "Imported $imported, couldn't save $failed. Scan again to retry."
            : imported == 0
                ? 'Nothing new to import. These are already saved.'
                : 'Imported $imported transaction${imported == 1 ? '' : 's'}'
                    '${skipped > 0 ? ', $skipped already saved' : ''}',
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final showing = _phase == _ScanPhase.done && _found.isNotEmpty;
    final all = _selected.length == _found.length;
    return AppSheet(
      title: 'Scan SMS',
      scrolls: false,
      padding: EdgeInsets.zero,
      titleAction: showing
          ? TextButton(
              onPressed: () => setState(() => _selected = all ? {} : {for (var i = 0; i < _found.length; i++) i}),
              child: Text(all ? 'Clear all' : 'Select all'),
            )
          : null,
      footer: showing
          ? SaveButton(
              label: _selected.isEmpty ? 'Import' : 'Import ${_selected.length}',
              onPressed: _selected.isEmpty ? null : _import,
            )
          : null,
      child: _body(),
    );
  }

  Widget _body() {
    switch (_phase) {
      case _ScanPhase.syncing:
      case _ScanPhase.scanning:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Text(
                  _phase == _ScanPhase.syncing ? 'Checking what is already saved…' : 'Reading your messages…',
                  style: AppTextStyles.label,
                ),
              ),
            ),
            const Expanded(child: SkeletonList(hero: false)),
          ],
        );
      case _ScanPhase.denied:
        return PageMessage(
          icon: Icons.sms_outlined,
          title: 'SMS access is off',
          message: _blocked
              ? 'Turn on SMS for Fiscora in your phone settings, then scan again.'
              : 'Fiscora needs it to find bank and card messages. They are read on this phone.',
          actionLabel: _blocked ? 'Open settings' : 'Allow SMS access',
          onAction: _blocked ? openAppSettings : _scan,
        );
      case _ScanPhase.failed:
        return PageMessage.error(title: "Couldn't read your messages.", onAction: _scan);
      case _ScanPhase.done:
        break;
    }
    if (_found.isEmpty) {
      return PageMessage(
        icon: Icons.search_off_outlined,
        title: 'Nothing new found',
        message: 'There are no new bank, card or UPI messages to import.',
        actionLabel: 'Scan again',
        onAction: _scan,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_syncIncomplete)
          Container(
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: AppColors.warningBg, borderRadius: BorderRadius.circular(12)),
            child: Text(
              "Couldn't check your saved transactions with the server. Some of these may already be in Fiscora.",
              style: AppTextStyles.caption.copyWith(color: AppColors.warningText),
            ),
          ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.only(bottom: 8),
            itemCount: _found.length,
            separatorBuilder: (_, __) => const RowDivider(),
            itemBuilder: (_, i) => _row(i),
          ),
        ),
      ],
    );
  }

  Widget _row(int i) {
    final t = _found[i];
    final money = ref.watch(moneyProvider);
    final checked = _selected.contains(i);
    final amount = money(t.amount);
    void toggle() => setState(() => _selected = checked ? ({..._selected}..remove(i)) : {..._selected, i});
    return Semantics(
      container: true,
      checked: checked,
      label: spokenAmounts('${t.merchant}, ${t.isDebit ? 'spent' : 'received'} $amount, ${spokenDate(t.date)}, ${t.account}'
          '${_duplicates.contains(i) ? ', possible duplicate' : ''}'),
      onTap: toggle,
      excludeSemantics: true,
      child: AppRow(
        leading: SizedBox.square(
          dimension: AppSpacing.rowIcon,
          child: Checkbox(value: checked, onChanged: (_) => toggle()),
        ),
        title: t.merchant,
        value: !t.isDebit && !money.hidden ? '+$amount' : amount,
        valueColor: t.isDebit ? null : AppColors.incomeGreen,
        caption: '${shortDate(t.date)}, ${timeOfDay(t.date)}, ${t.account}',
        below: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_duplicates.contains(i))
              Text(
                'Possible duplicate. The same amount is already saved around this time.',
                style: AppTextStyles.caption.copyWith(color: AppColors.warningText),
              ),
            // Banks write amounts in many ways, so a hidden message is hidden
            // as a whole.
            if (!money.hidden)
              Text(t.body, style: AppTextStyles.caption, maxLines: 2, overflow: TextOverflow.ellipsis),
          ],
        ),
        onTap: toggle,
      ),
    );
  }
}
