import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart'
    show openAppSettings;
import 'package:provider/provider.dart';

import '../../widgets/neon_action_button.dart';
import '../../core/friendly_error.dart';

import '../../core/services/event_window.dart';
import '../../core/services/matchmaking_service.dart';
import '../../core/services/presence.dart';
import '../../core/services/push_notification_service.dart';
import '../practice/solo_practice_screen.dart';
import 'bio_reveal_screen.dart';
import 'improv_match_screen.dart';

/// The "finding you an opponent" step (Build Order step 4's missing half).
///
/// Before this existed, both devices joined a hardcoded "test-channel" -
/// there was no way to be paired with a stranger at all. The actual
/// pairing decision is entirely server-side (functions/matchmaking.js);
/// this screen just drives MatchmakingService and reports progress.
class MatchmakingScreen extends StatefulWidget {
  const MatchmakingScreen({super.key, required this.mode});

  /// 'exhibition' or 'ranked'. Each mode has its own queue, so an
  /// exhibition player is never paired into a rated match.
  final String mode;

  @override
  State<MatchmakingScreen> createState() => _MatchmakingScreenState();
}

class _MatchmakingScreenState extends State<MatchmakingScreen>
    with WidgetsBindingObserver {
  static const _quietHintAfterSeconds = 25;

  final _cancel = Completer<void>();
  final _standDown = Completer<void>();
  final _service = MatchmakingService();

  MatchmakingProgress? _progress;
  String? _error;
  bool _leaving = false;

  // PUSH REACHABILITY (2026-12-17). Past 90s the screen used to promise
  // "we will let you know - you can close the app" to everyone, but the
  // server only keeps a long wait as a standing challenge when it can push
  // the player (standingChallenge.js canNotify); anyone else is dropped
  // once the app stops polling. So the promise is made only when the OS
  // allows notifications AND the server has a token for this entry.
  AuthorizationStatus? _osPush;

  bool get _pushable {
    final os = _osPush;
    final osOk = os == AuthorizationStatus.authorized ||
        os == AuthorizationStatus.provisional;
    return osOk && (_progress?.canNotify ?? true);
  }

  Future<void> _checkPush() async {
    try {
      final s = await FirebaseMessaging.instance.getNotificationSettings();
      if (!mounted) return;
      setState(() => _osPush = s.authorizationStatus);
    } catch (_) {
      // Unknown = not promised; the "keep the app open" copy is the safe one.
    }
  }

  /// Back from Settings (or the OS prompt): if notifications are now on,
  /// save this device's token so the server's next poll can mark the entry
  /// as wakeable (matchmaking.js refreshCanNotify).
  Future<void> _recheckAndRegister() async {
    await _checkPush();
    if (!mounted) return;
    if (_osPush == AuthorizationStatus.authorized ||
        _osPush == AuthorizationStatus.provisional) {
      await context.read<PushNotificationService>().register();
    }
  }

  Future<void> _turnOnNotifications() async {
    final os = _osPush;
    if (os == AuthorizationStatus.notDetermined ||
        os == AuthorizationStatus.authorized ||
        os == AuthorizationStatus.provisional) {
      // Never asked (they tapped "Not now" on the explainer): the OS prompt
      // can still be shown in-app. Already allowed but no token on file:
      // registering saves it, and the next poll picks it up.
      await context.read<PushNotificationService>().register();
      await _checkPush();
    } else {
      // Already answered "Don't Allow" - only Settings can change it.
      await openAppSettings();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _recheckAndRegister();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkPush();
    _search();
  }

  Future<void> _search() async {
    try {
      final pairing = await _service.findMatch(
        mode: widget.mode,
        cancel: _cancel.future,
        standDown: _standDown.future,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      if (!mounted || pairing == null) return;
      // pushReplacement so Back from the match returns Home rather than
      // dropping the player into a search for another opponent.
      //
      // IMPROV skips the bio reveal entirely - there's no opponent ammo to
      // study (you riff a prompt), and the prompts are revealed in-match. It
      // goes straight to its own performance screen.
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => pairing.mode == 'improv'
              ? ImprovMatchScreen(pairing: pairing)
              : BioRevealScreen(pairing: pairing),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = _friendlyError(e));
    }
  }

  String _friendlyError(Object e) {
    if (e is SearchMovedException) return e.toString();
    // The server's own refusal messages are written for a player and
    // say WHICH rule was hit, so friendlyError keeps them. What it drops
    // is the raw exception, which used to be appended here in full.
    return friendlyError(e, doing: 'finding a match');
  }

  void _onCancel() {
    if (_leaving) return;
    setState(() => _leaving = true);
    if (!_cancel.isCompleted) _cancel.complete();
    Navigator.of(context).pop();
  }

  @override
  void dispose() {
    // A back gesture must not throw away a standing challenge. Once the
    // search has been running long enough to have become one, leaving the
    // screen stands down - keeping the entry - rather than cancelling,
    // which would delete the very thing that makes off-peak queueing work.
    // Below that threshold there is no challenge yet, so leaving really
    // does mean giving up, and the queue entry should go with it.
    // Only a player the server can push ever becomes standing; anyone
    // else leaving really is giving up, so their entry goes with them
    // rather than lingering as an unanswerable "waiting" one.
    final becameStanding =
        (_progress?.waited ?? Duration.zero) >= _standingAfter && _pushable;
    if (becameStanding && !_standDown.isCompleted) {
      _standDown.complete();
    }
    // findMatch's own finally block leaves the queue when this completes -
    // important on a back-gesture exit, which doesn't go through _onCancel.
    if (!_cancel.isCompleted) _cancel.complete();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        // Mode-neutral: this is the "searching" screen, and with practice
        // collapsed into solo it is reached for real battles. "Ranked" is
        // de-emphasised in the UI now, so the title says what is happening.
        title: const Text('Finding an Opponent'),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: _error != null ? _buildErrorUi() : _buildSearchingUi(),
        ),
      ),
    );
  }

  Widget _buildErrorUi() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.error_outline, size: 48),
        const SizedBox(height: 16),
        Text(_error!, textAlign: TextAlign.center),
        const SizedBox(height: 24),
        NeonActionButton(
          label: 'Back to home',
          icon: Icons.home_rounded,
          compact: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  /// When a search stops being a wait and becomes a standing challenge.
  /// Mirrors STANDING_AFTER_MS in functions/standingChallenge.js - if the
  /// two drift, the screen promises something the backend hasn't done yet.
  static const _standingAfter = Duration(seconds: 90);

  Widget _buildSearchingUi() {
    final waited = _progress?.waited ?? Duration.zero;
    final band = _progress?.tierBand ?? 0;
    if (waited >= _standingAfter) {
      return _pushable ? _buildStandingUi() : _buildKeepOpenUi();
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 8),
        const CircularProgressIndicator(),
        const SizedBox(height: 32),
        Text(
          'Finding you an opponent...',
          style: Theme.of(context).textTheme.titleLarge,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        Text(_waitLabel(waited), style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: 16),
        // The server widens the acceptable tier gap the longer someone
        // waits (CLAUDE.md's matchmaking fallback decision), so say so
        // rather than leaving a silent spinner during a quiet period.
        Text(
          _searchRangeLabel(band),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        // Confirms the reward landed, for the small number of people who
        // earned one. Deliberately NOT shown to everyone else as a nudge
        // to go and judge: this screen already carries the quiet-queue
        // hint pointing at the daily window, and two competing calls to
        // action in front of somebody who is waiting to battle is one
        // too many.
        if (_progress?.hasJudgePriority ?? false) ...[
          const SizedBox(height: 12),
          Text(
            'You voted today, so you are ahead of anyone who just queued.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        // The highest-conversion place in the whole app to mention the
        // daily window: someone staring at a spinner during a quiet hour
        // has just discovered the problem the window exists to solve, and
        // is more receptive to "come back at 6" than they will ever be
        // again. Turns a matchmaking failure into a scheduling nudge.
        //
        // Held back for the first stretch of the wait - a pairing that
        // arrives in ten seconds shouldn't be preceded by an apology.
        if (waited.inSeconds >= _quietHintAfterSeconds) ...[
          const SizedBox(height: 24),
          const _QuietQueueHint(),
        ],
        const SizedBox(height: 40),
        OutlinedButton(
          onPressed: _leaving ? null : _onCancel,
          child: const Text('Cancel'),
        ),
      ],
    );
  }

  /// Once the search has become a standing challenge, staring at a spinner
  /// is exactly the wrong thing to ask for.
  ///
  /// The point of a standing challenge is that it outlives the app being
  /// closed - so this screen stops implying you have to wait, and offers
  /// leaving instead. The queue entry stays behind either way; the only
  /// difference between the two buttons is whether it survives.
  Widget _buildStandingUi() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.outbound_outlined, size: 48),
        const SizedBox(height: 20),
        Text(
          'Your challenge is out there',
          style: Theme.of(context).textTheme.titleLarge,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        const Text(
          'Nobody is around right now, so we left your challenge in the '
          'queue. The next person who goes looking gets matched with you, '
          'and we will let you know - you can close the app.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        Text(
          'It stays up for a few hours.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 32),
        NeonActionButton(
          label: 'Done - notify me',
          icon: Icons.notifications_active_rounded,
          compact: true,
          // Leaves the SCREEN, not the queue - the entry is the challenge.
          onPressed: _leaving
              ? null
              : () {
                  if (!_standDown.isCompleted) _standDown.complete();
                  Navigator.of(context).pop();
                },
        ),
        const SizedBox(height: 8),
        // The best moment in the app to offer this: they have just been
        // told nobody is around and that leaving is safe, so the honest
        // alternative to waiting is rehearsing. Stands the challenge down
        // exactly like the button above - it leaves the screen, never the
        // queue, so a real opponent can still take it up while they warm
        // up.
        TextButton(
          onPressed: _leaving
              ? null
              : () {
                  if (!_standDown.isCompleted) _standDown.complete();
                  Navigator.of(context).pushReplacement(
                    MaterialPageRoute(
                      builder: (_) => const SoloPracticeScreen(),
                    ),
                  );
                },
          child: const Text('Warm up while you wait'),
        ),
        TextButton(
          onPressed: _leaving ? null : _onCancel,
          child: const Text('Cancel my challenge'),
        ),
      ],
    );
  }

  /// Past 90s for someone the server cannot push: their wait does NOT become
  /// a standing challenge (nothing could wake them when it is taken up), so
  /// it only lasts while the app is open. Say so, and offer the fix.
  Widget _buildKeepOpenUi() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const CircularProgressIndicator(),
        const SizedBox(height: 28),
        Text(
          'Still looking...',
          style: Theme.of(context).textTheme.titleLarge,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        const Text(
          "Nobody is around right now. Keep the app open - you'll need "
          'notifications on to be pinged when someone takes up your '
          'challenge.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 32),
        NeonActionButton(
          label: 'Turn on notifications',
          icon: Icons.notifications_active_rounded,
          compact: true,
          onPressed: _leaving ? null : _turnOnNotifications,
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: _leaving ? null : _onCancel,
          child: const Text('Cancel'),
        ),
      ],
    );
  }

  /// The server's tier band keeps counting up with wait time and has no
  /// ceiling, so past the width of the ladder it stops meaning anything -
  /// seen live reading "widening the search (17 tiers either way)" when
  /// there are only ten ranks. Cap the reported range at the ladder and
  /// say plainly that it's now searching everyone.
  static const _ladderSize = 10;

  String _searchRangeLabel(int band) {
    if (band == 0) return 'Searching for an opponent around your skill level.';
    if (band >= _ladderSize) {
      return 'Still looking - searching across all skill levels now.';
    }
    return 'Nobody around your skill level yet - widening the search.';
  }

  String _waitLabel(Duration waited) {
    final seconds = waited.inSeconds;
    if (seconds < 60) return 'Searching for ${seconds}s';
    final minutes = waited.inMinutes;
    return 'Searching for ${minutes}m ${seconds % 60}s';
  }
}

