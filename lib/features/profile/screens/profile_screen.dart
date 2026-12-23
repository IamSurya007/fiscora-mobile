import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:package_info_plus/package_info_plus.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_text_styles.dart';
import '../../../core/constants/app_spacing.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/services/excel_export_service.dart';
import '../../../core/services/privacy_service.dart';
import '../../../core/services/sms_parser_service.dart';
import '../../../features/expenses/services/expense_providers.dart';
import '../../../features/loans/services/loan_providers.dart';
import '../../../features/investments/services/investment_providers.dart';
import '../../../splash_screen.dart';
import '../../auth/presentation/screens/conflict_resolution_screen.dart';
import '../../categories/screens/manage_categories_screen.dart';
import '../../categories/screens/merchant_rules_screen.dart';
import '../../business/business_pnl_screen.dart';
import '../../tax/tax_screen.dart';
import '../../customers/customers_screen.dart';
import '../../business_card/business_card_screen.dart';
import '../../../core/sync/sync_engine.dart';
import 'package:fiscora/core/utils/money.dart';
import 'package:fiscora/core/widgets/amount_text.dart';
import 'package:fiscora/core/services/amount_privacy.dart';

class ProfileScreen extends ConsumerStatefulWidget {
  final User user;

  const ProfileScreen({super.key, required this.user});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> with WidgetsBindingObserver {
  bool _smsGranted = false;
  bool _notificationAccess = false;
  final _captureService = SmsParserService();
  String _appVersion = 'v1.0.3';
  // Rejected/failed changes and conflicts: shown as a badge on "Sync & Conflicts".
  late final Stream<int> _syncIssues = SyncEngine.instance.watchSyncIssueCount();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkSmsPermission();
    _checkNotificationAccess();
    _loadAppVersion();
  }

