import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

import '../../../../core/constants/app_spacing.dart';
import '../../../../core/constants/app_text_styles.dart';
import '../../../../core/widgets/app_fields.dart';
import '../../../../core/widgets/page_parts.dart';
import '../../data/repository/auth_repository_impl.dart';
import '../../domain/repositories/auth_repository.dart';

class LoginScreen extends StatefulWidget {
  /// Replaced in tests.
  final AuthRepository? repository;
  const LoginScreen({super.key, this.repository});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  late final AuthRepository _auth = widget.repository ?? AuthRepositoryImpl();

  /// "Google" or "Apple" while that sign-in runs.
  String? _busy;
  String? _error;

  /// AuthGate moves on by itself once this succeeds.
  Future<void> _signIn(String provider, Future<Object?> Function() run) async {
    if (_busy != null) return;
    setState(() {
      _busy = provider;
      _error = null;
    });
    try {
      await run();
    } catch (e) {
      debugPrint('Sign-in with $provider failed: $e');
      if (mounted && !_cancelled(e)) {
        setState(() => _error = "Couldn't sign in with $provider. Check your connection and try again.");
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  /// Closing the account chooser is not an error.
  bool _cancelled(Object e) {
    final text = e.toString().toLowerCase();
    return text.contains('aborted by user') || text.contains('authorizationerrorcode.canceled');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: ContentWidth(
            child: LayoutBuilder(
              builder: (context, box) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: box.maxHeight),
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const SizedBox(height: AppSpacing.xl),
                        const _Brand(),
                        _buttons(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  Widget _buttons() => ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: AppSpacing.xl),
            if (_error != null) ...[FormError(_error!), const SizedBox(height: 12)],
            OutlinedButton(
              style: _tall,
              onPressed: _busy == null ? () => _signIn('Google', _auth.signInWithGoogle) : null,
              child: _label(
                SvgPicture.asset('assets/images/google_icon.svg', width: 18, height: 18),
                'Google',
                'Continue with Google',
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              style: _tall,
              onPressed: _busy == null ? () => _signIn('Apple', _auth.signInWithApple) : null,
              child: _label(const FaIcon(FontAwesomeIcons.apple, size: 18), 'Apple', 'Sign in with Apple'),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'By continuing, you agree to our Terms & Privacy Policy.',
              textAlign: TextAlign.center,
              style: AppTextStyles.caption,
            ),
          ],
        ),
      );

  static const _tall = ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(double.infinity, 44)));

  Widget _label(Widget icon, String provider, String text) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _busy == provider
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : ExcludeSemantics(child: icon),
          const SizedBox(width: 10),
          Flexible(child: Text(_busy == provider ? 'Signing in…' : text, maxLines: 1, overflow: TextOverflow.ellipsis)),
        ],
      );
}

class _Brand extends StatelessWidget {
  const _Brand();

  @override
  Widget build(BuildContext context) => Column(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
            child: Image.asset('assets/images/app_icon.png', width: 64, height: 64, excludeFromSemantics: true),
          ),
          const SizedBox(height: AppSpacing.md),
          Semantics(header: true, child: Text('Fiscora', style: AppTextStyles.h1)),
          const SizedBox(height: 4),
          Text('Know where every rupee goes.', style: AppTextStyles.bodySecondary, textAlign: TextAlign.center),
        ],
      );
}
