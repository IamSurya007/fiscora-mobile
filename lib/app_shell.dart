import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/widgets/app_bottom_nav.dart';
import 'core/widgets/sync_refresh.dart';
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
import 'core/services/amount_privacy.dart';
import 'core/widgets/app_dialogs.dart';
import 'core/constants/app_motion.dart';
import 'core/constants/app_spacing.dart';

/// Top-level authenticated shell — holds the floating nav + 4 screens.
/// Nav index → page:
///   0 → Home
///   1 → Budget/Expenses
///   2 → Loans
///   3 → Investments
/// Profile is a page of its own, opened from the picture on Home.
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
      final text = [n.title, n.body].whereType<String>().join(': ');
      showAppToast(context, maskAmountsIn(ref.read(hideAmountsProvider), text));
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
      _syncOnResume();
    }
  }

  DateTime _lastResumeSync = DateTime.now();

  /// Changes made on the web only arrive by asking for them, and Android keeps
  /// the app alive for days, so a sync at launch alone left it out of date.
  Future<void> _syncOnResume() async {
    final now = DateTime.now();
    if (now.difference(_lastResumeSync) < const Duration(seconds: 30)) return;
    _lastResumeSync = now;
    try {
      await syncAndReload(ref);
    } catch (e) {
      debugPrint('Sync on resume failed: $e');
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
        showAppToast(
          context,
          '$saved new transaction${saved == 1 ? '' : 's'} to review',
          actionLabel: 'View',
          onAction: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ReviewInboxScreen())),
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
      showAppToast(
        context,
        '${txn.isDebit ? 'Spent' : 'Received'} ${ref.read(moneyProvider)(txn.amount)}, ${txn.merchant}',
        actionLabel: 'Undo',
        onAction: () => ref.read(expenseNotifierProvider.notifier).deleteExpense(expense.id),
      );
    }
    return true;
  }

  void _handleNavTap(int index) {
    setState(() {
      _currentIndex = index;
      _showAdd = true;
      _scrolling = ScrollDirection.idle;
    });
  }

  /// The add button leaves while the list scrolls down, so it never covers the
  /// row being read, and is back on the way up and at the end.
  bool _showAdd = true;
  ScrollDirection _scrolling = ScrollDirection.idle;

  bool _onScroll(ScrollNotification n) {
    final m = n.metrics;
    if (m.axis != Axis.vertical || m.maxScrollExtent <= 0) return false;
    // Said once per turn of the finger, before the list has moved.
    if (n is UserScrollNotification) _scrolling = n.direction;
    bool? show;
    if (m.extentAfter < 4 || m.extentBefore <= 0 || _scrolling == ScrollDirection.forward) {
      show = true;
    } else if (_scrolling == ScrollDirection.reverse) {
      show = false;
    }
    if (show != null && show != _showAdd) setState(() => _showAdd = show!);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    // A detail sheet, also one on a page above this, asks for a list.
    ref.listen(transactionsRequestProvider, (_, request) {
      if (request == null) return;
      Navigator.popUntil(context, (route) => route.isFirst);
      _handleNavTap(1);
    });
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_currentIndex != 0) {
          _handleNavTap(0);
        } else {
          SystemNavigator.pop();
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.pageBackground,
        extendBody: true,
        body: Stack(
          fit: StackFit.expand,
          children: [
            NotificationListener<ScrollNotification>(
              onNotification: _onScroll,
              child: IndexedStack(
                index: _currentIndex,
                children: [
                  HomeScreen(
                    user: widget.user,
                    onSeeAll: () => _handleNavTap(1),
                    onProfileTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => ProfileScreen(user: widget.user)),
                    ),
                  ),
                  const ExpensesScreen(initialTab: 1),
                  const LoansScreen(),
                  const InvestmentsScreen(),
                ],
              ),
            ),
            // Adding a transaction is the most common action: one tap from
            // Home and Transactions.
            BottomEdge(add: _currentIndex <= 1 ? _showAdd : null),
          ],
        ),
        bottomNavigationBar: AppBottomNav(
          currentIndex: _currentIndex,
          onTap: _handleNavTap,
        ),
      ),
    );
  }
}

/// What floats over the end of the list, above the bottom bar: the page fades
/// out before it reaches the bar, so no line shows half behind it, and higher
/// up while the add button is there, so the button never sits on an amount.
class BottomEdge extends StatelessWidget {
  /// Whether the add button shows; null on a tab without one.
  final bool? add;
  const BottomEdge({super.key, required this.add});

  static const _gap = 12.0;
  static const _fade = 20.0;

  @override
  Widget build(BuildContext context) {
    // The body runs on behind the bar; this is how far the bar reaches up.
    final bar = MediaQuery.paddingOf(context).bottom;
    final spare = (MediaQuery.sizeOf(context).width - AppSpacing.maxContentWidth) / 2;
    return ValueListenableBuilder(
      valueListenable: toastShowing(ScaffoldMessenger.of(context)),
      builder: (context, toast, _) {
        final button = add != null && toast == null && (add! || MediaQuery.accessibleNavigationOf(context));
        final solid = bar + (button || toast != null ? _gap + AddButton.size : 0);
        return Stack(
          children: [
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: IgnorePointer(
                child: AnimatedContainer(
                  key: const ValueKey('bottom-fade'),
                  duration: motion(context, AppMotion.page),
                  curve: AppMotion.curve,
                  height: solid + _fade,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [AppColors.pageBackground.withValues(alpha: 0), AppColors.pageBackground],
                      stops: [0, _fade / (solid + _fade)],
                    ),
                  ),
                ),
              ),
            ),
            if (add != null)
              Positioned(
                right: AppSpacing.screenPadding + (spare > 0 ? spare : 0),
                bottom: bar + _gap,
                child: AddButton(visible: add! && toast == null),
              ),
          ],
        );
      },
    );
  }
}

/// The round "Add transaction" button. With a screen reader on it always stays.
class AddButton extends StatelessWidget {
  final bool visible;
  const AddButton({super.key, required this.visible});

  static const size = 48.0;

  @override
  Widget build(BuildContext context) {
    final shown = visible || MediaQuery.accessibleNavigationOf(context);
    return IgnorePointer(
      ignoring: !shown,
      child: AnimatedOpacity(
        opacity: shown ? 1 : 0,
        duration: motion(context, AppMotion.page),
        curve: AppMotion.curve,
        child: SizedBox.square(
          dimension: size,
          child: FloatingActionButton(
            heroTag: 'add-transaction',
            tooltip: 'Add transaction',
            onPressed: () => showAddExpenseSheet(context),
            child: const Icon(Icons.add_outlined),
          ),
        ),
      ),
    );
  }
}
