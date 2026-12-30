import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import '../../core/countries.dart';

import '../../widgets/neon_action_button.dart';
import '../../core/services/matchmaking_service.dart';
import '../../widgets/belt_flair.dart';
import '../../widgets/looping_video.dart';
import '../../widgets/photo_viewer.dart';
import '../../widgets/match/loadout_panel.dart';
import '../onboarding/battle_rules_screen.dart';
import 'match_screen.dart';
import 'matchmaking_screen.dart';
import '../../widgets/neon_dialog.dart';
import '../../widgets/report_block_menu.dart';
import '../../core/friendly_error.dart';

/// Pre-match bio reveal (CLAUDE.md's "Pre-match bio reveal" decision).
///
/// Shown once matchmaking has paired two players, before the video call
/// starts. The point is ammo: without it a roaster is improvising about a
/// total stranger with nothing but their appearance to work with, which is
/// both harder and pushes the material somewhere the profile system was
/// deliberately designed to steer away from.
///
/// Ends after [_revealSeconds] OR as soon as both players tap Ready,
/// whichever comes first. Either player may decline the pairing here
/// instead, spending one of their limited daily skips.
///
/// Deliberately NOT shown during the match itself - CLAUDE.md keeps the
/// full bio pre-match only, to keep the video UI clean and to test what
/// the roaster actually remembered.
///
/// The reveal length comes from live configuration (CLAUDE.md's
/// config/matchSettings `bioRevealSeconds`), resolved server-side at
/// pairing time and carried on the pairing, so both players count down
/// together and the value can be retuned without a new app release.
class BioRevealScreen extends StatefulWidget {
  const BioRevealScreen({super.key, required this.pairing});

  final MatchPairing pairing;

  @override
  State<BioRevealScreen> createState() => _BioRevealScreenState();
}

class _BioRevealScreenState extends State<BioRevealScreen> {
  int get _revealSeconds => widget.pairing.settings.bioRevealSeconds;

  final _service = MatchmakingService();

  Map<String, dynamic>? _opponent;
  String? _loadError;
  late int _secondsLeft = _revealSeconds;
  int? _skipsLeft;

  /// How many of today's allowance judging paid for. Shown only when
  /// non-zero, since for most players there is nothing to explain.
  int _skipsEarned = 0;
  bool _iAmReady = false;
  bool _bothReady = false;

  /// True once the opponent has tapped Ready, so we can tell the player
  /// "they're ready, waiting on you" rather than leaving them guessing
  /// whether anyone is on the other end.
  bool _opponentReady = false;
  bool _busy = false;
  bool _navigated = false;
  String? _endedReason;

  Timer? _ticker;
  Timer? _heartbeat;
  Timer? _readyCheck;
  Timer? _readyArm;
  bool _readyArmed = false;
  bool _opponentGone = false;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _matchSub;

  /// How long without a sign of the opponent before offering a way out.
  /// Must stay comfortably under the server's threshold so the button
  /// never appears before the server would honour it.
  static const _opponentStaleAfter = Duration(seconds: 75);

