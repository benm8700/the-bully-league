import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';

import '../../core/placement.dart';

import '../../core/route_observer.dart';
import '../../core/services/belt_service.dart';
import '../../screens/profile/profile_screen.dart';
import '../player_avatar.dart';
import 'rank_badges.dart';

/// The Home Player Status card: one horizontal HUD panel carrying the
/// player's tier + rank badge + XP progress on the left, and their GLOBAL
/// RANK position on the right. Tapping the card opens your Profile - it is
/// your identity card, so it goes to where you SEE who you are (the Ranks
/// board is the Ranks tab). The developer's call, 2026-09-28.
///
/// Visual target is the developer's approved reference (2026-09-14): a
/// crisp, dark, expensive-feeling card - near-black navy with a thin gold
/// border, a restrained gold edge glow, a larger illustrated rank badge, a
/// long slim bright-gold XP bar on a very dark track, and a prominent global
/// rank on the right. Deliberately COMPACT - this is a status HUD, and the
/// tournament hero below it stays the dominant element.
///
/// NUMBERS ARE SHOWN ON PURPOSE (career XP over the next title's threshold,
/// and the exact global position) - a deliberate softening of the
/// hidden-criteria rule, the developer's call to match the reference.
///
/// TWO SYSTEMS, ONE CARD:
///  - XP / nextXP / tier come from getLaughMeter (the ladder lives in
///    functions/rating.js; the client never re-derives the thresholds).
///  - GLOBAL RANK is a count aggregation of players out-rating me, +1 - the
///    same query the Ranks board uses. It reads the hidden Elo and shows
///    only the POSITION, never the rating. This is REAL data: a top-rated
///    account genuinely shows "#1"; it is not a placeholder.
///
/// THE RANK BADGE IS THE PLAYER'S ILLUSTRATED CREST. The developer-provided
/// PNGs in assets/ranks/ are mapped by tier title in rank_badges.dart and
/// rendered here at ~60px; a drawn gold shield stands in only if a tier has
/// no mapped asset or the image fails to load.
class PlayerStatusCard extends StatefulWidget {
  const PlayerStatusCard({
    super.key,
    required this.uid,
    this.fallbackTitle,
    this.fallbackPoints,
    this.onTap,
    this.extra,
    this.photoUrl,
    this.name,
    this.onRankTap,
    this.compact = false,
    this.horizontalMargin = 20,
  });

  final String uid;
  final String? fallbackTitle;
  final num? fallbackPoints;

  /// What a tap does. Defaults to opening the Profile.
  final VoidCallback? onTap;

  /// Appended after the XP numbers ("· 215 pts · 🔥 1 day") on the docked
  /// Home card (2026-11-11 swipe layout).
  final String? extra;

  /// PHOTO MODE (2026-11-11 trial): when [name] is given, the card leads
  /// with the player's own photo (initials if [photoUrl] is null) and the
  /// rank crest shrinks to a patch on the photo's corner.
  final String? photoUrl;
  final String? name;

  /// What tapping the GLOBAL RANK side does (e.g. open the Leaderboard).
  /// Null = the whole card uses [onTap].
  final VoidCallback? onRankTap;

  /// COMPACT (Home, option B, 2026-11-11): photo, TITLE + crest, the bar and
  /// "N XP to the next title" - no numbers, points or streak. The detailed card
  /// lives at the top of Profile.
  final bool compact;

  /// Side margin around the card (20 on Home; 0 inside an already-padded page).
  final double horizontalMargin;

  @override
  State<PlayerStatusCard> createState() => _PlayerStatusCardState();
}

class _PlayerStatusCardState extends State<PlayerStatusCard> with RouteAware {
  Map<String, dynamic>? _meter;
  int? _rank;

  /// True when THIS player currently holds The Belt - shown as a small 🏆
  /// before their rank title so the reigning champion feels it on Home.
  bool _holdsBelt = false;

  @override
  void initState() {
    super.initState();
    _loadMeter();
    _loadRank();
    _loadBelt();
  }

