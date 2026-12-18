import '../../widgets/big_back_button.dart';
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../core/friendly_error.dart';
import '../../widgets/empty_state.dart';

import '../../core/services/clip_cache.dart';
import '../../core/services/watch_feed_service.dart';
import '../../widgets/turnstile_challenge.dart';
import '../tournament/live_viewer_screen.dart';
import 'feed_page.dart';
import '../../widgets/neon_dialog.dart';
import '../../theme/app_theme.dart';

/// The Judge tab: one vertical feed of battles.
///
/// Battles still needing judgement come first, ordered by urgency; the
/// archive follows by popularity. There is no separate "watch" tab and no
/// separate "judge" queue, because they would show the same clips the same
/// way - and a judging queue EMPTIES, leaving a dead tab until more matches
/// finish. Merged, the feed simply flows from work into entertainment.
///
/// Voting is verified ONCE per session rather than per ballot. A CAPTCHA
/// between every video would make judging a chore, and votes are what the
/// whole ranking system runs on.
class WatchFeedScreen extends StatefulWidget {
  const WatchFeedScreen({
    super.key,
    this.embedded = false,
    this.isActiveTab = true,
  });

  final bool embedded;

  /// Whether this is the tab currently on screen. False while the viewer is
  /// on another bottom-nav tab - the shell keeps every tab MOUNTED in an
  /// IndexedStack, so without this the feed clip would keep playing its audio
  /// off-screen (a real device looped a battle's audio after switching away,
  /// 2026-09-16). Defaults true for standalone/pushed use.
  final bool isActiveTab;

  @override
  State<WatchFeedScreen> createState() => _WatchFeedScreenState();
}