  @override
  void initState() {
    super.initState();
    _loadOpponent();
    _loadSkips();
    _watchMatch();
    _startTicker();
    _startHeartbeat();
    // Ignore taps for a moment after the screen appears. When the opponent
    // is already waiting, pairing is instant and this screen lands right
    // where "Find an Opponent" was - a second tap on that button became an
    // accidental "I'm Ready" before the player had seen who they were facing
    // (seen on a device, 2026-11-08).
    _readyArm = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _readyArmed = true);
    });
  }

  /// Says "still here" without saying "ready".
  ///
  /// The reveal ends the moment both players tap Ready, so its maximum
  /// only ever matters when one of them doesn't - which means a long
  /// window's real cost is being held by somebody who walked away. Ready
  /// alone can't tell that apart from someone thinking hard about their
  /// material, and throwing the latter out would collapse a ten-minute
  /// window back to seconds.
  void _startHeartbeat() {
    _service.sendPresence(widget.pairing.matchId);
    _heartbeat = Timer.periodic(const Duration(seconds: 20), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      _service.sendPresence(widget.pairing.matchId);
    });
  }

  Future<void> _loadOpponent() async {
    try {
      final snap = await FirebaseFirestore.instance
          .collection('users')
          .doc(widget.pairing.opponentId)
          .get();
      if (!mounted) return;
      setState(() => _opponent = snap.data());
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadError = "Couldn't load your opponent's profile.");
    }
  }

  Future<void> _loadSkips() async {
    try {
      final allowance = await _service.skipsRemaining();
      if (mounted) {
        setState(() {
          _skipsLeft = allowance.remaining;
          _skipsEarned = allowance.earned;
        });
      }
    } catch (_) {
      // Non-fatal: the button just won't show a count. Skipping itself is
      // still enforced server-side.
    }
  }

  /// Both sides watch the match document: it's how each learns the other
  /// tapped Ready, and how the player who DIDN'T skip finds out that the
  /// pairing was declined.
  void _watchMatch() {
    _matchSub = FirebaseFirestore.instance
        .collection('matches')
        .doc(widget.pairing.matchId)
        .snapshots()
        .listen(
          (snap) {
            final data = snap.data();
            if (data == null || !mounted) return;
            _onMatchState(data);
          },
          onError: (Object e) {
            // A blocked listener used to mean waiting forever on "Waiting for
            // opponent" even after BOTH had tapped Ready (seen on a device,
            // 2026-11-08). Poll the server instead; it reports readiness too.
            debugPrint('bio reveal match listener failed: $e');
            _startReadyCheck();
          },
        );
  }

  /// Server answers from setMatchReady ({status, ready, lastSeenAt}),
  /// mapped onto the match-document shape the listener sees.
  void _applyServerAnswer(Map<String, dynamic>? r) {
    if (r == null || !mounted) return;
    final status = r['status'];
    if (status is! String) return;
    if (status != 'pending') {
      // Only ends things when the server is sure; the skip reason is not in
      // this answer, so a requeue still relies on the listener.
      return;
    }
    _onMatchState({
      'status': status,
      'readyPlayerIds': r['ready'] ?? const [],
      if (r['lastSeenAt'] != null) 'lastSeenAt': r['lastSeenAt'],
    });
  }

  /// Once I'm ready and waiting, check the server every few seconds so the
  /// battle starts even if the live listener isn't delivering. Stops the
  /// moment we leave this screen. Bounded by the reveal timer.
  void _startReadyCheck() {
    if (_readyCheck != null) return;
    _readyCheck = Timer.periodic(const Duration(seconds: 3), (t) async {
      if (!mounted || _navigated || _endedReason != null) {
        t.cancel();
        return;
      }
      _applyServerAnswer(await _service.sendPresence(widget.pairing.matchId));
    });
  }

  void _onMatchState(Map<String, dynamic> data) {
    {
      if (data['status'] != 'pending') {
        final skippedBy = data['skippedByUserId'] as String?;
        if (skippedBy == widget.pairing.opponentId) {
          // Put them straight back in the queue rather than dumping them
          // on Home. Being declined is already a small rejection; making
          // the player re-navigate the whole consent and camera-check flow
          // to try again compounds it for no reason, and they passed those
          // checks moments ago.
          _requeue();
        } else if (widget.pairing.mode != 'friend' && skippedBy == null) {
          // (skippedBy set here = WE skipped; _onSkip shows its own message.)
          // RANKED: the opponent backed out some other way (Back, Leave,
          // closed the app). Same answer as a skip - straight back into the
          // queue. If WE were the one who left, we already navigated away
          // and _requeue is a no-op.
          _requeue('Your opponent left. Finding someone else...');
        } else {
          // Friend battles have no queue to fall back into, so the honest
          // next step is to challenge them again rather than "find someone
          // else".
          _endMatch(
            widget.pairing.mode == 'friend'
                ? 'That battle ended before it started. '
                      'Challenge them again any time.'
                : 'This match ended before it started.',
          );
        }
        return;
      }

      final ready =
          (data['readyPlayerIds'] as List?)?.cast<String>() ?? const [];
      // A FRIEND battle already under way (rejoining from Home after a drop):
      // straight back in, wherever the clock is - no second reveal.
      final friendUnderway =
          widget.pairing.mode == 'friend' && data['battleStartedAt'] != null;
      if ((ready.length >= 2 || friendUnderway) && !_bothReady) {
        setState(() => _bothReady = true);
        _goToMatch();
        return;
      }

      // Surface a way out once the opponent has stopped signalling. The
      // server decides whether a release is actually allowed; this only
      // decides when to offer it, and errs on the late side so the button
      // never appears before the server would honour it.
      final seen = data['lastSeenAt'] as Map<String, dynamic>?;
      final theirLastSeen = (seen?[widget.pairing.opponentId] as num?)?.toInt();
      final opponentReady = ready.contains(widget.pairing.opponentId);
      if (opponentReady != _opponentReady) {
        setState(() => _opponentReady = opponentReady);
      }
      final referenceMs =
          theirLastSeen ??
          (data['createdAt'] as Timestamp?)?.millisecondsSinceEpoch;
      final gone =
          !opponentReady &&
          referenceMs != null &&
          DateTime.now().millisecondsSinceEpoch - referenceMs >
              _opponentStaleAfter.inMilliseconds;
      if (gone != _opponentGone) setState(() => _opponentGone = gone);
    }
  }

  Future<void> _leaveUnresponsive() async {
    if (_busy) return;
    setState(() => _busy = true);
    final released = await _service.releaseUnresponsive(widget.pairing.matchId);
    if (!mounted) return;
    setState(() => _busy = false);
    if (released) {
      if (widget.pairing.mode == 'friend') {
        // No queue to return to for a friend battle - leaving just ends it.
        // Drop to Home rather than a friend queue that does not exist.
        _leaveToHome();
      } else {
        // Straight back to searching rather than out to Home: they did
        // nothing wrong and passed consent and the camera check moments ago.
        _requeue();
      }
    } else {
      setState(() => _opponentGone = false);
    }
  }

  /// Friend battles have no queue, so an opponent who vanished just means the
  /// battle is off - go Home rather than to a queue that does not exist.
  void _leaveToHome() {
    if (_endedReason != null) return;
    // A previous leave that never actually left (see _stillShowing) must not
    // lock the screen: only bail if we are genuinely gone.
    if (_navigated && !_stillShowing) return;
    _navigated = true;
    _ticker?.cancel();
    _matchSub?.cancel();
    final nav = Navigator.of(context);
    try {
      nav.popUntil((r) => r.isFirst);
    } catch (e) {
      debugPrint('bio reveal leave failed: $e');
    }
    // SAFETY NET (Moto, 2026-11-10): after Leave the match was cancelled on
    // the server but this screen stayed up, frozen, with the X and Back dead -
    // every exit path returned early on `_navigated`. If we are somehow still
    // the top screen a frame later, pop just this route.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_stillShowing) return;
      try {
        nav.pop();
      } catch (e) {
        debugPrint('bio reveal fallback pop failed: $e');
        setState(() {
          _navigated = false;
          _endedReason = 'This match ended before it started.';
        });
      }
    });
  }

  /// Whether this screen is still the one the player is looking at.
  bool get _stillShowing =>
      mounted && (ModalRoute.of(context)?.isCurrent ?? false);

  void _startTicker() {
    _ticker = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_secondsLeft <= 1) {
        timer.cancel();
        setState(() => _secondsLeft = 0);
        // Time's up - the match starts whether or not both tapped Ready,
        // per "up to 1 minute OR until both players tap ready".
        _goToMatch();
        return;
      }
      setState(() => _secondsLeft -= 1);
    });
  }

  /// Readying up ends the reveal early (once both are ready), forgoing the
  /// rest of the study time. There is no confirmation step - the button says
  /// exactly what it does and a second "are you sure?" popup just reads as the
  /// app not trusting the tap (developer's call, 2026-10-07).
  Future<void> _onReady() async {
    if (_busy || _iAmReady) return;
    setState(() {
      _busy = true;
      _iAmReady = true;
    });
    try {
      _applyServerAnswer(await _service.setReady(widget.pairing.matchId));
      _startReadyCheck();
    } catch (e) {
      // Not fatal: the timer still starts the match, and the opponent's
      // own timer will too. Undo the local flag so they can retry.
      if (mounted) setState(() => _iAmReady = false);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _onSkip() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final remaining = await _service.skipMatch(widget.pairing.matchId);
      if (!mounted) return;
      setState(() => _skipsLeft = remaining);
      _endMatch(
        'Match skipped. $remaining ${remaining == 1 ? 'skip' : 'skips'} left today.',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      final exhausted = e.toString().contains('skips');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            exhausted
                ? "You've used all of today's skips."
                : friendlyError(e, fallback: "Couldn't skip this match."),
          ),
        ),
      );
    }
  }

  void _goToMatch() {
    if (_navigated || _endedReason != null) return;
    _navigated = true;
    _ticker?.cancel();
    _matchSub?.cancel();
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => MatchScreen(pairing: widget.pairing)),
    );
  }

  void _endMatch(String reason) {
    if (_endedReason != null) return;
    // Normally a navigation already happened; but if it never took effect and
    // we are still on screen, show the ended state so Back/X work.
    if (_navigated && !_stillShowing) return;
    _navigated = false;
    _ticker?.cancel();
    setState(() => _endedReason = reason);
  }

  /// Sends the player back into matchmaking for the same mode after their
  /// opponent declined, replacing this screen so Back still returns Home
  /// rather than to a dead pairing.
  void _requeue([
    String message = 'Your opponent passed. Finding someone else...',
  ]) {
    if (_navigated || _endedReason != null) return;
    _navigated = true;
    _ticker?.cancel();
    _matchSub?.cancel();
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => MatchmakingScreen(mode: widget.pairing.mode),
      ),
    );
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _heartbeat?.cancel();
    _readyCheck?.cancel();
    _readyArm?.cancel();
    _matchSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Once the match has ended there's nothing to cancel - let it pop freely.
    final canLeaveFreely = _endedReason != null;
    return PopScope(
      canPop: canLeaveFreely,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmCancel();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Your Opponent'),
          automaticallyImplyLeading: canLeaveFreely,
          // A visible way out even after you've readied up and are waiting on a
          // slow/broken opponent - otherwise this screen is a trap (no back,
          // and the "opponent gone" escape only appears after 75s).
          leading: canLeaveFreely
              ? null
              : IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: 'Leave match',
                  onPressed: _confirmCancel,
                ),
          // Report / block before the battle (Apple 1.2). Blocking here
          // cancels this pairing (pre-battle, so no penalty) and goes Home.
          actions: [
            if (BattleRulesScreen.modes.contains(widget.pairing.mode))
              IconButton(
                tooltip: 'Rules',
                icon: const Icon(Icons.menu_book_outlined),
                onPressed: () =>
                    BattleRulesScreen.open(context, widget.pairing.mode),
              ),
            ReportBlockButton(
              people: [
                (
                  uid: widget.pairing.opponentId,
                  name: _opponent?['username'] as String? ?? 'your opponent',
                ),
              ],
              matchId: widget.pairing.matchId,
              onBlocked: (_) {
                if (!mounted || _endedReason != null) return;
                unawaited(_service.cancelPendingMatch(widget.pairing.matchId));
                _leaveToHome();
              },
            ),
          ],
        ),
        body: _endedReason != null ? _buildEndedUi() : _buildRevealUi(),
      ),
    );
  }

  /// Confirm, then cancel this pre-battle match (no-contest) and go Home.
  /// Safe in any state here - the battle hasn't started, so no penalty - and
  /// it ends the match for BOTH players so the opponent isn't left waiting.
  Future<void> _confirmCancel() async {
    if (_endedReason != null) return;
    if (_navigated) {
      // Already left once but still showing - just leave, no second question.
      if (_stillShowing) _leaveToHome();
      return;
    }
    final leave = await showDialog<bool>(
      context: context,
      builder: (ctx) => NeonDialog(
        title: const Text('Leave this match?'),
        content: const Text(
          "The battle hasn't started, so there's no penalty - this just "
          'cancels the match for both of you.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Stay'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Leave'),
          ),
        ],
      ),
    );
    if (leave == true && mounted) {
      unawaited(_service.cancelPendingMatch(widget.pairing.matchId));
      _leaveToHome();
    }
  }

  Widget _buildEndedUi() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.person_off_outlined, size: 48),
            const SizedBox(height: 16),
            Text(_endedReason!, textAlign: TextAlign.center),
            const SizedBox(height: 24),
            // Land on Home, not whatever stale screen pushed this one. A
            // single pop() returned to the dead PreMatchScreen/challenge
            // route the player came through, which is the "I can only press
            // Back and it goes nowhere useful" dead end.
            NeonActionButton(
              label: 'Back to home',
              icon: Icons.home_rounded,
              compact: true,
              onPressed: () => Navigator.of(context).popUntil((r) => r.isFirst),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRevealUi() {
    final profile = (_opponent?['profile'] as Map?)?.cast<String, dynamic>();
    final username = _opponent?['username'] as String? ?? 'Your opponent';
    final photos = profile?['photoUrls'];
    final facePhoto =
        (profile?['facePhotoUrl'] as String?) ??
        (photos is List && photos.isNotEmpty ? photos.first as String? : null);

    return Column(
      children: [
        _buildTimerBar(),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Who you're facing: the opponent's selfie. Tap to see it
                // bigger and clearer (a 96px circle hides a lot of detail
                // you might want for ammo).
                if (facePhoto != null && facePhoto.isNotEmpty) ...[
                  Center(
                    child: GestureDetector(
                      onTap: () => showPhotoViewer(context, facePhoto),
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          ClipOval(
                            child: Image.network(
                              facePhoto,
                              width: 96,
                              height: 96,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) =>
                                  const SizedBox.shrink(),
                            ),
                          ),
                          // Small cue that the photo opens larger on tap.
                          Positioned(
                            right: -2,
                            bottom: -2,
                            child: Container(
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                color: Colors.black54,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white24,
                                  width: 1,
                                ),
                              ),
                              child: const Icon(
                                Icons.zoom_in,
                                size: 14,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                // Shrinks a long, space-less username instead of breaking
                // it mid-word.
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    username,
                    maxLines: 1,
                    softWrap: false,
                    style: Theme.of(context).textTheme.headlineMedium,
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Here\'s your ammo. Use it.',
                  style: Theme.of(context).textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
                // If your opponent holds The Belt, you're facing the champion -
                // shown because the belt is public (unlike hidden rank). Renders
                // nothing otherwise.
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Center(
                    child: BeltFlair(uid: widget.pairing.opponentId),
                  ),
                ),
                const SizedBox(height: 20),
                if (_loadError != null)
                  Text(_loadError!, textAlign: TextAlign.center)
                else if (_opponent == null)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: CircularProgressIndicator(),
                    ),
                  )
                else
                  ..._buildProfileFields(profile),
                // Pre-match loadout: bring power-ups to throw the opponent off.
                // Self-hides when abilities are switched off in config (the
                // default today) - safe to always mount.
                LoadoutPanel(matchId: widget.pairing.matchId),
              ],
            ),
          ),
        ),
        _buildActions(),
      ],
    );
  }

  List<Widget> _buildProfileFields(Map<String, dynamic>? profile) {
    // Rank/rating is deliberately absent - CLAUDE.md keeps it out of the
    // bio reveal so the focus stays on comedy material rather than
    // skill intimidation or sandbagging psychology.
    // The structured questions were cut (2026-10-17) - the intro video is the
    // real ammo. All that is left is City & State (shown here, to the matched
    // opponent only - never on the public study profile) and the volunteered
    // "about me" below.
    const fields = <String, String>{'name': 'Name', 'hometown': 'City & State'};

    final rows = <Widget>[];

    // The intro video is the primary ammo now, so it leads - rewatchable on
    // a loop, sound ON (they are talking, and that is the point). Sits above
    // the text fields, which are secondary detail.
    final introUrl = profile?['introVideoUrl'] as String?;
    if (introUrl != null && introUrl.trim().isNotEmpty) {
      rows.add(
        Row(
          children: [
            const Icon(Icons.videocam_outlined, size: 18),
            const SizedBox(width: 6),
            Text('Their intro', style: Theme.of(context).textTheme.labelLarge),
          ],
        ),
      );
      rows.add(const SizedBox(height: 8));
      rows.add(
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 340),
          child: Align(
            child: LoopingVideo(
              url: introUrl,
              onExpand: () => showVideoViewer(context, introUrl),
            ),
          ),
        ),
      );
      rows.add(const SizedBox(height: 16));
    }

    for (final entry in fields.entries) {
      final value = profile?[entry.key] as String?;
      if (value == null || value.trim().isEmpty) continue;
      rows.add(_BioRow(label: entry.value, value: value));
    }
    final country = countryName(profile?['country'] as String?);
    if (country != null) rows.add(_BioRow(label: 'Country', value: country));

    final ammo = profile?['ammoText'] as String?;
    if (ammo != null && ammo.trim().isNotEmpty) {
      rows.add(const SizedBox(height: 12));
      rows.add(
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.person_outline_rounded, size: 18),
                    const SizedBox(width: 6),
                    Text(
                      'About them',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(ammo),
              ],
            ),
          ),
        ),
      );
    }

    if (rows.isEmpty) {
      return [
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 32),
          child: Text(
            'This one left their profile blank. You\'re on your own.',
            textAlign: TextAlign.center,
          ),
        ),
      ];
    }
    return rows;
  }

  Widget _buildTimerBar() {
    // Guarded because bioRevealSeconds is live-configurable and 0 is a
    // legitimate value (skip the reveal entirely) - dividing by it would
    // hand LinearProgressIndicator a NaN.
    final fraction = _revealSeconds > 0
        ? (_secondsLeft / _revealSeconds).clamp(0.0, 1.0)
        : 0.0;
    return Column(
      children: [
        LinearProgressIndicator(value: fraction, minHeight: 4),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            _iAmReady && !_bothReady
                ? 'Waiting for your opponent... ${_secondsLeft}s'
                : _opponentReady && !_iAmReady
                ? 'Your opponent is ready - tap when you are'
                : 'Match starts in ${_secondsLeft}s',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              fontWeight: _opponentReady && !_iAmReady ? FontWeight.bold : null,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildActions() {
    final skipsLeft = _skipsLeft;
    return Padding(
      // Bottom inset clears the system gesture bar (real-S22 occlusion fix,
      // 2026-09-01) so "I'm Ready" / skip / decline are never under it.
      padding: EdgeInsets.fromLTRB(
        16,
        8,
        16,
        16 + MediaQuery.of(context).padding.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          NeonActionButton(
            label: _iAmReady ? 'Waiting for opponent' : "I'm ready",
            icon: _iAmReady
                ? Icons.hourglass_top_rounded
                : null,
            onPressed: (_busy || _iAmReady || !_readyArmed) ? null : _onReady,
          ),
          // Only ever offered once the opponent has genuinely gone quiet,
          // and it costs no skip - they declined nobody, they were stood up.
          if (_opponentGone) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _busy ? null : _leaveUnresponsive,
              icon: const Icon(Icons.person_off_outlined),
              // "find someone else" is nonsense for a friend battle - there is
              // no queue, and the person who stepped away may be rejoining.
              label: Text(
                widget.pairing.mode == 'friend'
                    ? 'Opponent stepped away - leave'
                    : 'Opponent left - find someone else',
              ),
            ),
          ],
          const SizedBox(height: 8),
          // A friend battle cannot be skipped, and offering it would be
          // nonsense: you chose this person by name and they said yes.
          // The skip allowance exists to escape a stranger the matchmaker
          // picked, and there is no queue here to be returned to.
          if (widget.pairing.mode == 'friend')
            Text(
              // Only the challenger (player1 / agoraUid 1) actually
              // challenged - telling the acceptor "you challenged them" is
              // simply wrong, and it showed on BOTH phones before. Both
              // outcomes are identical (leaving cancels); only the
              // attribution differs.
              widget.pairing.agoraUid == 2
                  ? 'Leaving now just cancels the battle.'
                  : 'You challenged them. Leaving now just cancels the battle.',
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
            )
          // No skipping in tournament play (developer's call, 2026-10-07):
          // a Main Stage opponent is the one you were drawn against, and
          // dodging them would break the format. The only way out is the
          // opponent-gone escape above, which the forfeit sweep backs up.
          else if (widget.pairing.mode == 'tournament')
            const SizedBox.shrink()
          else if (skipsLeft == null || skipsLeft > 0)
            TextButton(
              onPressed: _busy ? null : _onSkip,
              child: Text(
                skipsLeft == null
                    ? 'Skip this opponent'
                    // Judging is named only when it actually paid for
                    // something. For most players the count is just the
                    // base allowance, and an unexplained mention of
                    // judging would be noise.
                    : _skipsEarned > 0
                    ? 'Skip this opponent ($skipsLeft left today, '
                          '$_skipsEarned from voting)'
                    : 'Skip this opponent ($skipsLeft left today)',
              ),
            )
          else
            Text(
              'No skips left today.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
    );
  }
}

class _BioRow extends StatelessWidget {
  const _BioRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.labelMedium),
          const SizedBox(height: 2),
          Text(value, style: Theme.of(context).textTheme.bodyLarge),
        ],
      ),
    );
  }
}
