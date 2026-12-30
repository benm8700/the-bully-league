import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../core/placement.dart';

import '../directory/player_search_screen.dart';

import '../../core/emoji_ratings.dart';
import '../../core/services/belt_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/empty_state.dart';
import '../profile/performer_profile_screen.dart';
import '../../core/friendly_error.dart';

/// The Fame board's accent - the brand PINK (follow/social), so Fame reads as
/// its own axis, distinct from the skill Ranks board.
const Color _fameAccent = Color(0xFFFF3B6B);

/// The board's fire accent - a fiery orange, matching the 🔥 it ranks on.
const Color _hotAccent = Color(0xFFFF7A18);

/// The board's clever accent - a cool cyan for 🧠, deliberately distinct from
/// the fire orange, the fame pink and the self-row gold so the toggle's two
/// halves never read as the same signal.
const Color _cleverAccent = Color(0xFF2FD4C6);

/// The skill ladder - the in-app equivalent of the website homepage's
/// "top 5 roasters" concept (CLAUDE.md's Website — Account & Tournament
/// Rules section), broadened to a longer list for in-app browsing.
///
/// ORDERED BY ELO (skill), not by XP (2026-08-26). This board answers "who
/// is actually best", and nobody cares who has ground the most XP - so it
/// ranks on the hidden skill rating. The raw Elo NUMBER is still never
/// shown; a player sees only their POSITION, which is what "you can't see
/// the rank number but you can see who's best and where you stand" means.
///
/// Deliberately DIFFERENT from the XP title, which is a player's earned,
/// never-falling identity shown on Home and the profile. This is the
/// competition (position moves up and down); the title is the progression
/// (only climbs). The two axes are different, so the XP TITLE is NOT shown
/// on a row here - a #3 with a lower title than a #5 would look broken.
///
/// The 🐐 marks ACTUAL GOATs - accounts whose authoritative rankTitle is
/// "GOAT" (top-five by Elo AND career-XP eligible, per syncGoatTier), NOT
/// merely whoever sits in the top five rows. So a top-five player who is not
/// yet a GOAT shows their position number and no flame: "if they aren't
/// GOATs they don't get the goat" (the developer's call, 2026-08-31). The
/// board and the profile title therefore always agree on who a GOAT is.
/// Which player board a list is showing.
enum _Board { ranks, faceOff, fame }

class LeaderboardScreen extends StatelessWidget {
  const LeaderboardScreen({
    super.key,
    this.embedded = false,
    this.initialTab = 0,
  });

  /// Which board to open on (0 RANKS, 1 FACE-OFF, 2 FAME, 3 APPLAUSE). The weekly qualifier
  /// race lives in the tournament hub now, not here.
  final int initialTab;

  /// True when shown as a bottom-nav tab.
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final skillQuery = FirebaseFirestore.instance
        .collection('users')
        // Only players placed on the ladder (2026-12-06).
        .where('placed', isEqualTo: true)
        .orderBy('rating', descending: true)
        // 100 rather than 50: the board is the app's one public
        // scoreboard, and a longer list is what makes a position
        // outside it feel like a real distance to close.
        .limit(kBoardSize);

    // THE FAME BOARD - a second axis beside skill. Ordered by follower count
    // (popularity), which the developer wants public as a real motivator: play
    // and get famous, and here is where the fame is measured. It is
    // deliberately a DIFFERENT board from Ranks (fame vs skill) - a Fame board
    // beside the skill board is coherent; it only becomes the one-status-
    // ladder problem if it competes to BE the skill answer, which it does not.
    // Ranks stays the FIRST/primary tab. Only players with at least one
    // follower appear - a board of zeroes is not a board.
    final fameQuery = FirebaseFirestore.instance
        .collection('users')
        .where('followerCount', isGreaterThan: 0)
        .orderBy('followerCount', descending: true)
        .limit(kBoardSize);

    // THE FACE-OFF BOARD (2026-12-29): who is best at Face-Off, ranked by
    // the separate hidden Face-Off rating (improvRating) - only position and
    // the Face-Off record are shown, never the number, exactly like Ranks.
    // orderBy leaves out anyone who has never finished a ranked Face-Off.
    // Friend Face-Offs never move it.
    final faceOffQuery = FirebaseFirestore.instance
        .collection('users')
        .orderBy('improvRating', descending: true)
        .limit(kBoardSize);

