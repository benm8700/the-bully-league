import 'package:cloud_functions/cloud_functions.dart';

/// One battle in the feed.
class FeedMatch {
  const FeedMatch({
    required this.matchId,
    required this.player1Id,
    required this.player2Id,
    required this.player1Username,
    required this.player2Username,
    required this.voteCount,
    required this.canVote,
    required this.isParticipant,
    required this.alreadyVoted,
    required this.windowOpen,
    required this.videoUrl,
    required this.verdict,
    required this.roundCount,
    this.mode = 'ranked',
    this.format,
  });

  final String matchId;
  final String player1Id;
  final String player2Id;
  final String player1Username;
  final String player2Username;
  final int voteCount;

  /// True only while this viewer can still cast a REAL ballot: the window
  /// is open, they aren't a participant, and they haven't voted yet.
  /// Everything else is archive - still tappable, but the tap is a private
  /// guess rather than a vote.
  final bool canVote;

  final bool isParticipant;

  /// You judged this one already. Distinct from the archive: voting may
  /// still be open, so there is a live tally rather than a verdict.
  final bool alreadyVoted;

  /// Voting has not closed yet.
  final bool windowOpen;
  final String? videoUrl;

  /// Null while voting is open. Populated once settled, and revealed only
  /// after the clip has played - showing the winner above an unwatched
  /// video spoils it.
  final FeedVerdict? verdict;

  /// How many rounds this match had, so the judge picks a winner per round.
  /// Defaults to the standard 3 when the feed doesn't carry it.
  final int roundCount;

  /// Match mode - "ranked" / "tournament" / "improv" (Riff Off). The vote UI
  /// branches on it: a Riff Off clip is sequential (one full set then the
  /// other), not a stacked composite, so it gets a different winner-pick flow.
  final String mode;

  /// 'improv' for a friend Riff Off (mode 'friend'); null otherwise.
  final String? format;

  /// Whether the clip is a Riff Off (ranked or with a friend): sequential
  /// sets, not a stacked roast.
  bool get isRiffOff => mode == 'improv' || format == 'improv';

  /// The kind used for the badge: 'friendImprov' for a friend Riff Off,
  /// otherwise the mode.
  String get kind => (mode == 'friend' && format == 'improv') ? 'friendImprov' : mode;

  /// A copy marked as judged by this viewer: no longer votable, and flagged
  /// alreadyVoted so a rebuilt feed page shows the tally instead of the green
  /// pick controls. Used right after a successful vote so scrolling away and
  /// back doesn't re-offer voting on a match the server will now reject.
  FeedMatch markVoted() => FeedMatch(
    matchId: matchId,
    player1Id: player1Id,
    player2Id: player2Id,
    player1Username: player1Username,
    player2Username: player2Username,
    voteCount: voteCount,
    canVote: false,
    isParticipant: isParticipant,
    alreadyVoted: true,
    windowOpen: windowOpen,
    videoUrl: videoUrl,
    verdict: verdict,
    roundCount: roundCount,
    mode: mode,
    format: format,
  );

  static FeedMatch fromMap(Map<String, dynamic> m) => FeedMatch(
    matchId: m['matchId'] as String,
    player1Id: m['player1Id'] as String? ?? '',
    player2Id: m['player2Id'] as String? ?? '',
    player1Username: m['player1Username'] as String? ?? 'Player 1',
    player2Username: m['player2Username'] as String? ?? 'Player 2',
    voteCount: (m['voteCount'] as num?)?.toInt() ?? 0,
    canVote: m['canVote'] == true,
    isParticipant: m['isParticipant'] == true,
    alreadyVoted: m['alreadyVoted'] == true,
    windowOpen: m['windowOpen'] == true,
    videoUrl: m['videoUrl'] as String?,
    verdict: FeedVerdict.fromMap(m['verdict']),
    roundCount: (m['roundCount'] as num?)?.toInt() ?? 3,
    mode: m['mode'] as String? ?? 'ranked',
    format: m['format'] as String?,
  );
}

