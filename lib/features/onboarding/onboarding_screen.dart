import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_spacing.dart';
import '../../core/constants/app_text_styles.dart';
import '../../core/constants/app_theme.dart';
import '../../core/providers/repository_providers.dart';
import '../../core/services/privacy_service.dart';
import '../../core/constants/app_motion.dart';
import '../../core/services/amount_privacy.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/page_parts.dart';
import '../../core/widgets/section_card.dart';
import '../accounts/presentation/widgets/adjust_balance_sheet.dart';
import '../accounts/services/account_providers.dart';
import '../expenses/screens/sms_scan_sheet.dart';

/// First run: what Fiscora reads and why, the SMS permission with that
/// context, an optional scan of past bank SMS, and a check of the accounts it
/// found with their real balances. New users used to land on an empty Home
/// with no explanation and no permission prompt.
class OnboardingScreen extends ConsumerStatefulWidget {
  final VoidCallback onDone;
  const OnboardingScreen({super.key, required this.onDone});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final _pages = PageController();
  int _page = 0;
  bool _consented = false;
  bool _isAdult = false;
  bool _smsGranted = false;

  void _next() {
    if (_page >= 2) {
      widget.onDone();
      return;
    }
    final time = motion(context, AppMotion.page);
    time == Duration.zero ? _pages.jumpToPage(_page + 1) : _pages.nextPage(duration: time, curve: AppMotion.curve);
  }

  /// Records consent on the server without holding up onboarding; a failure
  /// is retried on the next launch.
  void _acceptPrivacy() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null) {
      unawaited(PrivacyService(ref.read(syncApiClientProvider)).recordConsent(uid));
    }
    _next();
  }

  Future<void> _askSms() async {
    final status = await Permission.sms.request();
    if (!mounted) return;
    setState(() => _smsGranted = status.isGranted);
    if (status.isGranted) {
      await showAppSheet(context, (_) => const SmsScanSheet());
      if (mounted) _next();
    } else if (status.isPermanentlyDenied) {
      await openAppSettings();
    }
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ContentWidth(
          child: Column(
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Center(child: Text('${_page + 1} of 3', style: AppTextStyles.labelMedium)),
              ),
              Expanded(
                child: PageView(
                  controller: _pages,
                  physics: const NeverScrollableScrollPhysics(),
                  onPageChanged: (p) => setState(() => _page = p),
                  children: [
                    _privacyPage(),
                    _smsPage(),
                    _AccountsPage(onDone: _next),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _privacyPage() {
    return _Step(
      icon: Icons.verified_user_outlined,
      title: 'Your money, your data',
      body: const [
        'Fiscora reads bank and card SMS to record transactions for you. Each message is parsed on this phone; '
            'only the transaction details (amount, date, merchant, account) are synced to your Fiscora account.',
        'Personal messages and OTPs are never uploaded. Fiscora shows no ads, offers no loans, and never sells your data.',
        'You can export or delete everything from Profile at any time.',
      ],
      footer: Column(
        children: [
          CheckboxListTile(
            value: _consented,
            onChanged: (v) => setState(() => _consented = v ?? false),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text('I agree to Fiscora processing my transaction data as described above.',
                style: AppTextStyles.bodyMedium),
          ),
          CheckboxListTile(
            value: _isAdult,
            onChanged: (v) => setState(() => _isAdult = v ?? false),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text('I confirm I am 18 years of age or older.', style: AppTextStyles.bodyMedium),
          ),
          _PrimaryButton(label: 'Continue', onPressed: _consented && _isAdult ? _acceptPrivacy : null),
        ],
      ),
    );
  }

  Widget _smsPage() {
    return _Step(
      icon: Icons.sms_outlined,
      title: 'Capture transactions automatically',
      body: const [
        'Allow SMS access and Fiscora records new bank and UPI transactions as they arrive. '
            'They land in a review inbox so you can confirm or fix each one.',
        'You can also import your recent bank SMS now to start with a full picture.',
      ],
      footer: Column(
        children: [
          _PrimaryButton(
            label: _smsGranted ? 'Import recent SMS' : 'Allow SMS access',
            onPressed: _askSms,
          ),
          TextButton(onPressed: _next, child: const Text("Not now, I'll add transactions myself")),
        ],
      ),
    );
  }
}

/// Accounts found (from SMS or added manually), with their balance today.
/// Entering the real balance sets the starting point; later transactions keep
/// it up to date.
class _AccountsPage extends ConsumerWidget {
  final VoidCallback onDone;
  const _AccountsPage({required this.onDone});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accounts = ref.watch(accountsStreamProvider).valueOrNull ?? const [];
    final money = ref.watch(moneyProvider);

    return _Step(
      icon: Icons.account_balance_wallet_outlined,
      title: accounts.isEmpty ? 'Add your accounts later' : 'Check your balances',
      body: [
        accounts.isEmpty
            ? 'No accounts yet. They are created automatically from your bank SMS, or you can add them from Home.'
            : 'Tap an account to enter its balance today (for a card, the amount you owe).',
      ],
      content: accounts.isEmpty
          ? null
          : AppCard(
              margin: 0,
              child: CardRows(
                children: [
                  for (final a in accounts)
                    AppRow(
                      leading: IconBox(icon: a.type.icon, color: Color(a.colorValue)),
                      title: a.name,
                      caption: a.isInCredit ? 'In credit' : null,
                      value: a.isBalanceUnknown ? 'Set balance' : money(a.shownBalance),
                      valueColor: a.isBalanceUnknown ? AppColors.linkText : null,
                      onTap: () => showAppSheet(context, (_) => AdjustBalanceSheet(account: a)),
                    ),
                ],
              ),
            ),
      footer: _PrimaryButton(label: 'Start using Fiscora', onPressed: onDone),
    );
  }
}

class _Step extends StatelessWidget {
  final IconData icon;
  final String title;
  final List<String> body;
  final Widget? content;
  final Widget footer;

  const _Step({required this.icon, required this.title, required this.body, this.content, required this.footer});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final text = Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IconBox(icon: icon),
                const SizedBox(height: AppSpacing.md),
                Semantics(header: true, child: Text(title, style: AppTextStyles.h1)),
                const SizedBox(height: AppSpacing.sm),
                for (final p in body)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(p, style: AppTextStyles.bodySecondary),
                  ),
                if (content != null) content!,
              ],
            ),
          );
          final end = Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), child: footer);
          // On a short screen or with large text the footer scrolls along, so
          // that it cannot push the text out of sight.
          if (box.maxHeight < 420 * MediaQuery.textScalerOf(context).scale(1)) {
            return SingleChildScrollView(child: Column(children: [text, end]));
          }
          return Column(children: [Expanded(child: SingleChildScrollView(child: text)), end]);
        },
      );
}

class _PrimaryButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  const _PrimaryButton({required this.label, required this.onPressed});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: FilledButton(style: sheetButton, onPressed: onPressed, child: Text(label)),
      );
}
