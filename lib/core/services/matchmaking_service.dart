import 'dart:async';
import 'dart:math';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';

/// Timings for one match (CLAUDE.md's `config/matchSettings` schema).
///
/// Resolved SERVER-side once at pairing time and stamped onto the match
/// document, so both players are guaranteed to run identical numbers -
/// see functions/matchSettings.js for why that matters and why this is a
/// Firestore document rather than client-side Remote Config.
///
/// The defaults here are a last-resort safety net for an older match
/// document written before settings existed; the server has its own
/// copy of the same values.
class MatchSettings {
  const MatchSettings({
    this.roundCount = 1,
    this.roundLengthSeconds = 15,
    this.countdownSeconds = 5,
    this.bioRevealSeconds = 60,
    this.warmupSeconds = 15,
    this.chessClock = true,
    this.turnSeconds = 30,
    this.interrupts = 0,
    this.shotClockSeconds = 7,
    this.graceMs = 1500,
    this.silenceYieldSeconds = 5,
    this.firstWordsSeconds = 5,
    this.afterSpeechWarnMs = 2000,
    this.afterSpeechPassMs = 3500,
  });

  final int roundCount;
  final int roundLengthSeconds;
  final int countdownSeconds;
  final int bioRevealSeconds;

  /// The live "Warmup Round" at the very start of a battle - both mics open,
  /// open banter / staredown before round 1. Resolved server-side and
  /// stamped on the match so both players run the same clock.
  final int warmupSeconds;

  /// CHESS-CLOCK FORMAT (2026-10-11): a regular battle is now the same
  /// chess-clock-with-floor format as the Main Stage, scaled down. When true
  /// (the default), [turnSeconds] is each player's banked talk clock, the floor
  /// passes on a free yield or when the clock bounces on the shot-clock, and
  /// the match is a single "who won" vote (roundCount 1). [interrupts] is the
  /// BASE steal count (0 - yield-only); the paid loadout adds interrupts.
  final bool chessClock;
  final int turnSeconds;
  final int interrupts;
  final int shotClockSeconds;
  final int graceMs;

  /// SILENCE AUTO-PASS: the floor-holder's phone yields for them after this
  /// many seconds of quiet once they have started talking (0 = off).
  final int silenceYieldSeconds;

  /// ...or after this many seconds if they never start talking (0 = off).
  final int firstWordsSeconds;

  /// Rapid rounds, once the player has spoken: quiet this long shows
  /// "TALK TO KEEP IT"... (server-tunable, config/matchSettings)
  final int afterSpeechWarnMs;

  /// ...and quiet this long passes the mic.
  final int afterSpeechPassMs;

  /// Total turns in a match - each round gives both players one turn. Legacy
  /// (the old round-loop format); unused by the chess-clock battle.
  int get totalTurns => roundCount * 2;

  factory MatchSettings.fromMap(Map<String, dynamic>? map) {
    if (map == null) return const MatchSettings();
    const fallback = MatchSettings();
    int read(String key, int orElse) => (map[key] as num?)?.toInt() ?? orElse;
    return MatchSettings(
      roundCount: read('roundCount', fallback.roundCount),
      roundLengthSeconds: read(
        'roundLengthSeconds',
        fallback.roundLengthSeconds,
      ),
      countdownSeconds: read('countdownSeconds', fallback.countdownSeconds),
      bioRevealSeconds: read('bioRevealSeconds', fallback.bioRevealSeconds),
      warmupSeconds: read('warmupSeconds', fallback.warmupSeconds),
      // Absent (a match stamped before this shipped) -> chess-clock on, since
      // that is the only format MatchScreen runs now.
      chessClock: map['chessClock'] == null ? true : read('chessClock', 1) == 1,
      turnSeconds: read('turnSeconds', fallback.turnSeconds),
      interrupts: read('interrupts', fallback.interrupts),
      shotClockSeconds: read('shotClockSeconds', fallback.shotClockSeconds),
      graceMs: read('graceMs', fallback.graceMs),
      silenceYieldSeconds: read(
        'silenceYieldSeconds',
        fallback.silenceYieldSeconds,
      ),
      firstWordsSeconds: read('firstWordsSeconds', fallback.firstWordsSeconds),
      afterSpeechWarnMs: read('afterSpeechWarnMs', fallback.afterSpeechWarnMs),
      afterSpeechPassMs: read('afterSpeechPassMs', fallback.afterSpeechPassMs),
    );
  }
}

