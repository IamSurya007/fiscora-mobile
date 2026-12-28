import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_spacing.dart';
import '../../../core/constants/app_text_styles.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/services/excel_export_service.dart';
import '../../../core/services/privacy_service.dart';
import '../../../core/services/sms_parser_service.dart';
import '../../../core/sync/sync_engine.dart';
import '../../../core/widgets/app_dialogs.dart';
import '../../../core/widgets/app_fields.dart';
import '../../../core/widgets/app_row.dart';
import '../../../core/widgets/section_card.dart';
import '../../../splash_screen.dart';
import '../../business/business_pnl_screen.dart';
import '../../business_card/business_card_screen.dart';
import '../../categories/screens/manage_categories_screen.dart';
import '../../categories/screens/merchant_rules_screen.dart';
import '../../customers/customers_screen.dart';
import '../../expenses/services/expense_providers.dart';
import '../../expenses/services/pending_deletes.dart';
import '../../investments/services/investment_providers.dart';
import '../../loans/services/loan_providers.dart';
import '../../tax/tax_screen.dart';
import '../widgets/sync_status_card.dart';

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
  String _appVersion = '';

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
          _appVersion = 'Fiscora ${info.version} (${info.buildNumber})';
        });
      }
    } catch (_) {
      // Then there is no version line.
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
      builder: (ctx) => AppDialog(
        title: _notificationAccess ? 'Turn off UPI app capture?' : 'Capture UPI app payments',
        message: _notificationAccess
              ? 'Fiscora will stop reading payment notifications. Turn off Fiscora on the next screen.'
              : 'From January 2027 many banks no longer send an SMS for payments of ₹500 or less. '
                  'Fiscora can record those from the payment notifications of Google Pay, PhonePe, Paytm, '
                  'BHIM, CRED, Navi and MobiKwik.\n\n'
                  'Only those apps\' notifications are read, on this phone. Fiscora keeps the amount, '
                  'the payee and the time, never the notification text, and ignores every other app. '
                  'Captured payments wait in your review inbox.\n\n'
                  'On the next screen, allow Notification access for Fiscora. You can turn it off there at any time.',
        actions: [
          OutlinedButton(autofocus: true, onPressed: () => Navigator.pop(ctx, false), child: const Text('Not now')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Open settings')),
        ],
      ),
    );
    if (ok != true) return;
    final opened = await _captureService.openNotificationAccessSettings();
    if (!opened && mounted) {
      showAppToast(context, 'Open Settings, Notifications, Notification access, then allow Fiscora.');
    }
  }

  Future<void> _checkSmsPermission() async {
    final status = await Permission.sms.status;
    if (mounted) {
      setState(() => _smsGranted = status.isGranted);
    }
  }

  /// Android decides about SMS access, so both on and off go there.
  Future<void> _handleSmsCapture() async {
    await openAppSettings();
    await _checkSmsPermission();
  }

  Future<void> _handleExport() async {
    showAppToast(context, 'Preparing your Excel file');
    try {
      await ExcelExportService.exportDataToExcel(
        expenses: ref.read(expensesStreamProvider).valueOrNull ?? [],
        loans: ref.read(loansStreamProvider).valueOrNull ?? [],
        investments: ref.read(investmentsStreamProvider).valueOrNull ?? [],
      );
    } catch (e) {
      debugPrint('Excel export failed: $e');
      _say("Couldn't make the Excel file. Try again.");
    }
  }

  PrivacyService get _privacy => PrivacyService(ref.read(syncApiClientProvider));

  void _say(String message) {
    if (mounted) showAppToast(context, message);
  }

  Future<void> _handleDownloadMyData() async {
    _say('Preparing your data');
    try {
      await _privacy.exportMyData();
    } catch (e) {
      _say("Couldn't download your data. Check your connection and try again.");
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
      builder: (ctx) => AppDialog(
        title: 'Privacy and grievances',
        message: email == null
              ? "Couldn't load the grievance contact. Check your connection and try again."
              : 'For questions or complaints about how Fiscora handles your personal data, '
                  'contact our Grievance Officer${name != null ? ', $name' : ''}, at $email.\n\n'
                  'You can also download or delete all your data from this screen.',
        actions: [
          OutlinedButton(autofocus: true, onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  Future<void> _handleDeleteAccount() async {
    final first = await confirmDialog(
      context,
      title: 'Delete your account?',
      message: 'This permanently deletes your Fiscora account and all your accounts, transactions, '
          "budgets, loans, investments, categories and chats. It can't be undone.\n\n"
          'Download your data first if you want a copy.',
      confirmLabel: 'Continue',
    );
    if (!first || !mounted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => const _TypeDeleteDialog(),
    );
    if (confirmed != true || !mounted) return;

    // Stop sync so a pending upload can't recreate data after the delete.
    _say('Deleting your account');
    await SyncEngine.instance.suspend().timeout(const Duration(seconds: 10), onTimeout: () {});
    try {
      await _privacy.deleteAccount();
    } catch (e) {
      SyncEngine.instance.resume();
      _say("Couldn't delete your account. Check your connection and try again.");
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
    // A delete that could still be undone was meant: it goes up with the rest.
    if (!await ref.read(pendingDeletesProvider.notifier).commit() || !mounted) return false;
    if (await _pendingChanges() == 0) return true;
    if (!mounted) return false;

    final navigator = Navigator.of(context, rootNavigator: true);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: AppDialog(title: 'Saving your last changes', actions: [], child: LinearProgressIndicator()),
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
    return confirmDialog(
      context,
      title: 'Sign out and lose changes?',
      message: "$pending change${pending == 1 ? '' : 's'} ${pending == 1 ? 'is' : 'are'} not saved to your account yet. "
          'Check the sync card at the top of Profile. '
          'Signing out now loses ${pending == 1 ? 'it' : 'them'}.',
      confirmLabel: 'Sign out anyway',
      cancelLabel: 'Stay signed in',
    );
  }

  Future<void> _signOut() async {
    final confirmed = await confirmDialog(
      context,
      title: 'Sign out of Fiscora?',
      message: 'Your data stays in your account. The copy on this phone is removed.',
      confirmLabel: 'Sign out',
    );
    if (!confirmed || !mounted) return;

    if (!await _uploadPendingChanges() || !mounted) return;
    await signOutAndClearLocalData(ref);
  }

  void _open(Widget page) => Navigator.push(context, MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Profile')),
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: AppSpacing.maxContentWidth),
            child: ListView(
              padding: EdgeInsets.only(top: 4, bottom: 24 + MediaQuery.paddingOf(context).bottom),
              children: [
                _header(),
                const SizedBox(height: AppSpacing.cardGap),
                const SyncStatusCard(),
                _group('Automatic capture', [
                  _item(Icons.sms_outlined, 'Bank SMS', _handleSmsCapture, on: _smsGranted),
                  _item(Icons.notifications_outlined, 'UPI app payments', _handleNotificationCapture, on: _notificationAccess),
                ]),
                _group('Organise', [
                  _item(Icons.category_outlined, 'Categories', () => _open(const ManageCategoriesScreen())),
                  _item(Icons.rule_outlined, 'Merchant rules', () => _open(const MerchantRulesScreen())),
                ]),
                _group('Business', [
                  _item(Icons.storefront_outlined, 'Profit and loss', () => _open(const BusinessPnlScreen())),
                  _item(Icons.people_outlined, 'Customers', () => _open(const CustomersScreen())),
                  _item(Icons.calculate_outlined, 'Tax', () => _open(const TaxScreen())),
                  _item(Icons.contact_page_outlined, 'Business card', () => _open(const BusinessCardScreen())),
                ]),
                _group('Your data', [
                  _item(Icons.table_chart_outlined, 'Export to Excel', _handleExport),
                  _item(Icons.download_outlined, 'Download my data', _handleDownloadMyData),
                  _item(Icons.support_agent_outlined, 'Privacy and grievances', _showGrievanceContact),
                ]),
                const SizedBox(height: 16),
                AppCard(child: _item(Icons.logout_outlined, 'Sign out', _signOut, chevron: false)),
                const SizedBox(height: 16),
                Center(
                  child: TextButton(
                    style: dangerTextButton,
                    onPressed: _handleDeleteAccount,
                    child: const Text('Delete my account'),
                  ),
                ),
                if (_appVersion.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(_appVersion, style: AppTextStyles.caption, textAlign: TextAlign.center),
                  ),
              ],
            ),
          ),
        ),
      );

  Widget _header() {
    final user = widget.user;
    final name = (user.displayName ?? '').trim();
    final shown = name.isEmpty ? 'Your account' : name;
    final photo = user.photoURL;
    final since = user.metadata.creationTime;
    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.cardPadding),
      child: MergeSemantics(
        child: Row(
          children: [
            ExcludeSemantics(
              child: CircleAvatar(
                radius: 28,
                backgroundColor: AppColors.inputFill,
                // Over the initial, which stays when the picture can't load.
                foregroundImage: photo == null ? null : NetworkImage(photo),
                onForegroundImageError: photo == null ? null : (_, _) {},
                child: Text(
                  initialOf(name.isEmpty ? (user.email ?? '') : name),
                  textScaler: TextScaler.noScaling,
                  style: AppTextStyles.h1.copyWith(color: AppColors.textSecondary),
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(shown, style: AppTextStyles.h2, maxLines: 2, overflow: TextOverflow.ellipsis),
                  if ((user.email ?? '').isNotEmpty)
                    Text(user.email!, style: AppTextStyles.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                  if (since != null)
                    Text('Member since ${DateFormat('MMM yyyy').format(since)}', style: AppTextStyles.caption),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _group(String title, List<Widget> rows) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GroupTitle(title),
          AppCard(child: CardRows(indent: 46, children: rows)),
        ],
      );

  /// [on] is for what Android decides: "On", or "Set up" as a link.
  Widget _item(IconData icon, String label, VoidCallback onTap, {bool? on, bool chevron = true}) {
    final value = on == null ? null : (on ? 'On' : 'Set up');
    return Semantics(
      button: true,
      label: value == null ? label : '$label, $value',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 12, 4),
            child: Row(
              children: [
                Icon(icon, size: 18, color: AppColors.textSecondary),
                const SizedBox(width: AppSpacing.gap),
                Expanded(child: Text(label, style: AppTextStyles.bodyMedium)),
                if (value != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    value,
                    style: on! ? AppTextStyles.label : AppTextStyles.labelMedium.copyWith(color: AppColors.linkText),
                  ),
                ],
                if (chevron) ...[
                  const SizedBox(width: 4),
                  const Icon(Icons.chevron_right_outlined, size: 18, color: AppColors.textSecondary),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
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
    return AppDialog(
      title: 'Type DELETE to confirm',
      actions: [
        OutlinedButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(
          style: ok ? dangerButton : null,
          onPressed: ok ? () => Navigator.pop(context, true) : null,
          child: const Text('Delete permanently'),
        ),
      ],
      child: AppTextField(
        label: 'Type DELETE',
        controller: _controller,
        autofocus: true,
        capitalization: TextCapitalization.characters,
        textInputAction: TextInputAction.done,
        onChanged: (_) => setState(() {}),
      ),
    );
  }
}
