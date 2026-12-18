import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import '../friendly_error.dart';

/// Wraps Firebase Auth so screens never call the Firebase SDK directly —
/// consistent with the "risky/replaceable dependency behind an interface"
/// rule in CLAUDE.md's Project Folder Structure section.
class AuthService {
  AuthService(this._auth);

  final FirebaseAuth _auth;

  User? get currentUser => _auth.currentUser;

  /// True while the signup screen is finishing an account (create -> link
  /// phone -> write profile). Creating the account signs the user in, and
  /// without this AuthGate would swap to Home mid-signup - then, if linking
  /// the phone fails and the half-made account is rolled back, back to a
  /// FRESH SignupScreen whose state (and error message) was thrown away.
  /// AuthGate keeps showing the same SignupScreen while this is true.
  final ValueNotifier<bool> signupInProgress = ValueNotifier<bool>(false);

  /// Uses userChanges() rather than authStateChanges() so the UI also
  /// rebuilds after profile updates (e.g. setting displayName right after
  /// sign-up), not just on sign-in/sign-out.
  Stream<User?> authStateChanges() => _auth.userChanges();

  Future<User?> signUp({
    required String email,
    required String password,
  }) async {
    final credential = await _auth.createUserWithEmailAndPassword(
      email: email,
      password: password,
    );
    return credential.user;
  }

  // --- Phone verification (signup) --------------------------------------
  //
  // The whole Firebase phone flow lives here so screens never touch the SDK
  // (the "risky dependency behind an interface" rule). The screen drives it
  // with Strings and callbacks only: send a code, then complete signup with
  // the typed code. On Android the code often auto-resolves (the OS reads the
  // SMS), which [sendPhoneCode] surfaces via onAutoResolved so the screen can
  // finish without the user typing anything.

  String? _phoneVerificationId;
  PhoneAuthCredential? _autoPhoneCred;

  /// Sends a verification SMS to [phoneE164] (must be full E.164, e.g.
  /// +15551234567). Does NOT create an account - that happens in
  /// [completePhoneSignup] once the code is confirmed.
  Future<void> sendPhoneCode({
    required String phoneE164,
    required void Function() onCodeSent,
    required void Function() onAutoResolved,
    required void Function(String message) onError,
  }) async {
    _phoneVerificationId = null;
    _autoPhoneCred = null;
    await _auth.verifyPhoneNumber(
      phoneNumber: phoneE164,
      verificationCompleted: (cred) {
        // Android auto-retrieval: the credential is ready without a typed code.
        _autoPhoneCred = cred;
        onAutoResolved();
      },
      verificationFailed: (e) => onError(
        friendlyError(e, fallback: 'Could not send a code to that number.'),
      ),
      codeSent: (verificationId, _) {
        _phoneVerificationId = verificationId;
        onCodeSent();
      },
      codeAutoRetrievalTimeout: (verificationId) {
        _phoneVerificationId = verificationId;
      },
    );
  }

  /// Finishes signup: creates the email/password account, then LINKS the
  /// verified phone to it (so one account holds both and the phone is a
  /// trusted claim on the user's token). [smsCode] is the typed code; pass
  /// null to use an auto-resolved credential.
  ///
  /// On a phone already tied to another account, deletes the just-created
  /// account and rethrows `credential-already-in-use` so the screen can tell
  /// the user to log in instead - no orphaned account is left behind.
  Future<User?> completePhoneSignup({
    required String email,
    required String password,
    String? smsCode,
  }) async {
    final phoneCred =
        _autoPhoneCred ??
        (_phoneVerificationId != null && smsCode != null
            ? PhoneAuthProvider.credential(
                verificationId: _phoneVerificationId!,
                smsCode: smsCode,
              )
            : null);
    if (phoneCred == null) {
      throw FirebaseAuthException(
        code: 'missing-code',
        message: 'Enter the code we texted you.',
      );
    }
    final result = await _auth.createUserWithEmailAndPassword(
      email: email,
      password: password,
    );
    final user = result.user;
    try {
      await user?.linkWithCredential(phoneCred);
    } catch (e) {
      // The account exists but the phone could not be linked (most often it
      // is already on another account). Roll the half-made account back.
      await user?.delete().catchError((_) {});
      rethrow;
    }
    _phoneVerificationId = null;
    _autoPhoneCred = null;
    return user;
  }

  /// Links a verified phone to the SIGNED-IN account (older accounts made
  /// before sign-up required a phone, e.g. the founder's - 2026-12-06).
  /// Call [sendPhoneCode] first. Throws `credential-already-in-use` when
  /// the number is on another account.
  Future<void> linkPhoneToCurrentUser({String? smsCode}) async {
    final user = _auth.currentUser;
    if (user == null) {
      throw FirebaseAuthException(code: 'no-user', message: 'Sign in first.');
    }
    final phoneCred =
        _autoPhoneCred ??
        (_phoneVerificationId != null && smsCode != null
            ? PhoneAuthProvider.credential(
                verificationId: _phoneVerificationId!,
                smsCode: smsCode,
              )
            : null);
    if (phoneCred == null) {
      throw FirebaseAuthException(
        code: 'missing-code',
        message: 'Enter the code we texted you.',
      );
    }
    await user.linkWithCredential(phoneCred);
    await user.reload();
    // Fresh token so the server sees the new phone_number claim.
    await _auth.currentUser?.getIdToken(true);
    _phoneVerificationId = null;
    _autoPhoneCred = null;
  }

  Future<User?> signIn({
    required String email,
    required String password,
  }) async {
    final credential = await _auth.signInWithEmailAndPassword(
      email: email,
      password: password,
    );
    return credential.user;
  }

  /// Emails a password-reset link. Firebase does not reveal whether the email
  /// has an account (email-enumeration protection), so callers should show
  /// the same neutral message either way.
  Future<void> sendPasswordReset(String email) =>
      _auth.sendPasswordResetEmail(email: email);

  Future<void> signOut() => _auth.signOut();
}
