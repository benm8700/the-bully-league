import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// Turns an exception into something a player can act on.
///
/// THIS EXISTS BECAUSE THE JUDGE TAB SHOWED A RAW DART STACK TRACE.
/// Six frames of `cloud_functions_platform_interface/pigeon/messages` were
/// rendered into the screen, under a heading, where a player was supposed
/// to be watching battles. Later "Failed to submit report: [FirebaseException
/// ...]" reached a player the same way. It is useless to them, it is
/// alarming, it leaks the app's internals, and it is the sort of thing a
/// store reviewer or a beta tester remembers.
///
/// The rules here, which are the ones the app should follow everywhere:
/// say what happened, say what to do about it, and never apologise. An
/// error is a moment for direction, not mood.
///
/// The underlying exception is never included in the result - it goes to
/// [debugPrint] instead. A server message (an `HttpsError` written in
/// functions/) IS shown when it reads like a sentence meant for a player
/// ("This match is over."); codes, class names, stack traces and
/// developer messages ("matchId is required.") never are.
///
/// [fallback] is the whole sentence to show when there is nothing better;
/// [doing] is the older form ("That didn't work `doing`. Try again.").
String friendlyError(Object error, {String? fallback, String? doing}) {
  debugPrint('friendlyError: $error');
  final otherwise =
      fallback ??
      (doing == null
          ? 'Something went wrong. Try again.'
          : 'That didn\'t work $doing. Try again.');

  if (error is FirebaseFunctionsException) {
    final message = _playerFacing(error.message);
    switch (_code(error.code)) {
      case 'unavailable':
      case 'deadline-exceeded':
      case 'cancelled':
        // By far the most common in practice, and the only one the player
        // can actually do something about.
        return _offline;
      case 'unauthenticated':
        return 'You have been signed out. Sign in again to carry on.';
      case 'permission-denied':
        return message ?? 'This account can\'t do that.';
      case 'not-found':
        return message ?? 'That isn\'t there any more.';
      case 'resource-exhausted':
        // The server's own message is the useful one here - it is what
        // says WHICH allowance ran out.
        return message ?? 'You have hit the limit for now. Try again later.';
      case 'internal':
      case 'unknown':
        // An uncaught server error arrives as a bare "INTERNAL"; a
        // deliberate one carries a sentence.
        return message ?? otherwise;
      default:
        // failed-precondition, invalid-argument, already-exists, aborted...
        return message ?? otherwise;
    }
  }

  if (error is FirebaseException) {
    // Firestore / Storage / Auth: SDK-written messages, never shown.
    switch (_code(error.code)) {
      case 'unavailable':
      case 'deadline-exceeded':
      case 'network-request-failed':
      case 'retry-limit-exceeded':
        return _offline;
      case 'unauthenticated':
      case 'unauthorized':
        return 'You have been signed out. Sign in again to carry on.';
      case 'permission-denied':
        return 'This account can\'t do that.';
      default:
        return otherwise;
    }
  }

  if (error is TimeoutException) return _offline;
  final type = error.runtimeType.toString();
  if (type.contains('SocketException') || type.contains('ClientException')) {
    return _offline;
  }

  return otherwise;
}

const _offline = 'Check your connection and try again.';

String _code(String code) => code.toLowerCase().replaceAll('_', '-');

/// The server's message if it is a sentence written for a player, else null.
/// Server messages here are mostly short plain sentences ("This match is
/// over."); developer ones tend to start lower-case with a field name
/// ("matchId is required.") or carry codes / brackets / class names.
String? _playerFacing(String? message) {
  final m = message?.trim();
  if (m == null || m.isEmpty || m.length > 200) return null;
  if (!RegExp(r'^[A-Z0-9"“‘]').hasMatch(m)) return null;
  if (!RegExp(r'[.!?)"”’]$').hasMatch(m)) return null;
  if (!m.contains(' ')) return null;
  // camelCase identifiers, snake_case, brackets, braces, URLs, "Exception".
  if (RegExp(r'\b[a-z]+[A-Z]\w*\b').hasMatch(m)) return null;
  if (RegExp(
    r'[\[\]{}<>_\\]|https?:|Exception|Error\b|\bat\s+\S+\.dart',
  ).hasMatch(m)) {
    return null;
  }
  return m;
}
