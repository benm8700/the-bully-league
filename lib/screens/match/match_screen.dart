import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:provider/provider.dart';

import '../../widgets/neon_action_button.dart';
import '../../core/main_stage_battle.dart';
import '../../core/turn_log.dart';
import '../../core/services/abilities_service.dart';
import '../../core/services/agora_token_service.dart';
import '../../core/services/agora_video_service.dart';
import '../../core/services/matchmaking_service.dart';
import '../../core/services/capture_quality.dart';
import '../../core/services/fart_player.dart';
import '../../core/services/video_call_service.dart';
import '../../core/services/visual_moderation_service.dart';
import '../../core/services/yuv_to_jpeg.dart';
import '../../theme/app_theme.dart';
import '../../widgets/match/ability_deploy_bar.dart';
import '../../widgets/match/battle_scorebug.dart';
import '../../widgets/match/tomato_splat.dart';
import '../../widgets/match/turn_plate.dart';
import '../../core/countries.dart';
import '../home/main_shell.dart';
import '../vote/my_battles_screen.dart';
import 'pre_match_screen.dart';
import 'recording_consent_screen.dart';
import '../../widgets/neon_dialog.dart';
import '../../widgets/report_block_menu.dart';
import '../../core/friendly_error.dart';

/// Seconds of the muted warmup that ARE recorded, so a clip opens on a short
/// "here we go" beat instead of a 15s silent staredown.
const _kRecordLeadSeconds = 3;

/// After an early skip, how long the host waits for cloud recording to spin
/// up before opening the engine (so the first roast is captured).
const _kSkipRecordGraceSeconds = 2;

/// Round/turn/timer state machine (Build Order step 4).
///
/// This now runs on a REAL pairing: the match document, the Agora channel,
/// and the opponent's identity all come from the matchmaking backend
/// (functions/matchmaking.js) rather than the hardcoded "test-channel"
/// both devices used to join. What's still outstanding:
/// - Round count/length/countdown now come from live configuration
///   (CLAUDE.md's config/matchSettings), resolved server-side at pairing
///   time and carried on the pairing, so they can be retuned without
///   shipping a new app version.
/// - Turn sequencing still has no server-authoritative state. One device
///   is elected "host" (lower Agora-assigned uid) and drives the real
///   timer, broadcasting state to the other over Agora's data-stream
///   messaging (sendStreamMessage/onStreamMessage - see
///   AgoraVideoCallService). The non-host device purely mirrors it. Only
///   the match's creation and completion are server-side.
/// - Who goes first each round is always the host - CLAUDE.md doesn't
///   document a rule for this (e.g. alternating/coin-flip), so this is a
///   placeholder default, not a final decision. Flagged in CLAUDE.md.
class MatchScreen extends StatefulWidget {
  const MatchScreen({super.key, required this.pairing});

  final MatchPairing pairing;

  @override
  State<MatchScreen> createState() => _MatchScreenState();
}

// A regular battle now runs the chess-clock format (2026-10-11): a short
// warmup, then the MainStageBattleState engine scaled to 30s each, yield-only
// at the amateur tier (interrupts come from the paid loadout). waitingForOpponent
// -> warmup -> battle -> verdict.
enum _Phase { waitingForOpponent, warmup, battle, verdict }

