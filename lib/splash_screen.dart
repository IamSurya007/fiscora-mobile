import 'package:fiscora/core/constants/app_text_styles.dart';
import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app_shell.dart';
import 'core/models/user_profile.dart';
import 'core/providers/repository_providers.dart';
import 'core/services/seed_service.dart';
import 'core/sync/sync_engine.dart';
import 'features/categories/services/category_providers.dart';
import 'features/auth/presentation/screens/login_screen.dart';
import 'features/auth/data/repository/auth_repository_impl.dart';
import 'features/ai_chat/providers/rag_chat_provider.dart';
import 'core/sync/isar_database.dart';
import 'core/sync/collections/user_profile_collection.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:isar_plus/isar_plus.dart';
import 'core/services/push_service.dart';
import 'core/services/privacy_service.dart';
import 'features/onboarding/onboarding_screen.dart';

class AuthGate extends ConsumerWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      initialData: FirebaseAuth.instance.currentUser,
      builder: (context, snapshot) {
        // Only the stream decides: falling back to the user captured when this
        // widget first built kept the signed-in UI after sign-out.
        final user = snapshot.data;
        if (user != null) {
          return _AuthenticatedApp(
            key: ValueKey(user.uid),
            user: user,
          );
        }
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const SplashScreen();
        }
        return const LoginScreen();
      },
    );
  }
}

/// Handles post-auth setup (user profile + seeding) before showing AppShell.
/// Uses [ConsumerStatefulWidget] so it can read repository providers.
class _AuthenticatedApp extends ConsumerStatefulWidget {
  final User user;
  const _AuthenticatedApp({super.key, required this.user});

  @override
  ConsumerState<_AuthenticatedApp> createState() => _AuthenticatedAppState();
}

void resetAuthSetup() {
  _AuthenticatedAppState._completedSetupUid = null;
}

/// Drops in-memory per-user state (AI chat and its history).
void _resetUserScopedProviders(WidgetRef ref) {
  ref.invalidate(ragChatNotifierProvider);
  ref.invalidate(chatHistoryProvider);
}

/// Signs out and wipes everything this device holds for the user.
///
/// Only local work happens before the Firebase sign-out, which is what moves
/// the app to the login screen: nothing here waits for the network. A sync in
/// flight is cancelled rather than awaited (see [SyncEngine.suspend]), and the
/// push token and Google session are dropped in the background afterwards.
Future<void> signOutAndClearLocalData(WidgetRef ref) async {
  resetAuthSetup();
  // Read before the await: signing out disposes the calling screen.
  final navigator = ref.context.mounted ? Navigator.maybeOf(ref.context, rootNavigator: true) : null;
  Future<void> step(String name, Future<void> Function() run, {Duration timeout = const Duration(seconds: 5)}) async {
    try {
      await run().timeout(timeout);
    } catch (e) {
      debugPrint('Sign-out step "$name" failed: $e');
    }
  }

  try {
    unawaited(SyncEngine.instance.suspend());
  } catch (e) {
    debugPrint('Sign-out could not suspend sync: $e');
  }
  await step('clear local data', IsarDatabase.clearAll, timeout: const Duration(seconds: 3));
  try {
    _resetUserScopedProviders(ref);
  } catch (e) {
    debugPrint('Sign-out provider reset failed: $e');
  }
  // Screens pushed on top would otherwise stay above the login screen.
  if (navigator != null && navigator.mounted) navigator.popUntil((r) => r.isFirst);
  await AuthRepositoryImpl().signOut();
  unawaited(PushService.instance.unregister());
}

/// The local database is not partitioned by user. If it holds another
/// account's profile (the session ended without the Profile sign-out, e.g. a
/// revoked token), wipe it so this user never sees, or uploads, that data.
Future<void> _wipeIfOwnedByAnotherUser(String uid) async {
  final isar = IsarDatabase.instance.isar;
  final others = await isar.userProfileCollections
      .where()
      .not()
      .uidEqualTo(uid)
      .count();
  if (others > 0) await IsarDatabase.clearAll();
}