class FeedVerdict {
  const FeedVerdict({
    required this.outcome,
    this.winnerId,
    this.player1Share = 0.5,
    this.totalVotes = 0,
  });

  /// 'decided', 'tie', or 'undecided'.
  final String outcome;
  final String? winnerId;
  final double player1Share;
  final int totalVotes;

  static FeedVerdict? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final m = raw.cast<String, dynamic>();
    return FeedVerdict(
      outcome: m['outcome'] as String? ?? 'undecided',
      winnerId: m['winnerId'] as String?,
      player1Share: (m['player1Share'] as num?)?.toDouble() ?? 0.5,
      totalVotes: (m['totalVotes'] as num?)?.toInt() ?? 0,
    );
  }
}

class WatchFeedPage {
  const WatchFeedPage({
    required this.matches,
    required this.pendingVotes,
    required this.nextCursorMs,
  });

  final List<FeedMatch> matches;

  /// How many battles are waiting on this viewer, for the Judge tab badge.
  final int pendingVotes;

  /// Where the next page starts. Null means the archive is exhausted.
  final int? nextCursorMs;
}

/// Talks to the feed and the vote session.
///
/// Voting goes through a SESSION rather than a CAPTCHA per ballot: one
/// solve buys a bounded run, because a checkbox between every video would
/// make judging a chore and votes are the scarce resource here. See
/// functions/voteSession.js.
class WatchFeedService {
  Future<WatchFeedPage> fetch({int limit = 10, int? cursorMs}) async {
    final result = await FirebaseFunctions.instance
        .httpsCallable('getWatchFeed')
        .call<Map<String, dynamic>>({
          'limit': limit,
          // ignore: use_null_aware_elements
          if (cursorMs != null) 'cursorMs': cursorMs,
        });
    final raw = (result.data['matches'] as List?) ?? const [];
    return WatchFeedPage(
      matches: raw
          .map((e) => FeedMatch.fromMap((e as Map).cast<String, dynamic>()))
          .toList(),
      pendingVotes: (result.data['pendingVotes'] as num?)?.toInt() ?? 0,
      nextCursorMs: (result.data['nextCursorMs'] as num?)?.toInt(),
    );
  }

  /// Votes remaining in the current session, so the client can re-challenge
  /// BEFORE a vote is refused rather than after.
  Future<int> sessionVotesRemaining() async {
    try {
      final result = await FirebaseFunctions.instance
          .httpsCallable('getVoteSession')
          .call<Map<String, dynamic>>();
      return result.data['active'] == true
          ? (result.data['votesRemaining'] as num?)?.toInt() ?? 0
          : 0;
    } catch (_) {
      // Treated as "no session", which just means a challenge is shown.
      return 0;
    }
  }