/// A pairing handed back by the matchmaking backend - everything the match
/// flow needs to actually start: which Agora channel to join, which match
/// document to settle at the end, who the opponent is, and the timings
/// both sides will run.
class MatchPairing {
  const MatchPairing({
    required this.matchId,
    required this.channelName,
    required this.opponentId,
    required this.mode,
    this.settings = const MatchSettings(),
    this.agoraUid = 0,
    this.origin = 'live',
    this.isPrivate = false,
    this.format = 'roast',
  });

  final String matchId;
  final String channelName;
  final String opponentId;
  final String mode;
  final MatchSettings settings;

  /// The fixed Agora uid to join the match channel with - 1 for player1,
  /// 2 for player2, assigned server-side at pairing.
  ///
  /// Not the wildcard 0 any more, because the recording layout has to name
  /// each player's region by uid and the server can't learn a
  /// dynamically-assigned one. 0 remains the fallback for an older pairing
  /// that predates this, where Agora assigns a uid as before.
  final int agoraUid;

  /// "standing" when this match came from a challenge left behind rather
  /// than a live pairing. Someone returning to it may have queued hours
  /// ago and forgotten, so the UI can explain itself instead of just
  /// announcing a match.
  final String origin;

  /// A "Keep it private" friend battle: not recorded, no judges, no verdict.
  /// The end screen says so instead of "the crowd judges it now".
  final bool isPrivate;

  /// 'improv' for a friend Face-Off (mode stays 'friend'); 'roast' otherwise.
  final String format;

  /// Whether this battle runs on the Face-Off screen: a ranked Face-Off
  /// (mode 'improv') or a friend Face-Off.
  bool get isFaceOff => mode == 'improv' || format == 'improv';

  factory MatchPairing.fromMap(
    Map<String, dynamic> data, {
    String? fallbackMode,
  }) {
    return MatchPairing(
      matchId: data['matchId'] as String,
      channelName: data['channelName'] as String,
      opponentId: data['opponentId'] as String,
      mode: data['mode'] as String? ?? fallbackMode ?? 'ranked',
      settings: MatchSettings.fromMap(
        (data['settings'] as Map?)?.cast<String, dynamic>(),
      ),
      agoraUid: (data['agoraUid'] as num?)?.toInt() ?? 0,
      origin: data['origin'] as String? ?? 'live',
      isPrivate: data['private'] == true,
      format: data['format'] == 'improv' ? 'improv' : 'roast',
    );
  }
}

/// A queue entry with no opponent yet, so Home can show a "you're in the
/// queue" banner that counts up from when you joined.
class QueueStatus {
  const QueueStatus({required this.mode, required this.joinedAtMs});
  final String mode;
  final int joinedAtMs;
}

/// What getActiveMatch found: a rejoinable match, a waiting queue entry,
/// both, or neither.
class ActiveStatus {
  const ActiveStatus({this.pairing, this.queued});
  final MatchPairing? pairing;
  final QueueStatus? queued;
}

/// Progress while still queued, so the UI can explain what's happening
/// rather than showing an indefinite spinner - [tierBand] is how far the
/// search has widened past the player's own tier (0 = same tier only).
class MatchmakingProgress {
  const MatchmakingProgress({
    required this.waited,
    required this.tierBand,
    this.judgePriorityMs = 0,
    this.canNotify,
  });

  final Duration waited;
  final int tierBand;

  /// Whether the server can push this player (a token was on file), which
  /// decides whether a long wait becomes a standing challenge or is dropped
  /// once the app stops polling. Null from an older server.
  final bool? canNotify;

  /// The head start today's judging earned, in milliseconds. Zero for
  /// almost everyone, so the UI only mentions it when it is real.
  final int judgePriorityMs;

  bool get hasJudgePriority => judgePriorityMs > 0;
}

