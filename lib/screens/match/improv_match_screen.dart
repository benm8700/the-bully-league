import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/services/agora_token_service.dart';
import '../../core/services/agora_video_service.dart';
import '../../core/services/matchmaking_service.dart';
import '../../core/services/video_call_service.dart';
import '../../core/services/visual_moderation_service.dart';
import '../../core/services/yuv_to_jpeg.dart';
import '../../theme/app_theme.dart';
import '../../widgets/neon_dialog.dart';
import '../../widgets/match/battle_scorebug.dart';
import '../../widgets/match/turn_plate.dart';
import '../../core/friendly_error.dart';

/// IMPROV STATION match flow (2026-10-16: SIMULTANEOUS).
///
/// A prompt-based comedy SHOWCASE: both comedians get the SAME prompt each
/// round and riff a quick one-liner - AT THE SAME TIME, blind to each other.
/// Because they never see or hear each other and share the prompt, there's no
/// reason to take turns (and taking turns was both slower and visibly buggy),
/// so both perform together. The crowd votes who was funnier on the recorded
/// clip via the normal Judge feed (one overall vote).
///
/// THE BLIND RULE: you only ever see your OWN camera; the opponent's video is
/// kept mounted (invisible, behind your own) ONLY so this device can moderate
/// their frames, and their audio is muted on your device the whole time.
///
/// A SEPARATE screen from MatchScreen on purpose: it reuses the video service
/// (join/leave/mute/data-channel/recording) but has its own simple fixed-timer
/// sequence, leaving the device-proven roast match screen untouched.
///
/// NOT DEVICE-VERIFIED for every edge yet - treat as first-run.
class ImprovMatchScreen extends StatefulWidget {
  const ImprovMatchScreen({super.key, required this.pairing});

  final MatchPairing pairing;

  @override
  State<ImprovMatchScreen> createState() => _ImprovMatchScreenState();
}

enum _Phase { connecting, countdown, performing, done }

/// Seconds of countdown before the first prompt: both players see themselves,
/// mics muted, prompt hidden - so nobody is ambushed by prompt 1 the instant
/// the opponent connects. Matches the roast battle's opening countdown.
const int _kCountdownSeconds = 15;

/// Recording starts this many seconds before the countdown ends, not when it
/// begins. A Riff Off clip plays each performer's WHOLE recording back to
/// back, so recording the full countdown would open every set with 15s of
/// silent staring. Starting a little early still absorbs the recorder's
/// spin-up, so the first words of prompt 1 are never clipped.
const int _kRecordLeadSeconds = 3;

