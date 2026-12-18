import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../widgets/home_action_button.dart';

import '../../core/main_stage_battle.dart';
import '../../core/services/agora_spectator_service.dart';
import '../../core/services/spectator_service.dart';
import '../../theme/app_theme.dart';
import '../../theme/house_theme.dart';
import '../../widgets/crowd_judges_table.dart';
import '../../widgets/follow_button.dart';
import '../../widgets/live_cheer_overlay.dart';
import '../../widgets/live_reaction_panel.dart';
import '../../widgets/match/watch_strip.dart';
import '../../widgets/report_block_menu.dart';
import '../profile/performer_profile_screen.dart';
import '../../core/friendly_error.dart';

/// Watching a live tournament battle.
///
/// The two players are stacked, which is the same arrangement the vertical
/// highlight render uses - and for the same reason. In roast content the
/// listener's reaction is frequently funnier than the line, so both faces
/// have to be on screen; side-by-side gives each of them a narrow strip on
/// a phone, and speaker-only framing throws away half the joke.
///
/// Talks only to [SpectatorService], never to Agora directly, so moving to
/// a CDN later is one implementation class rather than a rewrite of this
/// screen.
class LiveViewerScreen extends StatefulWidget {
  const LiveViewerScreen({super.key, required this.matchId, this.subtitle});

  final String matchId;

  /// e.g. "Round 2" - context the viewer would otherwise have to remember.
  final String? subtitle;

  @override
  State<LiveViewerScreen> createState() => _LiveViewerScreenState();
}

