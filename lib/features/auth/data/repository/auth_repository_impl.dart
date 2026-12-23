import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import '../../domain/repositories/auth_repository.dart';

class AuthRepositoryImpl implements AuthRepository {
  final FirebaseAuth _firebaseAuth;
  final GoogleSignIn _googleSignIn;

  AuthRepositoryImpl({FirebaseAuth? firebaseAuth, GoogleSignIn? googleSignIn})
    : _firebaseAuth = firebaseAuth ?? FirebaseAuth.instance,
      _googleSignIn =
          googleSignIn ??
          GoogleSignIn(
            scopes: ['email', 'profile'],
            // Web client ID (client_type: 3) from google-services.json.
            // Required on Android to generate an idToken for Firebase Auth.
            serverClientId:
                '871767466070-q7l9tohvnuqkn5v55ll06qo9c0r6uf94.apps.googleusercontent.com',
          );

  @override
  Future<UserCredential> signInWithGoogle() async {
    await _googleSignOut;
    final GoogleSignInAccount? googleUser = await _googleSignIn.signIn();
    if (googleUser == null) throw Exception('Sign in aborted by user');

    final GoogleSignInAuthentication googleAuth =
        await googleUser.authentication;

    final credential = GoogleAuthProvider.credential(
      accessToken: googleAuth.accessToken,
      idToken: googleAuth.idToken,
    );

    return await _firebaseAuth.signInWithCredential(credential);
  }

  @override
  Future<UserCredential> signInWithApple() async {
    final appleCredential = await SignInWithApple.getAppleIDCredential(
      scopes: [
        AppleIDAuthorizationScopes.email,
        AppleIDAuthorizationScopes.fullName,
      ],
      webAuthenticationOptions: WebAuthenticationOptions(
        clientId: 'com.surya.fiscora',
        redirectUri: Uri.parse(
          'https://spendly-1c600.firebaseapp.com/__/auth/handler',
        ),
      ),
    );

    final oauthCredentials = OAuthProvider('apple.com').credential(
      idToken: appleCredential.identityToken,
      accessToken: appleCredential.authorizationCode,
    );
    return await _firebaseAuth.signInWithCredential(oauthCredentials);
  }

  /// Google's sign-out can take seconds without network. It only decides
  /// whether the account picker shows next time, so it runs after the Firebase
  /// sign-out and the next Google sign-in waits for it.
  static Future<void>? _googleSignOut;

  @override
  Future<void> signOut() async {
    await _firebaseAuth.signOut();
    _googleSignOut = _googleSignIn
        .signOut()
        .timeout(const Duration(seconds: 5))
        .then((_) {}, onError: (_) {});
  }
}