/// Shown once a wait has gone on long enough to feel quiet: tells the
/// player when the app is actually busy, and how many people are here now.
///
/// Two states, both honest. If people ARE online it says so, because a real
/// number reframes the wait as bad luck rather than as an empty app. If
/// nobody is, it points at the window instead - which is the true and
/// useful answer, and far better than leaving someone to conclude on their
/// own that nothing here works.
class _QuietQueueHint extends StatelessWidget {
  const _QuietQueueHint();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('config')
          .doc('eventWindow')
          .snapshots(),
      builder: (context, configSnap) {
        if (configSnap.hasError) return const SizedBox.shrink();
        final config = EventWindowConfig.fromMap(configSnap.data?.data());
        if (!config.enabled) return const SizedBox.shrink();

        final now = DateTime.now().toUtc();
        final window = currentOrNextWindow(now, config);
        // During the window there is nothing useful to promise - they are
        // already at the busiest moment of the day.
        if (window.contains(now)) return const SizedBox.shrink();

        return StreamBuilder<OnlineCount?>(
          stream: onlineCountStream(),
          builder: (context, countSnap) {
            final count = countSnap.data;
            final others = (count != null && count.isFresh)
                // Discount the caller, who is in the queue being counted.
                ? (count.total - 1).clamp(0, 1 << 30)
                : null;

            return Card(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  children: [
                    Text(
                      others != null && others > 0
                          ? 'A few people are around - hang tight'
                          : 'It\'s quiet right now',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${config.name} is the busiest hour of the day - '
                      '6pm-7pm Pacific.',
                      style: Theme.of(context).textTheme.bodySmall,
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}