  /// The current session's budget AND expiry, so the feed can tell a session
  /// that has quietly lapsed (20-minute TTL server-side) from one that is
  /// still good - a vote count alone can't, and judges got locked out after
  /// 20 minutes because of it.
  Future<VoteSessionStatus> sessionStatus() async {
    try {
      final result = await FirebaseFunctions.instance
          .httpsCallable('getVoteSession')
          .call<Map<String, dynamic>>();
      if (result.data['active'] != true) return VoteSessionStatus.none;
      return VoteSessionStatus(
        votesRemaining: (result.data['votesRemaining'] as num?)?.toInt() ?? 0,
        expiresAtMs: (result.data['expiresAtMs'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return VoteSessionStatus.none;
    }
  }

  Future<VoteSessionStatus> startSession(String turnstileToken) async {
    final result = await FirebaseFunctions.instance
        .httpsCallable('startVoteSession')
        .call<Map<String, dynamic>>({'turnstileToken': turnstileToken});
    // Expiry on the DEVICE clock (the session was just opened, and the TTL
    // is 20 minutes server-side), not the server's absolute expiresAtMs - a
    // phone whose clock runs fast would otherwise think a brand-new session
    // had already lapsed and re-challenge on every vote.
    return VoteSessionStatus(
      votesRemaining: (result.data['votesRemaining'] as num?)?.toInt() ?? 25,
      expiresAtMs: DateTime.now().millisecondsSinceEpoch + 20 * 60 * 1000,
    );
  }

  /// Records calls on settled battles - private guesses against results
  /// already decided, never ballots.
  ///
  /// Batched because a call happens on every archive clip someone scrolls
  /// past; one invocation per clip would put a function call behind every
  /// swipe. Failures are swallowed by the caller: a lost judge stat is not
  /// worth an error in front of someone watching a video.
  Future<void> recordCalls(List<Map<String, String>> calls) async {
    if (calls.isEmpty) return;
    await FirebaseFunctions.instance
        .httpsCallable('recordJudgeCalls')
        .call<Map<String, dynamic>>({'calls': calls});
  }

  /// Returns the points this vote earned, so the app can show the reward
  /// landing. A bonus nobody notices motivates nobody.
  Future<VoteReward> castVote({
    required String matchId,
    required Map<int, String> picks,
    required Map<String, String> emojiRatings,
    String? turnstileToken,
  }) async {
    final result = await FirebaseFunctions.instance
        .httpsCallable('castVote')
        .call<Map<String, dynamic>>({
          'matchId': matchId,
          // Per-round winners keyed by round index (as strings for the wire).
          'picks': picks.map((k, v) => MapEntry(k.toString(), v)),
          // Required: {playerId: emojiKey} for BOTH players - the server rejects
          // a ballot missing either.
          'emojiRatings': emojiRatings,
          // ignore: use_null_aware_elements
          if (turnstileToken != null) 'turnstileToken': turnstileToken,
        });
    final streak = (result.data['streak'] as Map?)?.cast<String, dynamic>();
    final judge = (result.data['judge'] as Map?)?.cast<String, dynamic>();
    return VoteReward(
      points: (result.data['pointsAwarded'] as num?)?.toInt() ?? 0,
      // Only reported when the streak actually PAID, so a running total
      // is announced once a day rather than after every single vote.
      streakDays: (streak?['awarded'] as num? ?? 0) > 0
          ? (streak?['days'] as num?)?.toInt()
          : null,
      streakPoints: (streak?['awarded'] as num?)?.toInt() ?? 0,
      multiplier: (result.data['pointsMultiplier'] as num?)?.toDouble() ?? 1,
      skipJustEarned: judge?['skipJustEarned'] == true,
      earnedSkips: (judge?['earnedSkips'] as num?)?.toInt() ?? 0,
    );
  }
}

/// A vote session as the client last saw it.
class VoteSessionStatus {
  const VoteSessionStatus({
    required this.votesRemaining,
    required this.expiresAtMs,
  });

  static const none = VoteSessionStatus(votesRemaining: 0, expiresAtMs: 0);

  final int votesRemaining;
  final int expiresAtMs;
}

/// What a vote paid, and whether the window bonus was applied.
class VoteReward {
  const VoteReward({
    required this.points,
    required this.multiplier,
    this.streakDays,
    this.streakPoints = 0,
    this.skipJustEarned = false,
    this.earnedSkips = 0,
  });

  final int points;
  final double multiplier;

  /// The run length, but ONLY on the day it was paid - null otherwise, so
  /// the streak is announced once a day rather than on every vote.
  final int? streakDays;
  final int streakPoints;

  /// True for the single vote that crossed the threshold.
  ///
  /// Announced ONCE, at the moment it happens, rather than on every
  /// vote afterwards - the whole reason to surface a reward is that it
  /// changes behaviour, and a line repeated on every vote is one people
  /// stop reading.
  final bool skipJustEarned;

  /// How many skips today's judging has earned in total.
  final int earnedSkips;

  bool get boosted => multiplier > 1;
  bool get extendedStreak => streakDays != null && streakPoints > 0;
}