  // This card is built once and never re-inits (see below), so without this
  // XP, title and global rank stayed frozen at their login values for the
  // whole session - a battle's XP or a promotion only showed after an app
  // restart (seen on a device, 2026-11-08). Re-load whenever Home becomes
  // visible again after a pushed screen (a battle, a vote, the profile) pops.
  ModalRoute<dynamic>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null && route != _route) {
      if (_route != null) appRouteObserver.unsubscribe(this);
      _route = route;
      appRouteObserver.subscribe(this, route);
    }
  }

  @override
  void didPopNext() {
    _loadMeter();
    _loadRank();
  }

  @override
  void dispose() {
    appRouteObserver.unsubscribe(this);
    super.dispose();
  }

  Future<void> _loadBelt() async {
    try {
      final belt = await BeltService.get();
      if (mounted && belt.holderUid == widget.uid) {
        setState(() => _holdsBelt = true);
      }
    } catch (_) {
      // Quiet: no belt flair rather than an error.
    }
  }

  // Both loaders run from initState. Because the Home tab lives in MainShell's
  // IndexedStack, this card is built EAGERLY at login (not when Home is first
  // opened) and NEVER re-inits - so a one-shot load that fails during the
  // Firestore cold start stays failed for the whole session. That is exactly
  // the UsernameCard bug (form_card.dart): a silent catch cached the failure.
  // So both retry with backoff, same as UsernameCard.

  Future<void> _loadMeter() async {
    for (var attempt = 0; attempt < 4; attempt++) {
      try {
        final r = await FirebaseFunctions.instance
            .httpsCallable('getLaughMeter')
            .call<Map<String, dynamic>>();
        if (mounted) setState(() => _meter = r.data);
        return;
      } catch (e) {
        if (!mounted) return;
        if (attempt < 3) {
          await Future.delayed(Duration(milliseconds: 600 * (1 << attempt)));
        } else {
          // The fallback title/XP still renders the identity, but surface the
          // final failure rather than swallowing it silently.
          debugPrint('PlayerStatusCard: meter load failed after retries: $e');
        }
      }
    }
  }

  Future<void> _loadRank() async {
    // The count() aggregation is SERVER-ONLY - it cannot be served from the
    // local cache, unlike the doc.get() above it. So on a cold start the doc
    // read succeeds from cache while the aggregation throws `unavailable`,
    // which with the old one-shot silent catch hid the GLOBAL RANK column for
    // the entire session (observed on the Moto, 2026-10-29: a GOAT at rating
    // 1243 whose rank is genuinely #2 showed no rank at all). Retry the whole
    // sequence; only a SUCCESSFUL null-rating read (a genuinely unplaced
    // account) stops without a position.
    for (var attempt = 0; attempt < 4; attempt++) {
      try {
        final db = FirebaseFirestore.instance;
        final doc = await db.collection('users').doc(widget.uid).get();
        final rating = doc.data()?['rating'] as num?;
        if (rating == null) return; // Never placed - no position to show.
        // No settled ranked battle yet: no position (2026-12-06).
        if (!isPlaced(doc.data())) return;
        final ahead = await db
            .collection('users')
            .where('placed', isEqualTo: true)
            .where('rating', isGreaterThan: rating)
            .count()
            .get();
        if (mounted) setState(() => _rank = (ahead.count ?? 0) + 1);
        return;
      } catch (e) {
        if (!mounted) return;
        if (attempt < 3) {
          await Future.delayed(Duration(milliseconds: 600 * (1 << attempt)));
        } else {
          debugPrint('PlayerStatusCard: rank lookup failed after retries: $e');
        }
      }
    }
  }

  static const _gold = Color(0xFFF4C838);

  /// The compact card's goal line: how far to the next title.
  static String _nextLine(Map<String, dynamic>? meter, int xp, int? nextXp) {
    final nextTitle = meter?['nextTitle'] as String?;
    if (nextXp != null && nextTitle != null) {
      final left = (nextXp - xp).clamp(0, nextXp);
      return '${_comma(left)} XP to $nextTitle';
    }
    if (nextTitle == 'GOAT') return 'Top 5 rating takes GOAT';
    if (meter?['title'] == 'GOAT') return 'Hold your GOAT spot';
    return '${_comma(xp)} XP';
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;

    final meter = _meter;
    final title =
        (meter?['title'] as String?) ?? widget.fallbackTitle ?? 'Average Joe';
    final xp =
        (meter?['xp'] as num?)?.toInt() ?? widget.fallbackPoints?.toInt() ?? 0;
    final nextXp = (meter?['nextXp'] as num?)?.toInt();
    final fill =
        (meter?['fill'] as num?)?.toDouble().clamp(0.0, 1.0) ??
        (nextXp != null && nextXp > 0 ? (xp / nextXp).clamp(0.0, 1.0) : 1.0);

    const gold = _gold;

    // The top two tiers get a GOLD title (the developer's call) so the most
    // prestigious ranks read as prestige; every other tier stays white.
    const prestigeTitles = {'Legend', 'GOAT'};
    final prestige = prestigeTitles.contains(title);
    final titleColor = prestige ? gold : Colors.white;

    // The ladder rung as a Roman numeral, shown after the title. Null for GOAT
    // (unnumbered throne) and unknown titles.
    final numeral = rankTierNumeral(title);

    // Rank title + XP bar + XP number.
    final rankColumn = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Scale-to-fit rather than ellipsis: a longer rank title like
        // "Average Joe" or "The Funny Friend" was clipping to "Averag..." on
        // real phones where this column is narrower than the emulator. FittedBox
        // shrinks the one line to fit the available width instead of truncating.
        Align(
          alignment: Alignment.centerLeft,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_holdsBelt) ...[
                  const Text('🏆', style: TextStyle(fontSize: 17)),
                  const SizedBox(width: 6),
                ],
                Text(
                  widget.compact ? title.toUpperCase() : title,
                  maxLines: 1,
                  softWrap: false,
                  style: text.titleMedium?.copyWith(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    color: titleColor, // gold for Legend/GOAT, else white
                  ),
                ),
                // The rung as a Roman numeral ("· V"), counting up. Gold, to
                // match the card's "gold on the data" treatment, and it reads
                // as a rank insignia rather than a video-game level. Absent for
                // GOAT (the unnumbered throne above the ladder).
                // PHOTO MODE: the crest sits beside the title and the numeral
                // moves onto the photo's corner (2026-11-11 trial).
                if (widget.name != null) ...[
                  const SizedBox(width: 6),
                  RankBadge(title: title, size: widget.compact ? 44 : 55),
                ] else if (numeral != null) ...[
                  Text(
                    '  ·  ',
                    style: text.titleMedium?.copyWith(
                      fontSize: 19,
                      color: const Color(0xFF7A7A7A), // dim separator
                    ),
                  ),
                  Text(
                    numeral,
                    style: text.titleMedium?.copyWith(
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                      // Bronze/silver/gold by tier band so the rung reads as
                      // progression; falls back to gold.
                      color: rankTierColor(title) ?? gold,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        _XpBar(fill: fill),
        const SizedBox(height: 4),
        // Scale-to-fit rather than wrap: on a narrower phone the rank column
        // is tight and "920 / 1,200 XP" was wrapping "XP" onto its own line.
        Align(
          alignment: Alignment.centerLeft,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              widget.compact
                  ? _nextLine(meter, xp, nextXp) +
                        (widget.extra == null ? '' : '  ·  ${widget.extra}')
                  : (nextXp != null
                            ? '${_comma(xp)} / ${_comma(nextXp)} XP'
                            : '${_comma(xp)} XP') +
                        (widget.extra == null ? '' : '  ·  ${widget.extra}'),
              maxLines: 1,
              softWrap: false,
              style: text.bodySmall?.copyWith(
                fontSize: 13,
                color: const Color(0xFFC2C2C2), // light gray
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
        // The emoji ratings live ONLY on the Profile "Crowd read" card now
        // (removed from Home on 2026-10-03 to keep Home simple).
      ],
    );

    // Card content. Layered glows behind it: purple/plum illumination toward
    // the top-left and bottom-right EDGES (centre stays dark), then a warm
    // GOLD ambient glow behind the BADGE only (the badge is the one gold
    // element here). All clipped to the card by the ClipRRect above.
    final content = Stack(
      children: [
        // Diagonal sheen - a soft band of light across the surface. A touch
        // brighter than before so the card reads glossy/premium and holds its
        // own against the game-mode buttons below it.
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Colors.transparent,
                    const Color(0xFFD9A8FF).withValues(alpha: 0.04),
                    const Color(0xFFE7C6FF).withValues(alpha: 0.11),
                    const Color(0xFFD9A8FF).withValues(alpha: 0.04),
                    Colors.transparent,
                  ],
                  stops: const [0.0, 0.38, 0.5, 0.62, 1.0],
                ),
              ),
            ),
          ),
        ),
        // Glass top highlight - a thin specular sheen along the top edge, the
        // classic "glossy card" cue. This is the "more shine" lift: light, not
        // colour, so the card stays purple identity.
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: 34,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.white.withValues(alpha: 0.11),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ),
        // A single subtle plum accent glow at the top-left only (the purple is
        // an ACCENT, not the whole panel). The bottom-right glow was dropped so
        // the card stays predominantly near-black.
        Positioned(
          left: -30,
          top: -30,
          child: Container(
            width: 190,
            height: 150,
            decoration: const BoxDecoration(
              gradient: RadialGradient(
                center: Alignment.topLeft,
                radius: 1.0,
                colors: [Color(0x3D7C3AA6), Colors.transparent], // plum ~0.24
                stops: [0.0, 1.0],
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: Align(
              alignment: const Alignment(-0.9, 0.05),
              child: Container(
                // The two top tiers get a warmer, wider gold halo so the crest
                // itself reads as prestige (gold stays the data accent - the
                // frame remains purple identity).
                width: prestige ? 156 : 138,
                height: prestige ? 156 : 138,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      gold.withValues(alpha: prestige ? 0.40 : 0.26),
                      Colors.transparent,
                    ],
                    stops: const [0.0, 1.0],
                  ),
                ),
              ),
            ),
          ),
        ),
        Padding(
          // Tight vertical padding keeps this a compact HUD (~15% shorter than
          // before) even with the larger badge; the badge is the height driver.
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // The illustrated rank crest - the main visual element of the
                // HUD (progression badges are collectible rank emblems), so it
                // is the largest thing here even as everything else is quieted.
                if (widget.name != null)
                  _PhotoWithCrest(
                    name: widget.name!,
                    photoUrl: widget.photoUrl,
                    numeral: widget.compact ? null : numeral,
                    numeralColor: rankTierColor(title) ?? gold,
                    size: widget.compact ? 60 : 72,
                  )
                else
                  RankBadge(title: title, size: 74),
                const SizedBox(width: 12),
                Expanded(child: rankColumn),
                if (_rank != null) ...[
                  const SizedBox(width: 8),
                  // Thin subtle vertical divider (a faint purple-gray).
                  Container(
                    width: 1,
                    margin: const EdgeInsets.symmetric(vertical: 3),
                    color: const Color(0xFFB48AD4).withValues(alpha: 0.22),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onRankTap,
                    child: Row(
                      children: [
                        Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'GLOBAL RANK',
                              style: text.labelSmall?.copyWith(
                                color: const Color(0xFF8C8C8C), // muted gray
                                letterSpacing: 0.7,
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              // Real data: the live count aggregation, not a
                              // placeholder (a top-rated account genuinely shows #1).
                              '#${_comma(_rank!)}',
                              style: text.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w900,
                                color: gold,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(width: 2),
                        // A small, conventional, MUTED chevron - just a tap
                        // affordance, not a bright gold decorative element.
                        Icon(
                          Icons.chevron_right,
                          color: Colors.white.withValues(alpha: 0.45),
                          size: 18,
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: widget.horizontalMargin),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap:
              widget.onTap ??
              () => Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => const ProfileScreen())),
          // A thin PURPLE/MAGENTA frame with a restrained purple glow halo.
          // Replaces the gold border so the Player Status card reads as player
          // identity, distinct from the gold/amber Tournament event card. The
          // GOLD stays only on the data (badge glow, XP fill, rank number,
          // chevron). Drawn as a purple gradient fill inset by the border
          // thickness (Flutter has no native gradient/glowing border).
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              // Subtler purple border ring - a dimmer, less saturated plum than
              // the old bright magenta so the frame reads as a quiet accent.
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xFF6E3A94),
                  Color(0xFF512873),
                  Color(0xFF381C50),
                ],
                stops: [0.0, 0.5, 1.0],
              ),
              boxShadow: [
                // Depth.
                const BoxShadow(
                  color: Colors.black,
                  blurRadius: 14,
                  offset: Offset(0, 6),
                ),
                // A purple edge glow for premium depth - lifted a little so the
                // identity card reads as the anchor of Home, standing out from
                // the calmer game-mode buttons below. Still well short of neon.
                BoxShadow(
                  color: const Color(0xFFB44AD4).withValues(alpha: 0.22),
                  blurRadius: 18,
                  spreadRadius: -2,
                ),
              ],
            ),
            child: Padding(
              padding: const EdgeInsets.all(1.5), // thin purple border
              child: ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: DecoratedBox(
                  // Rich near-black / very dark navy-purple base; the purple
                  // edge illumination and the gold badge glow are layered in
                  // `content`, and the centre stays predominantly dark.
                  decoration: const BoxDecoration(
                    // Near-black base with only a faint purple-navy cast at the
                    // top-left, falling to true near-black. The purple is an
                    // accent (reinforced by the single top-left glow above),
                    // not a bright panel - the card stays quieter than the
                    // Tournament artwork below it.
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Color(0xFF17122A),
                        Color(0xFF0C0A14),
                        Color(0xFF08070C),
                      ],
                      stops: [0.0, 0.5, 1.0],
                    ),
                  ),
                  child: content,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Your photo with your tier numeral ("III") pinned to its bottom-right