  Future<void> _loadAppVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted) {
        setState(() {
          _appVersion = 'v${info.version} (Build ${info.buildNumber})';
        });
      }
    } catch (_) {
      // Fallback to default
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Notification access is granted in system settings: re-check on return.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkSmsPermission();
      _checkNotificationAccess();
    }
  }

  Future<void> _checkNotificationAccess() async {
    final granted = await _captureService.isNotificationAccessGranted();
    if (mounted) setState(() => _notificationAccess = granted);
  }

  /// Explains what is read before sending the user to system settings, as
  /// Play's prominent-disclosure rules require.
  Future<void> _handleNotificationCapture() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_notificationAccess ? 'Turn off UPI app capture?' : 'Capture UPI app payments'),
        content: Text(
          _notificationAccess
              ? 'Fiscora will stop reading payment notifications. Turn off Fiscora on the next screen.'
              : 'From January 2027 many banks no longer send an SMS for payments of ₹500 or less. '
                  'Fiscora can record those from the payment notifications of Google Pay, PhonePe, Paytm, '
                  'BHIM, CRED, Navi and MobiKwik.\n\n'
                  'Only those apps\' notifications are read, on this phone. Fiscora keeps the amount, '
                  'the payee and the time, never the notification text, and ignores every other app. '
                  'Captured payments wait in your review inbox.\n\n'
                  'On the next screen, allow Notification access for Fiscora. You can turn it off there at any time.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Not now')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Open settings')),
        ],
      ),
    );
    if (ok != true) return;
    final opened = await _captureService.openNotificationAccessSettings();
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Open Settings → Notifications → Notification access, then allow Fiscora.'),
      ));
    }
  }

  Future<void> _checkSmsPermission() async {
    final status = await Permission.sms.status;
    if (mounted) {
      setState(() => _smsGranted = status.isGranted);
    }
  }

  Future<void> _handleExport(BuildContext context) async {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Generating Excel report…'),
        duration: Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
    try {
      final expenses = ref.read(expensesStreamProvider).valueOrNull ?? [];
      final loans = ref.read(loansStreamProvider).valueOrNull ?? [];
      final investments = ref.read(investmentsStreamProvider).valueOrNull ?? [];
      await ExcelExportService.exportDataToExcel(
        expenses: expenses,
        loans: loans,
        investments: investments,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Export failed: $e'),
            backgroundColor: AppColors.expenseRed,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  PrivacyService get _privacy => PrivacyService(ref.read(syncApiClientProvider));

  void _snack(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error ? AppColors.expenseRed : null,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _handleDownloadMyData() async {
    _snack('Preparing your data…');
    try {
      await _privacy.exportMyData();
    } catch (e) {
      _snack('Could not download your data. Check your connection and try again.', error: true);
    }
  }

  Future<void> _showGrievanceContact() async {
    GrievanceContact? contact;
    try {
      contact = await _privacy.grievanceContact();
    } catch (_) {
      contact = null;
    }
    if (!mounted) return;
    final email = contact?.email;
    final name = contact?.name;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Privacy & grievances'),
        content: Text(
          email == null
              ? 'Could not load the grievance contact. Check your connection and try again.'
              : 'For questions or complaints about how Fiscora handles your personal data, '
                  'contact our Grievance Officer${name != null ? ', $name' : ''}, at $email.\n\n'
                  'You can also download or delete all your data from this screen.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  Future<void> _handleDeleteAccount() async {
    final first = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete your account?'),
        content: const Text(
          'This permanently deletes your Fiscora account and all your accounts, transactions, '
          'budgets, loans, investments, categories and chats. It cannot be undone.\n\n'
          'Download your data first if you want a copy.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Continue', style: TextStyle(color: AppColors.expenseRed)),
          ),
        ],
      ),
    );
    if (first != true || !mounted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => const _TypeDeleteDialog(),
    );
    if (confirmed != true || !mounted) return;

    // Stop sync so a pending upload can't recreate data after the delete.
    _snack('Deleting your account…');
    await SyncEngine.instance.suspend().timeout(const Duration(seconds: 10), onTimeout: () {});
    try {
      await _privacy.deleteAccount();
    } catch (e) {
      SyncEngine.instance.resume();
      _snack('Could not delete your account. Check your connection and try again.', error: true);
      return;
    }
    await signOutAndClearLocalData(ref);
  }

  Future<int> _pendingChanges() async {
    try {
      return await SyncEngine.instance.pendingOutboxCount();
    } catch (_) {
      return 0;
    }
  }

  /// Local data is wiped on sign-out, so changes not uploaded yet get one short
  /// try. Usually there are none and this returns at once. Returns false if
  /// the user chose to stay signed in.
  Future<bool> _uploadPendingChanges() async {
    if (await _pendingChanges() == 0) return true;
    if (!mounted) return false;

    final navigator = Navigator.of(context, rootNavigator: true);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
              SizedBox(width: 16),
              Expanded(child: Text('Saving your last changes…')),
            ],
          ),
        ),
      ),
    );
    try {
      await SyncEngine.instance.syncNow().timeout(const Duration(seconds: 6));
    } catch (e) {
      debugPrint('Pre-sign-out sync did not finish: $e');
    }
    if (navigator.mounted) navigator.pop();

    final pending = await _pendingChanges();
    if (pending == 0) return true;
    if (!mounted) return false;
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Unsynced changes'),
        content: Text(
          '$pending change${pending == 1 ? '' : 's'} could not be uploaded yet '
          '(are you offline?). Signing out now will lose ${pending == 1 ? 'it' : 'them'}.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Stay signed in')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sign out anyway', style: TextStyle(color: AppColors.expenseRed)),
          ),
        ],
      ),
    );
    return discard == true;
  }

  Future<void> _showSignOutDialog(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.cardSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
        title: Text(
          'Sign Out',
          style: AppTextStyles.h2.copyWith(color: AppColors.primaryNavy),
        ),
        content: Text(
          'Are you sure you want to sign out of Fiscora?',
          style: AppTextStyles.caption.copyWith(
            color: AppColors.primaryNavy,
            fontSize: 14,
          ),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              'Cancel',
              style: AppTextStyles.label.copyWith(color: AppColors.mutedText),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.expenseRed,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: Text(
              'Sign Out',
              style: AppTextStyles.label.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    if (!await _uploadPendingChanges() || !mounted) return;
    await signOutAndClearLocalData(ref);
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.user;
    final firstName = (user.displayName ?? 'User').split(' ').first;
    final fmt = const MoneyFormat();

    final income = ref.watch(monthlyIncomeProvider);
    final spends = ref.watch(monthlyExpensesProvider);
    final txCount = ref.watch(monthlyTransactionCountProvider);
    final now = DateTime.now();
    final month = DateFormat('MMMM').format(now);

    // Member since: use creationTime if available
    final memberSince = user.metadata.creationTime != null
        ? DateFormat('MMM yyyy').format(user.metadata.creationTime!)
        : null;

    return Scaffold(
      backgroundColor: AppColors.pageBackground,
      body: CustomScrollView(
        slivers: [
          // ── Header ──────────────────────────────────────────────────
          SliverToBoxAdapter(
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.screenPadding,
                  AppSpacing.lg,
                  AppSpacing.screenPadding,
                  AppSpacing.md,
                ),
                child: Text('Profile', style: AppTextStyles.h1),
              ),
            ),
          ),

          // ── Avatar + Name card ───────────────────────────────────────
          SliverToBoxAdapter(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
              padding: const EdgeInsets.all(AppSpacing.lg),
              decoration: BoxDecoration(
                color: AppColors.primaryNavy,
                borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
              ),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 30,
                    backgroundColor: Colors.white.withValues(alpha: 0.15),
                    backgroundImage: user.photoURL != null
                        ? NetworkImage(user.photoURL!)
                        : null,
                    child: user.photoURL == null
                        ? Text(
                            firstName.isNotEmpty ? firstName[0].toUpperCase() : 'U',
                            style: AppTextStyles.h1.copyWith(color: Colors.white),
                          )
                        : null,
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          user.displayName ?? 'User',
                          style: AppTextStyles.h2.copyWith(color: Colors.white),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          user.email ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.caption.copyWith(
                            color: Colors.white.withValues(alpha: 0.65),
                          ),
                        ),
                        if (memberSince != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            'Member since $memberSince',
                            style: AppTextStyles.caption.copyWith(
                              color: Colors.white.withValues(alpha: 0.45),
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.lg)),

          // ── This Month summary ───────────────────────────────────────
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
              child: Text(
                '$month at a glance',
                style: AppTextStyles.label.copyWith(
                  color: AppColors.mutedText,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                ),
              ),
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.sm)),

          SliverToBoxAdapter(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: AppColors.cardSurface,
                borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
                border: Border.all(color: AppColors.borderLight),
              ),
              child: Row(
                children: [
                  _SummaryStat(
                    icon: Icons.arrow_downward_rounded,
                    iconColor: AppColors.incomeGreen,
                    label: 'Income',
                    value: income > 0 ? maskAmount(ref.watch(hideAmountsProvider), '₹${fmt.format(income)}') : '—',
                  ),
                  _divider(),
                  _SummaryStat(
                    icon: Icons.arrow_upward_rounded,
                    iconColor: AppColors.expenseRed,
                    label: 'Spent',
                    value: spends > 0 ? maskAmount(ref.watch(hideAmountsProvider), '₹${fmt.format(spends)}') : '—',
                  ),
                  _divider(),
                  _SummaryStat(
                    icon: Icons.receipt_long_rounded,
                    iconColor: AppColors.accent,
                    label: 'Transactions',
                    value: '$txCount',
                  ),
                ],
              ),
            ),
          ),

          const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.lg)),

          // ── Settings section ─────────────────────────────────────────
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
              child: Text(
                'Settings',
                style: AppTextStyles.label.copyWith(
                  color: AppColors.mutedText,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                ),
              ),
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.sm)),

          SliverToBoxAdapter(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
              decoration: BoxDecoration(
                color: AppColors.cardSurface,
                borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
                border: Border.all(color: AppColors.borderLight),
              ),
              child: Column(
                children: [
                  _MenuItem(
                    icon: Icons.sms_rounded,
                    label: 'SMS Auto-Capture',
                    sublabel: _smsGranted ? 'Active — transactions captured automatically' : 'Tap to grant SMS permission',
                    trailing: _StatusBadge(on: _smsGranted),
                    onTap: () async {
                      if (!_smsGranted) {
                        await openAppSettings();
                        await _checkSmsPermission();
                      }
                    },
                  ),
                  const Divider(height: 1, color: AppColors.borderLight),
                  _MenuItem(
                    icon: Icons.notifications_active_rounded,
                    label: 'UPI App Capture',
                    sublabel: _notificationAccess
                        ? 'Active — small UPI payments captured from app notifications'
                        : 'Catch payments under ₹500 that banks no longer SMS',
                    trailing: _StatusBadge(on: _notificationAccess),
                    onTap: _handleNotificationCapture,
                  ),
                  const Divider(height: 1, color: AppColors.borderLight),
                  _MenuItem(
                    icon: Icons.category_rounded,
                    label: 'Categories',
                    sublabel: 'Add, rename, recolour or hide categories',
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const ManageCategoriesScreen()),
                      );
                    },
                  ),
                  const Divider(height: 1, color: AppColors.borderLight),
                  _MenuItem(
                    icon: Icons.rule_rounded,
                    label: 'Merchant rules',
                    sublabel: 'See and change how merchants are categorised',
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const MerchantRulesScreen()),
                      );
                    },
                  ),
                  const Divider(height: 1, color: AppColors.borderLight),
                  _MenuItem(
                    icon: Icons.storefront_rounded,
                    label: 'Business',
                    sublabel: 'Profit & loss, owner draws and what the business owes you',
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const BusinessPnlScreen()),
                      );
                    },
                  ),
                  const Divider(height: 1, color: AppColors.borderLight),
                  _MenuItem(
                    icon: Icons.contact_page_rounded,
                    label: 'Business card',
                    sublabel: 'Share your contact details by QR code or link',
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const BusinessCardScreen()),
                      );
                    },
                  ),
                  const Divider(height: 1, color: AppColors.borderLight),
                  _MenuItem(
                    icon: Icons.calculate_rounded,
                    label: 'Tax',
                    sublabel: 'Business receipts, limits and advance tax (estimates)',
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const TaxScreen()),
                      );
                    },
                  ),
                  const Divider(height: 1, color: AppColors.borderLight),
                  _MenuItem(
                    icon: Icons.people_alt_rounded,
                    label: 'Customers',
                    sublabel: 'Udhaar ledger and payment reminders',
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const CustomersScreen()),
                      );
                    },
                  ),
                  const Divider(height: 1, color: AppColors.borderLight),
                  _MenuItem(
                    icon: Icons.table_chart_rounded,
                    label: 'Export to Excel',
                    sublabel: 'Download all expenses, loans & investments',
                    onTap: () => _handleExport(context),
                  ),
                  const Divider(height: 1, color: AppColors.borderLight),
                  StreamBuilder<int>(
                    stream: _syncIssues,
                    builder: (context, snap) {
                      final issues = snap.data ?? 0;
                      return _MenuItem(
                        icon: Icons.sync_problem_rounded,
                        label: 'Sync & Conflicts',
                        sublabel: issues == 0
                            ? 'View and resolve sync conflicts'
                            : '$issues item${issues == 1 ? '' : 's'} not synced — tap to review',
                        trailing: issues == 0
                            ? null
                            : Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: AppColors.expenseRed,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  '$issues',
                                  style: AppTextStyles.caption.copyWith(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (context) => const ConflictResolutionScreen(),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ],
              ),
            ),
          ),

          const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.lg)),

          // ── Privacy ──────────────────────────────────────────────────
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
              child: Text(
                'Privacy',
                style: AppTextStyles.label.copyWith(
                  color: AppColors.mutedText,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                ),
              ),
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.sm)),

          SliverToBoxAdapter(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
              decoration: BoxDecoration(
                color: AppColors.cardSurface,
                borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
                border: Border.all(color: AppColors.borderLight),
              ),
              child: Column(
                children: [
                  _MenuItem(
                    icon: Icons.download_rounded,
                    label: 'Download my data',
                    sublabel: 'Everything Fiscora stores about you, as JSON',
                    onTap: _handleDownloadMyData,
                  ),
                  const Divider(height: 1, color: AppColors.borderLight),
                  _MenuItem(
                    icon: Icons.support_agent_rounded,
                    label: 'Privacy & grievances',
                    sublabel: 'Contact our Grievance Officer',
                    onTap: _showGrievanceContact,
                  ),
                  const Divider(height: 1, color: AppColors.borderLight),
                  _MenuItem(
                    icon: Icons.delete_forever_rounded,
                    label: 'Delete my account',
                    sublabel: 'Permanently delete your account and data',
                    onTap: _handleDeleteAccount,
                  ),
                ],
              ),
            ),
          ),

          const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.lg)),

          // ── App Info ─────────────────────────────────────────────────
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
              child: Text(
                'App info',
                style: AppTextStyles.label.copyWith(
                  color: AppColors.mutedText,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                ),
              ),
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.sm)),

          SliverToBoxAdapter(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
              decoration: BoxDecoration(
                color: AppColors.cardSurface,
                borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
                border: Border.all(color: AppColors.borderLight),
              ),
              child: _MenuItem(
                icon: Icons.info_outline_rounded,
                label: 'About Fiscora',
                sublabel: _appVersion,
                onTap: () {},
              ),
            ),
          ),

          const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.lg)),

          // ── Sign out ─────────────────────────────────────────────────
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
              child: SizedBox(
                width: double.infinity,
                height: 54,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.logout_rounded, color: AppColors.expenseRed),
                  label: Text(
                    'Sign Out',
                    style: AppTextStyles.buttonText.copyWith(color: AppColors.expenseRed),
                  ),
                  onPressed: () => _showSignOutDialog(context),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: AppColors.expenseRed, width: 1),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
                    ),
                  ),
                ),
              ),
            ),
          ),

          const SliverToBoxAdapter(child: SizedBox(height: 120)),
        ],
      ),
    );
  }

  Widget _divider() => Container(
        width: 1,
        height: 36,
        color: AppColors.borderLight,
        margin: const EdgeInsets.symmetric(horizontal: 8),
      );
}