/// Client half of real matchmaking (Build Order step 4's missing half).
///
/// The queue itself lives in Realtime Database and is reachable ONLY
/// through these Cloud Functions - see functions/matchmaking.js for why
/// (a queue entry carries the player's real rating and tier, so letting a
/// client write its own entry would let a modified client claim any rating
/// and hand-pick opponents).
///
/// [findMatch] polls rather than subscribing. That's deliberate: the
/// server widens the acceptable tier range the longer someone waits, so
/// something has to re-attempt pairing on a timer regardless, and polling
/// makes that the same mechanism instead of a second one. It also keeps
/// firebase_database off the Flutter side entirely, avoiding another
/// Android dependency in a toolchain CLAUDE.md documents as fragile.
/// Thrown by [MatchmakingService.findMatch] when the same account started
/// searching on another device, which now owns the search (2026-11-15:
/// one account on the emulator and the iPhone shared one queue spot and
/// neither could ever be paired).
class SearchMovedException implements Exception {
  const SearchMovedException();
  @override
  String toString() =>
      'You started searching on another device, so this one stopped.';
}

/// Identifies THIS app run to the queue, so a second device on the same
/// account can take the search over. Lasting only as long as the process
/// is enough: a restarted app simply takes over its own old search.
final String kSearchDeviceId = () {
  final r = Random.secure();
  return List.generate(
    16,
    (_) => r.nextInt(256),
  ).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}();

class MatchmakingService {
  MatchmakingService({FirebaseFunctions? functions})
    : _functions = functions ?? FirebaseFunctions.instance;

  final FirebaseFunctions _functions;

  static const pollInterval = Duration(seconds: 3);

  Future<Map<String, dynamic>> _call(
    String name,
    Map<String, dynamic> args,
  ) async {
    final result = await _functions
        .httpsCallable(name)
        .call<Map<String, dynamic>>(args);
    return result.data;
  }