/// corner, like a rank patch. A gold ring ties it to the card's gold accents.
class _PhotoWithCrest extends StatelessWidget {
  const _PhotoWithCrest({
    required this.name,
    required this.photoUrl,
    required this.numeral,
    required this.numeralColor,
    this.size = 72,
  });

  final double size;

  final String name;
  final String? photoUrl;
  final String? numeral;
  final Color numeralColor;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size + 8,
      height: size + 8,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 0,
            top: 4,
            child: Container(
              padding: const EdgeInsets.all(2.5),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFFF2CE5A), Color(0xFF9C6B12)],
                ),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFFF4C838).withValues(alpha: 0.25),
                    blurRadius: 12,
                  ),
                ],
              ),
              child: PlayerAvatar(
                name: name,
                photoUrl: photoUrl,
                size: size - 5,
              ),
            ),
          ),
          if (numeral != null)
            Positioned(
              right: -4,
              bottom: -2,
              child: Container(
                constraints: const BoxConstraints(minWidth: 32),
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFF120E1C),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: numeralColor, width: 2),
                  boxShadow: const [
                    BoxShadow(color: Colors.black, blurRadius: 6),
                  ],
                ),
                child: Text(
                  numeral!,
                  style: TextStyle(
                    color: numeralColor,
                    fontSize: 14,
                    fontWeight: FontWeight.w900,
                    height: 1,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The XP progress track - thin, long, clean: a restrained gold fill on a
/// dark-gray rail, no glossy sheen or glow. Reads premium rather than like a
/// generic thick progress bar.
class _XpBar extends StatelessWidget {
  const _XpBar({required this.fill});

  final double fill;

  @override
  Widget build(BuildContext context) {
    const h = 7.0;
    final f = fill.clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(h / 2),
      child: Stack(
        children: [
          // Track: a flat dark-gray rail. This full-width child sizes the bar.
          const SizedBox(
            width: double.infinity,
            height: h,
            child: ColoredBox(color: Color(0xFF2A2A2E)),
          ),
          // Restrained gold fill: a clean left-to-right gradient, no glow, no
          // white sheen - quiet and premium on a thin bar.
          Positioned.fill(
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: f,
              child: const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [Color(0xFFF2CE5A), Color(0xFFD9A21E)],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Thousands separators, so "1200" reads "1,200" like the reference.
String _comma(int n) {
  final s = n.abs().toString();
  final buf = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
    buf.write(s[i]);
  }
  return buf.toString();
}