class _MatchScreenState extends State<MatchScreen>
    with TickerProviderStateMixin {
  // Timings come from the pairing, which carries what the server resolved
  // and stamped onto the match document at pairing time - so both players
  // run identical numbers and the developer can retune the format live
  // without shipping a new app version. See functions/matchSettings.js.
  MatchSettings get _settings => widget.pairing.settings;
  int get _warmupSeconds => _settings.warmupSeconds;

  /// RAPID ROUNDS (2026-11-14, developer's call after a real test showed
  /// the 30s chess clock wasn't intuitive): [roundCount] rounds of
  /// alternating turns, each a fresh [roundLengthSeconds] clock, unused time
  /// never carries over. From the stamped settings so both devices agree.
  /// The Main Stage keeps its chess clock (its own screen).
  MainStageBattleConfig get _battleConfig => MainStageBattleConfig(
    turnMs: _settings.roundLengthSeconds * 1000,
    interrupts: 0,
    shotClockMs: _settings.shotClockSeconds * 1000,
    graceMs: _settings.graceMs,
    minHoldMs: _kMinHoldMs,
    turnCount: _kRapidRounds * 2,
  );

  /// NOT `_settings.roundCount`: the server forces that to 1 for every
  /// battle because the voting reads it as "one overall winner vote"
  /// (functions/matchSettings.js). Using it here gave a 1-round battle
  /// (found in the first real test, 2026-11-14).
  static const int _kRapidRounds = 3;

  /// Anti ping-pong: after you take the floor, Yield stays locked this long
  /// (the host's engine refuses an early yield too). Every pass now costs the
  /// passer real clock time, so back-to-back yielding drains both clocks and
  /// ends the battle instead of stalling it.
  // Off for rapid rounds: turns are capped and silent passes end the battle,
  // so there is no ping-pong to guard against, and Done must be instant.
  static const int _kMinHoldMs = 0;
  int? _holdKey; // floorTakenMs of the hold we're timing
  int _holdStartLocalMs = 0;
  int? _yieldLockSeconds; // non-null while Yield is still locked

  late final VideoCallService _videoCallService;
  late final VisualModerationService _moderationService;
  final _matchmakingService = MatchmakingService();
  bool _initialized = false;
  String? _error;

  /// Whether THIS phone drives the battle engine right now. Starts as the
  /// elected host (player1). In a FRIEND battle the job can move (2026-12-17,
  /// developer's rule: one player dropping never freezes the battle): the
  /// phone that goes away hands it over, the other takes it when the driver's
  /// clock goes quiet, and a phone rejoining a running battle follows.
  bool? _isHost;

  /// Who was ELECTED host (player1) - fixed, unlike [_isHost]. Used for the
  /// coin flip and to break a dead heat when both phones drove at once.
  bool _electedHost = false;

  /// Friend battle: the opponent is gone (app closed, locked, no signal) but
  /// the battle keeps running - shows the small "NAME dropped" pill.
  bool _opponentDropped = false;

  /// Friend: this phone re-entered a battle that was already running (from
  /// Home's rejoin banner) and waits for the other phone's clock.
  Timer? _rejoinFallback;

  bool get _isFriend => widget.pairing.mode == 'friend';

  /// "Keep it private" friend battle: no recording, no judges, no verdict.
  bool get _isPrivate => _isFriend && widget.pairing.isPrivate;

  /// Modes that heartbeat and watch the opponent through the battle: ranked
  /// (forfeit on a stale opponent) and friend (keep going, cancel only when
  /// both are gone).
  bool get _tracksPresence => widget.pairing.mode == 'ranked' || _isFriend;

  /// Every turn change, for the clock in the highlight clip. Every phone
  /// logs what it sees; whichever is driving at the end sends it.
  final _turnLog = TurnLog();

  StreamSubscription<Map<String, dynamic>>? _msgSub;
  StreamSubscription<RawVideoFrame>? _frameSampleSub;
  StreamSubscription<RawVideoFrame>? _localFrameSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _matchDocSub;
  final CaptureQualityMonitor _quality = CaptureQualityMonitor();
  bool _processingFrame = false;

  // Content-violation state (Build Order step 9a's live-video half) - set
  // either by this device detecting a violation in the opponent's stream
  // (_violationIAmReporter = true, a report gets auto-filed) or by the
  // opponent's device detecting one in MINE and telling me via a match
  // message (_violationIAmReporter = false, no report filed from this
  // side - the OTHER device already did). Either way the match ends
  // immediately and is never saved/scored, same as a technical
  // disqualification.
  bool _violationEnded = false;
  bool _violationIAmReporter = false;
  // Set when the match doc shows the OTHER player left mid-battle, so the
  // verdict screen says "they bailed" rather than "good battle".
  bool _opponentLeft = false;

  _Phase _phase = _Phase.waitingForOpponent;
  int _secondsRemaining = 0; // warmup countdown only
  Timer? _ticker; // warmup countdown only

  // Warm-up skip: BOTH players must agree to end the warmup early. Each sends
  // a skipWarmup message when they tap; the HOST (which drives the timeline)
  // ends the warmup the moment it holds both agreements. The Skip Warm-Up
  // ABILITY (below) bypasses the mutual rule: one person ends it for both.
  bool _mySkipRequested = false;
  bool _oppSkipRequested = false;
  // The Skip Warm-Up ability (a paid power-up; free in friend battles). Loaded
  // at warmup start so the button can appear; _skipWarmupUsed is the one-shot
  // guard (maxPerMatch is 1). Both players' counts come from the server.
  MatchAbilities? _matchAbilities;
  bool _loadingAbilities = false;
  bool _skipWarmupUsed = false;
  // The host's warmup wait resolves EITHER on the full timer OR early when
  // both agree to skip - a single place that opens the engine, so the skip
  // never races a second _openEngine against _runHostSequence.
  Completer<void>? _warmupSkip;
  // Re-announces this side's skip intent every couple of seconds while in
  // warmup, so a peer who (re)joins mid-warmup learns about a skip request
  // that was sent before it was listening.
  Timer? _skipResend;
  bool _matchCompleted = false;
  bool _completeRequested = false;
  String? _matchSaveError;
  // Friend-battle rematch: re-challenge the same opponent from the end screen.
  bool _rematchSending = false;
  bool _rematchSent = false;
  // While a rematch is out, poll for the opponent accepting (or sending their
  // own), so the sender is pulled straight into the new battle without having
  // to go back to Home - the "both tap Rematch, reconnect automatically" rule.
  Timer? _rematchPoll;
  bool _rematchJoining = false;
  // Set once the Agora engine has been torn down (either by dispose() going
  // Home, or by _joinRematch tearing it down early). Guards against a double
  // release and against disposing already-disposed notifiers.
  bool _videoTornDown = false;
  // RANKED forfeit: a battle-phase presence heartbeat (so the server can tell
  // a crash from a blip), and a grace timer that claims the win if the
  // opponent's video stays gone. Ranked only - friend battles end on one leave.
  Timer? _battleHeartbeat;
  Timer? _forfeitTimer;
  bool _wonByForfeit = false;
  // RANKED: this player was the one who left (or dropped past the grace), and
  // the opponent claimed the forfeit - a LOSS, already settled, so the verdict
  // must not say "your battle is with the crowd".
  bool _lostByForfeit = false;
  bool _noContest = false;
  // True while waiting out the grace after the opponent's video dropped, so the
  // frozen battle shows an "opponent disconnected - settling…" overlay.
  bool _opponentDisconnecting = false;
  // LOCKED / BACKGROUNDED PHONE (2026-11-13). Locking the phone keeps the
  // player in the Agora channel, so their video never "drops" and the old
  // presence check never fired: a locked HOST froze the battle at 0 for the
  // other player until they unlocked. Now leaving the app counts as leaving:
  // the phone says 'away' as it goes (and stops its heartbeat), the opponent
  // starts the usual 15s grace, and the server settles it (no contest in the
  // warm-up, forfeit once the battle began). A guest also watches for the
  // host's clock going quiet, in case the 'away' message never got out.
  bool _appAway = false;
  bool _opponentAway = false;
  bool _hostStalled = false;
  int _lastHostStateMs = 0;
  int _warmupEndsAtMs = 0;
  Timer? _hostWatchdog;
  // Each phone says 'here' every 2s while it is in the app. A single 'back'
  // message got lost in testing and left "Opponent disconnected" up for the
  // whole battle; a steady ping heals itself.
  Timer? _herePing;
  int _lastHereMs = 0;
  // Stamped once when the first round begins (ranked), so the server knows a
  // departure from here on is a forfeit rather than a warm-up no-contest.
  bool _battleStartSent = false;
  // Plays the Fart ability's sound locally (never recorded).
  final FartPlayer _fartPlayer = FartPlayer();

  // The chess-clock battle. The host owns the engine and drives it on a
  // ~300ms tick, broadcasting the whole state; the guest renders it and sends
  // yield/interrupt intents back. Mirrors MainStageBattleScreen.
  MainStageBattleState? _battle;
  Timer? _battleTick;

  // SILENCE AUTO-PASS. While THIS player holds the floor, their own phone
  // listens to their mic level. After [MatchSettings.silenceYieldSeconds] of
  // quiet once they've spoken (or [firstWordsSeconds] if they never start),
  // it yields for them - so a silent floor-holder can't leave everyone in
  // dead air. Measured locally (no network). The last 3 seconds show a
  // countdown on the Yield button ("Out of material? Passing mic in 3..." /
  // "Bombing already? ..." if they never started); talking again cancels it.
  Timer? _silenceTimer;
  int? _silenceFloorTakenMs; // which floor-hold we're tracking
  int _silenceQuietSinceMs = 0;
  bool _silenceSpoke = false;
  // How long this hold had real voice. Under [_kSpokeMs] the pass counts as
  // "silent" for the dead-air rule - a cough or a single blip isn't a turn.
  int _voicedMs = 0;
  static const int _kSpokeMs = 600;
  bool _silenceYieldSent = false;
  int? _passInSeconds; // shown in the UI during the warning
  // YIELD DURING THE WARNING (2026-11-10, developer's report). The silence
  // warning starts ~2s into a hold but Yield stays locked for the 3s minimum
  // hold, so the red "Bombing already?" button couldn't be tapped. During the
  // warning it is now always tappable; inside the lock the tap is queued and
  // the pass goes through the moment the minimum hold ends.
  bool _yieldQueued = false;
  // The last [_kPassWarningMs] of the silence window show a countdown.
  static const int _kPassWarningMs = 3000;
  // Self-view under the scorebug (top-right); the pass pill sits beside it.
  static const double _kSelfViewW = 92;
  static const double _kSelfViewH = 128;
  static const double _kSelfViewTop = 2; // top-right corner, hugging the top
  String? _oppName; // the opponent's username for the scorebug
  // Shown beside the clock: first name over city/state over country. Any
  // blank is dropped; no first name falls back to the username.
  String? _oppFirst;
  String? _oppHome;
  String? _oppCountry;
  // After you've spoken: quiet this long shows "TALK TO KEEP IT", and this
  // long passes the mic (2s/3.5s - one hidden extra second before the
  // warning, developer's call after testing; 2026-11-14 rapid rounds - finish a line and the mic
  // moves on its own, no dead air).
  static const int _kTurnSettleMs = 800;
  double _warnFill = 0; // 1..0 while the passing warning drains
  // The handoff flash ("YOUR MIC" / "THEIR MIC") and the last-3-seconds
  // squeeze.
  bool? _flashMine;
  String? _flashSub;
  Timer? _flashTimer;
  String? _lastFloorKey;
  int? _lastTickSec;
  late final AnimationController _squeeze = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 450),
  );
  String? _endStamp; // "TIME!" / "DEAD AIR" while the end stamp shows

  Future<void> _loadOppName() async {
    try {
      final d = await FirebaseFirestore.instance
          .collection('users')
          .doc(widget.pairing.opponentId)
          .get();
      final data = d.data();
      final n = data?['username'] as String?;
      final profile = (data?['profile'] as Map?) ?? const {};
      String? clean(Object? v) {
        final t = (v is String) ? v.trim() : '';
        return t.isEmpty ? null : t;
      }

      if (mounted) {
        setState(() {
          _oppName = n;
          _oppFirst = clean(profile['name']);
          _oppHome = clean(profile['hometown']);
          _oppCountry = countryName(clean(profile['country']));
        });
      }
    } catch (_) {
      // Quiet: the scorebug just says "Them".
    }
  }

  static const int _kVoiceLevel = 10; // same bar as the pre-match mic check
  // MUFFLED-MIC GUARD (2026-11-10). Between the idle noise floor (~2-3) and
  // clear speech (10+) is what a COVERED mic sounds like - a phone propped on
  // its bottom edge, where most phones keep the mic. That is someone talking,
  // not dead air, so it must not count toward the silence auto-pass (which
  // would otherwise skip a real roaster's turn). Instead the player is told
  // their mic is covered. True silence (below this) still passes as before.
  static const int _kFaintLevel = 5;
  // Loud enough to count as talking even if the voice detector misses it
  // (shouting, laughing into the mic), so a real roaster is never auto-passed.
  static const int _kLoudLevel = 60;
  int _faintSinceMs = 0; // when the current run of faint-only sound began
  bool _barelyHear = false;
  bool _engineStarted = false;

  // Interrupt grace cue: the floor-holder's clock flashes red + buzzes while a
  // steal is winding up. Harmless when interrupts are off (nothing fires it).
  late final AnimationController _pulse;
  bool _beingInterrupted = false;

  // Tomato splat (a loadout ability): a brief full-screen splat on the RECEIVER
  // only, rendered over the Flutter UI so it never touches the recording.
  bool _tomatoSplat = false;
  int _splatSeq = 0; // bumped per throw so a repeat splat replays its animation
  Timer? _splatTimer;

  // The Instant Interrupt cue (no grace, so the floor just snaps - this makes
  // the steal visible on both screens). Seq replays the one-shot flash.
  bool _stealFlash = false;
  int _stealSeq = 0;
  Timer? _stealTimer;

  /// Known from the pairing itself now, rather than exchanged
  /// peer-to-peer over the data channel after joining.
  String get _opponentFirebaseUid => widget.pairing.opponentId;

  /// The engine is keyed by Firebase uid (like MainStageBattleScreen), so the
  /// floor/mic logic uses these rather than the Agora uids (which only decide
  /// who hosts).
  String get _myFirebaseUid => FirebaseAuth.instance.currentUser?.uid ?? '';
  int get _nowMs => DateTime.now().millisecondsSinceEpoch;

  @override
  void initState() {
    super.initState();
    _loadOppName();
    _lifecycle; // start listening for the app coming back mid-battle
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 450),
    );
    _videoCallService = AgoraVideoCallService();
    // Read before any async gap - see the note on this pattern in
    // ProfileScreen._addPhoto.
    _moderationService = context.read<VisualModerationService>();
    _setup();
  }

  Future<void> _setup() async {
    final channelName = widget.pairing.channelName;
    try {
      await _videoCallService.initialize();
      final token = await fetchAgoraToken(channelName);
      await _videoCallService.joinChannel(
        channelName: channelName,
        // A fixed uid from the pairing (1 or 2) rather than the wildcard
        // 0, so the recording layout can name each player's region. The
        // token is still minted against uid 0, which Agora treats as a
        // wildcard valid for any uid, so nothing about token minting
        // changes. Host election below still compares the two uids, and
        // is now deterministic: player1 hosts.
        uid: widget.pairing.agoraUid,
        token: token,
      );
    } catch (e) {
      if (!mounted) return;
      setState(
        () => _error = friendlyError(
          e,
          fallback: "Couldn't set up the match. Try again.",
        ),
      );
      return;
    }
    // Start muted. Agora joins with the mic live, and nothing muted it until
    // the warmup countdown began - so while waiting for the opponent to
    // arrive, each player's mic was open (and could land in the recording).
    // The warmup keeps it muted; the battle engine opens the first-floor
    // player's mic the moment the battle begins.
    _videoCallService.muteLocalAudio(true);
    if (!mounted) return;
    setState(() => _initialized = true);
    _msgSub = _videoCallService.matchMessages.listen(_onMessage);
    // SERVER-AUTHORITATIVE BACKSTOP for ending the match. Turn state is
    // driven peer-to-peer over Agora's data channel, whose messages are not
    // guaranteed delivery. An intermediate lost message self-heals (the next
    // absolute state message resyncs us), but the FINAL verdict message has
    // no "next message" to heal it - so if it drops, the guest hangs forever
    // on "Waiting for opponent..." while the host has already reached the
    // verdict and left. Observed live, repeatedly. The match document IS
    // authoritative for completion (the host's completeMatch marks it
    // terminal), so listen for that and end cleanly no matter what the data
    // channel did.
    _matchDocSub = FirebaseFirestore.instance
        .collection('matches')
        .doc(widget.pairing.matchId)
        .snapshots()
        .listen(_onMatchDoc);
    // Frame sampling can start right at join now. It previously had to
    // wait for an 'identity' message carrying the opponent's Firebase uid,
    // because _handleContentViolation's report-filing is guarded on having
    // someone to file against - and a violation detected before that
    // message landed silently produced no report at all (a real race,
    // caught live during step 9a testing). The pairing now supplies the
    // opponent's uid before this screen is even built, so that race is
    // structurally impossible rather than merely ordered around.
    _frameSampleSub = _videoCallService.remoteFrameSamples.listen(
      _onRemoteFrameSample,
    );
    // Your OWN camera and mic. Warning someone that their opponent is in
    // the dark is information they can do nothing with; warning them
    // about themselves is the only version they can act on.
    _localFrameSub = _videoCallService.localFrameSamples.listen(
      _onLocalFrameSample,
    );
    _videoCallService.localAudioLevel.addListener(_onLocalAudioLevel);
    _videoCallService.localUid.addListener(_maybeElectHost);
    _videoCallService.remoteUid.addListener(_maybeElectHost);
    _videoCallService.remoteUid.addListener(_onRemotePresence);
    _maybeElectHost();
  }

  /// Your own camera, checked for the one failure nobody notices while it
  /// is happening: being invisible.
  ///
  /// WARNS RATHER THAN CANCELS. CLAUDE.md's decision says a flagged match
  /// is auto-cancelled and re-queued, and that is deliberately not done
  /// here - a false positive would destroy a battle somebody was in the
  /// middle of, and a no-penalty auto-cancel is a free escape from a
  /// match that is going badly, which is precisely the dodge the doc's
  /// own abuse-safeguard item worries about. A warning costs nothing when
  /// wrong and cannot be used to duck an opponent.
  void _onLocalFrameSample(RawVideoFrame frame) {
    final luma = meanLuma(
      frame.yBuffer,
      width: frame.width,
      height: frame.height,
      yStride: frame.yStride,
    );
    final message = _quality.recordLuma(luma);
    if (message != null) {
      _quality.noteEpisode(dark: true, quiet: false);
      _showQualityWarning(message);
    }
  }

  void _onLocalAudioLevel() {
    final message = _quality.recordAudioLevel(
      _videoCallService.localAudioLevel.value,
    );
    if (message != null) {
      _quality.noteEpisode(dark: false, quiet: true);
      _showQualityWarning(message);
    }
  }

  /// Shown as a snackbar rather than a dialog: this arrives mid-battle,
  /// and a modal would take the screen away from someone who is currently
  /// being roasted on camera.
  void _showQualityWarning(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 4),
        backgroundColor: Colors.orange.shade900,
        content: Text(message),
      ),
    );
  }

  /// One sampled remote frame arrives here every few seconds (throttled by
  /// AgoraVideoCallService, not per-frame). Converts I420 to JPEG off the
  /// UI thread (compute() - real per-pixel work over a full video frame),
  /// then sends it through visual moderation. _processingFrame guards
  /// against a slow moderation call overlapping with the next sample.
  Future<void> _onRemoteFrameSample(RawVideoFrame frame) async {
    if (_violationEnded || _processingFrame) return;
    _processingFrame = true;
    try {
      final jpeg = await compute(
        i420ToJpeg,
        I420FrameData.fromRawVideoFrame(frame),
      );
      final reason = await _moderationService.checkImageBytes(jpeg);
      if (reason != null) {
        await _handleContentViolation(reason, iAmReporter: true);
      }
    } catch (e) {
      // A failed moderation CALL (network hiccup, etc.) is not itself a
      // violation - fail open rather than ending real matches over a
      // transient error. The next sample a few seconds later tries again.
      debugPrint('Frame moderation check failed: $e');
    } finally {
      _processingFrame = false;
    }
  }

  /// Ends the match immediately and never scores/saves it - same
  /// treatment as a technical disqualification. If this device is the one
  /// that detected the violation (iAmReporter), it also auto-files a
  /// report against the opponent (CLAUDE.md's step 9a decision: this
  /// stays consistent with the existing report pipeline - the ban/
  /// suspend decision is still admin review, not automatic) and tells the
  /// other device to end too, since only one side can see any given
  /// remote stream.
  Future<void> _handleContentViolation(
    String reason, {
    required bool iAmReporter,
  }) async {
    if (_violationEnded) return;
    _violationEnded = true;
    _violationIAmReporter = iAmReporter;
    _ticker?.cancel();
    _battleTick?.cancel();
    // Show "Match ended" NOW. The clean-up below is four network calls; while
    // they ran, the battle screen sat there with its clock stopped and read
    // as a freeze (tester report, 2026-12-28).
    if (mounted) setState(() {});
    unawaited(_violationCleanup(reason, iAmReporter));
  }

  /// The network half of [_handleContentViolation], run after the screen has
  /// already switched. Every step is bounded and best-effort.
  Future<void> _violationCleanup(String reason, bool iAmReporter) async {
    const limit = Duration(seconds: 10);
    if (iAmReporter) {
      final myFirebaseUid = FirebaseAuth.instance.currentUser?.uid;
      if (myFirebaseUid != null) {
        try {
          await FirebaseFirestore.instance.collection('reports').add({
            'reporterId': myFirebaseUid,
            'reportedUserId': _opponentFirebaseUid,
            // The match document exists from pairing time now, so an
            // auto-filed report can actually point at it - it used to be
            // null here because nothing was written until verdict time,
            // which a violation never reached.
            'matchId': widget.pairing.matchId,
            'reason': 'inappropriate_content',
            'details':
                'Automatically detected by live visual content moderation: $reason',
            'status': 'pending',
            'createdAt': FieldValue.serverTimestamp(),
          }).timeout(limit);
        } catch (e) {
          debugPrint('Failed to auto-file content violation report: $e');
        }
      }
      try {
        await _videoCallService.sendMatchMessage({
          'type': 'matchEndedViolation',
        }).timeout(limit);
      } catch (_) {
        // Best-effort - still proceed to leave below even if this drops.
      }
    }

    // Settle the match as abandoned so it's never voted on, never rated,
    // and never surfaces in the public discovery feed. Both devices call
    // this; the second is a server-side no-op.
    try {
      // Only the REPORTING side attributes the violation (it detected the flash
      // on the opponent's feed); the server disqualifies the reporter's
      // opponent and flags the match so no clip of it can be delivered. The
      // other device just abandons.
      await _matchmakingService.completeMatch(
        widget.pairing.matchId,
        outcome: 'abandoned',
        violation: iAmReporter,
      ).timeout(limit);
    } catch (e) {
      // The hourly sweep settles any match still pending after the vote
      // window, so a dropped call here delays cleanup rather than leaving
      // a violation match eligible for rating.
      debugPrint('Failed to mark violation match abandoned: $e');
    }

    try {
      await _videoCallService.leaveChannel().timeout(limit);
    } catch (_) {
      // Best-effort - UI already reflects the ended match regardless.
    }
  }

  void _maybeElectHost() {
    if (_isHost != null) return;
    final myUid = _videoCallService.localUid.value;
    final oppUid = _videoCallService.remoteUid.value;
    if (myUid == null || oppUid == null) return;

    // Host election uses the Agora-assigned uids - it decides which device
    // drives the chess-clock engine, which is unrelated to Firebase identity
    // (the engine itself is keyed by Firebase uid). Deterministic: the lower
    // uid (player1) hosts.
    _isHost = myUid < oppUid;
    _electedHost = _isHost!;
    // Both devices heartbeat through the ranked battle so the server can tell
    // a crash/force-quit (heartbeat stops) from a brief RTC blip (app alive,
    // heartbeat continues). Friend battles heartbeat too: they never forfeit,
    // but the server calls one off once BOTH players have gone.
    if (_tracksPresence) {
      _startBattleHeartbeat();
      _startHostWatchdog();
    }
    if (_isHost! && _isFriend) {
      // May be a rejoin into a battle that is already running - check first.
      unawaited(_friendHostStart());
    } else if (_isHost!) {
      // Started here rather than at pairing because host election is the
      // first moment both players are provably in the channel - starting
      // earlier would record an empty room while the second player was
      // still finishing their bio reveal, and Agora bills by duration.
      // Only the host asks, so the two devices don't race; the backend
      // treats a duplicate as a no-op anyway. Exhibition matches are
      // declined server-side (CLAUDE.md's recording scope decision). No round
      // boundaries are captured - the chess-clock battle has no rounds, so the
      // highlight renders full-length.
      //
      // Recording now starts near the END of the muted warmup (inside
      // _runHostSequence), not here - see _kRecordLeadSeconds.
      unawaited(_runHostSequence());
    }
  }

  /// FRIEND, elected host: start the show - unless this phone is REJOINING a
  /// battle that is already running (the round-1 stamp is on the match), in
  /// which case it must not restart the countdown: it follows the other
  /// phone, which kept the clock going, and picks up wherever it is now.
  Future<void> _friendHostStart() async {
    var underway = false;
    try {
      final d = await FirebaseFirestore.instance
          .collection('matches')
          .doc(widget.pairing.matchId)
          .get();
      final m = d.data();
      underway = m?['status'] == 'pending' && m?['battleStartedAt'] != null;
    } catch (_) {
      // Can't tell - start normally (the old behaviour).
    }
    if (!mounted || _violationEnded || _phase == _Phase.verdict) return;
    // The other phone's clock may already have reached us meanwhile.
    if (_isHost != true || _battle != null) return;
    if (!underway) {
      await _runHostSequence();
      return;
    }
    _isHost = false;
    _lastHostStateMs = _nowMs;
    // Nobody driving after all (both phones had dropped): fall back to a
    // fresh start rather than a screen waiting forever.
    _rejoinFallback?.cancel();
    _rejoinFallback = Timer(const Duration(seconds: 8), () {
      if (!mounted || _battle != null || _violationEnded) return;
      if (_phase != _Phase.waitingForOpponent) return;
      _isHost = true;
      unawaited(_runHostSequence());
    });
  }

  /// FRIEND: whether a battle state from the OTHER phone should win over the
  /// one this phone is driving (both drove at once, e.g. after a signal gap).
  /// The further-along battle wins; a dead heat stays with the elected host.
  bool _shouldYieldTo(MainStageBattleState theirs) {
    final mine = _battle;
    if (mine == null) return true;
    if (theirs.isOver != mine.isOver) return theirs.isOver;
    if (theirs.turn != mine.turn) return theirs.turn > mine.turn;
    final tf = theirs.floorTakenMs ?? 0;
    final mf = mine.floorTakenMs ?? 0;
    if (tf != mf) return tf > mf;
    return !_electedHost;
  }

  /// FRIEND: stop driving and follow the other phone's clock.
  void _relinquishEngine() {
    _isHost = false;
    _battleTick?.cancel();
    _battleTick = null;
    _lastHostStateMs = _nowMs;
  }

  /// FRIEND: the driving phone went quiet (dropped, locked, crashed) - take
  /// the engine over from the last state we saw so the clock keeps running.
  /// The time it was quiet still counts (the engine settles from the
  /// absolute timestamps in the state). If it went before round 1 opened,
  /// open the battle here.
  void _takeOverEngine() {
    if (!_isFriend || _isHost == true || _violationEnded) return;
    // A phone that is itself in the background never takes the engine.
    if (_phase == _Phase.verdict || _appAway) return;
    final b = _battle;
    if (b != null && b.isOver) return;
    _isHost = true;
    _hostStalled = false;
    _opponentAway = true;
    _rejoinFallback?.cancel();
    if (b == null) {
      if (_phase != _Phase.warmup) {
        _isHost = false; // nothing to drive yet
        return;
      }
      _ticker?.cancel();
      unawaited(_openEngine());
      return;
    }
    _engineStarted = true;
    _startEngineTick();
    _hostApply(MsEvent.tick);
  }

  /// HOST: the authoritative ~300ms tick.
  void _startEngineTick() {
    _battleTick?.cancel();
    _battleTick = Timer.periodic(const Duration(milliseconds: 300), (_) {
      if (_battle == null || _battle!.isOver || _violationEnded) return;
      _hostApply(MsEvent.tick);
    });
  }

  /// Ranked only: keep a presence heartbeat going through the battle so the
  /// server can distinguish a crash (heartbeat stops) from a blip (continues).
  void _startBattleHeartbeat() {
    if (_battleHeartbeat != null) return;
    _matchmakingService.sendPresence(widget.pairing.matchId);
    _battleHeartbeat = Timer.periodic(const Duration(seconds: 10), (_) {
      if (!mounted || _phase == _Phase.verdict || _violationEnded) return;
      // A phone that has left the app is not present, even if its timers
      // still run (Android keeps them going while locked).
      if (_appAway) return;
      _matchmakingService.sendPresence(widget.pairing.matchId);
    });
  }

  /// Ranked only: tell the server the first round has begun, so a departure
  /// from here is a forfeit rather than a warm-up no-contest. Once only;
  /// idempotent server-side too.
  /// BOTH phones make sure the battle is being recorded once it opens, and
  /// again whenever the app comes back to the foreground mid-battle (a locked
  /// host phone used to lose the whole recording). The server ignores
  /// duplicates. Throttled so a flurry of resumes is one request.
  int _recordAskMs = 0;
  void _ensureRecording() {
    if (_violationEnded || _phase == _Phase.verdict) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _recordAskMs < 10000) return;
    _recordAskMs = now;
    unawaited(_matchmakingService.startRecording(widget.pairing.matchId));
  }

  late final AppLifecycleListener _lifecycle = AppLifecycleListener(
    onHide: _onAppHidden,
    onShow: _onAppShown,
    onResume: () {
      _onAppShown();
      if (_phase == _Phase.battle && !(_battle?.isOver ?? true)) {
        _ensureRecording();
      }
    },
  );

  bool get _battleLive =>
      (_phase == _Phase.warmup || _phase == _Phase.battle) &&
      !_violationEnded &&
      !(_battle?.isOver ?? false);

  /// The phone was locked or the player switched apps mid-battle.
  ///
  /// DURING THE COUNTDOWN (developer's call, 2026-11-13): leaving ends the
  /// match at once as a no contest for both - nothing is at stake yet, and
  /// waiting on a player who may come back only created half-states (a
  /// battle starting with one player gone). In the battle itself the 15s
  /// grace stays, so an accidental lock doesn't throw away a live battle.
  void _onAppHidden() {
    if (_appAway) return;
    if (_phase == _Phase.warmup && !_violationEnded) {
      _appAway = true;
      _endCountdownNoContest();
      return;
    }
    if (!_battleLive || !_tracksPresence) return;
    _appAway = true;
    if (_isFriend && _isHost == true) {
      // FRIEND: the battle goes on without us. Send the latest clock, then
      // hand the engine to the other phone (it takes over on 'away') - an
      // iPhone in the background stops our timers, which used to freeze it.
      _hostApply(MsEvent.tick);
      _relinquishEngine();
    }
    unawaited(_videoCallService.sendMatchMessage({'type': 'away'}));
  }

  void _endCountdownNoContest() {
    unawaited(_videoCallService.sendMatchMessage({'type': 'away'}));
    unawaited(_matchmakingService.cancelPendingMatch(widget.pairing.matchId));
    // Nothing to settle: the server ends it as a no contest (the other phone
    // hears it through the match document).
    _completeRequested = true;
    _noContest = true;
    _goToVerdict();
  }

  /// Back in the app: tell the opponent and beat the heartbeat at once, so a
  /// return inside the grace never costs the battle.
  void _onAppShown() {
    if (!_appAway) return;
    _appAway = false;
    if (!_battleLive) return;
    // FRIEND: give the phone that kept the clock running a moment to reach
    // us before deciding nobody is driving.
    if (_isFriend && _isHost != true) _lastHostStateMs = _nowMs;
    unawaited(_videoCallService.sendMatchMessage({'type': 'back'}));
    _matchmakingService.sendPresence(widget.pairing.matchId);
  }

  /// Ranked: say 'here' every 2s, and watch for the opponent going quiet.
  /// A missing 'here' for 6s means they left the app even if their 'away'
  /// never arrived. GUEST also watches the host's clock: it broadcasts every
  /// 300ms, so quiet for 5s in the battle, or a warm-up 5s overdue with no
  /// battle, means the host is gone.
  void _startHostWatchdog() {
    if (_hostWatchdog != null) return;
    _herePing = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!mounted || _appAway || !_battleLive) return;
      unawaited(_videoCallService.sendMatchMessage({'type': 'here'}));
    });
    _hostWatchdog = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final now = _nowMs;
      if (!_opponentAway &&
          _battleLive &&
          _lastHereMs > 0 &&
          now - _lastHereMs > 6000) {
        _opponentAway = true;
        _onRemotePresence();
      }
      if (_isHost != false) return;
      final stalled =
          _battleLive &&
          ((_phase == _Phase.battle &&
                  _lastHostStateMs > 0 &&
                  now - _lastHostStateMs > 5000) ||
              (_phase == _Phase.warmup &&
                  _warmupEndsAtMs > 0 &&
                  now - _warmupEndsAtMs > 5000));
      if (stalled && _isFriend && !_appAway) {
        // FRIEND: the driving phone went quiet - keep the clock running here.
        _takeOverEngine();
        _onRemotePresence();
        return;
      }
      if (stalled != _hostStalled) {
        _hostStalled = stalled;
        _onRemotePresence();
      }
    });
  }

  bool get _opponentGone =>
      _videoCallService.remoteUid.value == null ||
      _opponentAway ||
      _hostStalled;

  void _markBattleStartedOnce() {
    _ensureRecording();
    // Friend too: the stamp is what lets a dropped friend rejoin mid-battle
    // (and stops a leave from ending it) - see leaveOutcome on the server.
    if (_battleStartSent || !_tracksPresence) return;
    _battleStartSent = true;
    unawaited(_matchmakingService.markBattleStarted(widget.pairing.matchId));
  }

  /// Watches the opponent's Agora presence. In a RANKED battle, if their video
  /// stays gone past the grace, claim the forfeit - the server double-checks
  /// their own heartbeat is genuinely stale, so a blip (app still alive) is
  /// refused and we just keep waiting.
  void _onRemotePresence() {
    if (_isFriend) {
      // FRIEND: no forfeit, no overlay - the battle keeps going. Just a small
      // "<name> dropped" pill while they are gone.
      final dropped =
          mounted &&
          !_violationEnded &&
          (_phase == _Phase.warmup || _phase == _Phase.battle) &&
          _opponentGone;
      if (mounted && dropped != _opponentDropped) {
        setState(() => _opponentDropped = dropped);
      }
      return;
    }
    if (widget.pairing.mode != 'ranked') return;
    if (!mounted || _phase == _Phase.verdict || _violationEnded) {
      _forfeitTimer?.cancel();
      _forfeitTimer = null;
      return;
    }
    final remoteGone = _opponentGone;
    final inBattle = _phase == _Phase.warmup || _phase == _Phase.battle;
    if (remoteGone && inBattle) {
      if (_forfeitTimer == null) {
        // Show "Opponent disconnected - settling..." instead of a frozen clock.
        setState(() => _opponentDisconnecting = true);
        _forfeitTimer = Timer(const Duration(seconds: 15), _tryForfeit);
      }
    } else {
      _forfeitTimer?.cancel();
      _forfeitTimer = null;
      if (_opponentDisconnecting) {
        setState(() => _opponentDisconnecting = false);
      }
    }
  }

  Future<void> _tryForfeit() async {
    _forfeitTimer = null;
    if (!mounted || _phase == _Phase.verdict || _violationEnded) return;
    // Came back in the meantime - no forfeit.
    if (!_opponentGone) {
      if (_opponentDisconnecting) {
        setState(() => _opponentDisconnecting = false);
      }
      return;
    }
    final r = await _matchmakingService.claimBattleForfeit(
      widget.pairing.matchId,
    );
    if (!mounted) return;
    if (r.settled) {
      // Either a forfeit win (round had started) or a no-contest (warm-up
      // departure / both gone). Either way the match is over.
      setState(() {
        _wonByForfeit = r.won;
        _noContest = !r.won;
        _opponentDisconnecting = false;
      });
      _goToVerdict();
    } else if (_opponentGone &&
        (_phase == _Phase.warmup || _phase == _Phase.battle)) {
      // Refused (their app is still alive / heartbeat fresh), but their video
      // is still gone - check again shortly in case they then crash out.
      _forfeitTimer = Timer(const Duration(seconds: 15), _tryForfeit);
    }
  }

  void _onMessage(Map<String, dynamic> message) {
    // The violation and warmup messages use 'type'; the chess-clock engine
    // uses 't' (ms_state host->guest, ms_intent guest->host), matching
    // MainStageBattleScreen's wire format.
    if (message['type'] == 'matchEndedViolation') {
      // The OTHER device detected a violation in what it saw of MY stream and
      // already auto-filed a report - this side doesn't file a second one
      // (iAmReporter: false), just ends the match.
      unawaited(
        _handleContentViolation(
          'Reported by the other participant.',
          iAmReporter: false,
        ),
      );
      return;
    }
    if (message['type'] == 'away') {
      // Left during the COUNTDOWN: end it here too, right away, so this
      // (present) phone never opens the battle and stamps it started - which
      // turned the leaver's "no contest" into a forfeit loss (review fix).
      if (_phase == _Phase.warmup && !_violationEnded) {
        unawaited(
          _matchmakingService.cancelPendingMatch(widget.pairing.matchId),
        );
        _completeRequested = true;
        _noContest = true;
        _goToVerdict();
        return;
      }
      _opponentAway = true;
      // FRIEND: the driving phone handed the engine over as it went - pick
      // it up now so the clock never pauses.
      if (_isFriend && _phase == _Phase.battle && _isHost == false) {
        _takeOverEngine();
      }
      _onRemotePresence();
      return;
    }
    if (message['type'] == 'here' || message['type'] == 'back') {
      _lastHereMs = _nowMs;
      if (_opponentAway) {
        _opponentAway = false;
        _onRemotePresence();
      }
      return;
    }
    if (message['type'] == 'warmup') {
      // Host-broadcast opening beat. The guest mirrors the warmup countdown;
      // the first ms_state that follows flips both sides into the battle.
      _enterWarmup((message['duration'] as num?)?.toInt() ?? _warmupSeconds);
      return;
    }
    if (message['type'] == 'skipWarmup') {
      // The other player wants to end the warmup early. Record it; the HOST
      // ends the warmup once BOTH have agreed (mutual, see _maybeEndWarmup).
      if (message['by'] != _myFirebaseUid) {
        if (!_oppSkipRequested && mounted) {
          setState(() => _oppSkipRequested = true);
        }
        _maybeEndWarmupEarly();
      }
      return;
    }
    if (message['type'] == 'forceSkipWarmup') {
      // The opponent SPENT a Skip Warm-Up ability: end the warmup for both
      // NOW, no mutual agreement. Only the host drives the timeline, so only
      // it acts; the guest flips to battle on the host's first ms_state.
      if (message['by'] != _myFirebaseUid) _forceEndWarmup();
      return;
    }
    final t = message['t'];
    if (t == 'ability' && message['id'] == 'tomato') {
      // A tomato splats on the RECEIVER's screen. Ephemeral and client-only -
      // it renders over the Flutter UI, never into the Agora stream, so it can
      // never reach the recording (the heckle-graphics welfare rule).
      _showTomatoSplat();
      return;
    }
    if (t == 'ability' && message['id'] == 'fart') {
      // A random fart plays on the RECEIVER's phone - locally, through the
      // device audio, NEVER through Agora, so it's a live hindrance but is not
      // captured in the recording (same client-only rule as the tomato).
      _fartPlayer.playRandom();
      return;
    }
    if (t == 'fx' && message['id'] == 'instantSteal') {
      // An Instant Interrupt has no grace window (unlike the graced interrupt's
      // flash + buzz), so the floor just snaps over. This cue makes that
      // visible to the person being cut off. Client-only, like the tomato.
      _showStealFlash();
      return;
    }
    if (t == 'ms_state' && (_isHost != true || _isFriend)) {
      final s = message['s'];
      if (s is Map) {
        final incoming = MainStageBattleState.fromMap(
          Map<String, dynamic>.from(s),
        );
        if (_isHost == true) {
          // FRIEND: both phones drove for a moment (a signal gap, or a
          // rejoin). Keep the further-along battle; the other one follows.
          if (!_shouldYieldTo(incoming)) return;
          _relinquishEngine();
        }
        _rejoinFallback?.cancel();
        _lastHostStateMs = _nowMs;
        _battle = incoming;
        if (_phase != _Phase.battle && !_battle!.isOver) {
          setState(() => _phase = _Phase.battle);
          _markBattleStartedOnce();
        }
        _afterBattleState(broadcast: false);
      }
    } else if (t == 'ms_intent' && _isHost == true) {
      final ev = _eventFromName(message['ev'] as String?);
      // A yield sent for a turn that has already ended (it timed out and came
      // back round) must not cut the sender's NEXT turn short.
      final sentTurn = (message['turn'] as num?)?.toInt();
      final stale =
          ev == MsEvent.yield &&
          sentTurn != null &&
          _battle != null &&
          sentTurn != _battle!.turn;
      if (ev != null && !stale) {
        _hostApply(
          ev,
          by: message['by'] as String?,
          instant: message['instant'] == true,
          silent: message['silent'] == true,
        );
      }
    }
  }

  MsEvent? _eventFromName(String? n) {
    switch (n) {
      case 'yield':
        return MsEvent.yield;
      case 'interrupt':
        return MsEvent.interrupt;
      case 'extend':
        return MsEvent.extend;
      case 'endEarly':
        return MsEvent.endEarly;
      default:
        return null;
    }
  }

  /// Coin-flip for who roasts first this match. Derived deterministically
  /// from the shared matchId (sum of its char codes), so BOTH devices compute
  /// the same answer with no server round-trip - the host drives the turn
  /// order and the guest mirrors it, but each side can also tell whether IT
  /// goes first for the warmup indicator. The chosen player leads EVERY round.
  ///
  /// Replaces the old "host (player1) always goes first", which handed
  /// whoever drew the lower Agora uid a consistent going-first position every
  /// round of every match. matchId is a random id, so this is an even flip.
  bool _hostGoesFirst() {
    final sum = widget.pairing.matchId.codeUnits.fold<int>(0, (a, b) => a + b);
    return sum.isEven;
  }

  /// Whether THIS device takes the floor first (for the warmup indicator).
  /// The coin flip picks the HOST to lead or not; the host device leads when
  /// hostGoesFirst, the guest leads when it doesn't - so each side is "first"
  /// exactly when its host-ness matches the flip. Identical maths both sides.
  bool get _iGoFirst => _isHost != null && (_isHost! == _hostGoesFirst());

  /// HOST: the opening countdown beat, then open the chess-clock engine and
  /// drive it. The warmup is a fixed shared MUTED countdown inside the recorded
  /// channel - a staredown that reveals who goes first, captured and shown to
  /// spectators, with no forced small talk.
  Future<void> _runHostSequence() async {
    // RECORDING STARTS [_kRecordLeadSeconds] BEFORE THE WARMUP ENDS (developer,
    // 2026-11-09): recording the whole muted 15s staredown made every clip
    // open on dead air. Same pattern as Face-Off. If the warmup ends early
    // (both skip, or the Skip Warm-Up ability), recording starts on the skip
    // and the engine opens a beat later so the first line isn't lost while
    // cloud recording spins up.
    var recordingStarted = false;
    void startRecordingOnce() {
      if (recordingStarted) return;
      recordingStarted = true;
      unawaited(_matchmakingService.startRecording(widget.pairing.matchId));
    }

    var skippedEarly = false;
    if (_warmupSeconds > 0 && !_violationEnded) {
      await _videoCallService.sendMatchMessage({
        'type': 'warmup',
        'duration': _warmupSeconds,
      });
      _enterWarmup(_warmupSeconds);
      // Wait out the warmup, OR end it early when both players agree to skip
      // (whichever comes first). The early end completes _warmupSkip from
      // _maybeEndWarmupEarly - so the engine still opens through THIS one path.
      _warmupSkip = Completer<void>();
      final leadIn = _warmupSeconds - _kRecordLeadSeconds;
      _recordLeadTimer?.cancel();
      final recordTimer = _recordLeadTimer = Timer(
        Duration(seconds: leadIn > 0 ? leadIn : 0),
        startRecordingOnce,
      );
      await Future.any<void>([
        Future<void>.delayed(Duration(seconds: _warmupSeconds)),
        _warmupSkip!.future.then((_) => skippedEarly = true),
      ]);
      recordTimer.cancel();
    }
    if (_violationEnded || !mounted || _phase == _Phase.verdict) return;
    final hadStarted = recordingStarted;
    startRecordingOnce();
    if (skippedEarly && !hadStarted) {
      await Future<void>.delayed(
        const Duration(seconds: _kSkipRecordGraceSeconds),
      );
      if (_violationEnded || !mounted) return;
    }
    await _openEngine();
  }

  /// HOST: open the chess-clock engine and start the authoritative tick.
  ///
  /// Seeds each player's interrupt/extend tokens and the go-first choice from
  /// the paid loadout (server-resolved, since the opponent's loadout is not
  /// client-readable). FAILS OPEN to the base yield-only / coin-flip format if
  /// that resolution can't be read - abilities are a bonus, never a gate on the
  /// battle starting. With abilities off every count is 0, so this is exactly
  /// the amateur base: 30s each, yield-only, coin-flip first.
  Future<void> _openEngine() async {
    if (_engineStarted || _phase == _Phase.verdict) return;
    // FRIEND: the other phone's battle reached us first - follow it rather
    // than open a second one.
    if (_isHost != true || _battle != null) return;
    _engineStarted = true;

    Map<String, int>? steals;
    Map<String, int>? instantSteals;
    Map<String, int>? extendsBy;
    var myGoFirst = false;
    var oppGoFirst = false;
    var myGoSecond = false;
    var oppGoSecond = false;
    try {
      // Reuse the counts already loaded at warmup start when present.
      final ab =
          _matchAbilities ??
          await AbilitiesService.getMatchAbilities(widget.pairing.matchId);
      _matchAbilities = ab;
      if (ab.enabled) {
        steals = {
          _myFirebaseUid: ab.count(_myFirebaseUid, 'interrupt'),
          _oppFirebaseUid: ab.count(_oppFirebaseUid, 'interrupt'),
        };
        instantSteals = {
          _myFirebaseUid: ab.count(_myFirebaseUid, 'instantInterrupt'),
          _oppFirebaseUid: ab.count(_oppFirebaseUid, 'instantInterrupt'),
        };
        extendsBy = {
          _myFirebaseUid: ab.count(_myFirebaseUid, 'extend'),
          _oppFirebaseUid: ab.count(_oppFirebaseUid, 'extend'),
        };
        myGoFirst = ab.count(_myFirebaseUid, 'goFirst') > 0;
        oppGoFirst = ab.count(_oppFirebaseUid, 'goFirst') > 0;
        myGoSecond = ab.count(_myFirebaseUid, 'goSecond') > 0;
        oppGoSecond = ab.count(_oppFirebaseUid, 'goSecond') > 0;
      }
    } catch (_) {
      // Base format.
    }
    if (!mounted || _violationEnded) return;
    if (_isHost != true || _battle != null) {
      _engineStarted = false; // the other phone opened it meanwhile
      return;
    }

    // Who takes the floor first, honouring BOTH abilities: Go First claims the
    // first slot; Go Second claims the second slot (i.e. hands the opponent
    // first). A player "wants first" if they brought Go First OR their opponent
    // brought Go Second. If exactly one side ends up wanting first, they lead;
    // a conflict (both want the same slot) or neither -> the coin flip.
    final meWantsFirst = myGoFirst || oppGoSecond;
    final oppWantsFirst = oppGoFirst || myGoSecond;
    final String firstFloor;
    if (meWantsFirst && !oppWantsFirst) {
      firstFloor = _myFirebaseUid;
    } else if (oppWantsFirst && !meWantsFirst) {
      firstFloor = _oppFirebaseUid;
    } else {
      // From the ELECTED host's side, so the flip is the same when a friend
      // battle's guest has to open it (the host dropped in the countdown).
      firstFloor = _electedHost == _hostGoesFirst()
          ? _myFirebaseUid
          : _oppFirebaseUid;
    }

    var b = MainStageBattleState.create(
      [_myFirebaseUid, _oppFirebaseUid],
      config: _battleConfig,
      stealsByPlayer: steals,
      instantStealsByPlayer: instantSteals,
      extendsByPlayer: extendsBy,
    );
    b = b.reduce(MsEvent.open, by: firstFloor, atMs: _nowMs);
    _battle = b;
    if (mounted) setState(() => _phase = _Phase.battle);
    _markBattleStartedOnce();
    _afterBattleState(broadcast: true);
    _startEngineTick();
  }

  /// HOST: apply an event, auto-start the holder's talk clock (V1 keeps talk
  /// auto-started; voice-driven start is a later refinement), then broadcast.
  void _hostApply(
    MsEvent ev, {
    String? by,
    bool instant = false,
    bool silent = false,
  }) {
    if (_isHost != true || _battle == null) return;
    var b = _battle!.reduce(
      ev,
      by: by,
      atMs: _nowMs,
      instant: instant,
      silent: silent,
    );
    if (b.floor != null && !b.talking) {
      b = b.reduce(MsEvent.startTalking, by: b.floor, atMs: _nowMs);
    }
    _battle = b;
    _afterBattleState(broadcast: true);
  }

  /// Push an intent: the host applies it; the guest sends it to the host (the
  /// authority). The engine re-checks validity either way. [instant] marks an
  /// interrupt as the no-grace instant-interrupt ability.
  void _intent(MsEvent ev, {bool instant = false}) {
    final cur = _battle;
    if (cur == null || cur.isOver || _violationEnded) return;
    // A pass from a holder who never made a sound this turn counts toward
    // the dead-air rule (three in a row ends the battle). Only THIS phone
    // can hear its player, so it tags the pass.
    final silent =
        ev == MsEvent.yield &&
        cur.floor == _myFirebaseUid &&
        _silenceFloorTakenMs == cur.floorTakenMs &&
        _voicedMs < _kSpokeMs;
    if (_isHost == true) {
      _hostApply(ev, by: _myFirebaseUid, instant: instant, silent: silent);
    } else {
      _videoCallService.sendMatchMessage({
        't': 'ms_intent',
        'ev': ev.name,
        'by': _myFirebaseUid,
        'instant': instant,
        'silent': silent,
        'turn': cur.turn,
      });
    }
  }

  /// Common reaction to any new battle state: one speaker at a time (mute me
  /// unless I hold the floor), repaint, broadcast if host, settle on end.
  void _afterBattleState({required bool broadcast}) {
    final b = _battle;
    if (b == null) return;
    _silenceTimer ??= Timer.periodic(
      const Duration(milliseconds: 200),
      (_) => _silenceTick(),
    );
    _videoCallService.muteLocalAudio(b.mutedPlayer == _myFirebaseUid);
    if (broadcast && _isHost == true) {
      _videoCallService.sendMatchMessage({'t': 'ms_state', 's': b.toMap()});
    }
    // Every phone logs (only changes are kept), so a friend battle whose
    // engine moved phones still has the whole clock for the clip.
    _turnLog.record(b, _nowMs);
    _driveInterruptCue(b);
    _driveSqueeze(b);
    // THE HANDOFF (2026-11-14): every time the mic changes hands, flash
    // "YOUR MIC" / "THEIR MIC" across the screen with a buzz (on
    // the phone that just got it - local only, never in the recording).
    final floorKey = b.floor == null ? null : '${b.turn}:${b.floor}';
    if (floorKey != null && floorKey != _lastFloorKey) {
      _lastFloorKey = floorKey;
      final mine = b.floor == _myFirebaseUid;
      _flashMine = mine;
      _flashSub = mine
          ? (b.isLastTurn
                ? 'LAST WORD · CLOSE IT OUT'
                : 'ROUND ${b.round} · GO')
          : null;
      // A buzz only - an audible click would be heard by the mic that just
      // opened and counted as speech.
      if (mine) {
        HapticFeedback.heavyImpact();
      } else {
        HapticFeedback.lightImpact();
      }
      _flashTimer?.cancel();
      _flashTimer = Timer(const Duration(milliseconds: 750), () {
        if (mounted) setState(() => _flashMine = null);
      });
    }
    if (mounted) setState(() {});
    if (b.isOver) {
      _battleTick?.cancel();
      if (_endStamp != null) return; // already stamping
      // The show's end beat (2026-11-12): mics shut at once, a stamp slams
      // in ("TIME!", or "DEAD AIR" for three silent turns), then the
      // verdict screen. The engine leaves nobody muted once it ends, so mute
      // here rather than leave both mics open during the stamp.
      _videoCallService.muteLocalAudio(true);
      HapticFeedback.heavyImpact();
      if (mounted) {
        setState(
          () => _endStamp = b.endReason == 'dead_air' ? 'DEAD AIR' : 'TIME!',
        );
      }
      Future<void>.delayed(const Duration(milliseconds: 1400), () {
        if (mounted) _goToVerdict();
      });
    }
  }

  /// Flash + buzz the floor-holder's clock while an interrupt is winding up.
  /// The haptic fires once, only on MY device, only when I'm the one being
  /// cut into. No-op when interrupts are off (nothing ever pends).
  void _driveInterruptCue(MainStageBattleState b) {
    if (!mounted) return;
    final pending = b.pendingBy != null && b.status == MsStatus.live;
    if (pending && !_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    } else if (!pending && _pulse.isAnimating) {
      _pulse.stop();
      _pulse.value = 0;
    }
    final iAmTarget =
        pending && b.pendingBy == _oppFirebaseUid && b.floor == _myFirebaseUid;
    if (iAmTarget && !_beingInterrupted) {
      _beingInterrupted = true;
      HapticFeedback.heavyImpact();
    } else if (!iAmTarget && _beingInterrupted) {
      _beingInterrupted = false;
    }
  }

  /// Enter the warmup phase: a short MUTED countdown to the first turn, NOT
  /// open-mic banter. Mics stay muted the whole time (so two strangers aren't
  /// forced into awkward small talk and nobody talks over anyone), and the
  /// chess-clock engine opens the first-floor player's mic the instant the
  /// battle begins. Shared by the host (who then waits it out) and the guest
  /// (mirroring the host's broadcast); the first ms_state flips both into the
  /// battle.
  void _enterWarmup(int seconds) {
    if (!mounted || _phase == _Phase.battle || _phase == _Phase.verdict) return;
    setState(() {
      _phase = _Phase.warmup;
      _secondsRemaining = seconds;
    });
    _warmupEndsAtMs = _nowMs + seconds * 1000;
    _videoCallService.muteLocalAudio(true);
    _startWarmupTicker(seconds);
    // Load both players' ability counts now so the Skip Warm-Up button can
    // appear during the warmup (the engine reuses this cache at battle start).
    _loadMatchAbilities();
  }

  /// Fetch both players' resolved ability counts (server-authoritative) once.
  /// Fire-and-forget: a failure just means no Skip Warm-Up button, never a
  /// blocked warmup.
  Future<void> _loadMatchAbilities() async {
    if (_matchAbilities != null || _loadingAbilities) return;
    _loadingAbilities = true;
    try {
      final ab = await AbilitiesService.getMatchAbilities(
        widget.pairing.matchId,
      );
      if (mounted) setState(() => _matchAbilities = ab);
    } catch (_) {
      // No button; fine.
    } finally {
      _loadingAbilities = false;
    }
  }

  /// This player taps "Skip warm-up". Announces it to the opponent and, if the
  /// opponent has already agreed, ends the warmup. Both must agree - a single
  /// tap only arms this side.
  void _requestSkipWarmup() {
    if (_phase != _Phase.warmup || _mySkipRequested) return;
    setState(() => _mySkipRequested = true);
    _sendSkipIntent();
    // Re-announce every 2s so a peer that (re)joins mid-warmup still learns
    // this standing request; self-cancels once warmup is over.
    _skipResend?.cancel();
    _skipResend = Timer.periodic(const Duration(seconds: 2), (t) {
      if (!mounted || _phase != _Phase.warmup || !_mySkipRequested) {
        t.cancel();
        return;
      }
      _sendSkipIntent();
    });
    _maybeEndWarmupEarly();
  }

  void _sendSkipIntent() {
    _videoCallService.sendMatchMessage({
      'type': 'skipWarmup',
      'by': _myFirebaseUid,
    });
  }

  /// Ends the warmup early once BOTH players have asked to skip. Only the HOST
  /// acts (it drives the timeline): it completes the warmup wait, so the engine
  /// opens through the SINGLE path in _runHostSequence rather than a second,
  /// racing _openEngine call. The guest flips to battle when the host's first
  /// ms_state arrives.
  void _maybeEndWarmupEarly() {
    if (_phase != _Phase.warmup || _isHost != true) return;
    if (!_mySkipRequested || !_oppSkipRequested) return;
    _forceEndWarmup();
  }

  /// Spend a Skip Warm-Up ABILITY: end the warmup for BOTH players right now,
  /// with no mutual agreement (unlike _requestSkipWarmup). One-shot per match.
  void _deploySkipWarmup() {
    if (_phase != _Phase.warmup || _skipWarmupUsed) return;
    setState(() => _skipWarmupUsed = true);
    _toast('Skipping warm-up');
    if (_isHost == true) {
      _forceEndWarmup();
    } else {
      // The host owns the timeline; ask it to end and broadcast battle start.
      _videoCallService.sendMatchMessage({
        'type': 'forceSkipWarmup',
        'by': _myFirebaseUid,
      });
    }
  }

  /// HOST: end the warmup now, through the SAME single Completer path
  /// _runHostSequence awaits - so the engine still opens exactly once, whether
  /// the end came from the full timer, a mutual skip, or a Skip Warm-Up ability.
  void _forceEndWarmup() {
    if (_isHost != true || _phase != _Phase.warmup) return;
    _ticker?.cancel();
    _skipResend?.cancel();
    if (_warmupSkip != null && !_warmupSkip!.isCompleted) {
      _warmupSkip!.complete();
    }
  }

  String get _oppFirebaseUid => _opponentFirebaseUid;

  /// Flips the already-existing match document from "pending" to
  /// "completed", which is what admits it to the 24h voting window and,
  /// for ranked matches, eventually to real Elo changes.
  ///
  /// This replaces the old client-side document creation. The client can't
  /// write the matches collection at all any more (firestore.rules) - a
  /// modified client could otherwise invent matches between arbitrary
  /// players and declare them finished.
  Future<void> _completeMatch() async {
    if (_violationEnded || _completeRequested) return;
    _completeRequested = true;
    try {
      // Sent with the settle rather than written separately, since the
      // client cannot write the match document at all - and sent from
      // BOTH devices, because each only knows about its own capture.
      // No round boundaries - a chess-clock battle has no rounds, so the
      // highlight renders full-length.
      await _matchmakingService.completeMatch(
        widget.pairing.matchId,
        quality: _quality.summary,
        turnLog: _isHost == true ? _turnLog.toReport(_nowMs) : null,
        endReason: (_battle?.isOver ?? false) ? _battle!.endReason : null,
      );
      if (mounted) setState(() => _matchCompleted = true);
    } catch (e) {
      if (mounted) {
        setState(
          () => _matchSaveError = friendlyError(
            e,
            fallback: "Couldn't save the match. Try again.",
          ),
        );
      }
    }
  }

  /// The match document reached a terminal status server-side. If we haven't
  /// already ended (the engine's final state landed, or a content violation
  /// ended us), force the verdict now - this rescues a guest stranded mid-
  /// battle because the host's final state message was lost. [_goToVerdict]
  /// mutes, leaves the channel and settles (idempotent), exactly as the normal
  /// end-of-battle transition does.
  void _onMatchDoc(DocumentSnapshot<Map<String, dynamic>> snap) {
    if (!mounted) return;
    final data = snap.data();
    final status = data?['status'] as String?;
    const terminal = {'completed', 'abandoned', 'disqualified'};
    if (status == null || !terminal.contains(status)) return;
    if (_violationEnded) return;
    // The flagged player's phone normally hears 'matchEndedViolation' over the
    // call, but that message can be lost as the other phone leaves. The match
    // document records the violation, so show the same explanation rather
    // than a bare "no contest".
    if (data?['contentViolation'] != null) {
      unawaited(
        _handleContentViolation(
          'Reported by the other participant.',
          iAmReporter: false,
        ),
      );
      return;
    }
    // RANKED forfeit: the opponent claimed it because THIS player left (or
    // dropped past the grace). Checked even once the verdict is showing - a
    // returning phone can reach its own verdict before this lands - so the
    // leaver is told the truth (a loss), never "your battle is with the
    // crowd".
    final forfeitWinner = data?['forfeitWinnerId'] as String?;
    if (status == 'completed' && forfeitWinner != null) {
      final won = forfeitWinner == _myFirebaseUid;
      if (won != _wonByForfeit || won == _lostByForfeit) {
        setState(() {
          _wonByForfeit = won;
          _lostByForfeit = !won;
        });
      }
    }
    if (_phase == _Phase.verdict) return;
    // If the opponent left the battle, say so on the verdict screen rather
    // than "Good battle. Run it back?" - they didn't finish a battle, the
    // other person bailed.
    if (status == 'abandoned' && data?['abandonedReason'] == 'opponent-left') {
      _opponentLeft = true;
    } else if (status == 'abandoned') {
      // e.g. a player left during the countdown: nobody played, no result.
      _noContest = true;
      _completeRequested = true;
    }
    _goToVerdict();
  }

  /// The battle is over (both clocks drained, or ended early). Mute, leave the
  /// channel (an idle channel bills and would relay cross-talk on the "Match
  /// complete!" screen), and settle. Both devices run this - the engine's
  /// final state reaches both, and the match-doc backstop covers a dropped
  /// message - and it is idempotent (guarded by the phase, and completeMatch
  /// is a server-side no-op the second time).
  // The recording lead-in near the end of the countdown. Cancelled when the
  // match ends early, so a countdown no-contest never starts a recorder on a
  // dead match (review fix 2026-11-14).
  Timer? _recordLeadTimer;

  void _goToVerdict() {
    _recordLeadTimer?.cancel();
    if (_phase == _Phase.verdict || _violationEnded) return;
    _ticker?.cancel();
    _battleTick?.cancel();
    _rejoinFallback?.cancel();
    _battleHeartbeat?.cancel();
    _forfeitTimer?.cancel();
    _hostWatchdog?.cancel();
    _herePing?.cancel();
    if (mounted) setState(() => _phase = _Phase.verdict);
    _videoCallService.muteLocalAudio(true);
    unawaited(_videoCallService.leaveChannel());
    unawaited(_completeMatch());
  }

  /// A cosmetic 1s countdown for the warmup banner only - the battle clock is
  /// the engine's. The host's real warmup length is its Future.delayed; this
  /// just animates the number.
  void _startWarmupTicker(int seconds) {
    _ticker?.cancel();
    if (seconds <= 0) return;
    _ticker = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || _secondsRemaining <= 1) {
        timer.cancel();
        if (mounted) setState(() => _secondsRemaining = 0);
        return;
      }
      setState(() => _secondsRemaining -= 1);
    });
  }

  /// Removes every listener/subscription on the video service and releases the
  /// Agora engine. Idempotent via [_videoTornDown]. Awaitable, because the
  /// rematch path MUST finish releasing the native engine before the next
  /// pre-match check initializes a new one (one native engine per process -
  /// skipping the await leaves the camera/mic dead on the next screen).
  Future<void> _tearDownVideo() async {
    if (_videoTornDown) return;
    _videoTornDown = true;
    _battleHeartbeat?.cancel();
    _forfeitTimer?.cancel();
    _hostWatchdog?.cancel();
    _herePing?.cancel();
    _frameSampleSub?.cancel();
    _localFrameSub?.cancel();
    _videoCallService.localAudioLevel.removeListener(_onLocalAudioLevel);
    _videoCallService.localUid.removeListener(_maybeElectHost);
    _videoCallService.remoteUid.removeListener(_maybeElectHost);
    _videoCallService.remoteUid.removeListener(_onRemotePresence);
    await _videoCallService.dispose();
  }

  /// One step of the silence auto-pass (see [_silenceTimer]).
  void _silenceTick() {
    final b = _battle;
    void clearWarning() {
      if (_passInSeconds != null && mounted) {
        setState(() => _passInSeconds = null);
      }
    }

    if (b == null || b.isOver || _violationEnded) {
      _silenceTimer?.cancel();
      clearWarning();
      return;
    }
    // Yield lock, timed from when THIS phone saw the floor arrive (the host's
    // floorTakenMs is on the host's clock, which may be skewed from ours).
    int? lock;
    if (b.floor == _myFirebaseUid) {
      if (_holdKey != b.floorTakenMs) {
        _holdKey = b.floorTakenMs;
        _holdStartLocalMs = _nowMs;
        _yieldQueued = false;
      }
      final left = _kMinHoldMs - (_nowMs - _holdStartLocalMs);
      if (left > 0) lock = (left / 1000).ceil();
    } else {
      _holdKey = null;
      _yieldQueued = false;
    }
    if (lock != _yieldLockSeconds && mounted) {
      setState(() => _yieldLockSeconds = lock);
    }
    // A pass tapped during the silence warning while the minimum hold was
    // still running fires the moment the hold ends.
    if (lock == null && _yieldQueued && b.floor == _myFirebaseUid) {
      _yieldQueued = false;
      _intent(MsEvent.yield);
    }
    // Only the floor-holder's own phone acts, and not while an interrupt is
    // winding up (the floor is already about to change hands).
    if (b.floor != _myFirebaseUid || b.pendingBy != null) {
      _silenceFloorTakenMs = null;
      clearWarning();
      if (_barelyHear && mounted) setState(() => _barelyHear = false);
      return;
    }
    final now = _nowMs;
    if (_silenceFloorTakenMs != b.floorTakenMs) {
      // A new hold of the floor: start fresh.
      _silenceFloorTakenMs = b.floorTakenMs;
      _silenceQuietSinceMs = now;
      _silenceSpoke = false;
      _voicedMs = 0;
      _silenceYieldSent = false;
    }
    final level = _videoCallService.localAudioLevel.value;
    // VOICE, NOT JUST NOISE (2026-11-12, developer's report): a fan in the
    // room kept both phones "hearing" something, so silent turns never ran
    // out and dead air never ended a battle - worst on Android, whose mic
    // picks up more background. Sound now only counts when Agora's voice
    // detector says it is a human voice, or it is plainly loud.
    final voice = _videoCallService.localVoiceActive.value;
    final voiced = (level >= _kVoiceLevel && voice) || level >= _kLoudLevel;
    bool barely = false;
    // The first beat of a turn is ignored: the handoff buzz and the tail of
    // the opponent's last line through the speaker used to count as "you
    // spoke", arming the quick 2.5s pass before the player said a word
    // (2026-11-14 test: a turn ended ~2s in).
    final settling = now - _holdStartLocalMs < _kTurnSettleMs;
    if (voiced && !settling) {
      _silenceQuietSinceMs = now;
      _faintSinceMs = 0;
      _voicedMs += 200; // one tick of the 200ms timer
      // Only real talking (not a blip) switches to the quick pass.
      if (_voicedMs >= _kSpokeMs) _silenceSpoke = true;
    } else if (level >= _kFaintLevel && voice) {
      // Muffled talking: keeps the turn alive, and after a moment of nothing
      // but faint sound, tells the player their mic sounds covered.
      _silenceQuietSinceMs = now;
      if (_faintSinceMs == 0) _faintSinceMs = now;
      barely = now - _faintSinceMs >= 1500;
    } else {
      _faintSinceMs = 0;
    }
    if (barely != _barelyHear && mounted) {
      setState(() => _barelyHear = barely);
    }
    // Rapid rounds: after you've spoken, a short quiet passes the mic (the
    // warning shows after [MatchSettings.afterSpeechWarnMs]); if you never start, the
    // longer first-words window applies. Either config value at 0 = off.
    final int passAtMs;
    final int warnFromMs;
    if (_silenceSpoke) {
      if (_settings.silenceYieldSeconds <= 0) {
        clearWarning();
        return;
      }
      // Server-tunable (config/matchSettings); the warning always starts
      // before the pass, whatever the console says.
      passAtMs = _settings.afterSpeechPassMs;
      warnFromMs = _settings.afterSpeechWarnMs.clamp(0, passAtMs - 500);
    } else {
      if (_settings.firstWordsSeconds <= 0) {
        clearWarning();
        return;
      }
      passAtMs = _settings.firstWordsSeconds * 1000;
      warnFromMs = passAtMs - _kPassWarningMs;
    }
    if (_silenceYieldSent) {
      clearWarning();
      return;
    }
    final quietMs = now - _silenceQuietSinceMs;
    final leftMs = passAtMs - quietMs;
    if (leftMs <= 0) {
      _silenceYieldSent = true;
      clearWarning();
      // On the last turn the engine ends the battle on this pass.
      _intent(MsEvent.yield);
      return;
    }
    if (quietMs >= warnFromMs) {
      final passIn = (leftMs / 1000).ceil();
      final fill = leftMs / (passAtMs - warnFromMs);
      if (mounted &&
          (passIn != _passInSeconds || (fill - _warnFill).abs() > 0.04)) {
        setState(() {
          _passInSeconds = passIn;
          _warnFill = fill;
        });
      }
    } else {
      clearWarning();
    }
  }

  /// Last 3 seconds of MY turn: pulse the plate edge and tick the phone once
  /// a second, so the end is felt without looking down.
  void _driveSqueeze(MainStageBattleState b) {
    if (!mounted) return;
    final myMs = b.floor == _myFirebaseUid && !b.isOver
        ? (b.remaining[_myFirebaseUid] ?? 0)
        : 0;
    final on = myMs > 0 && myMs <= 3000 && _passInSeconds == null;
    if (on && !_squeeze.isAnimating) {
      _squeeze.repeat(reverse: true);
    } else if (!on && _squeeze.isAnimating) {
      _squeeze.stop();
      _squeeze.value = 0;
    }
    final sec = on ? (myMs / 1000).ceil() : null;
    if (sec != null && sec != _lastTickSec) HapticFeedback.selectionClick();
    _lastTickSec = sec;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _ticker?.cancel();
    _silenceTimer?.cancel();
    _flashTimer?.cancel();
    _squeeze.dispose();
    _battleTick?.cancel();
    _rejoinFallback?.cancel();
    _skipResend?.cancel();
    _splatTimer?.cancel();
    _stealTimer?.cancel();
    _rematchPoll?.cancel();
    _pulse.dispose();
    _msgSub?.cancel();
    _matchDocSub?.cancel();
    _fartPlayer.dispose();
    // Fire-and-forget here (State.dispose can't await); already a no-op if
    // _joinRematch tore it down first.
    _tearDownVideo();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Leaving mid-battle can forfeit the match, so guard the back arrow AND
    // the system back gesture with a confirmation. Once the match is over
    // (verdict or a violation end) or it never really started (error/
    // loading), leaving is free and the normal back button applies.
    final canLeaveFreely =
        _error != null ||
        !_initialized ||
        _violationEnded ||
        _phase == _Phase.verdict;
    return PopScope(
      canPop: canLeaveFreely,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmLeave() && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        // The video fills the whole screen, BEHIND a transparent app bar, so the
        // camera/timers sit at the true top (no solid "Match" band pushing them
        // down) and the camera is maximised. Leaving mid-battle is handled by the
        // back gesture (PopScope -> _confirmLeave), so the top-left stays free for
        // the timers during a battle; the standard back arrow appears only in the
        // free-to-leave states (error/loading/verdict/violation), which never show
        // the clocks, so there is no collision.
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          automaticallyImplyLeading: canLeaveFreely,
          // Report / block on the end screens (Apple 1.2). Blocking from the
          // verdict goes Home, so no rematch is offered to them. (During the
          // battle the same button sits under the self-view instead.)
          actions: [
            if (_phase == _Phase.verdict || _violationEnded)
              ReportBlockButton(
                people: [
                  (
                    uid: widget.pairing.opponentId,
                    name: _oppName ?? 'your opponent',
                  ),
                ],
                matchId: widget.pairing.matchId,
                onBlocked: (_) {
                  if (mounted) {
                    Navigator.of(context).popUntil((r) => r.isFirst);
                  }
                },
              ),
          ],
        ),
        body: _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(_error!),
                ),
              )
            : !_initialized
            ? const Center(child: CircularProgressIndicator())
            : _violationEnded
            ? _buildViolationEndedUi()
            : _buildMatchUi(),
      ),
    );
  }

  /// Confirmation before abandoning a live battle. The back arrow and the
  /// system back gesture both route through this, because leaving mid-match
  /// can count as a forfeit (see the mid-match disconnect rule) and an
  /// accidental tap should never silently end the battle.
  Future<bool> _confirmLeave() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => NeonDialog(
        title: const Text('Leave the match?'),
        content: Text(
          // FRIEND (2026-12-17): leaving no longer ends it - the clock keeps
          // running and they can jump back in from Home. No penalty either
          // way; if both leave it is called off.
          widget.pairing.mode == 'friend'
              ? 'The battle keeps going without you - your turns just run '
                    'out. Jump back in from Home any time before it ends. '
                    'No penalty, and if you both leave it is called off.'
              : 'The battle is still going. If you leave now it can count '
                    'as a loss.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep battling'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Leave'),
          ),
        ],
      ),
    );
    final leaving = result ?? false;
    // FRIEND: the battle goes on without us - hand the clock to the other
    // phone right away instead of leaving it frozen until it notices.
    if (leaving && _isFriend && _battleLive && _phase == _Phase.battle) {
      if (_isHost == true) {
        _hostApply(MsEvent.tick);
        _relinquishEngine();
      }
      unawaited(_videoCallService.sendMatchMessage({'type': 'away'}));
    }
    // Tell the server we left. One leaving keeps the match alive (the other
    // can stay or rejoin); both leaving cancels it as a no-contest so it does
    // not linger as pending. Fire-and-forget: leaving must never be blocked on
    // a network call, and the request still completes after we pop (popping
    // the screen does not kill the app).
    if (leaving) unawaited(_notifyLeft());
    return leaving;
  }

  /// Best-effort "I left this battle" ping (see leaveMatch on the server).
  Future<void> _notifyLeft() async {
    try {
      await FirebaseFunctions.instance
          .httpsCallable('leaveMatch')
          .call<Map<String, dynamic>>({'matchId': widget.pairing.matchId});
    } catch (_) {
      // Best-effort - the 24h sweep still cleans a match nobody settled.
    }
  }

  Widget _buildViolationEndedUi() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.report_gmailerrorred_outlined, size: 48),
            const SizedBox(height: 16),
            Text(
              'Match ended',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 12),
            Text(
              _violationIAmReporter
                  ? 'Our automated visual check flagged something on camera and '
                        'ended the match. This is about video only - never anything '
                        'said - and it doesn\'t mean anyone\'s been banned; a human '
                        'will take a look. If it got it wrong, reach out via Support '
                        '& Feedback on Home.'
                  : 'Our automated check flagged something on YOUR camera as '
                        'possible nudity and ended the match. Your opponent did not '
                        'report you, and it is never about anything said - only '
                        'video. A person will review it before anything happens to '
                        'your account. If it got it wrong, reach out via Support & '
                        'Feedback on Home.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            NeonActionButton(
              label: 'Back to home',
              icon: Icons.home_rounded,
              compact: true,
              onPressed: () =>
                  Navigator.of(context).popUntil((route) => route.isFirst),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMatchUi() {
    if (_phase == _Phase.verdict) {
      return _buildVerdictUi();
    }
    final inBattle = _phase == _Phase.battle && _battle != null;

    return Stack(
      fit: StackFit.expand,
      children: [
        _videoCallService.remoteVideoView() ??
            const ColoredBox(
              color: Colors.black,
              child: Center(
                child: Text(
                  'Waiting for opponent...',
                  style: TextStyle(color: Colors.white70),
                ),
              ),
            ),
        Positioned(
          // Tucked hard into the top-RIGHT corner (small 4px margins), to clear
          // dead space and maximise the camera (2026-11-02, developer's call).
          // The lens is at the top of the phone, so a bottom self-view makes
          // people look DOWN and away from it - the FaceTime stare; up here they
          // look UP toward the camera (the TV-presenter eye line), which reads
          // far better on the clip. The timers are hard into the top-LEFT
          // corner (see _clocks) so the two never collide.
          // Under the scorebug once the battle is on (2026-11-12 show
          // overhaul); glows pink while you hold the mic.
          right: 4,
          top: MediaQuery.of(context).padding.top + _kSelfViewTop,
          width: _kSelfViewW,
          height: _kSelfViewH,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: _selfGlow ?? Colors.white.withValues(alpha: 0.25),
                width: _selfGlow != null ? 2 : 1,
              ),
              boxShadow: _selfGlow != null
                  ? [
                      BoxShadow(
                        color: _selfGlow!.withValues(alpha: 0.55),
                        blurRadius: 18,
                      ),
                    ]
                  : null,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: _videoCallService.localVideoView(),
            ),
          ),
        ),
        if (_phase == _Phase.warmup) _buildWarmupOverlay(),
        if (inBattle) ..._buildBattleOverlay(_battle!),
        // Tap-to-deploy power-ups (tomato/extend). Interrupt is deployed from
        // the chess-clock controls themselves, not here. Sits just above the
        // controls; self-hides when abilities are off or none were brought.
        if (_phase == _Phase.warmup || inBattle)
          Positioned(
            left: 16,
            bottom:
                (inBattle ? 92 : 16) + MediaQuery.of(context).padding.bottom,
            child: AbilityDeployBar(
              matchId: widget.pairing.matchId,
              onDeploy: _onDeployAbility,
              // +5s only works on your own clock, so gate its button on holding
              // the floor; tomato stays always-on inside the bar.
              holdsFloor: inBattle && _battle?.floor == _myFirebaseUid,
            ),
          ),
        // Report / block mid-battle (Apple 1.2): a quiet icon just under the
        // self-view, clear of the scorebug and the Done button. Blocking then
        // asks the usual "Leave the match?" (via PopScope), never auto-leaves.
        Positioned(
          right: 4,
          top:
              MediaQuery.of(context).padding.top +
              _kSelfViewTop +
              _kSelfViewH +
              4,
          child: ReportBlockButton(
            people: [
              (uid: widget.pairing.opponentId, name: _oppName ?? 'opponent'),
            ],
            matchId: widget.pairing.matchId,
            size: 18,
            color: Colors.white70,
            backdrop: true,
            onBlocked: (_) {
              if (mounted) Navigator.of(context).maybePop();
            },
          ),
        ),
        // Mic cut off (e.g. a Bluetooth headset took the audio). The service
        // keeps retrying on its own; this tells the player they're silent.
        ValueListenableBuilder<bool>(
          valueListenable: _videoCallService.micFailed,
          builder: (context, failed, _) {
            if (!failed && !_barelyHear) return const SizedBox.shrink();
            return Positioned(
              left: 12,
              right: 12,
              top:
                  MediaQuery.of(context).padding.top +
                  _kSelfViewTop +
                  _kSelfViewH +
                  10,
              child: failed
                  ? _buildMicFailedBanner()
                  : _buildBarelyHearBanner(),
            );
          },
        ),
        if (_tomatoSplat)
          Positioned.fill(
            child: TomatoSplat(
              key: ValueKey(_splatSeq),
              onDone: () {
                if (mounted) setState(() => _tomatoSplat = false);
              },
            ),
          ),
        if (_stealFlash) Positioned.fill(child: _buildStealFlash()),
        if (_flashMine != null && inBattle && !_battle!.isOver)
          Positioned.fill(
            child: MicFlash(mine: _flashMine!, sub: _flashSub),
          ),
        if (_endStamp != null && _phase == _Phase.battle)
          Positioned.fill(
            child: ColoredBox(
              color: Colors.black.withValues(alpha: 0.35),
              child: Center(child: EndStamp(text: _endStamp!)),
            ),
          ),
        // Opponent's video dropped - settling rather than frozen-and-broken.
        if (_opponentDisconnecting)
          Positioned.fill(child: _buildDisconnectOverlay()),
        // FRIEND: they dropped, the battle goes on. Small and out of the way;
        // clears the moment they are back.
        if (_opponentDropped && (_phase == _Phase.warmup || inBattle))
          Positioned(
            left: 24,
            right: 24,
            bottom: MediaQuery.of(context).padding.bottom + 140,
            child: IgnorePointer(child: Center(child: _buildDroppedPill())),
          ),
      ],
    );
  }

  Widget _buildMicFailedBanner() {
    return Material(
      color: const Color(0xFFD32F2F),
      borderRadius: BorderRadius.circular(10),
      child: const Padding(
        padding: EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Icon(Icons.mic_off, color: Colors.white),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Your mic got cut off - nobody can hear you. Check your '
                'Bluetooth or headphones. Reconnecting...',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBarelyHearBanner() {
    return Material(
      color: const Color(0xFFE0A030),
      borderRadius: BorderRadius.circular(10),
      child: const Padding(
        padding: EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Icon(Icons.mic_external_off, color: Colors.black),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                "We can barely hear you - don't cover the bottom of your "
                "phone, that's your mic.",
                style: TextStyle(
                  color: Colors.black,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// FRIEND: "NAME dropped - the clock keeps running".
  Widget _buildDroppedPill() {
    final name = _oppName ?? 'Your friend';
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white24),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.wifi_off_rounded, size: 16, color: Colors.white70),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                '$name dropped — the clock keeps running',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDisconnectOverlay() {
    return ColoredBox(
      color: Colors.black.withValues(alpha: 0.72),
      child: const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 30,
              height: 30,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            SizedBox(height: 16),
            Text(
              'Opponent disconnected',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            SizedBox(height: 6),
            Text(
              'Settling the result…',
              style: TextStyle(color: Colors.white70),
            ),
          ],
        ),
      ),
    );
  }

  /// A power-up was deployed from the tap-to-deploy bar. Interrupt is NOT here
  /// (it's the chess-clock controls' button); this handles the bar abilities:
  ///  - extend: feed MsEvent.extend into the engine (+5s to your clock, and it
  ///    defers an incoming interrupt) - the engine enforces the token count.
  ///  - tomato: broadcast a splat to the opponent (ephemeral, never recorded).
  void _onDeployAbility(String abilityId) {
    if (!mounted) return;
    switch (abilityId) {
      case 'extend':
        _intent(MsEvent.extend);
        _toast('+5 seconds');
      case 'tomato':
        _videoCallService.sendMatchMessage({
          't': 'ability',
          'id': 'tomato',
          'by': _myFirebaseUid,
        });
        _toast('Tomato thrown');
      case 'fart':
        // Fires a random fart on the opponent's phone (local sound only, never
        // recorded). Nothing plays on this device - it's their hindrance.
        _videoCallService.sendMatchMessage({
          't': 'ability',
          'id': 'fart',
          'by': _myFirebaseUid,
        });
        _toast('Fart deployed');
    }
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(milliseconds: 1200),
        content: Text(message),
      ),
    );
  }

  /// Show the tomato splat briefly (I'm the target). Client-only overlay.
  void _showStealFlash() {
    if (!mounted) return;
    HapticFeedback.heavyImpact();
    setState(() {
      _stealSeq++;
      _stealFlash = true;
    });
    _stealTimer?.cancel();
    _stealTimer = Timer(const Duration(milliseconds: 750), () {
      if (mounted) setState(() => _stealFlash = false);
    });
  }

  /// A one-shot "cut in" flash for the Instant Interrupt: a quick gold wash and
  /// a bolt that pops and fades. Replays per [_stealSeq].
  Widget _buildStealFlash() {
    final gold = context.palette.reward;
    return IgnorePointer(
      child: TweenAnimationBuilder<double>(
        key: ValueKey(_stealSeq),
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 650),
        curve: Curves.easeOut,
        builder: (context, t, _) {
          final fade = t < 0.35 ? 1.0 : (1 - (t - 0.35) / 0.65);
          return Opacity(
            opacity: fade.clamp(0.0, 1.0),
            child: Container(
              color: gold.withValues(alpha: 0.16 * (1 - t)),
              alignment: Alignment.center,
              child: Transform.scale(
                scale:
                    0.6 + 0.6 * Curves.easeOutBack.transform(t.clamp(0.0, 1.0)),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.bolt, color: gold, size: 52),
                    const Text(
                      'CUT IN!',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 42,
                        fontWeight: FontWeight.w900,
                        shadows: [Shadow(color: Colors.black, blurRadius: 8)],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _showTomatoSplat() {
    if (!mounted) return;
    setState(() {
      _splatSeq++;
      _tomatoSplat = true;
    });
    // The TomatoSplat widget self-times (~1.1s) and clears via onDone; this is
    // a backstop in case onDone never fires (e.g. disposed mid-animation).
    _splatTimer?.cancel();
    _splatTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _tomatoSplat = false);
    });
  }

  /// The pre-battle countdown: a big CENTERED timer over the live video (both
  /// faces stay visible), counting down to the first turn and naming who goes
  /// first. Mics are MUTED throughout - no forced banter between strangers - so
  /// the first mic opens exactly when the first turn begins. Replaces the old
  /// open-mic "warmup" beat, which was awkward for strangers and poor clip
  /// material.
  Widget _buildWarmupOverlay() {
    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 22),
        // Dark glass with a purple edge: the "waiting" colour of the timer
        // language (2026-11-12 show overhaul).
        decoration: BoxDecoration(
          color: const Color(0xCC0C0812),
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: const Color(0x66A99BFF)),
          boxShadow: const [
            BoxShadow(color: Color(0x596D4AFF), blurRadius: 40),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // The countdown as a draining purple ring.
            WarmupRing(seconds: _secondsRemaining, total: _warmupSeconds),
            const SizedBox(height: 12),
            // Who takes the floor first (coin-flipped, not always the same
            // player). Only shown once host election has resolved who leads.
            if (_isHost != null)
              Text(
                _iGoFirst ? "You're up first" : 'Opponent goes first',
                style: TextStyle(
                  fontFamily: context.palette.display,
                  color: _iGoFirst ? const Color(0xFFF4C838) : Colors.white,
                  fontSize: 22,
                  fontVariations: const [FontVariation('wght', 800)],
                ),
              ),
            // The rules, read while you wait (2026-11-14, developer's call).
            const SizedBox(height: 14),
            Container(
              width: 260,
              padding: const EdgeInsets.only(top: 12),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
                ),
              ),
              child: Column(
                children: [
                  _ruleLine(1, '$_kRapidRounds rounds. Take turns roasting.'),
                  _ruleLine(
                    2,
                    '${_settings.roundLengthSeconds} seconds a turn. Stop '
                    'talking and the mic passes.',
                  ),
                  _ruleLine(
                    3,
                    _isPrivate
                        ? 'Private battle. No judges, just for fun.'
                        : 'The crowd picks the winner.',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            _buildWarmupSkipAbility(),
            _buildWarmupSkip(),
          ],
        ),
      ),
    );
  }

  /// The Skip Warm-Up ability button: shown only when this player actually
  /// holds a charge (bought it in ranked, or free in a friend battle) and
  /// hasn't spent it. One tap ends the warmup for both - no waiting on the
  /// opponent, unlike the mutual control below.
  Widget _buildWarmupSkipAbility() {
    final have =
        (_matchAbilities?.count(_myFirebaseUid, 'skipWarmup') ?? 0) > 0;
    if (!have || _skipWarmupUsed) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: FilledButton.tonalIcon(
        onPressed: _deploySkipWarmup,
        icon: const Icon(Icons.bolt, size: 16),
        style: FilledButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          minimumSize: const Size(0, 30),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        label: const Text('Skip for both now', style: TextStyle(fontSize: 12)),
      ),
    );
  }

  /// Small, unobtrusive "skip warm-up" control under the warmup banner. Both
  /// players must tap it; a single tap arms this side and waits for the other.
  Widget _buildWarmupSkip() {
    if (_mySkipRequested) {
      return const Text(
        "You're ready — waiting for your opponent…",
        style: TextStyle(color: Colors.white54, fontSize: 12),
      );
    }
    final agreeing = _oppSkipRequested;
    return TextButton.icon(
      onPressed: _requestSkipWarmup,
      icon: Icon(
        Icons.fast_forward,
        size: 16,
        color: agreeing ? Colors.amberAccent : Colors.white70,
      ),
      style: TextButton.styleFrom(
        foregroundColor: agreeing ? Colors.amberAccent : Colors.white70,
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: const Size(0, 28),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      label: Text(
        agreeing ? "Opponent's ready — tap to start" : 'Start now',
        style: const TextStyle(fontSize: 12),
      ),
    );
  }

  Widget _ruleLine(int n, String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0x2EFF2E7E),
            border: Border.all(color: const Color(0x99FF2E7E)),
          ),
          child: Text(
            '$n',
            style: const TextStyle(
              color: Color(0xFFFF6FA5),
              fontSize: 12,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              height: 1.3,
            ),
          ),
        ),
      ],
    ),
  );

  /// The self-view's edge: pink on your turn, red while the mic is about to
  /// pass, gold on the last word; none while it isn't your turn.
  Color? get _selfGlow {
    final b = _battle;
    if (_phase != _Phase.battle || b == null || b.isOver) return null;
    if (b.floor != _myFirebaseUid) return null;
    if (_passInSeconds != null) return BattleScorebug.red;
    if (b.isLastTurn) return BattleScorebug.gold;
    return BattleScorebug.pink;
  }

  /// RAPID ROUNDS HUD (2026-11-14, the approved "Final" mockup): ONE plate in
  /// the top-left (who's on the mic, the turn clock, who you're up against,
  /// the round) and your selfie in the top-right corner, hugging the top for
  /// the most video; the action (Done) docked at the bottom under the thumb.
  List<Widget> _buildBattleOverlay(MainStageBattleState b) {
    final top = MediaQuery.of(context).padding.top + _kSelfViewTop;
    final plateW = MediaQuery.sizeOf(context).width - 4 - _kSelfViewW - 6 - 4;
    final mine = b.floor == _myFirebaseUid;
    final TurnMood mood;
    if (!mine) {
      mood = TurnMood.theirs;
    } else if (_passInSeconds != null) {
      mood = TurnMood.warning;
    } else if (b.isLastTurn) {
      mood = TurnMood.lastWord;
    } else {
      mood = TurnMood.mine;
    }
    final holderMs = b.floor == null ? 0 : (b.remaining[b.floor] ?? 0);
    final squeeze =
        mine && mood != TurnMood.warning && holderMs > 0 && holderMs <= 3000;
    final oppUser = _oppName ?? 'Them';
    final what = b.isLastTurn ? 'LAST WORD' : 'ON THE MIC';
    final label = mine ? 'YOU · $what' : '${oppUser.toUpperCase()} · $what';
    final place = [?_oppHome, ?_oppCountry];
    // Your turn: "vs" their first name (or username). Their turn: their
    // username is already in the label, so only a first name is added.
    final lines = mine
        ? ['vs ${_oppFirst ?? oppUser}', ...place]
        : [?_oppFirst, ...place];
    return [
      Positioned(
        left: 4,
        top: top,
        width: plateW,
        child: AnimatedBuilder(
          animation: _squeeze,
          builder: (context, _) => TurnPlate(
            label: label,
            clockMs: holderMs,
            totalMs: b.config.turnMs,
            round: b.round,
            roundCount: b.roundCount,
            mood: mood,
            lines: lines,
            squeeze: squeeze,
            pulse: _squeeze.value,
            warnFill: _warnFill,
          ),
        ),
      ),
      // Done sits at the BOTTOM, where the thumb already is (developer,
      // 2026-11-17: reaching to the top to end a turn was annoying, and it
      // took room from the video). "You're up next" holds the same slot on
      // their turn, so the thumb always knows where the button will be.
      if (!b.isOver)
        Positioned(
          left: 24,
          right: 24,
          bottom: MediaQuery.of(context).padding.bottom + 20,
          child: mine ? _doneButton(b) : _upNext(b),
        ),
    ];
  }

  Widget _doneButton(MainStageBattleState b) {
    final warn = _passInSeconds != null;
    final last = b.isLastTurn;
    return NeonActionButton(
      label: last ? 'Drop the mic' : 'Done',
      icon: Icons.mic_external_off_rounded,
      compact: true,
      colors: warn
          ? const [Color(0xFFFF2D3A), Color(0xFFB3122A)]
          : last
          ? const [Color(0xFFF6D66B), Color(0xFFD9A21E)]
          : const [Color(0xFFFF2E7E), Color(0xFFC21FD8)],
      glow: warn
          ? BattleScorebug.red
          : last
          ? BattleScorebug.gold
          : BattleScorebug.pink,
      // On the last turn a yield ends the battle (rapid-rounds engine).
      onPressed: () => _intent(MsEvent.yield),
    );
  }

  Widget _upNext(MainStageBattleState b) {
    return Container(
      height: 48,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: const Color(0x8C0C0812),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
      ),
      child: Text(
        b.isLastTurn ? 'THEIR LAST WORD' : "YOU'RE UP NEXT",
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.75),
          fontSize: 12,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.4,
        ),
      ),
    );
  }

  /// Re-challenge the same opponent (friend battles only), and converge both
  /// sides onto ONE new battle with no trip back to Home.
  ///
  /// If the opponent has ALREADY sent me a rematch (they tapped first), accept
  /// theirs and go straight in. Otherwise send my own and start polling: when
  /// they accept it - whether from this screen or from Home - the poll pulls me
  /// into the new battle. This is the "both tap Rematch, reconnect them
  /// automatically" rule, and also fixes the sender being stranded on "Match
  /// complete" after the other person accepts.
  Future<void> _sendRematch() async {
    if (_rematchSending || _rematchSent || _rematchJoining) return;
    setState(() => _rematchSending = true);
    final oppId = widget.pairing.opponentId;
    final fns = FirebaseFunctions.instance;
    try {
      // Did they beat me to it? Accept their incoming rematch instead of
      // creating a second, competing challenge.
      final mine = await fns
          .httpsCallable('getMyChallenges')
          .call<Map<String, dynamic>>();
      final incoming = (mine.data['incoming'] as List?) ?? const [];
      final theirs = incoming.cast<dynamic>().firstWhere(
        (c) => (c as Map)['fromUid'] == oppId,
        orElse: () => null,
      );
      if (theirs != null) {
        final r = await fns
            .httpsCallable('respondToChallenge')
            .call<Map<String, dynamic>>({
              'challengeId': (theirs as Map)['challengeId'],
              'accept': true,
            });
        final matchId = r.data['matchId'] as String?;
        if (matchId != null) {
          await _joinRematch(matchId, isPrivate: r.data['private'] as bool?);
          return;
        }
      }

      // Nobody's waiting yet - send mine and poll for them to take it up.
      // A rematch of a private battle stays private. allowMerge: if theirs
      // landed since the check above, the server accepts it instead of
      // minting a second challenge, and we join that battle.
      final sent = await fns
          .httpsCallable('challengeFriend')
          .call<Map<String, dynamic>>({
            'toUid': oppId,
            if (_isPrivate) 'private': true,
            'allowMerge': true,
          });
      final mergedId = sent.data['matchId'];
      if (sent.data['merged'] == true && mergedId is String) {
        await _joinRematch(mergedId, isPrivate: sent.data['private'] as bool?);
        return;
      }
      if (!mounted) return;
      setState(() {
        _rematchSent = true;
        _rematchSending = false;
      });
      _rematchPoll?.cancel();
      _rematchPoll = Timer.periodic(
        const Duration(seconds: 3),
        (_) => _pollRematch(),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _rematchSending = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not send the rematch - try again.'),
        ),
      );
    }
  }

  /// While my rematch is out: join the moment they accept it, or - if we both
  /// sent at the same instant and neither saw the other - have exactly ONE side
  /// (the lower uid, a stable tiebreak) accept the other's so we don't create
  /// two matches.
  Future<void> _pollRematch() async {
    if (_rematchJoining || !mounted) return;
    final oppId = widget.pairing.opponentId;
    final fns = FirebaseFunctions.instance;
    try {
      final r = await fns
          .httpsCallable('getMyChallenges')
          .call<Map<String, dynamic>>();
      final accepted = (r.data['accepted'] as List?) ?? const [];
      final taken = accepted.cast<dynamic>().firstWhere(
        (c) => (c as Map)['toUid'] == oppId,
        orElse: () => null,
      );
      if (taken != null) {
        await _joinRematch(
          (taken as Map)['matchId'] as String,
          isPrivate: taken['private'] as bool?,
        );
        return;
      }
      // Simultaneous double-send: the lower uid accepts the other's incoming.
      if (_myFirebaseUid.compareTo(oppId) < 0) {
        final incoming = (r.data['incoming'] as List?) ?? const [];
        final theirs = incoming.cast<dynamic>().firstWhere(
          (c) => (c as Map)['fromUid'] == oppId,
          orElse: () => null,
        );
        if (theirs != null) {
          final resp = await fns
              .httpsCallable('respondToChallenge')
              .call<Map<String, dynamic>>({
                'challengeId': (theirs as Map)['challengeId'],
                'accept': true,
              });
          final matchId = resp.data['matchId'] as String?;
          if (matchId != null) {
            await _joinRematch(
              matchId,
              isPrivate: resp.data['private'] as bool?,
            );
          }
        }
      }
    } catch (_) {
      // Transient - the next tick retries.
    }
  }

  /// Replace this finished match's screen with the new battle's pre-match
  /// check, so finishing the rematch returns Home rather than to a stale
  /// "Match complete" screen.
  ///
  /// A rematch is a NEW recorded battle, so (unless private) it asks for
  /// recording consent exactly like a first battle - before this it went
  /// straight to the camera check (TASK 21). [isPrivate] is the new battle's
  /// flag from the server; null falls back to this battle's (a rematch keeps
  /// the private setting). Consent is asked BEFORE this battle's engine is
  /// torn down, so Decline leaves them on this verdict screen intact.
  Future<void> _joinRematch(String matchId, {bool? isPrivate}) async {
    if (_rematchJoining || !mounted) return;
    _rematchPoll?.cancel();
    setState(() => _rematchJoining = true);
    if (!(isPrivate ?? _isPrivate)) {
      final consented = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => const RecordingConsentScreen(friendBattle: true),
        ),
      );
      if (!mounted) return;
      if (consented != true) {
        setState(() {
          _rematchJoining = false;
          _rematchSent = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No rematch - a judged battle needs your OK to record it.',
            ),
          ),
        );
        return;
      }
    }
    // Fully release THIS match's Agora engine before the new pre-match check
    // initializes a fresh one. createAgoraRtcEngine() is one native engine per
    // process, so a new initialize() while this one is still releasing left the
    // camera dead and the mic-gated Ready button unreachable (seen on device
    // after a rematch). Awaiting the teardown is the documented fix.
    await _tearDownVideo();
    if (!mounted) return;
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) =>
            PreMatchScreen(mode: 'friend', challengeMatchId: matchId),
      ),
    );
  }

  Widget _buildVerdictUi() {
    // A FRIEND battle is a private scrimmage - not judged, not with the crowd -
    // so it gets a rematch offer instead of the vote flow.
    final isFriend = widget.pairing.mode == 'friend';
    // The standard "your battle is with the crowd" ranked ending, as opposed to
    // a friend scrimmage, a forfeit win, or a no-contest - those keep the
    // shared Back-to-home button at the bottom, while this case puts Home on
    // top (most people just want out) with Vote below it.
    final isStandardRanked =
        !isFriend && !_wonByForfeit && !_lostByForfeit && !_noContest;
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.emoji_events_outlined, size: 48),
            const SizedBox(height: 16),
            Text(
              _wonByForfeit
                  ? 'You win!'
                  : _lostByForfeit
                  ? 'You left the battle'
                  : _noContest
                  ? 'No contest'
                  : _opponentLeft
                  ? 'Your opponent left'
                  : 'Match complete!',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 12),
            if (isFriend) ...[
              Text(
                _noContest
                    // Both of you left mid-battle (or it ended in the
                    // countdown): called off, nobody won.
                    ? 'This battle was called off - nobody wins and nothing '
                          'counts. Run it back?'
                    : _opponentLeft
                    ? 'They bailed on the battle. No harm - want to run it '
                          'back?'
                    : _isPrivate
                    ? 'Private battle - no judges. GG! Run it back?'
                    : 'Good battle. The crowd judges it now, and we will tell '
                          'you both who won. Run it back?',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              if (_rematchJoining)
                const Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(),
                    SizedBox(height: 10),
                    Text('Starting the rematch…', textAlign: TextAlign.center),
                  ],
                )
              else if (_rematchSent)
                const Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(height: 10),
                    Text(
                      "Rematch sent - waiting for them to jump back in…",
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Color(0xFF4FD69A)),
                    ),
                  ],
                )
              else
                SizedBox(
                  width: 260,
                  child: NeonActionButton(
                    label: _rematchSending ? 'Sending' : 'Rematch',
                    icon: Icons.replay_rounded,
                    compact: true,
                    busy: _rematchSending,
                    onPressed: _rematchSending ? null : _sendRematch,
                  ),
                ),
            ] else if (_wonByForfeit) ...[
              // Forfeit win: the opponent bailed (left or crashed) mid-battle,
              // so it's already settled in this player's favour - no crowd vote.
              const Text(
                'Your opponent left the battle, so the win is yours. '
                'The rating has already been settled.',
                textAlign: TextAlign.center,
              ),
            ] else if (_lostByForfeit) ...[
              // THIS player left (or dropped past the grace) mid-battle and the
              // opponent claimed it - already settled, no crowd vote.
              const Text(
                'You left mid-battle, so it counts as a loss. The rating has '
                'already been settled - no crowd vote on this one.',
                textAlign: TextAlign.center,
              ),
            ] else if (_noContest) ...[
              // The opponent left before a round finished - no loss for anyone.
              const Text(
                'The battle ended before a round got going, so it\'s a '
                'no-contest - no rating change either way.',
                textAlign: TextAlign.center,
              ),
            ] else ...[
              // The reciprocal ask, made at the highest-intent moment in the
              // app: they're invested, waiting on their own verdict, and
              // already looking at this screen. Asking here converts far
              // better than a cold notification later.
              const Text(
                'Your battle is now with the crowd. They have 24 hours to vote on a winner.\n\n'
                'Vote on a few others while you wait - the more people who vote '
                'on a battle, the more it counts.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              // Home FIRST and prominent: most people just want out after a
              // battle, and it shows immediately (even while the match is still
              // saving) rather than being buried under the vote CTAs. Pink
              // primary so it reads as the obvious action.
              SizedBox(
                width: 260,
                child: NeonActionButton(
                  label: 'Back to home',
                  icon: Icons.home_rounded,
                  compact: true,
                  onPressed: () =>
                      Navigator.of(context).popUntil((route) => route.isFirst),
                ),
              ),
              if (_matchCompleted) ...[
                const SizedBox(height: 12),
                // Vote second, in the PURPLE secondary colour so it's a clearly
                // distinct action from Home rather than two look-alike buttons.
                SizedBox(
                  width: 260,
                  child: NeonActionButton(
                    label: 'Vote on a battle',
                    icon: Icons.gavel_rounded,
                    compact: true,
                    // Green = judging in the colour language.
                    colors: const [Color(0xFF22C58B), Color(0xFF0E8F6A)],
                    glow: const Color(0xFF22C58B),
                    onPressed: () {
                      // Unified judging surface: the Judge tab IS the vote feed -
                      // there is no separate vote queue. Pop the match flow and
                      // switch to that tab, so this lands on the exact same screen
                      // as tapping Vote in the nav bar (no second look-alike screen
                      // with its own empty state).
                      Navigator.of(context).popUntil((route) => route.isFirst);
                      MainShell.go(MainShell.tabWatch);
                    },
                  ),
                ),
                const SizedBox(height: 4),
                // The other half of the wait: watching your own count climb.
                TextButton.icon(
                  onPressed: () => Navigator.of(context).pushReplacement(
                    MaterialPageRoute(builder: (_) => const MyBattlesScreen()),
                  ),
                  icon: const Icon(Icons.leaderboard_outlined, size: 18),
                  label: const Text('Watch the votes come in'),
                ),
              ] else if (_matchSaveError != null) ...[
                const SizedBox(height: 12),
                Text(
                  _matchSaveError!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ] else ...[
                const SizedBox(height: 16),
                const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ],
            ],
            // Back-to-home for the non-standard endings (friend scrimmage,
            // forfeit win, no-contest). The standard ranked ending above
            // already has its own Home button on top, so it's skipped here to
            // avoid two of them. In a friend battle it's the PINK primary
            // (paired with the purple Rematch); otherwise tonal.
            if (!isStandardRanked) ...[
              const SizedBox(height: 16),
              if (isFriend)
                FilledButton.icon(
                  onPressed: () =>
                      Navigator.of(context).popUntil((route) => route.isFirst),
                  icon: const Icon(Icons.home_outlined),
                  label: const Text('Back to home'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(200, 48),
                    backgroundColor: scheme.primary,
                    foregroundColor: scheme.onPrimary,
                  ),
                )
              else
                FilledButton.tonalIcon(
                  onPressed: () =>
                      Navigator.of(context).popUntil((route) => route.isFirst),
                  icon: const Icon(Icons.home_outlined),
                  label: const Text('Back to home'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(200, 48),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
