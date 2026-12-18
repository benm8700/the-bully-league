import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

/// Push notifications (CLAUDE.md's match-found notification decision).
///
/// The one that actually matters right now is match-found. Matchmaking has
/// no scheduled battle window, so a player who queues and then switches
/// away has no way of learning they were paired: the client finds matches
/// by polling, and those timers stall once the app is backgrounded. The
/// push is what brings them back. Their queue entry stays flagged
/// "matched" server-side until they collect it, so returning to the app at
/// any point still drops them into the right match.
///
/// SCOPE: registration and match-found delivery only. CLAUDE.md also
/// decides on vote reminders, tournament alerts, rank-change alerts, and
/// per-category mute toggles in settings - none of those are built. When
/// they are, the category belongs in the message's data payload so the
/// server can honour a per-category preference before sending.
class PushNotificationService {
  PushNotificationService({
    FirebaseMessaging? messaging,
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
  }) : _messaging = messaging ?? FirebaseMessaging.instance,
       _firestore = firestore ?? FirebaseFirestore.instance,
       _auth = auth ?? FirebaseAuth.instance;

  final FirebaseMessaging _messaging;
  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;

  StreamSubscription<String>? _tokenRefreshSub;
  String? _registeredToken;

  // ---------------------------------------------------------------------
  // PERMISSION GATE FOR HOME POP-UPS (2026-12-17). Someone who signs up
  // from a friend's invite lands on Home with a challenge waiting, and the
  // challenge pop-up was stacking on top of our "Turn on notifications?"
  // explainer and then the iOS prompt. MainShell's pop-up queue now waits
  // for [permissionSettled] first: completed once the explainer was
  // answered "Not now", the OS prompt came back, or no prompt was needed.
  // Static because the flow runs once per app process and MainShell has no
  // other link to it.
  // ---------------------------------------------------------------------
  static Completer<void> _permissionSettled = Completer<void>();

  /// Completes once the notification permission flow is over for this
  /// account load (see the note above).
  static Future<void> get permissionSettled => _permissionSettled.future;

  /// Starts a fresh permission flow (a new account load), so the pop-ups
  /// wait for it again.
  static void beginPermissionFlow() {
    if (_permissionSettled.isCompleted) _permissionSettled = Completer<void>();
  }

  /// The permission flow is over - pop-ups may show.
  static void markPermissionSettled() {
    if (!_permissionSettled.isCompleted) _permissionSettled.complete();
  }

  /// Asks for notification permission and records this device's FCM token
  /// against the signed-in user.
  ///
  /// Deliberately best-effort: every failure path here is swallowed and
  /// logged rather than surfaced. A denied permission, a device with no
  /// Play Services, or a network blip must not stop someone playing a
  /// match - they just don't get pushes, and the in-app poll still finds
  /// their match while the app is open.
  /// True while the OS has never asked this person about notifications -
  /// i.e. the next requestPermission() would show the native prompt. Used to
  /// show our own "here's why" screen first (beta tester, 2026-11-09): a
  /// denied OS prompt can only be undone in Settings, so it's worth one
  /// sentence of context before it appears.
  Future<bool> wouldPrompt() async {
    try {
      final s = await _messaging.getNotificationSettings();
      return s.authorizationStatus == AuthorizationStatus.notDetermined;
    } catch (_) {
      return false;
    }
  }

  Future<void> register() async {
    try {
      // On Android 13+ this drives the real POST_NOTIFICATIONS prompt;
      // on older Android it's a no-op that reports as granted.
      final NotificationSettings settings;
      try {
        settings = await _messaging.requestPermission();
      } finally {
        // The OS prompt (if any) is gone either way: let Home's pop-ups run
        // without waiting on the APNs token below.
        markPermissionSettled();
      }
      if (settings.authorizationStatus == AuthorizationStatus.denied) {
        debugPrint('Push notifications denied - match-found alerts disabled.');
        return;
      }

      // iOS drops a push that arrives while the app is open unless told to
      // show it. Show it as a normal banner (developer, 2026-11-09: e.g. a
      // friend accepting your challenge while you browse Ranks). Android
      // shows nothing in the foreground either way; it has in-app banners.
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        await _messaging.setForegroundNotificationPresentationOptions(
          alert: true,
          badge: true,
          sound: true,
        );
      }

      // Listen FIRST, so a token that only arrives later (see below) or
      // rotates (reinstall, restore, FCM's own rotation) is still saved.
      _tokenRefreshSub ??= _messaging.onTokenRefresh.listen(_saveToken);

      // iOS: getToken() THROWS "apns-token-not-set" if Apple hasn't handed
      // the app its APNs token yet, which is common right after launch.
      // Before, that one throw skipped everything below it, so the phone
      // got no pushes for the whole session (seen live on an iPhone,
      // 2026-11-08). Wait for the APNs token with a short backoff first.
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        String? apns;
        for (var attempt = 0; attempt < 6 && apns == null; attempt++) {
          apns = await _messaging.getAPNSToken();
          if (apns == null) {
            await Future.delayed(Duration(milliseconds: 500 * (1 << attempt)));
          }
        }
        if (apns == null) {
          debugPrint('APNs token never arrived; will save on token refresh.');
          return;
        }
      }

      final token = await _messaging.getToken();
      if (token != null) await _saveToken(token);
    } catch (e) {
      debugPrint('Push notification registration failed: $e');
    }
  }

  Future<void> _saveToken(String token) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null || token == _registeredToken) return;
    try {
      // An array rather than a single field: one account can be signed in
      // on a phone and a tablet, and CLAUDE.md's Device support decision
      // explicitly covers both.
      await _firestore.collection('users').doc(uid).update({
        'fcmTokens': FieldValue.arrayUnion([token]),
      });
      _registeredToken = token;
    } catch (e) {
      debugPrint('Could not save FCM token: $e');
    }
  }

  /// Drops this device's token on sign-out, so the next person to use the
  /// device doesn't receive the previous account's match alerts.
  Future<void> unregister() async {
    final uid = _auth.currentUser?.uid;
    final token = _registeredToken;
    _tokenRefreshSub?.cancel();
    _tokenRefreshSub = null;
    _registeredToken = null;
    if (uid == null || token == null) return;
    try {
      await _firestore.collection('users').doc(uid).update({
        'fcmTokens': FieldValue.arrayRemove([token]),
      });
    } catch (e) {
      debugPrint('Could not remove FCM token: $e');
    }
  }
}
