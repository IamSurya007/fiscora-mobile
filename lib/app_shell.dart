import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/widgets/app_bottom_nav.dart';
import 'core/constants/app_colors.dart';
import 'core/providers/repository_providers.dart';
import 'core/services/sms_parser_service.dart';
import 'core/services/sms_import_service.dart';
import 'features/expenses/services/expense_providers.dart';
import 'features/home/presentation/screens/home_screen.dart';
import 'features/expenses/screens/expenses_screen.dart';
import 'features/loans/screens/loans_screen.dart';
import 'features/investments/screens/investments_screen.dart';
import 'features/profile/screens/profile_screen.dart';
import 'features/expenses/screens/review_inbox_screen.dart';
import 'features/expenses/screens/add_expense_sheet.dart';
import 'package:firebase_messaging/firebase_messaging.dart' show RemoteNotification;
import 'core/services/push_service.dart';
import 'core/services/privacy_service.dart';
import 'core/utils/money.dart';

/// Top-level authenticated shell — holds the floating nav + 5 screens.
/// Nav index → page:
///   0 → Home
///   1 → Budget/Expenses
///   2 → Loans
///   3 → Investments
///   4 → Profile
///
/// Uses [IndexedStack] so every page stays alive in memory.
/// Tab switching is a pure visibility toggle — zero widget rebuild, zero flash.
class AppShell extends ConsumerStatefulWidget {
  final User user;

  const AppShell({super.key, required this.user});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell>
    with WidgetsBindingObserver {
  int _currentIndex = 0;
  final _smsService = SmsParserService();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initSmsCapture();
    WidgetsBinding.instance.addPostFrameCallback((_) => _askConsentIfMissing());
    // Push alerts that arrive while the app is open (Android only shows them
    // itself when the app is in the background).
    _pushSub = PushService.instance.foregroundMessages.listen((n) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text([n.title, n.body].whereType<String>().join(': ')),
        behavior: SnackBarBehavior.floating,
      ));
    });
  }

  StreamSubscription<RemoteNotification>? _pushSub;

  /// Users who joined before the privacy notice existed skip onboarding, so
  /// ask them once here (DPDP: consent must be recorded per notice version).
  Future<void> _askConsentIfMissing() async {
    // Give a consent sent during onboarding time to reach the server first.
    await Future.delayed(const Duration(seconds: 5));
    if (!mounted) return;
    final privacy = PrivacyService(ref.read(syncApiClientProvider));
    if (!await privacy.needsConsent() || !mounted) return;
    var adult = false;
    var agreed = false;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Your data in Fiscora'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Fiscora reads bank and card SMS to record transactions. Messages are parsed on this phone; '
                  'only transaction details are synced to your account. OTPs and personal messages are never '
                  'uploaded, and your data is never sold. You can download or delete it from Profile.',
                ),
                CheckboxListTile(
                  value: agreed,
                  onChanged: (v) => setLocal(() => agreed = v ?? false),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('I agree to this use of my transaction data'),
                ),
                CheckboxListTile(
                  value: adult,
                  onChanged: (v) => setLocal(() => adult = v ?? false),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('I am 18 or older'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: agreed && adult ? () => Navigator.pop(ctx, true) : null,
              child: const Text('Continue'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) await privacy.recordConsent(widget.user.uid);
  }

  @override
  void dispose() {
    _pushSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _processPendingTransactions();
    }
  }

  void _initSmsCapture() async {
    // Listen for live SMS transactions captured while app is open
    _smsService.setIncomingTransactionListener((txn) async {
      await _autoSaveSmsTransaction(txn);
    });

    // Check and auto-save any pending background SMS transactions
    await _processPendingTransactions();
  }

  static const int _batchToastThreshold = 3;

  Future<void> _processPendingTransactions() async {
    final pendingList = await _smsService.getPendingTransactions();
    if (pendingList.isEmpty) return;

    if (pendingList.length >= _batchToastThreshold) {
      // Save all transactions silently
      final saved = await _savePending(pendingList, showToast: false);

      if (mounted && saved > 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$saved new transaction${saved == 1 ? '' : 's'} to review'),
            backgroundColor: AppColors.primaryNavy,
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 5),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            action: SnackBarAction(
              label: 'VIEW',
              textColor: Colors.white,
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ReviewInboxScreen()),
                );
              },
            ),
          ),
        );
      }
    } else {
      await _savePending(pendingList, showToast: true);
    }
  }

  /// Saves each queued transaction on its own: one that fails stays queued for
  /// the next resume and does not hold back the others.
  Future<int> _savePending(List<ParsedSms> pending, {required bool showToast}) async {
    var saved = 0;
    final failed = <String>{};
    for (final txn in pending) {
      try {
        if (await _autoSaveSmsTransaction(txn, showToast: showToast)) saved++;
      } catch (e) {
        debugPrint('Could not save a captured transaction: $e');
        if (txn.queueId != null) failed.add(txn.queueId!);
      }
    }
    await _smsService.clearPendingTransactions(keep: failed);
    return saved;
  }

  /// Returns true if a new expense was saved (false for duplicates).
  Future<bool> _autoSaveSmsTransaction(ParsedSms txn, {bool showToast = true}) async {
    final importer = SmsImportService(
      ref.read(expenseRepositoryProvider),
      ref.read(accountRepositoryProvider),
    );
    final expense = await importer.import(txn, note: SmsImportService.captureNote(txn));
    if (expense == null) return false;

    if (showToast && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${txn.isDebit ? 'Spent' : 'Received'} ${formatInr(txn.amount)} · ${txn.merchant}',
          ),
          backgroundColor: AppColors.primaryNavy,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 5),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          action: SnackBarAction(
            label: 'UNDO',
            textColor: Colors.white,
            onPressed: () async {
              await ref
                  .read(expenseNotifierProvider.notifier)
                  .deleteExpense(expense.id);
            },
          ),
        ),
      );
    }
    return true;
  }

  void _handleNavTap(int index) {
    setState(() => _currentIndex = index);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_currentIndex != 0) {
          setState(() => _currentIndex = 0);
        } else {
          SystemNavigator.pop();
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.pageBackground,
        extendBody: true,
        body: IndexedStack(
          index: _currentIndex,
          children: [
            HomeScreen(
              user: widget.user,
              onSeeAll: () => setState(() => _currentIndex = 1),
              onProfileTap: () => setState(() => _currentIndex = 4),
            ),
            const ExpensesScreen(initialTab: 1),
            const LoansScreen(),
            const InvestmentsScreen(),
            ProfileScreen(user: widget.user),
          ],
        ),
        // Adding a transaction is the most common action: one tap from Home
        // and Transactions.
        floatingActionButton: _currentIndex <= 1
            ? Padding(
                padding: const EdgeInsets.only(bottom: 72),
                child: FloatingActionButton(
                  heroTag: 'add-transaction',
                  backgroundColor: AppColors.primaryNavy,
                  foregroundColor: Colors.white,
                  tooltip: 'Add transaction',
                  onPressed: () => showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    backgroundColor: Colors.transparent,
                    builder: (_) => const AddExpenseSheet(),
                  ),
                  child: const Icon(Icons.add_rounded),
                ),
              )
            : null,
        bottomNavigationBar: AppBottomNav(
          currentIndex: _currentIndex,
          onTap: _handleNavTap,
        ),
      ),
    );
  }
}
