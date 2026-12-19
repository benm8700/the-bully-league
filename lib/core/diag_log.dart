import 'dart:io' show Platform;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// Remote diagnostics for the camera check / video engine (2026-12-18).
///
/// iPhone testers hit "Couldn't start the camera check" with no phone
/// attached to a Mac, so there was no way to see which step failed. Each
/// step and every video-engine event is noted here with its time, and on a
/// failure the whole trail is written to `feedback/{auto}` (kind
/// `diagnostic`) - a collection clients may already create in, bound to
/// their uid and never readable by clients. Read it in the Firebase console.
class DiagLog {
  DiagLog._();

  static final List<String> _lines = [];
  static final Stopwatch _clock = Stopwatch();

  /// Starts a fresh trail (call when a camera check opens).
  static void start(String what) {
    _lines.clear();
    _clock
      ..reset()
      ..start();
    add('start: $what');
  }

  static void add(String line) {
    debugPrint('DIAG: $line');
    if (_lines.length >= 200) return;
    _lines.add('${_clock.elapsedMilliseconds}ms $line');
  }

  /// Sends the trail. Best-effort: a diagnostics write must never break the
  /// screen that is already failing.
  static Future<void> upload(String outcome) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    try {
      await FirebaseFirestore.instance.collection('feedback').add({
        'uid': uid,
        'kind': 'diagnostic',
        'outcome': outcome,
        'platform': kIsWeb ? 'web' : Platform.operatingSystem,
        'osVersion': kIsWeb ? '' : Platform.operatingSystemVersion,
        'lines': List<String>.from(_lines),
        'createdAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      debugPrint('DIAG upload failed: $e');
    }
  }
}