class _LiveViewerScreenState extends State<LiveViewerScreen>
    with WidgetsBindingObserver {
  final SpectatorService _spectator = AgoraSpectatorService();
  bool _loading = true;

  /// True once we've left the Agora channel because the battle ended (or the
  /// app was backgrounded). Stops the match audio continuing to play after the
  /// live stream is over - the leak the live test hit.
  bool _watchStopped = false;
  String? _error;
  String? _player1Id;
  String? _player2Id;
  String _player1Name = 'Player 1';
  String _player2Name = 'Player 2';

  // The watcher strip (2026-11-15): the host's battle state off the data
  // channel, plus when the opening countdown ends (if we saw it start).
  StreamSubscription<Map<String, dynamic>>? _msgSub;
  MainStageBattleState? _battle;
  int? _countdownEndMs;
  Timer? _countdownTick;

  // The "N watching" crowd count. A heartbeat (my own doc, refreshed) plus a
  // live count of everyone with a fresh heartbeat - social proof for
  // spectators and, later, crowd energy for performers.
  Timer? _heartbeat;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _watchersSub;
  int _watchers = 0;

  CollectionReference<Map<String, dynamic>> get _viewers => FirebaseFirestore
      .instance
      .collection('liveWatch')
      .doc(widget.matchId)
      .collection('viewers');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Leave the Agora channel when the app is backgrounded, so the match audio
    // can never keep playing out of a phone (or the emulator) the viewer has
    // navigated away from.
    if (state != AppLifecycleState.resumed) {
      _spectator.stopWatching();
      _watchStopped = true;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _heartbeat?.cancel();
    _watchersSub?.cancel();
    _msgSub?.cancel();
    _countdownTick?.cancel();
    // Drop my heartbeat so the count falls promptly when I leave. Best-effort:
    // if it fails, the 30s freshness filter stops counting me anyway.
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null) _viewers.doc(uid).delete().catchError((_) {});
    // Fire and forget: State.dispose cannot await, and leaving the channel
    // is what stops Agora billing this viewer.
    _spectator.dispose();
    super.dispose();
  }

  /// Registers this viewer's heartbeat and starts counting the crowd.
  void _beginWatchCount() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    void beat() => _viewers.doc(uid).set({
      'lastSeenMs': DateTime.now().millisecondsSinceEpoch,
    });
    beat();
    _heartbeat = Timer.periodic(const Duration(seconds: 15), (_) => beat());
    // Count only fresh heartbeats, so someone who closed the app without a
    // clean exit is not counted forever.
    _watchersSub = _viewers.snapshots().listen((snap) {
      final cutoff = DateTime.now().millisecondsSinceEpoch - 30000;
      final n = snap.docs.where((d) {
        final ts = d.data()['lastSeenMs'];
        return ts is num && ts > cutoff;
      }).length;
      if (mounted) setState(() => _watchers = n);
    });
  }

  void _onMessage(Map<String, dynamic> m) {
    if (!mounted) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (m['t'] == 'ms_state' && m['s'] is Map) {
      try {
        final b = MainStageBattleState.fromMap(
          Map<String, dynamic>.from(m['s'] as Map),
        );
        _countdownTick?.cancel();
        setState(() => _battle = b);
      } catch (_) {
        // A state we can't read just leaves the strip as it was.
      }
    } else if (m['type'] == 'warmup' || m['t'] == 'ms_countdown') {
      // Ranked sends its warm-up length; the Main Stage countdown is 15s.
      final secs = (m['duration'] as num?)?.toInt() ?? 15;
      _countdownEndMs = now + secs * 1000;
      _countdownTick?.cancel();
      _countdownTick = Timer.periodic(const Duration(milliseconds: 500), (t) {
        if (!mounted) return t.cancel();
        setState(() {});
        if (DateTime.now().millisecondsSinceEpoch > (_countdownEndMs ?? 0)) {
          t.cancel();
        }
      });
      setState(() {});
    }
  }

  int? get _startsIn {
    final end = _countdownEndMs;
    if (end == null) return null;
    final left = end - DateTime.now().millisecondsSinceEpoch;
    return left <= 0 ? 0 : (left / 1000).ceil();
  }

  Future<void> _start() async {
    try {
      final result = await FirebaseFunctions.instance
          .httpsCallable('watchLiveMatch')
          .call<Map<String, dynamic>>({'matchId': widget.matchId});
      final data = result.data;
      await _spectator.initialize();
      _msgSub = _spectator.messages.listen(_onMessage);
      await _spectator.watch(
        channelName: data['channelName'] as String,
        token: data['token'] as String,
        uid: (data['agoraUid'] as num).toInt(),
      );
      if (mounted) {
        setState(() {
          _loading = false;
          _player1Id = data['player1Id'] as String?;
          _player2Id = data['player2Id'] as String?;
          _player1Name = data['player1Name'] as String? ?? 'Player 1';
          _player2Name = data['player2Name'] as String? ?? 'Player 2';
        });
        _beginWatchCount();
      }
    } on FirebaseFunctionsException catch (e) {
      // The server's message is shown verbatim - it is the one that knows
      // whether this is a finished battle, a private match, or a
      // tournament that is not running.
      if (mounted) {
        setState(() {
          _loading = false;
          _error = friendlyError(e, fallback: 'Could not watch that battle.');
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Could not connect to the battle.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              margin: const EdgeInsets.only(right: 8),
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Color(0xFFFF2E7E),
                boxShadow: [BoxShadow(color: Color(0xFFFF2E7E), blurRadius: 8)],
              ),
            ),
            Flexible(
              child: Text(
                _kind == null ? 'LIVE' : 'LIVE · $_kind',
                maxLines: 1,
                overflow: TextOverflow.fade,
                softWrap: false,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.2,
                  color: _kind == null
                      ? null
                      : battleKindColor(_mode, mainStage: _mainStage),
                ),
              ),
            ),
          ],
        ),
        // The crowd count - social proof that this is where the action is.
        // Shown once at least one heartbeat is in (always includes you).
        actions: [
          const HomeActionButton(),
          if (_watchers > 0)
            Padding(
              padding: const EdgeInsets.only(right: 14),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.remove_red_eye, size: 16),
                  const SizedBox(width: 5),
                  Text(
                    '$_watchers watching',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ],
              ),
            ),
          // Report / block either player (Apple 1.2), tucked in the bar.
          if (_player1Id != null && _player2Id != null)
            ReportBlockButton(
              people: [
                (uid: _player1Id!, name: _player1Name),
                (uid: _player2Id!, name: _player2Name),
              ],
              matchId: widget.matchId,
            ),
        ],
        // Named so a viewer scrolling back knows which battle this is.
        bottom: widget.subtitle == null
            ? null
            : PreferredSize(
                preferredSize: const Size.fromHeight(20),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    widget.subtitle!,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ),
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70),
                ),
              ),
            )
          : _loading
          ? const Center(child: CircularProgressIndicator())
          : StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('matches')
                  .doc(widget.matchId)
                  .snapshots(),
              builder: (context, snap) {
                final completed = snap.data?.data()?['status'] == 'completed';
                final haveNames = _player1Id != null && _player2Id != null;
                // A Main Stage battle auto-resolves if a performer never
                // shows (the force-advance backstop), so the waiting copy
                // can promise the crowd they won't be stranded.
                final isMainStage = snap.data?.data()?['mainStage'] != null;
                _noteKind(snap.data?.data());
                // The battle is over: leave the Agora channel (this is what
                // stops the match audio - the leak the live test hit). The
                // winner is the judge panel's call, so there is no ballot -
                // but the crowd can still react (emoji + crowd favourite).
                // Called off (no contest: both players left, someone left in
                // the countdown, a content stop) - it will never complete, so
                // say so instead of "waiting" forever.
                final status = snap.data?.data()?['status'] as String?;
                final cancelled =
                    status == 'abandoned' || status == 'disqualified';
                if ((completed || cancelled) && !_watchStopped) {
                  _watchStopped = true;
                  WidgetsBinding.instance.addPostFrameCallback(
                    (_) => _spectator.stopWatching(),
                  );
                }
                if (cancelled) return const _BattleCancelled();
                // Won by forfeit (the other player left mid-battle): already
                // settled, so there is nothing for the crowd to judge.
                final forfeitWinnerId =
                    snap.data?.data()?['forfeitWinnerId'] as String?;
                if (completed && forfeitWinnerId != null) {
                  return _ForfeitOver(
                    winnerName: forfeitWinnerId == _player1Id
                        ? _player1Name
                        : forfeitWinnerId == _player2Id
                        ? _player2Name
                        : null,
                  );
                }
                if (completed) {
                  final winnerId =
                      snap.data?.data()?['judgeWinnerId'] as String?;
                  // Only a SETTLED result ends the show. A verdict that's
                  // landed but still in its 30s grace keeps the crowd on the
                  // judges' table, watching the panel react.
                  final settled = snap.data?.data()?['voteFinalized'] == true;
                  if (settled && winnerId != null) {
                    // The verdict has landed.
                    final winnerName = winnerId == _player1Id
                        ? _player1Name
                        : winnerId == _player2Id
                        ? _player2Name
                        : null;
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          winnerName == null
                              ? 'The judges have decided.'
                              : '$winnerName takes it.',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(
                                color: context.palette.winner,
                                fontWeight: FontWeight.bold,
                              ),
                        ),
                      ),
                    );
                  }
                  // An everyday battle has no judges' table or panel
                  // verdict - the crowd decides it later in the Vote tab,
                  // once its clip is rendered. Showing the Main Stage
                  // table here failed with "Could not join the judges'
                  // table" the moment the battle ended (seen on a device,
                  // 2026-11-08).
                  if (!isMainStage) {
                    return const _EverydayBattleOver();
                  }
                  if (!haveNames) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  // The debate: cut to the judges' table (votes landing
                  // live), with the crowd's own one-per-battle rating below.
                  return Column(
                    children: [
                      Expanded(
                        child: CrowdJudgesTable(
                          matchId: widget.matchId,
                          playerNames: {
                            _player1Id!: _player1Name,
                            _player2Id!: _player2Name,
                          },
                          playerColors: {
                            _player1Id!: House.gelRed,
                            _player2Id!: House.gelBlue,
                          },
                        ),
                      ),
                      LiveReactionPanel(
                        matchId: widget.matchId,
                        player1Id: _player1Id!,
                        player2Id: _player2Id!,
                        player1Name: _player1Name,
                        player2Name: _player2Name,
                      ),
                    ],
                  );
                }
                // Live: the two video tiles (watch-only).
                return Column(
                  children: [
                    Expanded(
                      child: LiveCheerOverlay(
                        matchId: widget.matchId,
                        child: ValueListenableBuilder<String?>(
                          valueListenable: _spectator.failure,
                          builder: (context, failure, _) {
                            // A rejected or expired token is otherwise
                            // indistinguishable from two players who have
                            // not started - both are a screen that says
                            // "waiting" forever.
                            if (failure != null) {
                              return Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Text(
                                    failure,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Colors.white70,
                                    ),
                                  ),
                                ),
                              );
                            }
                            return ValueListenableBuilder<Set<int>>(
                              valueListenable: _spectator.presentUids,
                              builder: (context, present, _) {
                                // Nobody on camera yet: one reassuring
                                // "getting ready" state rather than two tiles
                                // each reading "waiting" forever.
                                if (present.isEmpty) {
                                  return _BattleWaiting(
                                    isMainStage: isMainStage,
                                  );
                                }
                                final b = _battle;
                                final speaking =
                                    b != null &&
                                        b.status == MsStatus.live &&
                                        b.floor != null
                                    ? b.floor
                                    : null;
                                return Column(
                                  children: [
                                    Expanded(
                                      child: _tile(
                                        1,
                                        _player1Id,
                                        _player1Name,
                                        speaking:
                                            speaking != null &&
                                            speaking == _player1Id,
                                        gold: isMainStage,
                                      ),
                                    ),
                                    WatchStrip(
                                      state: b,
                                      topId: _player1Id,
                                      startsInSeconds: _startsIn,
                                      mainStage: isMainStage,
                                    ),
                                    Expanded(
                                      child: _tile(
                                        2,
                                        _player2Id,
                                        _player2Name,
                                        speaking:
                                            speaking != null &&
                                            speaking == _player2Id,
                                        gold: isMainStage,
                                      ),
                                    ),
                                  ],
                                );
                              },
                            );
                          },
                        ),
                      ),
                    ),
                    if (haveNames)
                      LiveReactionPanel(
                        matchId: widget.matchId,
                        player1Id: _player1Id!,
                        player2Id: _player2Id!,
                        player1Name: _player1Name,
                        player2Name: _player2Name,
                        collapsible: true,
                      ),
                  ],
                );
              },
            ),
    );
  }

  /// What kind of battle this is, shown in the title so watchers (and the
  /// Main Stage judges) know what they are watching.
  String? _kind;
  bool _mainStage = false;
  String? _mode;
  Map<String?, int> _seeds = const {};

  void _noteKind(Map<String, dynamic>? m) {
    if (m == null) return;
    final show = m['mainStageShow'];
    final round = show is Map ? show['round'] as String? : null;
    final seedsRaw = show is Map ? show['seeds'] : null;
    if (seedsRaw is Map && _seeds.isEmpty) {
      _seeds = {
        for (final e in seedsRaw.entries)
          if (e.value is num) e.key as String?: (e.value as num).toInt(),
      };
    }
    final ms = m['mainStage'] != null || m['mode'] == 'tournament';
    final kind = battleKindLabel(m['mode'] as String?, mainStageRound: round);
    if (kind != _kind || ms != _mainStage) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() {
            _kind = kind;
            _mainStage = ms;
            _mode = m['mode'] as String?;
          });
        }
      });
    }
  }

  Widget _tile(
    int playerUid,
    String? playerId,
    String playerName, {
    bool speaking = false,
    bool gold = false,
  }) {
    final glow = speaking
        ? (gold ? const Color(0xFFF4C838) : const Color(0xFFFF2E7E))
        : null;
    // Names sit on the video right beside the strip (2026-11-15, approved
    // mockup A): the top player's at the BOTTOM of their video, the bottom
    // player's at the TOP of theirs, so a long name is never cut off.
    final isTop = playerUid == 1;
    final view =
        _spectator.playerVideo(playerUid) ??
        ColoredBox(
          color: const Color(0xFF111111),
          child: Center(
            child: Text(
              // The other performer is already on camera; this one hasn't
              // connected yet. An honest placeholder, not a black rectangle
              // that reads as a broken app. (The all-empty case is handled by
              // _BattleWaiting before we get here.)
              'Waiting for the other performer…',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white38),
            ),
          ),
        );
    return Stack(
      fit: StackFit.expand,
      children: [
        view,
        // Name + Follow, so the crowd can back a performer they like right
        // from the live battle - the moment a follow is most earned. The
        // tag names who they are watching; the button hides itself for your
        // own battle.
        Positioned(
          left: 8,
          right: 8,
          top: isTop ? null : 8,
          bottom: isTop ? 8 : null,
          child: Align(
            alignment: Alignment.centerLeft,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: _PerformerTag(
                uid: playerId,
                name: playerName,
                glow: glow,
                seed: _seeds[playerId],
              ),
            ),
          ),
        ),
        // Whoever holds the mic glows (pink; gold on the Main Stage), the
        // same cue the players get on their own screens.
        IgnorePointer(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            decoration: BoxDecoration(
              border: Border.all(width: 3, color: glow ?? Colors.transparent),
            ),
          ),
        ),
      ],
    );
  }
}