class _WatchFeedScreenState extends State<WatchFeedScreen>
    with WidgetsBindingObserver {
  /// The feed clip only plays when the app is foreground. The feed has audio,
  /// so a backgrounded/locked phone must not keep it running.
  bool _appForeground = true;
  final _service = WatchFeedService();
  final _pageController = PageController();

  List<FeedMatch>? _matches;
  String? _error;
  int _index = 0;
  int _votesRemaining = 0;

  /// When the server's vote session lapses (20-minute TTL). Tracked because
  /// a vote COUNT alone can't see expiry: the feed used to think it still
  /// had votes after 20 minutes, sent ballots with no token, and every one
  /// was refused until the judge left the tab and came back.
  int _sessionExpiresAtMs = 0;

  /// A session being opened right now, shared so two quick votes that both
  /// find the session gone raise ONE check, not two (the second used to be
  /// refused as "the quick check didn't finish").
  Future<bool>? _sessionOpening;

  /// Whether this judge already verified once this visit, so a renewal
  /// says "keep judging" rather than promising "once only" again.
  bool _hadSession = false;

  /// Battles this judge has already watched to the end in this session, so
  /// swiping back to one (e.g. to retry a failed vote) does not make them
  /// sit through it again - the page itself is rebuilt fresh.
  final Set<String> _watchedToEnd = {};
  bool _challenging = false;

  int? _cursorMs;
  bool _exhausted = false;
  bool _loadingMore = false;

  /// Everyday matches that are LIVE right now (both players opted in). Shown as
  /// a banner over the feed; tapping lists them to spectate. Polled, since a
  /// match goes live and ends on its own schedule.
  List<_LiveMatch> _liveNow = const [];
  Timer? _livePoll;

  /// How far from the end to start fetching. Loading a page ahead means the
  /// next clip is already initialising while the current one plays, rather
  /// than the feed stalling on a spinner at the moment someone swipes.
  static const _prefetchWithin = 3;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _loadLiveNow();
    // Live matches start and end on their own, so poll for them while the tab
    // is on screen. Cheap - one callable, and only when active.
    _livePoll = Timer.periodic(const Duration(seconds: 20), (_) {
      if (widget.isActiveTab && _appForeground) _loadLiveNow();
    });
    if (widget.isActiveTab) _maybeShowIntro();
  }

  bool _introChecked = false;

  /// One-time "how judging works" card the first time someone opens this
  /// tab (beta tester, 2026-11-09: it looked like ONE video, and nothing
  /// said what to do). Remembered on the user doc so it shows once per
  /// account, not once per install.
  Future<void> _maybeShowIntro() async {
    if (_introChecked) return;
    _introChecked = true;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final ref = FirebaseFirestore.instance.collection('users').doc(uid);
    try {
      final snap = await ref.get();
      if (snap.data()?['judgeIntroSeenAt'] != null) return;
    } catch (_) {
      return;
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => NeonDialog(
        title: const Text('How judging works'),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _IntroLine(
              '🎬',
              'Each clip is one battle. The TOP half is one '
                  'roaster, the BOTTOM half is the other.',
            ),
            _IntroLine(
              '👀',
              'Watch it - the vote unlocks once you have '
                  'seen most of the battle.',
            ),
            _IntroLine('👆', 'Tap the half of whoever won.'),
            _IntroLine(
              '🔥',
              'Hit Vote. Want to say more? Tap an emoji next to '
                  'a roaster\'s picture.',
            ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Got it'),
          ),
        ],
      ),
    );
    ref
        .set({
          'judgeIntroSeenAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true))
        .catchError((_) {});
  }

  Future<void> _loadLiveNow() async {
    try {
      final r = await FirebaseFunctions.instance
          .httpsCallable('getLiveWatchableMatches')
          .call<Map<String, dynamic>>();
      final list = (r.data['matches'] as List?) ?? const [];
      if (!mounted) return;
      setState(
        () => _liveNow = [
          for (final e in list)
            _LiveMatch(
              matchId: (e as Map)['matchId'] as String,
              p1: e['player1Name'] as String? ?? 'Roaster',
              p2: e['player2Name'] as String? ?? 'Roaster',
            ),
        ],
      );
    } catch (_) {
      // Just don't show the banner - never let this break the feed.
    }
  }

  @override
  void didUpdateWidget(WatchFeedScreen old) {
    super.didUpdateWidget(old);
    // Returning to the Judge tab reloads it, so a battle that finished
    // rendering while the viewer was on another tab shows up without an app
    // relaunch. The tab is kept mounted in the shell's IndexedStack, so
    // initState fires only once - this is the only signal that the tab has
    // come back into view. Quiet, so clips already on screen do not flash a
    // spinner.
    if (widget.isActiveTab && !old.isActiveTab) {
      _load(quiet: true);
      // The live list too - the poll is paused while the tab is hidden, so
      // without this a stale banner would sit there for up to 20s.
      _loadLiveNow();
      _maybeShowIntro();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (foreground != _appForeground) {
      // Rebuild so the active FeedPage recomputes isActive and pauses/plays.
      setState(() => _appForeground = foreground);
    }
    // Coming back from the background also reloads, so clips that rendered
    // while the app was away are picked up. Only when this tab is on screen -
    // no point fetching for a hidden one.
    if (foreground && widget.isActiveTab) {
      _load(quiet: true);
      _loadLiveNow();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // Anything left over goes now, or leaving the tab loses it.
    _flushCalls();
    _livePoll?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  /// Loads (or reloads) the feed.
  ///
  /// [quiet] keeps whatever is already on screen while the new page is
  /// fetched, so a background refresh (returning to the tab, or resuming the
  /// app) never flashes a spinner over clips already in view. A quiet reload
  /// also resets to the top - which is both the point of the Judge tab
  /// ("most urgent first") and how a freshly-rendered clip that finished
  /// AFTER the tab first loaded finally surfaces.
  Future<void> _load({bool quiet = false}) async {
    if (!quiet) {
      setState(() {
        _matches = null;
        _error = null;
      });
    }
    try {
      final page = await _service.fetch();
      final session = await _service.sessionStatus();
      if (!mounted) return;
      setState(() {
        _matches = page.matches;
        _votesRemaining = session.votesRemaining;
        _sessionExpiresAtMs = session.expiresAtMs;
        if (session.votesRemaining > 0) _hadSession = true;
        _cursorMs = page.nextCursorMs;
        _exhausted = page.nextCursorMs == null;
        _index = 0;
        _error = null;
      });
      if (quiet && _pageController.hasClients) {
        _pageController.jumpToPage(0);
      }
      _prefetchAhead(0);
    } catch (e) {
      if (!mounted) return;
      // A background refresh that fails must not wipe the clips already on
      // screen - only a foreground load surfaces the error. Was
      // 'Could not load battles: $e', which rendered a six-frame Dart stack
      // trace into the middle of the app's main content surface.
      if (!quiet) {
        setState(() => _error = friendlyError(e, doing: 'loading battles'));
      }
    }
  }

  /// Warms the clip cache for the next couple of clips so they are already
  /// local - and therefore instant to rewind and scrub - by the time the
  /// viewer swipes to them.
  void _prefetchAhead(int index) {
    final matches = _matches;
    if (matches == null) return;
    for (var j = index + 1; j <= index + 2 && j < matches.length; j++) {
      final url = matches[j].videoUrl;
      if (url != null && url.isNotEmpty) {
        ClipCacheService.instance.prefetch(url);
      }
    }
  }

  /// Fetches the next page and appends it.
  ///
  /// Keeps walking while the server returns a cursor but no usable matches,
  /// which happens when a whole window of the archive has no rendered
  /// clips. Without that the feed would look exhausted while plenty of
  /// watchable battles sat just past the gap. Bounded so a long barren
  /// stretch cannot spin forever.
  Future<void> _loadMore() async {
    if (_loadingMore || _exhausted || _cursorMs == null) return;
    _loadingMore = true;
    try {
      for (var attempt = 0; attempt < 3; attempt++) {
        final page = await _service.fetch(cursorMs: _cursorMs);
        if (!mounted) return;
        final existing = {for (final m in _matches ?? const []) m.matchId};
        final fresh = page.matches
            .where((m) => !existing.contains(m.matchId))
            .toList();
        setState(() {
          _matches = [...?_matches, ...fresh];
          _cursorMs = page.nextCursorMs;
          _exhausted = page.nextCursorMs == null;
        });
        if (fresh.isNotEmpty || _exhausted) break;
      }
    } catch (_) {
      // A failed page must not break the clips already on screen; the next
      // swipe simply tries again.
    } finally {
      _loadingMore = false;
    }
  }

  /// Calls made on settled battles, waiting to be sent.
  ///
  /// Batched rather than sent per clip: a call happens on every archive
  /// video someone scrolls past, and one function invocation behind every
  /// swipe would be a lot of calls for a passive stat.
  final List<Map<String, String>> _pendingCalls = [];
  static const _flushCallsAt = 5;

  void _recordCall(String matchId, String chosenPlayerId) {
    _pendingCalls.add({'matchId': matchId, 'chosenPlayerId': chosenPlayerId});
    if (_pendingCalls.length >= _flushCallsAt) _flushCalls();
  }

  /// Sends whatever has accumulated.
  ///
  /// Failures are swallowed and the batch dropped rather than retried: a
  /// lost judge stat is not worth an error in front of someone watching a
  /// video, and retrying risks double-counting - which the server guards
  /// against anyway, but there is no reason to lean on that.
  void _flushCalls() {
    if (_pendingCalls.isEmpty) return;
    final batch = List<Map<String, String>>.from(_pendingCalls);
    _pendingCalls.clear();
    _service.recordCalls(batch).catchError((_) {});
  }

  /// Whether the session the client holds can still be spent. A margin
  /// before the server's expiry, so a ballot in flight doesn't land just
  /// after the session lapses.
  bool get _sessionUsable =>
      _votesRemaining > 0 &&
      DateTime.now().millisecondsSinceEpoch < _sessionExpiresAtMs - 30000;

  /// Opens a fresh session (one Turnstile solve). Concurrent callers share
  /// one check. Returns false if the check was dismissed or failed.
  Future<bool> _openSession() {
    return _sessionOpening ??= () async {
      try {
        final token = await _requestChallenge();
        if (token == null) return false;
        final status = await _service.startSession(token);
        _hadSession = true;
        if (mounted) {
          setState(() {
            _votesRemaining = status.votesRemaining;
            _sessionExpiresAtMs = status.expiresAtMs;
          });
        }
        return true;
      } catch (_) {
        return false;
      } finally {
        _sessionOpening = null;
      }
    }();
  }

  /// The server refused the ballot because the session lapsed (expired or
  /// out of budget). Detected by the machine-readable reason, with the
  /// message as a fallback for a server deployed before the reason existed.
  bool _isNoSession(Object e) {
    if (e is! FirebaseFunctionsException) return false;
    if (e.code != 'failed-precondition') return false;
    final details = e.details;
    if (details is Map && details['reason'] == 'no-session') return true;
    return (e.message ?? '').contains('No active voting session');
  }

  /// Casts a ballot, opening a session first if there isn't a usable one.
  ///
  /// The challenge is raised BEFORE the vote rather than after a rejection,
  /// so the interruption lands once at the start of a judging run instead
  /// of arriving as an error mid-scroll. If the server still says the
  /// session is gone (it lapsed between our check and the ballot), the
  /// judge re-verifies and the SAME ballot is retried once - so a judging
  /// run never dead-ends, however long it goes on.
  Future<bool> _vote(
    String matchId,
    Map<int, String> picks,
    Map<String, String> emojiRatings,
  ) async {
    try {
      if (!_sessionUsable) {
        final opened = await _openSession();
        if (!opened) {
          // Without this the Vote tap looked like it did nothing.
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  "The quick check didn't finish. Tap Vote to try again.",
                ),
              ),
            );
          }
          return false;
        }
        if (!mounted) return false;
      }
      // Rapid-fire judging (developer, 2026-11-18): move to the next clip
      // the moment Vote is tapped and send the ballot behind it, instead of
      // holding the judge on a "Casting your vote..." spinner. A failed
      // ballot says so in a snackbar and leaves that battle votable.
      // Spend the session vote NOW, not after the server answers: with the
      // instant advance a judge can vote on the next clip before this call
      // returns, and a stale count would skip the session check.
      setState(() => _votesRemaining -= 1);
      _advancePast(matchId);
      VoteReward reward;
      try {
        reward = await _service.castVote(
          matchId: matchId,
          picks: picks,
          emojiRatings: emojiRatings,
        );
      } catch (e) {
        if (!_isNoSession(e) || !mounted) rethrow;
        // The session lapsed under us. Forget it, re-verify, retry once.
        setState(() {
          _votesRemaining = 0;
          _sessionExpiresAtMs = 0;
        });
        if (!await _openSession()) rethrow;
        if (!mounted) return false;
        setState(() => _votesRemaining -= 1);
        reward = await _service.castVote(
          matchId: matchId,
          picks: picks,
          emojiRatings: emojiRatings,
        );
      }
      if (mounted) {
        setState(() {
          // Mark this match judged in the source list so a feed page that
          // rebuilds (scrolled away and back) sees canVote:false and shows
          // the tally rather than re-offering the green pick controls on a
          // match the server will now reject as already voted.
          final list = _matches;
          if (list != null) {
            final i = list.indexWhere((m) => m.matchId == matchId);
            if (i != -1) list[i] = list[i].markVoted();
          }
        });
        // Show the reward landing. The window bonus has been paid since it
        // was built and nothing ever mentioned it - a bonus nobody
        // notices motivates nobody.
        // An earned SKIP leads over everything, including the streak.
        // It is the rarest of these, it is the one that is genuinely
        // useful to a competitive player who will never spend a point,
        // and it is announced on exactly the vote that crossed the
        // threshold - a line repeated on every vote afterwards is one
        // people stop reading.
        //
        // Shown even when the vote paid no points, since the daily
        // points cap and the skip threshold are separate ceilings and a
        // capped voter can still be earning skips.
        if (reward.skipJustEarned) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              duration: Duration(seconds: 4),
              content: Text(
                'Skip earned - judging just bought you an '
                'extra skip today.',
              ),
            ),
          );
        } else if (reward.points > 0) {
          // The streak leads when it just paid, because a run is the more
          // motivating number and it only lands once a day - the per-vote
          // points show up on every single vote and say nothing new.
          final message = reward.extendedStreak
              ? '${reward.streakDays} day streak - '
                    '+${reward.points + reward.streakPoints} points'
              : reward.boosted
              ? '+${reward.points} points - ${_x(reward.multiplier)}x bonus'
              : '+${reward.points} points';
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: Duration(seconds: reward.extendedStreak ? 3 : 2),
              content: Text(message),
            ),
          );
        }
      }
      return true;
    } catch (e) {
      // Only offer a retry where one can work: not "already voted", not a
      // closed window, not a participant.
      var retry = true;
      if (e is FirebaseFunctionsException) {
        final details = e.details;
        final tooFast = details is Map && details['reason'] == 'too-fast';
        final captcha = details is Map && details['reason'] == 'captcha-failed';
        if (e.code == 'already-exists' ||
            (e.code == 'permission-denied' && !captcha) ||
            (e.code == 'failed-precondition' && !tooFast && !_isNoSession(e))) {
          retry = false;
        }
      }
      if (mounted) {
        // The vote was spent optimistically; give it back (never past zero -
        // a lapsed session was already reset to nothing).
        setState(() {
          if (_votesRemaining >= 0) _votesRemaining += 1;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${_voteErrorMessage(e)}'
              '${retry ? ' Swipe back to vote again.' : ''}',
            ),
          ),
        );
      }
      return false;
    }
  }

  /// A vote failure in words a judge can act on. The generic mapping reads
  /// "This account can't do that." for any permission-denied, which is
  /// wrong and alarming for a CAPTCHA that simply didn't pass.
  String _voteErrorMessage(Object e) {
    if (e is FirebaseFunctionsException) {
      final details = e.details;
      final reason = details is Map ? details['reason'] : null;
      if (reason == 'captcha-failed' ||
          (e.message ?? '').contains('Turnstile')) {
        return "The quick check didn't go through.";
      }
      if (_isNoSession(e)) {
        return "The quick check didn't finish, so that vote wasn't counted.";
      }
      if (e.code == 'permission-denied' &&
          (e.message ?? '').contains('participants')) {
        return "You can't judge your own battle.";
      }
    }
    return friendlyError(e, doing: 'casting your vote');
  }

  /// Slides to the clip after [matchId], if there is one.
  void _advancePast(String matchId) {
    final list = _matches;
    if (list == null || !_pageController.hasClients) return;
    final i = list.indexWhere((m) => m.matchId == matchId);
    if (i == -1 || i + 1 >= list.length) return;
    _pageController.animateToPage(
      i + 1,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  /// Renders a whole multiplier as "2" rather than "2.0".
  String _x(double m) =>
      m == m.roundToDouble() ? m.toStringAsFixed(0) : m.toString();

  /// Shows the CAPTCHA in a sheet and resolves with its token.
  Future<String?> _requestChallenge() async {
    if (_challenging) return null;
    setState(() => _challenging = true);
    final token = await showNeonSheet<String>(
      context: context,
      isDismissible: true,
      builder: (sheetContext) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _hadSession
                  ? 'Quick check to keep judging'
                  : 'Quick check before you start judging',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              _hadSession
                  ? 'Your last check timed out. One tap and you carry on.'
                  : 'Once only - then judge as many battles as you like.',
              style: const TextStyle(fontSize: 12),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            TurnstileChallenge(
              onToken: (t) => Navigator.of(sheetContext).pop(t),
            ),
          ],
        ),
      ),
    );
    if (mounted) setState(() => _challenging = false);
    return token;
  }

  @override
  Widget build(BuildContext context) {
    // Cinematic "make the call" comedy-club background (developer's art,
    // 2026-09-14). It sits BEHIND the feed: a playing clip fills the screen
    // opaquely, so the art only shows in the loading / empty / error states -
    // exactly where a bare black screen looked most unfinished. A light scrim
    // keeps the empty-state / error copy legible over the busy stage art.
    final showBack = !widget.embedded && Navigator.of(context).canPop();
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fill(
            child: Image.asset(
              'assets/home/vote_background.png',
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
              errorBuilder: (_, _, _) => const ColoredBox(color: Colors.black),
            ),
          ),
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x4D000000),
                    Color(0x1A000000),
                    Color(0x66000000),
                  ],
                ),
              ),
            ),
          ),
          SafeArea(top: false, child: _buildBody()),
          // "Live now" sits ON TOP of the feed - a playing clip fills the
          // screen, so a banner is the only way to surface a live battle
          // without hijacking the judging feed.
          if (_liveNow.isNotEmpty)
            SafeArea(
              child: Align(
                alignment: Alignment.topLeft,
                child: Padding(
                  // Full width, under the back button: a live battle is the
                  // most exciting thing on this screen, so it gets real room.
                  padding: EdgeInsets.fromLTRB(12, showBack ? 72 : 12, 12, 0),
                  child: _liveNowBanner(context),
                ),
              ),
            ),
          // BACK BUTTON (2026-11-11): since the tab bar went, Judge is a
          // pushed full-screen route, and without this an empty feed left
          // the player with no way out on iPhone (no system Back button).
          if (showBack)
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 0, 0),
                child: const BigBackButton(),
              ),
            ),
        ],
      ),
    );
  }

  Widget _liveNowBanner(BuildContext context) {
    // A real LIVE card (2026-12-06, developer: the old 11px "1 LIVE" pill
    // "looked like a side product rather than a cool thing to do"). Big
    // pulsing dot, LIVE NOW in the display font, the matchup, and a WATCH
    // pill. One battle live = straight into it; several = the sheet.
    final single = _liveNow.length == 1 ? _liveNow.first : null;
    return _LiveNowCard(
      count: _liveNow.length,
      matchup: single == null ? null : '${single.p1} vs ${single.p2}',
      onTap: single == null
          ? _openLiveSheet
          : () => Navigator.of(context)
                .push(
                  MaterialPageRoute(
                    builder: (_) => LiveViewerScreen(matchId: single.matchId),
                  ),
                )
                // Back from watching: that battle has likely ended.
                .then((_) => _loadLiveNow()),
    );
  }

  void _openLiveSheet() {
    showNeonSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                'Live now',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
            ),
            for (final m in _liveNow)
              ListTile(
                leading: const Icon(Icons.sensors, color: Color(0xFFD12E3C)),
                title: Text('${m.p1} vs ${m.p2}'),
                subtitle: const Text('Battling live'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  Navigator.of(context)
                      .push(
                        MaterialPageRoute(
                          builder: (_) => LiveViewerScreen(matchId: m.matchId),
                        ),
                      )
                      .then((_) => _loadLiveNow());
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 16),
              FilledButton(onPressed: _load, child: const Text('Try again')),
            ],
          ),
        ),
      );
    }
    if (_matches == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_matches!.isEmpty) {
      return const EmptyState(
        icon: Icons.gavel_outlined,
        title: 'Nothing to judge right now',
        message:
            'When battles finish they land here for you to vote on - and '
            'judging earns you points. The most show up during Happy Hour, '
            'so check back then.',
      );
    }

    return PageView.builder(
      controller: _pageController,
      scrollDirection: Axis.vertical,
      itemCount: _matches!.length,
      onPageChanged: (i) {
        setState(() => _index = i);
        if (i >= _matches!.length - _prefetchWithin) _loadMore();
        _prefetchAhead(i);
      },
      itemBuilder: (context, i) {
        final match = _matches![i];
        return FeedPage(
          key: ValueKey(match.matchId),
          match: match,
          // Plays only when it is the page in view AND this tab is on screen
          // AND the app is foreground - otherwise its audio would keep looping
          // off-tab or in the background.
          isActive: i == _index && widget.isActiveTab && _appForeground,
          onVote: (picks, emojiRatings) =>
              _vote(match.matchId, picks, emojiRatings),
          watchedToEnd: _watchedToEnd.contains(match.matchId),
          onWatchedToEnd: () => _watchedToEnd.add(match.matchId),
          onCall: _recordCall,
        );
      },
    );
  }
}