  /// Joins the queue, then polls until paired or until [cancel] completes.
  ///
  /// [onProgress] fires on every unsuccessful poll so the UI can show wait
  /// time and how far the tier search has widened.
  ///
  /// Returns null if cancelled. Always leaves the queue on the way out -
  /// including on cancellation and on error - so a abandoned search can't
  /// leave an entry behind for someone else to be paired against.
  /// [standDown] is how someone walks away WITHOUT giving up their place.
  /// Once a search has run long enough it becomes a standing challenge that
  /// outlives the app being closed, and leaving the queue at that point
  /// would throw away the very thing that makes off-peak queueing work.
  /// Cancelling still leaves the queue; standing down does not.
  Future<MatchPairing?> findMatch({
    required String mode,
    required Future<void> cancel,
    Future<void>? standDown,
    void Function(MatchmakingProgress)? onProgress,
  }) async {
    var cancelled = false;
    var keepEntry = false;
    unawaited(cancel.then((_) => cancelled = true));
    unawaited(
      standDown?.then((_) {
        keepEntry = true;
        cancelled = true;
      }),
    );

    try {
      // Any head start today's judging earned. Read once at entry - it
      // is fixed for the life of this queue entry, so re-reading it on
      // every poll would cost a round trip to learn nothing.
      final entered = await _call('enterMatchmakingQueue', {
        'mode': mode,
        'device': kSearchDeviceId,
      });
      final judgePriorityMs =
          (entered['judgePriorityMs'] as num?)?.toInt() ?? 0;

      // A transient poll failure must NOT tear down the search. The server
      // may already have paired us (the opponent's poll can create the match
      // and mark BOTH entries matched), so giving up here would run the
      // finally below, drop the matched entry, and strand the pairing - which
      // is exactly the "one phone found the match, the other kept searching
      // forever" symptom on a flaky connection. So a blip is retried on the
      // next interval; only a sustained run of failures surfaces an error.
      var consecutiveErrors = 0;
      const maxConsecutiveErrors = 8;

      while (!cancelled) {
        Map<String, dynamic> data;
        try {
          final result = await _functions
              .httpsCallable('pollMatchmaking')
              .call<Map<String, dynamic>>({
                'mode': mode,
                'device': kSearchDeviceId,
              });
          data = result.data;
          consecutiveErrors = 0;
        } catch (e) {
          consecutiveErrors++;
          if (consecutiveErrors >= maxConsecutiveErrors) rethrow;
          debugPrint('poll failed ($consecutiveErrors), retrying: $e');
          // Wait out the interval (interruptible) and try again, keeping
          // our queue entry - which may already be matched - in place.
          await Future.any([
            Future<void>.delayed(pollInterval),
            cancel,
            // ignore: use_null_aware_elements
            if (standDown != null) standDown,
          ]);
          continue;
        }

        switch (data['status'] as String?) {
          case 'matched':
            // KEEP the matched queue entry (don't let the finally remove it).
            // getActiveMatch recovers a ranked match a player force-closed /
            // crashed out of DURING the bio reveal or battle by finding their
            // matched queue entry - removing it here destroyed that recovery
            // (the Home "Rejoin" banner had nothing to find). getActiveMatch
            // itself clears the entry once the match is no longer pending, so
            // it does not leak.
            keepEntry = true;
            return MatchPairing.fromMap(data, fallbackMode: mode);
          case 'other_device':
            // The other device owns the search now - stop, and DON'T leave
            // the queue on the way out (that would cancel its search).
            keepEntry = true;
            throw const SearchMovedException();
          case 'not_queued':
            // The entry was pruned as stale (a long background suspend, a
            // slow network) - re-enter rather than polling forever against
            // a queue we're no longer in.
            await _call('enterMatchmakingQueue', {
              'mode': mode,
              'device': kSearchDeviceId,
            });
          default:
            onProgress?.call(
              MatchmakingProgress(
                waited: Duration(
                  milliseconds: (data['waitedMs'] as num?)?.toInt() ?? 0,
                ),
                tierBand: (data['tierBand'] as num?)?.toInt() ?? 0,
                judgePriorityMs: judgePriorityMs,
                canNotify: data['canNotify'] as bool?,
              ),
            );
        }

        // Race the sleep against cancellation so tapping Cancel doesn't
        // hang for the rest of the interval before the UI responds.
        await Future.any([
          Future<void>.delayed(pollInterval),
          cancel,
          // ignore: use_null_aware_elements
          if (standDown != null) standDown,
        ]);
      }
      return null;
    } finally {
      // Standing down deliberately leaves the entry in place - that IS the
      // standing challenge, and removing it here would undo the whole
      // mechanism the moment someone closed the screen.
      if (!keepEntry) {
        // Best-effort: if this fails, the entry is pruned server-side once
        // it goes stale, so a dropped call delays cleanup rather than
        // corrupting the queue.
        try {
          await _call('leaveMatchmakingQueue', {
            'mode': mode,
            'device': kSearchDeviceId,
          });
        } catch (_) {}
      }
    }
  }

  /// Recovers a match this player was paired into but never collected, AND/OR
  /// reports a queue entry with no opponent yet (so Home can show an "in the
  /// queue" banner). One callable returns both.
  Future<ActiveStatus> activeStatus() async {
    try {
      final result = await _functions
          .httpsCallable('getActiveMatch')
          .call<Map<String, dynamic>>();
      final data = result.data;
      final pairing = data['found'] == true ? MatchPairing.fromMap(data) : null;
      final q = (data['queued'] as Map?)?.cast<String, dynamic>();
      final queued = q == null
          ? null
          : QueueStatus(
              mode: q['mode'] as String? ?? 'ranked',
              joinedAtMs:
                  (q['joinedAtMs'] as num?)?.toInt() ??
                  DateTime.now().millisecondsSinceEpoch,
            );
      return ActiveStatus(pairing: pairing, queued: queued);
    } catch (_) {
      // Purely additive UI - if this check fails the player just doesn't
      // see the banner, which is no worse than before it existed.
      return const ActiveStatus();
    }
  }

  /// Back-compat: just the rejoinable match, if any.
  Future<MatchPairing?> activeMatch() async => (await activeStatus()).pairing;