/// A small overlay over a live performer's tile: their name (tap for their
/// fame page) plus a compact Follow button.
class _PerformerTag extends StatelessWidget {
  const _PerformerTag({
    required this.uid,
    required this.name,
    this.glow,
    this.seed,
  });

  final String? uid;
  final String name;

  /// Lit while this player holds the mic (pink; gold on the Main Stage).
  final Color? glow;

  /// Main Stage rank in the field, shown in gold before the name.
  final int? seed;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            boxShadow: glow == null
                ? null
                : [
                    BoxShadow(
                      color: glow!.withValues(alpha: 0.6),
                      blurRadius: 12,
                    ),
                  ],
          ),
          child: Material(
            color: Colors.black.withValues(alpha: 0.6),
            shape: StadiumBorder(
              side: BorderSide(
                color: glow ?? Colors.white.withValues(alpha: 0.15),
                width: glow == null ? 1 : 1.5,
              ),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: uid == null
                  ? null
                  : () => PerformerProfileScreen.open(
                      context,
                      uid!,
                      username: name,
                    ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (seed != null) ...[
                      Text(
                        '#$seed',
                        style: TextStyle(
                          color: const Color(0xFFF6D66B),
                          fontSize: 13,
                          fontFamily: context.palette.display,
                          fontVariations: const [FontVariation('wght', 900)],
                        ),
                      ),
                      const SizedBox(width: 5),
                    ],
                    Text(
                      name,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (uid != null) ...[
          const SizedBox(width: 6),
          FollowButton(uid: uid!, iconOnly: true),
        ],
      ],
    );
  }
}