/// Second confirmation for account deletion: the user must type DELETE.
class _TypeDeleteDialog extends StatefulWidget {
  const _TypeDeleteDialog();

  @override
  State<_TypeDeleteDialog> createState() => _TypeDeleteDialogState();
}

class _TypeDeleteDialogState extends State<_TypeDeleteDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ok = _controller.text.trim() == 'DELETE';
    return AlertDialog(
      title: const Text('Type DELETE to confirm'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textCapitalization: TextCapitalization.characters,
        decoration: const InputDecoration(hintText: 'DELETE'),
        onChanged: (_) => setState(() {}),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        TextButton(
          onPressed: ok ? () => Navigator.pop(context, true) : null,
          child: Text('Delete permanently', style: TextStyle(color: ok ? AppColors.expenseRed : null)),
        ),
      ],
    );
  }
}

class _SummaryStat extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String label;
  final String value;

  const _SummaryStat({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: iconColor.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 18, color: iconColor),
          ),
          const SizedBox(height: 6),
          AmountText(
            value,
            alignment: Alignment.center,
            style: AppTextStyles.h3.copyWith(fontSize: 15),
          ),
          AmountText(
            label,
            alignment: Alignment.center,
            style: AppTextStyles.caption.copyWith(fontSize: 11),
          ),
        ],
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  final bool on;
  const _StatusBadge({required this.on});

  @override
  Widget build(BuildContext context) {
    final color = on ? AppColors.incomeGreen : AppColors.expenseRed;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: on ? 0.12 : 0.1),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        on ? 'ON' : 'OFF',
        style: AppTextStyles.caption.copyWith(color: color, fontWeight: FontWeight.w800, fontSize: 11),
      ),
    );
  }
}

class _MenuItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final String sublabel;
  final VoidCallback onTap;
  final Widget? trailing;

  const _MenuItem({
    required this.icon,
    required this.label,
    required this.sublabel,
    required this.onTap,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.cardPadding, vertical: AppSpacing.md),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: AppColors.inputFill,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 20, color: AppColors.primaryNavy),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: AppTextStyles.h3),
                  Text(sublabel, style: AppTextStyles.caption),
                ],
              ),
            ),
            if (trailing != null) trailing!,
            if (trailing == null)
              const Icon(Icons.chevron_right_rounded,
                  color: AppColors.mutedText, size: 20),
          ],
        ),
      ),
    );
  }
}