class _ImprovMatchScreenState extends State<ImprovMatchScreen>
    with SingleTickerProviderStateMixin {
  final AgoraVideoCallService _video = AgoraVideoCallService();
  final MatchmakingService _matchmaking = MatchmakingService();
  late final VisualModerationService _moderation;

  StreamSubscription<Map<String, dynamic>>? _msgSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _matchDocSub;
  StreamSubscription<RawVideoFrame>? _frameSub;

  bool _initialized = false;
  bool? _isHost;
  String? _error;
  bool _sequenceStarted = false;
  bool _completeRequested = false;

  bool _processingFrame = false;
  bool _violationEnded = false;
  bool _violationIAmReporter = false;

  /// The match ended WITHOUT a real battle - the opponent never made it and
  /// the match was abandoned. Distinct from a genuine finish: there is nothing
  /// for the crowd to judge, so the done screen must not claim there is.
  bool _noContest = false;

  _Phase _phase = _Phase.connecting;
  List<String> _prompts = const [];
  int _roundCount = 3;
  int _turnLength = 10;

  int _promptIndex = 0;
  int _secondsRemaining = 0;
  Timer? _displayTicker;

  // SAME LOOK AS A ROAST BATTLE (2026-12-29, developer's call): the shared
  // TurnPlate, prompt flash (MicFlash), WarmupRing and TIME! stamp.
  /// When the current countdown / prompt ends (wall clock), so the plate's
  /// bar drains smoothly instead of in one-second steps.
  int _phaseEndMs = 0;
  int _clockMs = 0;

  /// The prompt number being flashed ("PROMPT 2"), for ~1.2s.
  int? _flashPrompt;
  Timer? _flashTimer;

  /// True while the TIME! stamp shows, before the done screen.
  bool _stamping = false;

  /// The opponent's username, for "vs Jake" on the plate.
  String? _oppName;

  /// HOST only: when each prompt started and when the last one ended (wall
  /// clock ms), sent with completeMatch as a 'riff' turn log so the clip can
  /// show the right prompt at the right moment (functions/riffStrip.js).
  final List<Map<String, Object?>> _promptLog = [];

  /// Last 3 seconds of a prompt: pulse the plate edge, tick once a second.
  late final AnimationController _squeeze = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 450),
  );
  int? _lastTickSec;

  @override
  void initState() {
    super.initState();
    _moderation = context.read<VisualModerationService>();
    _roundCount = widget.pairing.settings.roundCount;
    _turnLength = widget.pairing.settings.roundLengthSeconds;
    _setup();
  }

  Future<void> _setup() async {
    final channelName = widget.pairing.channelName;
    try {
      await _video.initialize();
      try {
        final doc = await FirebaseFirestore.instance
            .collection('matches')
            .doc(widget.pairing.matchId)
            .get();
        final raw = doc.data()?['improvPrompts'];
        if (raw is List && raw.isNotEmpty) {
          _prompts = raw.whereType<String>().toList();
        }
      } catch (_) {
        /* fallback below */
      }
      try {
        final opp = await FirebaseFirestore.instance
            .collection('users')
            .doc(widget.pairing.opponentId)
            .get();
        _oppName = opp.data()?['username'] as String?;
      } catch (_) {
        /* "vs them" */
      }
      if (_prompts.isEmpty) {
        _prompts = List.generate(
          _roundCount,
          (i) => 'Riff for ${_turnLength}s',
        );
      }
      _roundCount = _prompts.length;

      final token = await fetchAgoraToken(channelName);
      await _video.joinChannel(
        channelName: channelName,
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
    if (!mounted) return;
    setState(() => _initialized = true);
    _video.muteLocalAudio(true); // open only during a perform window
    _video.muteRemoteAudio(true); // blind the whole match
    _msgSub = _video.matchMessages.listen(_onMessage);
    _matchDocSub = FirebaseFirestore.instance
        .collection('matches')
        .doc(widget.pairing.matchId)
        .snapshots()
        .listen(_onMatchDoc);
    _frameSub = _video.remoteFrameSamples.listen(_onRemoteFrame);
    _video.localUid.addListener(_maybeElectHost);
    _video.remoteUid.addListener(_maybeElectHost);
    _maybeElectHost();
  }

  void _maybeElectHost() {
    if (_isHost != null) return;
    final myUid = _video.localUid.value;
    final oppUid = _video.remoteUid.value;
    if (myUid == null || oppUid == null) return;
    _isHost = myUid < oppUid;
    if (_isHost! && !_sequenceStarted) {
      _sequenceStarted = true;
      unawaited(_runSequence());
    }
  }

  /// HOST: one shared window per prompt - BOTH players riff at once for the
  /// full round length (no separate think beat; people just start talking).
  /// Broadcasts each prompt; the guest mirrors it.
  Future<void> _runSequence() async {
    // Opening countdown: everyone sees it, mics stay muted, prompt hidden.
    _broadcast({
      'type': 'improvState',
      'phase': 'countdown',
      'seconds': _kCountdownSeconds,
    });
    _enterCountdown(_kCountdownSeconds);
    await Future<void>.delayed(
      const Duration(seconds: _kCountdownSeconds - _kRecordLeadSeconds),
    );
    if (!mounted || _phase == _Phase.done || _violationEnded) return;
    unawaited(_matchmaking.startRecording(widget.pairing.matchId));
    await Future<void>.delayed(const Duration(seconds: _kRecordLeadSeconds));

    for (var i = 0; i < _roundCount; i++) {
      if (!mounted || _phase == _Phase.done || _violationEnded) return;
      _applyPhase(promptIndex: i);
      _promptLog.add({'t': DateTime.now().millisecondsSinceEpoch, 'n': i});
      _broadcast({'type': 'improvState', 'prompt': i, 'phase': 'perform'});
      await Future<void>.delayed(Duration(seconds: _turnLength));
    }
    if (!mounted || _phase == _Phase.done || _violationEnded) return;
    _promptLog.add({
      't': DateTime.now().millisecondsSinceEpoch,
      'n': _roundCount,
      'o': 1,
    });
    _broadcast({'type': 'improvState', 'phase': 'done'});
    _goToDone();
  }

  void _broadcast(Map<String, dynamic> msg) =>
      unawaited(_video.sendMatchMessage(msg));

  void _onMessage(Map<String, dynamic> message) {
    if (message['type'] == 'matchEndedViolation') {
      _handleContentViolation(
        'flagged by the other device',
        iAmReporter: false,
      );
      return;
    }
    if (message['type'] != 'improvState') return;
    if (message['phase'] == 'done') {
      _goToDone();
      return;
    }
    if (message['phase'] == 'countdown') {
      _enterCountdown(
        (message['seconds'] as num?)?.toInt() ?? _kCountdownSeconds,
      );
      return;
    }
    final prompt = (message['prompt'] as num?)?.toInt() ?? 0;
    _applyPhase(promptIndex: prompt);
  }

  /// Set the prompt and start the round. Both devices run this. You're always
  /// muted-remote (blind); your own mic is open for the whole round.
  void _applyPhase({required int promptIndex}) {
    if (!mounted) return;
    final isNew = _phase != _Phase.performing || _promptIndex != promptIndex;
    setState(() {
      _phase = _Phase.performing;
      _promptIndex = promptIndex;
      _secondsRemaining = _turnLength;
      _phaseEndMs = DateTime.now().millisecondsSinceEpoch + _turnLength * 1000;
      _clockMs = _turnLength * 1000;
      if (isNew) _flashPrompt = promptIndex + 1;
    });
    if (isNew) {
      // A buzz only - an audible sound would be picked up by the open mic.
      HapticFeedback.heavyImpact();
      _flashTimer?.cancel();
      _flashTimer = Timer(const Duration(milliseconds: 1200), () {
        if (mounted) setState(() => _flashPrompt = null);
      });
    }
    _video.muteLocalAudio(false); // performing
    _video.muteRemoteAudio(true); // always blind in improv
    _startDisplayTicker();
  }

  /// The opening countdown, on both devices. Mics muted, prompt hidden.
  void _enterCountdown(int seconds) {
    if (!mounted || _phase != _Phase.connecting) return;
    setState(() {
      _phase = _Phase.countdown;
      _secondsRemaining = seconds;
      _phaseEndMs = DateTime.now().millisecondsSinceEpoch + seconds * 1000;
      _clockMs = seconds * 1000;
    });
    _video.muteLocalAudio(true);
    _video.muteRemoteAudio(true);
    _startDisplayTicker();
  }

  void _startDisplayTicker() {
    _displayTicker?.cancel();
    final phase = _phase;
    _displayTicker = Timer.periodic(const Duration(milliseconds: 100), (t) {
      if (!mounted || _phase != phase) {
        t.cancel();
        return;
      }
      final ms = (_phaseEndMs - DateTime.now().millisecondsSinceEpoch).clamp(
        0,
        1 << 30,
      );
      setState(() {
        _clockMs = ms;
        _secondsRemaining = (ms / 1000).ceil();
      });
      if (phase == _Phase.performing) _driveSqueeze(ms);
      if (ms <= 0) {
        t.cancel();
        _driveSqueeze(0);
      }
    });
  }

  /// The roast battle's last-3-seconds feel: pulsing plate edge and a tick
  /// (haptic) each second, so the end is felt without looking up.
  void _driveSqueeze(int ms) {
    final on = ms > 0 && ms <= 3000 && _phase == _Phase.performing;
    if (on && !_squeeze.isAnimating) {
      _squeeze.repeat(reverse: true);
    } else if (!on && _squeeze.isAnimating) {
      _squeeze.stop();
      _squeeze.value = 0;
    }
    final sec = on ? (ms / 1000).ceil() : null;
    if (sec != null && sec != _lastTickSec) HapticFeedback.selectionClick();
    _lastTickSec = sec;
  }

  /// Moderate the opponent's frames the whole time they're on camera. Their
  /// video is mounted (behind yours) so frames flow even though you can't see
  /// them. Same Cloud Vision check + auto-end + report as the roast mode.
  Future<void> _onRemoteFrame(RawVideoFrame frame) async {
    if (_violationEnded ||
        _processingFrame ||
        (_phase != _Phase.performing && _phase != _Phase.countdown)) {
      return;
    }
    _processingFrame = true;
    try {
      final jpeg = await compute(
        i420ToJpeg,
        I420FrameData.fromRawVideoFrame(frame),
      );
      final reason = await _moderation.checkImageBytes(jpeg);
      if (reason != null) {
        await _handleContentViolation(reason, iAmReporter: true);
      }
    } catch (e) {
      debugPrint('Improv frame moderation failed: $e');
    } finally {
      _processingFrame = false;
    }
  }

  Future<void> _handleContentViolation(
    String reason, {
    required bool iAmReporter,
  }) async {
    if (_violationEnded) return;
    _violationEnded = true;
    _violationIAmReporter = iAmReporter;
    _displayTicker?.cancel();
    if (iAmReporter) {
      final myUid = FirebaseAuth.instance.currentUser?.uid;
      if (myUid != null) {
        try {
          await FirebaseFirestore.instance.collection('reports').add({
            'reporterId': myUid,
            'reportedUserId': widget.pairing.opponentId,
            'matchId': widget.pairing.matchId,
            'reason': 'inappropriate_content',
            'details':
                'Auto-detected by live visual moderation (Improv): $reason',
            'status': 'pending',
            'createdAt': FieldValue.serverTimestamp(),
          });
        } catch (e) {
          debugPrint('Failed to auto-file improv violation report: $e');
        }
      }
      try {
        await _video.sendMatchMessage({'type': 'matchEndedViolation'});
      } catch (_) {}
    }
    try {
      await _matchmaking.completeMatch(
        widget.pairing.matchId,
        outcome: 'abandoned',
      );
    } catch (e) {
      debugPrint('Failed to mark improv violation match abandoned: $e');
    }
    try {
      await _video.leaveChannel();
    } catch (_) {}
    if (mounted) setState(() {});
  }

  void _onMatchDoc(DocumentSnapshot<Map<String, dynamic>> snap) {
    if (!mounted) return;
    final status = snap.data()?['status'] as String?;
    if (status == null) return;
    // A real finish is a completion. An abandon/disqualify means the battle
    // did not happen (most often: the opponent never connected and a sweep or
    // their client gave up) - end as a NO-CONTEST so the done screen tells the
    // truth instead of celebrating a battle that never occurred.
    if (status == 'completed') {
      _goToDone();
    } else if (status == 'abandoned' || status == 'disqualified') {
      _goToDone(noContest: true);
    }
  }

  void _goToDone({bool noContest = false}) {
    if (_phase == _Phase.done || _violationEnded || _stamping) return;
    _displayTicker?.cancel();
    _driveSqueeze(0);
    // A real finish gets the roast battle's end beat: TIME! slams in for
    // 1.4s, then the done screen. A no-contest goes straight there.
    final stamp = !noContest && _phase == _Phase.performing;
    if (mounted) {
      if (stamp) {
        HapticFeedback.heavyImpact();
        setState(() {
          _stamping = true;
          _flashPrompt = null;
        });
        Future<void>.delayed(const Duration(milliseconds: 1400), () {
          if (mounted) {
            setState(() {
              _stamping = false;
              _phase = _Phase.done;
            });
          }
        });
      } else {
        setState(() {
          _noContest = noContest;
          _phase = _Phase.done;
        });
      }
    }
    _video.muteLocalAudio(true);
    unawaited(_video.leaveChannel());
    // Only settle a REAL finish. A no-contest match is already terminal
    // (something abandoned it), so completing it would try to settle a battle
    // that never happened as if it were judged.
    if (!noContest) _complete();
  }

  Future<void> _complete() async {
    if (_completeRequested) return;
    _completeRequested = true;
    try {
      await _matchmaking.completeMatch(
        widget.pairing.matchId,
        turnLog: _riffLogReport(),
      );
    } catch (_) {
      /* backstop + sweep settle it */
    }
  }

  /// The host's prompt log for the clip overlay, or null (guest, or nothing
  /// logged).
  Map<String, Object?>? _riffLogReport() {
    if (_isHost != true || _promptLog.isEmpty) return null;
    return {
      'v': 1,
      'sentAt': DateTime.now().millisecondsSinceEpoch,
      'kind': 'riff',
      'turnMs': _turnLength * 1000,
      'turnCount': _roundCount,
      'e': _promptLog,
    };
  }

  void _home() => Navigator.of(context).popUntil((r) => r.isFirst);

  @override
  void dispose() {
    _displayTicker?.cancel();
    _flashTimer?.cancel();
    _squeeze.dispose();
    _msgSub?.cancel();
    _matchDocSub?.cancel();
    _frameSub?.cancel();
    _video.localUid.removeListener(_maybeElectHost);
    _video.remoteUid.removeListener(_maybeElectHost);
    _video.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final canLeaveFreely =
        _error != null ||
        !_initialized ||
        _phase == _Phase.done ||
        _violationEnded;
    return PopScope(
      canPop: canLeaveFreely,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final navigator = Navigator.of(context);
        final leave = await showDialog<bool>(
          context: context,
          builder: (c) => NeonDialog(
            title: const Text('Leave the match?'),
            content: const Text(
              "You're in the middle of a Riff Off. Leaving now ends "
              'it for you.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Stay'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Leave'),
              ),
            ],
          ),
        );
        if (leave == true && mounted) {
          _goToDone();
          navigator.popUntil((r) => r.isFirst);
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(child: _body(context)),
      ),
    );
  }

  Widget _body(BuildContext context) {
    if (_error != null) {
      return _centered(
        icon: Icons.error_outline,
        title: 'Something went wrong',
        body: _error!,
      );
    }
    if (_violationEnded) return _violationUi(context);
    if (!_initialized || _phase == _Phase.connecting) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text(
              'Setting up the stage…',
              style: TextStyle(color: Colors.white70),
            ),
          ],
        ),
      );
    }
    if (_phase == _Phase.done) {
      if (_noContest) {
        return _centered(
          icon: Icons.person_off_outlined,
          title: 'No battle this time',
          body:
              "Your opponent didn't make it, so this one didn't happen. "
              'No harm done - jump back in and find another.',
          buttonLabel: 'Back to home',
          onButton: _home,
        );
      }
      return _centered(
        icon: Icons.theater_comedy,
        title: 'Sets are in!',
        body: widget.pairing.isPrivate
            ? 'Private Riff Off - no judges. GG!'
            : widget.pairing.mode == 'friend'
            ? "Strangers will judge who was funnier. It won't touch "
                  'either of your ranks.'
            : 'The crowd will judge who was funnier.',
        buttonLabel: 'Back to home',
        onButton: _home,
      );
    }
    if (_phase == _Phase.countdown) return _countdown(context);
    return _performing(context);
  }

  /// The opening countdown: your own camera behind the roast battle's dark
  /// glass box and draining purple ring. No prompt yet, mics muted.
  Widget _countdown(BuildContext context) {
    return Stack(
      children: [
        // Opponent mounted underneath for moderation only (the blind rule).
        Positioned.fill(
          child: _video.remoteVideoView() ?? const SizedBox.shrink(),
        ),
        Positioned.fill(child: _video.localVideoView()),
        Positioned.fill(
          child: Container(color: Colors.black.withValues(alpha: 0.35)),
        ),
        Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 22),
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
                _riffOffChip('RIFF OFF'),
                const SizedBox(height: 14),
                WarmupRing(
                  seconds: _secondsRemaining,
                  total: _kCountdownSeconds,
                ),
                const SizedBox(height: 12),
                Text(
                  'First prompt coming up',
                  style: TextStyle(
                    fontFamily: context.palette.display,
                    color: Colors.white,
                    fontSize: 22,
                    fontVariations: const [FontVariation('wght', 800)],
                  ),
                ),
                if (_oppName != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    'vs $_oppName',
                    style: const TextStyle(color: kSoftText, fontSize: 14),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// The roast battle's HUD with Riff Off contents: the same plate in the
  /// top-left (who's on, the clock, PROMPT n/N), the prompt as the big card
  /// under it, your own camera full screen (you never see them).
  Widget _performing(BuildContext context) {
    final prompt = (_promptIndex >= 0 && _promptIndex < _prompts.length)
        ? _prompts[_promptIndex]
        : '';
    final top = MediaQuery.of(context).padding.top + 8;
    final squeeze = _clockMs > 0 && _clockMs <= 3000;
    final opp = _oppName ?? 'them';
    return Stack(
      children: [
        // The opponent's video is mounted UNDERNEATH (for moderation only -
        // the blind rule), with your own camera opaque on top, so you only
        // ever see yourself.
        Positioned.fill(
          child: _video.remoteVideoView() ?? const SizedBox.shrink(),
        ),
        Positioned.fill(child: _video.localVideoView()),
        Positioned(
          left: 8,
          right: 8,
          top: top,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AnimatedBuilder(
                animation: _squeeze,
                builder: (context, _) => TurnPlate(
                  label: 'RIFF OFF · YOU\'RE ON',
                  clockMs: _clockMs,
                  totalMs: _turnLength * 1000,
                  round: _promptIndex + 1,
                  roundCount: _roundCount,
                  roundWord: 'PROMPT',
                  mood: TurnMood.mine,
                  edgeColor: kRiffOffCyan,
                  // You can't see them, so say they're out there too.
                  lines: ['vs $opp', '● riffing now'],
                  squeeze: squeeze,
                  pulse: _squeeze.value,
                ),
              ),
              const SizedBox(height: 12),
              // THE PROMPT IS THE STAR: the biggest words on screen.
              Container(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
                decoration: BoxDecoration(
                  color: kCard.withValues(alpha: 0.9),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: kRiffOffCyan.withValues(alpha: 0.7),
                    width: 1.5,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'RIFF ON',
                      style: TextStyle(
                        color: kRiffOffCyan,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 2,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      prompt,
                      style: TextStyle(
                        fontFamily: context.palette.display,
                        color: Colors.white,
                        fontSize: 32,
                        height: 1.1,
                        fontVariations: const [FontVariation('wght', 800)],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (_flashPrompt != null && !_stamping)
          Positioned.fill(
            child: MicFlash(
              mine: true,
              title: 'PROMPT $_flashPrompt',
              icon: Icons.flash_on_rounded,
              sub: 'GO · $_turnLength SECONDS',
            ),
          ),
        if (_stamping)
          Positioned.fill(
            child: ColoredBox(
              color: Colors.black.withValues(alpha: 0.35),
              child: const Center(child: EndStamp(text: 'TIME!')),
            ),
          ),
      ],
    );
  }

  /// The small cyan "RIFF OFF" signpost chip (activity colour, not a button).
  Widget _riffOffChip(String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: kRiffOffCyan, width: 1.5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.flash_on_rounded, size: 15, color: kRiffOffCyan),
          const SizedBox(width: 4),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: 12.5,
              letterSpacing: 0.8,
            ),
          ),
        ],
      ),
    );
  }

  Widget _violationUi(BuildContext context) => _centered(
    icon: Icons.gpp_maybe,
    iconColor: Colors.orangeAccent,
    title: 'Match ended',
    body: _violationIAmReporter
        ? 'The automated visual check flagged something on your '
              "opponent's camera, so the match was ended. It's never about "
              'anything said - only video.'
        : 'The automated visual check flagged something on camera, so the '
              'match was ended. This was NOT your opponent reporting you, '
              'and it is never about anything said - only video.',
    buttonLabel: 'Back to home',
    onButton: _home,
  );

  Widget _centered({
    required IconData icon,
    required String title,
    required String body,
    Color iconColor = Colors.white70,
    String? buttonLabel,
    VoidCallback? onButton,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: iconColor),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              body,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 15),
            ),
            if (buttonLabel != null && onButton != null) ...[
              const SizedBox(height: 22),
              FilledButton(
                onPressed: onButton,
                style: FilledButton.styleFrom(minimumSize: const Size(200, 48)),
                child: Text(buttonLabel),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