/// Shown while nobody is on camera yet - a reassuring "getting the battle
/// ready" state instead of an indefinite spinner. The copy escalates after a
/// longer wait, and for a Main Stage battle it promises the crowd they won't be
/// stranded (the force-advance backstop moves the show on if a performer never
/// shows), so a delay never reads as a dead app.
class _BattleWaiting extends StatefulWidget {
  const _BattleWaiting({required this.isMainStage});

  final bool isMainStage;

  @override
  State<_BattleWaiting> createState() => _BattleWaitingState();
}

class _BattleWaitingState extends State<_BattleWaiting> {
  final int _since = DateTime.now().millisecondsSinceEpoch;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    // Re-render every few seconds so the copy can escalate while we wait.
    _ticker = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final longWait = DateTime.now().millisecondsSinceEpoch - _since > 40000;
    final gold = context.palette.reward;
    final title = longWait
        ? 'Hang tight — almost there'
        : 'Getting the battle ready';
    final sub = longWait
        ? (widget.isMainStage
              ? "The performers are connecting. If someone doesn't show, the "
                    "show moves on automatically — you won't be left waiting."
              : "The performers are connecting. It'll start the moment both are "
                    'on camera.')
        : 'The performers are getting set up — this only takes a moment.';
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: gold.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.mic, color: gold, size: 34),
            ),
            const SizedBox(height: 20),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              sub,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white60, height: 1.4),
            ),
            const SizedBox(height: 22),
            SizedBox(
              width: 160,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  minHeight: 4,
                  backgroundColor: Colors.white12,
                  valueColor: AlwaysStoppedAnimation(gold),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shown to live watchers when the battle was called off (no contest) - it
/// will never finish, so they are not left on "waiting".
class _BattleCancelled extends StatelessWidget {
  const _BattleCancelled();

  @override
  Widget build(BuildContext context) {
    return const _WatchEnded(
      title: 'No contest',
      body:
          'This battle was cancelled before it finished, so nobody wins '
          'and there is nothing to judge.',
    );
  }
}

/// Shown to live watchers when one player left mid-battle and the other took
/// it by forfeit - settled already, no crowd vote.
class _ForfeitOver extends StatelessWidget {
  const _ForfeitOver({this.winnerName});

  final String? winnerName;

  @override
  Widget build(BuildContext context) {
    final w = winnerName;
    return _WatchEnded(
      title: w == null ? 'Won by forfeit' : '$w wins by forfeit',
      body:
          'Their opponent left the battle, so it is settled - there is '
          'no crowd vote on this one.',
    );
  }
}

/// The shared "it's over" card for watchers, with a way out.
class _WatchEnded extends StatelessWidget {
  const _WatchEnded({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              textAlign: TextAlign.center,
              style: text.headlineSmall?.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              body,
              textAlign: TextAlign.center,
              style: text.bodyLarge?.copyWith(color: Colors.white70),
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Done'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shown to live watchers when an everyday (ranked) battle ends. Its result
/// is the crowd's call, made in the Vote tab once the clip is rendered (a few
/// minutes later) - so point there instead of a judges' table that only the
/// Main Stage has.
class _EverydayBattleOver extends StatelessWidget {
  const _EverydayBattleOver();

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              "That's time!",
              style: text.headlineSmall?.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'This one goes to the crowd. It lands in the Judge tab in a few '
              'minutes, once the clip is ready - come back and pick a winner.',
              textAlign: TextAlign.center,
              style: text.bodyLarge?.copyWith(color: Colors.white70),
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Done'),
            ),
          ],
        ),
      ),
    );
  }
}