/// One live, opted-in everyday match in the "Live now" banner/sheet.
class _LiveMatch {
  const _LiveMatch({required this.matchId, required this.p1, required this.p2});
  final String matchId;
  final String p1;
  final String p2;
}

/// One line of the first-visit judging explainer.
class _IntroLine extends StatelessWidget {
  const _IntroLine(this.emoji, this.text);
  final String emoji;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(emoji, style: const TextStyle(fontSize: 18)),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}


/// The "a battle is live right now" card on top of the Judge feed.
class _LiveNowCard extends StatefulWidget {
  const _LiveNowCard({
    required this.count,
    required this.matchup,
    required this.onTap,
  });

  final int count;
  final String? matchup;
  final VoidCallback onTap;

  @override
  State<_LiveNowCard> createState() => _LiveNowCardState();
}

class _LiveNowCardState extends State<_LiveNowCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  static const _pink = Color(0xFFFF2E7E);
  static const _red = Color(0xFFFF3B3B);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final title = widget.count == 1 ? 'LIVE NOW' : '${widget.count} LIVE NOW';
    final sub = widget.matchup ?? 'Pick a battle to watch';
    return Semantics(
      button: true,
      label: widget.count == 1
          ? 'A battle is live: $sub. Watch it.'
          : '${widget.count} battles are live.',
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedBuilder(
          animation: _pulse,
          builder: (context, child) {
            final t = Curves.easeInOut.transform(_pulse.value);
            return Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xF2240A1C), Color(0xF2140D1C)],
                ),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: _pink, width: 2),
                boxShadow: [
                  BoxShadow(
                    color: _pink.withValues(alpha: 0.35 + 0.35 * t),
                    blurRadius: 14 + 12 * t,
                  ),
                ],
              ),
              child: Row(
                children: [
                  // Pulsing "on air" dot.
                  SizedBox(
                    width: 26,
                    height: 26,
                    child: Center(
                      child: Container(
                        width: 14 + 6 * t,
                        height: 14 + 6 * t,
                        decoration: BoxDecoration(
                          color: _red,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: _red.withValues(alpha: 0.9),
                              blurRadius: 8 + 10 * t,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontFamily: p.display,
                            color: Colors.white,
                            fontSize: 22,
                            height: 1.0,
                            letterSpacing: 1.5,
                            fontVariations: [
                              const FontVariation('wght', 800),
                              FontVariation('wdth', p.displayWidth),
                            ],
                            shadows: [
                              Shadow(
                                color: _pink.withValues(alpha: 0.7),
                                blurRadius: 12,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          sub,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFFFF2E7E), Color(0xFFB64DFF)],
                      ),
                      borderRadius: BorderRadius.circular(22),
                      boxShadow: [
                        BoxShadow(
                          color: _pink.withValues(alpha: 0.6),
                          blurRadius: 10,
                        ),
                      ],
                    ),
                    child: const Text(
                      'WATCH',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