  /// Asks the backend to start recording this match. Called once by the
  /// host device as the match begins.
  ///
  /// Silently does nothing on failure, by design: recording is server-side
  /// (see functions/cloudRecording.js) and only covers ranked/tournament
  /// matches, so an exhibition match or an unconfigured backend both come
  /// back as "not started" — neither is something to interrupt two players
  /// mid-match about.
  ///
  /// RETRIES (2026-11-12): a single fire-and-forget call lost a whole battle's
  /// recording when the host phone was locked at that moment - the request
  /// never reached the server. Now it tries up to 4 times with backoff, and
  /// both phones call it (the server claims the start atomically, so only one
  /// recorder ever starts).
  Future<void> startRecording(String matchId) async {
    for (var attempt = 0; attempt < 4; attempt++) {
      try {
        await _call('startMatchRecording', {'matchId': matchId});
        return;
      } catch (e) {
        debugPrint('Could not start match recording (try ${attempt + 1}): $e');
        if (attempt < 3) {
          await Future<void>.delayed(Duration(seconds: 1 << attempt));
        }
      }
    }
  }

  /// Marks the local player ready during the pre-match bio reveal. Both
  /// clients watch the match document, so this is how each learns the
  /// other has finished reading.
  ///
  /// Returns the server's view of the match ({status, ready, lastSeenAt}) so
  /// the caller is not relying ONLY on the live document listener - if that
  /// listener is blocked (seen on a device, 2026-11-08) this answer is the
  /// fallback that still gets both players into the battle.
  Future<Map<String, dynamic>> setReady(String matchId) {
    return _call('setMatchReady', {'matchId': matchId});
  }

  /// Tells the backend this player is still on the bio reveal screen,
  /// without marking them ready.
  ///
  /// This is what lets a long reveal window be safe. The window ends as
  /// soon as both players tap Ready, so its maximum only ever matters when
  /// one of them doesn't - and the difference between "still reading their
  /// bio" and "walked away" cannot be told from readiness alone. Failures
  /// are swallowed: a missed heartbeat is not worth interrupting someone
  /// preparing for a battle, and the threshold tolerates several.
  ///
  /// Returns the server's view of the match (same shape as [setReady]), or
  /// null if the call failed.
  Future<Map<String, dynamic>?> sendPresence(String matchId) async {
    try {
      return await _call('setMatchReady', {'matchId': matchId, 'ready': false});
    } catch (_) {
      // Best-effort by design.
      return null;
    }
  }

  /// Claims a ranked battle whose opponent has gone (Leave or crash). The
  /// server verifies the opponent is genuinely absent (their own heartbeat
  /// stale / explicit leave), so this cannot be faked.
  ///
  /// Returns `(settled, won)`:
  ///  - settled false -> refused (opponent still present); keep waiting.
  ///  - settled true, won true -> the match ended in the caller's favour (a
  ///    round had started = a real forfeit win).
  ///  - settled true, won false -> the match ended as a NO-CONTEST (both gone,
  ///    or the opponent left during the warm-up before any round).
  Future<({bool settled, bool won})> claimBattleForfeit(String matchId) async {
    try {
      final result = await _functions
          .httpsCallable('claimBattleForfeit')
          .call<Map<String, dynamic>>({'matchId': matchId});
      final settled = result.data['settled'] == true;
      return (
        settled: settled,
        won: settled && result.data['winnerId'] != null,
      );
    } catch (_) {
      return (settled: false, won: false);
    }
  }

  /// The host stamps when the first round begins - before it, a mid-match
  /// departure is a no-contest; after it, a forfeit. Best-effort, idempotent.
  Future<void> markBattleStarted(String matchId) async {
    try {
      await _functions
          .httpsCallable('markBattleStarted')
          .call<Map<String, dynamic>>({'matchId': matchId});
    } catch (_) {
      // Best-effort: if it fails, a departure errs toward a no-contest, which
      // is the lenient direction.
    }
  }

  /// Deliberately cancels a PRE-BATTLE match (e.g. leaving the bio reveal) -
  /// ends it as a no-contest for BOTH players so neither is stranded waiting.
  /// Best-effort; the server only honours it before a round has started.
  Future<void> cancelPendingMatch(String matchId) async {
    try {
      await _functions.httpsCallable('leaveMatch').call<Map<String, dynamic>>({
        'matchId': matchId,
        'cancel': true,
      });
    } catch (_) {
      // Best-effort: the opponent's own escape / the sweep still clean up.
    }
  }