class _AuthenticatedAppState extends ConsumerState<_AuthenticatedApp> {
  late bool _ready;
  bool _needsOnboarding = false;
  static String? _completedSetupUid;

  @override
  void initState() {
    super.initState();
    if (_completedSetupUid == widget.user.uid) {
      _ready = true;
    } else {
      _ready = false;
      _setup();
    }
  }

  Future<void> _setup() async {
    try {
      await _runSetup();
    } catch (e, st) {
      // Never leave an offline-first app stuck on the splash screen.
      debugPrint('Post-auth setup failed: $e\n$st');
    }
    _completedSetupUid = widget.user.uid;
    if (mounted) setState(() => _ready = true);
  }

  Future<void> _runSetup() async {
    // Refresh the token for the API client; offline launches continue without it.
    try {
      await widget.user.getIdToken();
    } catch (e) {
      debugPrint('Token refresh failed (offline?): $e');
    }

    await _wipeIfOwnedByAnotherUser(widget.user.uid);
    _resetUserScopedProviders(ref);

    // Read repos via Riverpod — injected through repository_providers.dart.
    final userRepo = ref.read(userRepositoryProvider);
    final expenseRepo = ref.read(expenseRepositoryProvider);
    final loanRepo = ref.read(loanRepositoryProvider);
    final investmentRepo = ref.read(investmentRepositoryProvider);

    // Ensure the user document exists in the backing store.
    await userRepo.ensureUserProfile(UserProfile(
      uid: widget.user.uid,
      name: widget.user.displayName ?? '',
      email: widget.user.email ?? '',
      photoUrl: widget.user.photoURL ?? '',
    ));

    // Initialize Sync Engine
    final syncClient = ref.read(syncApiClientProvider);
    SyncEngine.init(syncClient);
    SyncEngine.instance.resume();

    // Give records that only carry an old category name their category ids.
    // Idempotent and cheap once done.
    await ref.read(categoryRepositoryProvider).migrateLegacyCategories();

    // Seed demo data once (no-op on subsequent launches).
    await SeedService(
      userRepo: userRepo,
      expenseRepo: expenseRepo,
      loanRepo: loanRepo,
      investmentRepo: investmentRepo,
    ).seedIfNeeded();
    
    // Trigger initial pull/push sync in background
    SyncEngine.instance.triggerSync();

    // First run on this device: onboarding, unless this account already has
    // data here (existing users upgrading skip it).
    final userRepoForOnboarding = ref.read(userRepositoryProvider);
    if (!await userRepoForOnboarding.isOnboarded(widget.user.uid)) {
      final hasData = (await expenseRepo.getAllExpenseIds()).isNotEmpty;
      if (hasData) {
        await userRepoForOnboarding.markOnboarded(widget.user.uid);
      } else {
        _needsOnboarding = true;
      }
    }

    // Budget alerts and reminders from the server (not awaited: the prompt
    // must not hold the splash screen).
    unawaited(PushService.instance.register(syncClient));

    // Consent from onboarding that failed to reach the server last time.
    unawaited(PrivacyService(syncClient).retryPendingConsent(widget.user.uid));
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) return const SplashScreen();
    if (_needsOnboarding) {
      return OnboardingScreen(onDone: () async {
        await ref.read(userRepositoryProvider).markOnboarded(widget.user.uid);
        if (mounted) setState(() => _needsOnboarding = false);
      });
    }
    return AppShell(user: widget.user);
  }
}

/// Shown while post-sign-in setup runs. Continues the native launch screen
/// (same colour, logo in the same place), so the hand-over is not visible.
class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Semantics(
          label: 'Fiscora is opening',
          excludeSemantics: true,
          // A page's body is not stretched: without this the logo would sit in
          // the top left corner.
          child: Center(child: Stack(
            alignment: Alignment.center,
            children: [
              Image.asset('assets/images/splash_logo.png', width: 256, height: 256),
              // Below the logo's own margin, without moving the logo itself.
              Transform.translate(offset: const Offset(0, 84), child: Text('Fiscora', style: AppTextStyles.h1)),
            ],
          )),
        ),
      );
}