    // THE EMOJI BOARD - a toggle between the two POSITIVE (chase) emojis:
    // 🔥 Fire (killed it overall) and 🧠 Clever (smart / original). Each is a
    // single-field query, so no composite index is needed (mirrors the Fame
    // board). Built inside _EmojiBoard so the toggle can swap the emoji live.
    // The negatives (🥱/💩) deliberately stay OFF a public board - a "most
    // boring" leaderboard is a bigger call than the badges on your own
    // profile, and is really the separate "biggest shit bag" backlog idea.

    // Just a small breathing gap below the tabs. With extendBodyBehindAppBar
    // the Scaffold already injects the app-bar height into the body's padding,
    // so the SafeArea below ALREADY clears the tabs - adding the tab-bar height
    // here again was double-counting it and left a whole dead row between the
    // tabs and the first entry. Collapsing the empty toolbar (below) is what
    // removes the other wasted band.
    const topPad = 8.0;

    return DefaultTabController(
      length: 4,
      initialIndex: initialTab,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        // The cinematic stage background runs behind everything, including the
        // transparent app bar / tabs.
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          // No title lives in the toolbar, so keep it SHORT when embedded - a
          // small band so the tabs sit a touch below the status bar rather than
          // jammed against the top edge (the full 56px band pushed the whole
          // list too far down). The SafeArea below clears whatever height this
          // is, so the list stays snug under the tabs either way.
          // FIND A PLAYER lives here, top-centre (2026-11-11, developer's
          // call): it was a small magnifier on Home that nobody noticed.
          toolbarHeight: embedded
              ? 56
              : null, // null = theme (64, fits the back badge)
          automaticallyImplyLeading: !embedded,
          centerTitle: true,
          title: const _FindPlayerButton(),
          bottom: TabBar(
            // Ranks keeps the neutral accent; Fame the pink so the selected
            // tab colour itself signals which axis you're on.
            indicatorColor: Colors.white,
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white.withValues(alpha: 0.55),
            // Tighter than before: 3 equal-width tabs, and the longest label
            // ("FUNNIEST") was clipped at letterSpacing 2 / size 15.
            labelStyle: const TextStyle(
              fontWeight: FontWeight.w900,
              letterSpacing: 0.5,
              fontSize: 13,
            ),
            labelPadding: const EdgeInsets.symmetric(horizontal: 4),
            tabs: const [
              Tab(text: 'RANKS'),
              Tab(text: 'FACE-OFF'),
              Tab(text: 'FAME'),
              // Working label (developer's pick, 2026-10-01) - still provisional
              // but preferred over "CROWD". Neutral so it covers both 🔥 and 🧠.
              Tab(text: 'APPLAUSE'),
            ],
          ),
        ),
        body: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Color(0xFF0E0B14)),
            Image.asset(
              'assets/home/ranks_background.png',
              fit: BoxFit.fitWidth,
              alignment: Alignment.topCenter,
              errorBuilder: (_, _, _) =>
                  const ColoredBox(color: Color(0xFF0E0B14)),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x3D000000),
                    Color(0x0A000000),
                    Color(0x59000000),
                  ],
                ),
              ),
            ),
            SafeArea(
              child: Column(
                children: [
                  // The reigning champion is now a 🏆 beside their name on
                  // every row (_BeltMark), not a banner over the boards.
                  Expanded(
                    child: TabBarView(
                      // In the swipe layout (embedded) a sideways swipe moves
                      // between Home and this page, so the RANKS / FAME /
                      // APPLAUSE tabs switch by tap only (2026-11-11).
                      physics: embedded
                          ? const NeverScrollableScrollPhysics()
                          : null,
                      children: [
                        _buildPlayers(
                          context,
                          skillQuery,
                          board: _Board.ranks,
                          topPad: topPad,
                        ),
                        _buildPlayers(
                          context,
                          faceOffQuery,
                          board: _Board.faceOff,
                          topPad: topPad,
                        ),
                        _buildPlayers(
                          context,
                          fameQuery,
                          board: _Board.fame,
                          topPad: topPad,
                        ),
                        _EmojiBoard(topPad: topPad),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPlayers(
    BuildContext context,
    Query<Map<String, dynamic>> query, {
    required _Board board,
    required double topPad,
  }) {
    final fame = board == _Board.fame;
    final faceOff = board == _Board.faceOff;
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: query.snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: Text(
              friendlyError(
                snapshot.error!,
                fallback: "Couldn't load the leaderboard. Try again.",
              ),
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final docs = snapshot.data!.docs;
        if (docs.isEmpty) {
          return EmptyState(
            icon: fame
                ? Icons.favorite_border
                : faceOff
                ? Icons.flash_on_rounded
                : Icons.leaderboard_outlined,
            title: fame ? 'No fans yet' : 'No one on the board yet',
            message: fame
                ? 'Get funny in front of a crowd and people will follow '
                      'you. The most-followed comedians show up here.'
                : faceOff
                ? 'Play a ranked Face-Off and you could be the first name '
                      'on the Face-Off board.'
                : 'Play a battle and you could be the first name '
                      'on the board.',
          );
        }
        final me = FirebaseAuth.instance.currentUser?.uid;
        final onBoard = me != null && docs.any((d) => d.id == me);
        // The self-row is appended only on the skill board - fame is a
        // secondary axis where an off-board position is far less meaningful,
        // and a new account isn't on it (the query excludes zero), so there
        // is nothing honest to append.
        final appendSelf = board == _Board.ranks && !onBoard && me != null;

        // Standard competition ranking ("1, 2, 2, 4"): tied players share a
        // position, matching _YourPosition and the Home card's GLOBAL RANK
        // (both "players strictly ahead of me, +1"). Plain index + 1 made a
        // fresh 1200 account read #7 on Home but #13 here.
        num? sortKey(Map<String, dynamic> d) => switch (board) {
          _Board.fame => d['followerCount'] as num? ?? 0,
          _Board.faceOff => d['improvRating'] as num?,
          _Board.ranks => d['rating'] as num?,
        };
        final positions = List<int>.filled(docs.length, 0);
        for (var i = 0; i < docs.length; i++) {
          positions[i] =
              (i > 0 && sortKey(docs[i].data()) == sortKey(docs[i - 1].data()))
              ? positions[i - 1]
              : i + 1;
        }

        return ListView.separated(
          // Clears the tab bar above the list (and the toolbar when pushed).
          padding: EdgeInsets.fromLTRB(0, topPad, 0, 16),
          itemCount: docs.length + (appendSelf ? 1 : 0),
          separatorBuilder: (_, _) => Divider(
            height: 1,
            thickness: 0.5,
            indent: 16,
            endIndent: 16,
            color: Colors.white.withValues(alpha: 0.08),
          ),
          itemBuilder: (context, index) {
            if (index >= docs.length) return const _YourPosition();
            final data = docs[index].data();
            return _Row(
              uid: docs[index].id,
              position: positions[index],
              username: data['username'] as String? ?? 'Roaster',
              wins: data[faceOff ? 'improvWins' : 'wins'] as num? ?? 0,
              losses: data[faceOff ? 'improvLosses' : 'losses'] as num? ?? 0,
              isMe: docs[index].id == me,
              isGoat: board == _Board.ranks && data['rankTitle'] == 'GOAT',
              fameCount: fame
                  ? ((data['followerCount'] as num?) ?? 0).toInt()
                  : null,
            );
          },
        );
      },
    );
  }
}

/// The reigning champion banner - THE BELT, held by whoever most recently won
/// the Daily Gauntlet. A single scarce, losable title (the belt changes hands
/// the next time someone wins a gauntlet). Public, like the GOAT flame. Renders
/// nothing until a champion exists, and taps through to the holder's profile.
/// A name with a 🏆 after it when that player holds the belt (the reigning
/// champion). One shared stream - BeltService.watch() is a single doc listener.
class _NameWithBelt extends StatelessWidget {
  const _NameWithBelt({required this.uid, required this.child});
  final String? uid;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (uid == null) return child;
    return StreamBuilder<BeltHolder>(
      stream: BeltService.watch(),
      builder: (context, snap) {
        final belt = snap.data;
        if (belt == null || belt.holderUid != uid) return child;
        return Row(
          children: [
            Flexible(child: child),
            const SizedBox(width: 6),
            const Text('🏆', style: TextStyle(fontSize: 15)),
          ],
        );
      },
    );
  }
}

/// The CROWD board: a toggle between the two positive emojis, 🔥 Fire and
/// 🧠 Clever. Stateful so tapping the toggle swaps the ranked emoji live.
class _EmojiBoard extends StatefulWidget {
  const _EmojiBoard({required this.topPad});

  /// Top inset that puts the toggle directly under the tabs.
  final double topPad;

  @override
  State<_EmojiBoard> createState() => _EmojiBoardState();
}

class _EmojiBoardState extends State<_EmojiBoard> {
  String _key = 'fire';

  @override
  Widget build(BuildContext context) {
    final isFire = _key == 'fire';
    final accent = isFire ? _hotAccent : _cleverAccent;
    final glyph = isFire ? '\u{1F525}' : '\u{1F9E0}';
    final query = FirebaseFirestore.instance
        .collection('users')
        .where('emojiCounts.$_key', isGreaterThan: 0)
        .orderBy('emojiCounts.$_key', descending: true)
        .limit(kBoardSize);

    return Column(
      children: [
        // The toggle takes the top-padding role the list has on the other
        // tabs (clearing the tab bar above).
        Padding(
          padding: EdgeInsets.fromLTRB(16, widget.topPad, 16, 8),
          child: _EmojiToggle(
            selected: _key,
            onChanged: (k) => setState(() => _key = k),
          ),
        ),
        Expanded(
          child: _EmojiList(
            key: ValueKey(_key),
            query: query,
            emojiKey: _key,
            glyph: glyph,
            accent: accent,
          ),
        ),
      ],
    );
  }
}

/// The 🔥 / 🧠 segmented toggle above the CROWD board.
class _EmojiToggle extends StatelessWidget {
  const _EmojiToggle({required this.selected, required this.onChanged});

  final String selected;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(child: _seg('fire', '\u{1F525}', 'On Fire', _hotAccent)),
        const SizedBox(width: 8),
        Expanded(child: _seg('clever', '\u{1F9E0}', 'Clever', _cleverAccent)),
      ],
    );
  }

  Widget _seg(String key, String glyph, String label, Color accent) {
    final on = selected == key;
    return GestureDetector(
      onTap: () => onChanged(key),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          color: on
              ? accent.withValues(alpha: 0.22)
              : Colors.black.withValues(alpha: 0.35),
          border: Border.all(
            color: on ? accent : Colors.white.withValues(alpha: 0.15),
            width: on ? 1.5 : 1,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(glyph, style: const TextStyle(fontSize: 15)),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: on ? Colors.white : Colors.white.withValues(alpha: 0.6),
                fontWeight: FontWeight.w800,
                fontSize: 13,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The ranked list for whichever emoji the toggle has selected. Like the
/// skill/fame lists but with no self-append (a new account has zero of an
/// emoji, so there is nothing honest to append) and a per-emoji empty state.
class _EmojiList extends StatelessWidget {
  const _EmojiList({
    super.key,
    required this.query,
    required this.emojiKey,
    required this.glyph,
    required this.accent,
  });

  final Query<Map<String, dynamic>> query;
  final String emojiKey;
  final String glyph;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final isFire = emojiKey == 'fire';
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: query.snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: Text(
              friendlyError(
                snapshot.error!,
                fallback: "Couldn't load the leaderboard. Try again.",
              ),
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final docs = snapshot.data!.docs;
        if (docs.isEmpty) {
          return EmptyState(
            icon: isFire
                ? Icons.local_fire_department_outlined
                : Icons.psychology_outlined,
            title: isFire ? 'No fire yet' : 'No clever picks yet',
            message: isFire
                ? 'The crowd hands out \u{1F525} to the funniest performances. '
                      'Rack them up and you top this board.'
                : 'The crowd hands out \u{1F9E0} for the smartest, most original '
                      'material. Earn them and you top this board.',
          );
        }
        final me = FirebaseAuth.instance.currentUser?.uid;
        return ListView.separated(
          // The toggle above already clears the app bar / tab bar, so this
          // list only needs a small top inset.
          padding: const EdgeInsets.fromLTRB(0, 4, 0, 16),
          itemCount: docs.length,
          separatorBuilder: (_, _) => Divider(
            height: 1,
            thickness: 0.5,
            indent: 16,
            endIndent: 16,
            color: Colors.white.withValues(alpha: 0.08),
          ),
          itemBuilder: (context, index) {
            final data = docs[index].data();
            return _Row(
              uid: docs[index].id,
              position: index + 1,
              username: data['username'] as String? ?? 'Roaster',
              wins: data['wins'] as num? ?? 0,
              losses: data['losses'] as num? ?? 0,
              isMe: docs[index].id == me,
              emojiCount: emojiCountOf(
                (data['emojiCounts'] as Map?)?.cast<String, dynamic>(),
                emojiKey,
              ),
              emojiGlyph: glyph,
              emojiColor: accent,
            );
          },
        );
      },
    );
  }
}

/// How many players the board shows.
const int kBoardSize = 100;

/// One leaderboard row.
///
/// Split out so the viewer's own appended position renders identically
/// to a row on the board - if it looked different, it would read as a
/// separate widget rather than as their place in the same list.
class _Row extends StatelessWidget {
  const _Row({
    required this.position,
    required this.username,
    required this.wins,
    required this.losses,
    this.isMe = false,
    this.isGoat = false,
    this.uid,
    this.fameCount,
    this.emojiCount,
    this.emojiGlyph,
    this.emojiColor,
  });

  final int position;
  final String username;
  final num wins;
  final num losses;
  final bool isMe;

  /// True only for an account that actually holds the GOAT title, not merely
  /// one sitting in the top five rows.
  final bool isGoat;

  /// The player's uid, so a tap opens their fame page. Null on the appended
  /// self-position row (which the viewer doesn't need to tap into).
  final String? uid;

  /// When non-null this is a FAME row: the trailing shows this follower count
  /// (in pink) instead of the win-loss record.
  final int? fameCount;

  /// When non-null this is a CROWD (emoji) row: the trailing shows this emoji
  /// count, using [emojiGlyph] and [emojiColor] (fire orange or clever cyan).
  final int? emojiCount;
  final String? emojiGlyph;
  final Color? emojiColor;

  VoidCallback? _tap(BuildContext context) => uid == null
      ? null
      : () => PerformerProfileScreen.open(context, uid!, username: username);

  /// Trailing content: a follower count on Fame, an emoji count on CROWD, else
  /// the win-loss record.
  Widget _trailing(TextTheme text, {required Color recordColor}) {
    if (emojiCount != null) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(emojiGlyph ?? '\u{1F525}', style: const TextStyle(fontSize: 13)),
          const SizedBox(width: 4),
          Text(
            '$emojiCount',
            style: text.bodyMedium?.copyWith(
              color: emojiColor ?? _hotAccent,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      );
    }
    if (fameCount != null) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.favorite, size: 13, color: _fameAccent),
          const SizedBox(width: 4),
          Text(
            '$fameCount',
            style: text.bodyMedium?.copyWith(
              color: _fameAccent,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      );
    }
    return Text(
      '$wins-$losses',
      style: text.bodyMedium?.copyWith(color: recordColor),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final gold = context.palette.reward;

    // THE VIEWER'S OWN ROW is the premium gold row (per the reference): a warm
    // dark-gold translucent tile, a thin gold border and restrained glow, a
    // gold crown + gold rank number, and a white name.
    if (isMe) {
      return Container(
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          boxShadow: [
            BoxShadow(
              color: gold.withValues(alpha: 0.22),
              blurRadius: 14,
              spreadRadius: -2,
            ),
          ],
        ),
        child: ListTile(
          dense: true,
          onTap: _tap(context),
          visualDensity: const VisualDensity(vertical: -3),
          minVerticalPadding: 4,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          tileColor: Color.alphaBlend(
            gold.withValues(alpha: 0.15),
            Colors.black.withValues(alpha: 0.5),
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: gold.withValues(alpha: 0.7)),
          ),
          leading: SizedBox(
            width: 52,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('👑', style: TextStyle(fontSize: 16)),
                const SizedBox(width: 4),
                // Shrinks for 3-4 digit positions (your row below the top
                // 100 is always #101+) instead of overflowing the 52px slot.
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '$position',
                      style: text.titleMedium?.copyWith(
                        color: gold,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          title: _NameWithBelt(
            uid: uid,
            child: Text(
              '$username (you)',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.bodyLarge?.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          trailing: _trailing(text, recordColor: Colors.white),
        ),
      );
    }

    // EVERY other row shows its position number (a real ranking). An actual
    // GOAT additionally carries the 🐐. Understated over the art: a dark glass
    // tile, white name, muted-grey number and record.
    // Icons sit LEFT of the number, same as the 👑 on your own row.
    final marker = isGoat ? '🐐 $position' : '$position';
    // DENSE single-line rows so the top ~25 fit without scrolling - the
    // board's job is a scoreboard you can scan, not a few oversized cards.
    return StreamBuilder<BeltHolder>(
      stream: uid == null ? null : BeltService.watch(),
      builder: (context, snap) {
        final isChamp = uid != null && snap.data?.holderUid == uid;
        final tile = _plainTile(context, text, marker, isChamp: isChamp);
        if (!isChamp) return tile;
        // THE REIGNING CHAMPION: a gold stripe on the left edge with a gold
        // wash that fades out to the right. Deliberately unlike your own row
        // (full gold border + glow), so the two never read as the same thing.
        return Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                const Color(0xFFF4C838).withValues(alpha: 0.32),
                Colors.black.withValues(alpha: 0.36),
              ],
              stops: const [0.0, 0.75],
            ),
            border: const Border(
              left: BorderSide(color: Color(0xFFF4C838), width: 4),
            ),
          ),
          child: tile,
        );
      },
    );
  }

  Widget _plainTile(
    BuildContext context,
    TextTheme text,
    String marker, {
    required bool isChamp,
  }) {
    return ListTile(
      dense: true,
      onTap: _tap(context),
      visualDensity: const VisualDensity(vertical: -3),
      minVerticalPadding: 4,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      // Dark GLASS, not opaque black, so the artwork stays subtly visible.
      tileColor: isChamp
          ? Colors.transparent
          : Colors.black.withValues(alpha: 0.36),
      leading: SizedBox(
        width: 52,
        child: Text(
          marker,
          textAlign: TextAlign.center,
          style: text.titleMedium?.copyWith(
            color: isGoat ? Colors.white : Colors.white.withValues(alpha: 0.6),
          ),
        ),
      ),
      // A pure skill ladder: position, name, record. No Elo number (hidden)
      // and no XP title (a different axis that would look out of order on
      // an Elo-ranked board). The win-loss record is the one honest,
      // Elo-free signal that belongs on a competitive board - kept on the
      // trailing edge so each row is a single scannable line.
      title: _NameWithBelt(
        uid: uid,
        child: Text(
          username,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: text.bodyLarge?.copyWith(
            color: Colors.white,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
      trailing: _trailing(
        text,
        recordColor: Colors.white.withValues(alpha: 0.6),
      ),
    );
  }
}

/// The viewer's own place on the ladder, shown when they are outside the
/// visible board.
///
/// Counted rather than paged to: finding position 387 by reading 387
/// documents would be absurd, so this is one aggregation query -
/// how many players out-rank me by Elo, plus one. That is the standard
/// competition ranking, and it means tied players share a position
/// rather than being ordered arbitrarily.
class _YourPosition extends StatefulWidget {
  const _YourPosition();

  @override
  State<_YourPosition> createState() => _YourPositionState();
}

class _YourPositionState extends State<_YourPosition> {
  Map<String, dynamic>? _me;
  int? _position;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final uid = FirebaseAuth.instance.currentUser!.uid;
      final db = FirebaseFirestore.instance;
      final doc = await db.collection('users').doc(uid).get();
      final data = doc.data();
      final rating = data?['rating'] as num?;
      if (data == null || rating == null || !isPlaced(data)) {
        // No rating means they have never been placed - said nothing about
        // rather than invented a skill position for someone who has not
        // played. (Signup does write a starting rating, so this is only
        // the truly-legacy case.)
        if (mounted) setState(() => _failed = true);
        return;
      }
      final ahead = await db
          .collection('users')
          .where('placed', isEqualTo: true)
          .where('rating', isGreaterThan: rating)
          .count()
          .get();
      if (!mounted) return;
      setState(() {
        _me = data;
        _position = (ahead.count ?? 0) + 1;
      });
    } catch (_) {
      // Fails quiet. The board above is the feature; a missing self-row
      // is a smaller loss than an error banner under a scoreboard.
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return const SizedBox.shrink();
    final me = _me;
    final position = _position;
    if (me == null || position == null) {
      return const SizedBox(height: 72);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // A visible break, because this row is NOT the 101st player - it
        // is a jump of unknown distance, and running it straight on from
        // the board would misrepresent where they stand.
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
          child: Row(
            children: [
              const Expanded(child: Divider()),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(
                  'YOU',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ),
              const Expanded(child: Divider()),
            ],
          ),
        ),
        _Row(
          position: position,
          username: me['username'] as String? ?? 'You',
          wins: me['wins'] as num? ?? 0,
          losses: me['losses'] as num? ?? 0,
          isMe: true,
          isGoat: me['rankTitle'] == 'GOAT',
        ),
      ],
    );
  }
}

/// The "Find a player" pill at the top of Ranks - opens player search.
class _FindPlayerButton extends StatelessWidget {
  const _FindPlayerButton();

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: () => Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => const PlayerSearchScreen())),
      icon: const Icon(Icons.person_search_rounded, size: 20),
      label: const Text(
        'Find a player',
        style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 0.3),
      ),
      style: OutlinedButton.styleFrom(
        foregroundColor: Colors.white,
        backgroundColor: Colors.black.withValues(alpha: 0.45),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.5)),
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
      ),
    );
  }
}