  /// Leaves a match whose opponent never turned up, without spending a
  /// skip - they declined nobody, they were stood up.
  Future<bool> releaseUnresponsive(String matchId) async {
    try {
      final result = await _functions
          .httpsCallable('releaseUnresponsiveMatch')
          .call<Map<String, dynamic>>({'matchId': matchId});
      return result.data['released'] == true;
    } catch (_) {
      // The server is the authority on whether a release is allowed; a
      // refusal means the opponent is still there, which is good news.
      return false;
    }
  }

  /// Declines a proposed match after seeing the opponent's bio. Spends one
  /// of the player's daily skips and settles the match as abandoned.
  ///
  /// Throws if the allowance is exhausted - the caller should surface that
  /// rather than silently swallowing it, since the player is expecting the
  /// match to end.
  Future<int> skipMatch(String matchId) async {
    final result = await _functions
        .httpsCallable('skipMatch')
        .call<Map<String, dynamic>>({'matchId': matchId});
    return (result.data['skipsRemaining'] as num?)?.toInt() ?? 0;
  }

  /// How many skips the player has left today, and how many of today's
  /// allowance came from judging.
  ///
  /// The breakdown matters because an allowance that silently grows is a
  /// reward nobody knows they got - and the skip button is the one place
  /// the reward is actually spent.
  Future<SkipAllowance> skipsRemaining() async {
    final result = await _functions
        .httpsCallable('getSkipAllowance')
        .call<Map<String, dynamic>>();
    return SkipAllowance(
      remaining: (result.data['remaining'] as num?)?.toInt() ?? 0,
      earned: (result.data['earned'] as num?)?.toInt() ?? 0,
    );
  }

  /// Marks a paired match finished. [outcome] is 'completed' for a match
  /// played to a verdict, or 'abandoned' when it ended without a real
  /// contest (currently the live content-violation auto-end) - abandoned
  /// matches are never voted on or rated.
  /// Settles the match, optionally carrying this device's own
  /// capture-quality summary.
  ///
  /// The report describes THIS player's camera and mic, so both devices
  /// send their own and the server keys them by uid. It is advisory: it
  /// only deprioritises the clip for captions and never touches the
  /// result, so a missing or wrong report costs nothing that matters.
  Future<void> completeMatch(
    String matchId, {
    String outcome = 'completed',
    Map<String, Object?>? quality,
    // Host-only per-round clip windows ([{round,startMs,endMs}]) so the
    // Best Rounds board can play just the voted-best round. Null from the
    // guest, and for any match the host couldn't capture.
    List<Map<String, int>>? roundBoundaries,
    // Host-only log of every turn change (lib/core/turn_log.dart), for the
    // clock burned into the highlight clip. Null from the guest.
    Map<String, Object?>? turnLog,
    // Set when the LIVE visual-moderation ended the match: the server records
    // who was disqualified (the caller's opponent) + flags the match so no
    // clip of it can be delivered. See functions/matchmaking.js completeMatch.
    bool violation = false,
    // How the battle engine ended ('dead_air' = three silent passes in a
    // row). A dead-air battle pays no points (functions/battlePayout.js).
    String? endReason,
  }) async {
    await _call('completeMatch', {
      'matchId': matchId,
      'outcome': outcome,
      'quality': ?quality,
      'roundBoundaries': ?roundBoundaries,
      'turnLog': ?turnLog,
      // For the clip renderer's lip-sync correction (functions/clipSync.js):
      // an iPhone's recorded audio lands ~200ms behind its video.
      'platform': defaultTargetPlatform == TargetPlatform.iOS
          ? 'ios'
          : 'android',
      if (violation) 'violation': true,
      'endReason': ?endReason,
    });
  }
}

/// Today's skip allowance, and how much of it judging paid for.
class SkipAllowance {
  const SkipAllowance({required this.remaining, required this.earned});

  final int remaining;

  /// Extra skips earned by judging today. Zero for most players, so the
  /// UI only mentions it when it is actually non-zero.
  final int earned;
}
