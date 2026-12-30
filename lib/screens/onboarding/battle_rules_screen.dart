import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_theme.dart';
import '../../widgets/neon_action_button.dart';

/// The battle rules, big and in your face, BEFORE a player's first battle in
/// each mode (2026-12-29, developer's call after tester feedback: rules shown
/// under the ticking countdown were skipped). Three cards, no timer, tap
/// through. After that it only shows from a Rules button.
///
/// Seen-state lives on the user doc (`rulesSeen.<mode>`), so it follows the
/// account to a new phone. Not a protected field - it is presentation only.
class BattleRulesScreen extends StatefulWidget {
  const BattleRulesScreen({
    super.key,
    required this.mode,
    this.replay = false,
    this.onDone,
  });

  /// 'ranked', 'friend' or 'improv' (any Riff Off, ranked or with a
  /// friend). Anything else falls back to the ranked cards.
  final String mode;

  /// Opened from a Rules button: the last button says "Got it" and nothing
  /// is recorded.
  final bool replay;

  /// When set, the screen is mounted as a ROOT page (the new-player intro
  /// gate in app.dart) rather than pushed, so finishing or skipping calls
  /// this instead of popping.
  final VoidCallback? onDone;

  /// Modes that have a first-battle walkthrough.
  static const modes = {'ranked', 'friend', 'improv'};

  /// Accounts created before this see no intro (they already know the app).
  static final introCutoff = DateTime.utc(2026, 12, 30);

  /// Shows the rules before the first battle in [mode], once per account.
  /// Completes when the player is done (or immediately if already seen).
  /// A failed read shows the rules rather than skipping them.
  static Future<void> showIfFirst(BuildContext context, String mode) async {
    if (!modes.contains(mode)) return;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    var seen = false;
    try {
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .get();
      final map = doc.data()?['rulesSeen'];
      seen = map is Map && map[mode] != null;
    } catch (_) {}
    if (seen || !context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => BattleRulesScreen(mode: mode),
      ),
    );
    try {
      await FirebaseFirestore.instance.collection('users').doc(uid).set({
        'rulesSeen': {mode: FieldValue.serverTimestamp()},
      }, SetOptions(merge: true));
    } catch (_) {}
  }

  /// Opens the rules on demand (the Rules buttons).
  static Future<void> open(BuildContext context, String mode) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => BattleRulesScreen(mode: mode, replay: true),
        ),
      );

  @override
  State<BattleRulesScreen> createState() => _BattleRulesScreenState();
}

class _Card {
  const _Card(this.icon, this.title, this.body, {this.accent, this.title2});
  final IconData icon;
  final String title;
  final String body;

  /// Per-card colour (the intro cards each wear their activity colour).
  final Color? accent;

  /// An optional second title line, drawn in gold (the intro's last card).
  final String? title2;
}

class _BattleRulesScreenState extends State<BattleRulesScreen> {
  final _pager = PageController();
  int _page = 0;

  // The format is fixed in the app (3 rounds of 15-second turns - see
  // match_screen.dart); keep these words in step with it.
  // Riff Off: 3 prompts (config/improvPrompts.perMatch) x 15s
  // (config/matchSettings perMode.improv). Keep in step if those change.
  static const _riffOffCards = [
    _Card(
      Icons.flash_on_rounded,
      'Same prompt, same time',
      '3 prompts. You and your opponent riff on each one at the same time. '
          'Just start talking.',
    ),
    _Card(
      Icons.visibility_off_outlined,
      "You can't see or hear them",
      '15 seconds a prompt. You only see yourself, and they only see '
          'themselves, so nobody can copy anybody.',
    ),
    _Card(
      Icons.how_to_vote_outlined,
      'The crowd picks the winner',
      'Strangers watch both sets back to back and vote on who was funnier. '
          'Ranked Riff Offs count toward your Riff Off rank. Riff Offs with '
          'a friend do not count toward any rank.',
    ),
  ];

  // The new-player intro (2026-12-30, developer's wording): what the app is,
  // shown once after "Before you roast". Battle rules stay separate.
  static const _introCards = [
    _Card(
      Icons.mic,
      'Battle',
      'Take on a friend or a complete stranger in a live Roast Battle, '
          'or a Riff Off on surprise prompts.',
      accent: kBrandPink,
    ),
    _Card(
      Icons.gavel_rounded,
      'Judge',
      "Watch other people's battles and vote on who was funnier. "
          'Your vote decides the winner.',
      accent: kJudgeGreen,
    ),
    _Card(
      Icons.emoji_events_rounded,
      'Prove yourself.',
      'Test your comedy skills against real people, climb the leaderboard, '
          'and get your best roasts seen by the world.',
      accent: kRewardGold,
      title2: 'Become known.',
    ),
  ];

  List<_Card> get _cards => widget.mode == 'intro'
      ? _introCards
      : widget.mode == 'improv' ? _riffOffCards : [
    const _Card(
      Icons.swap_horiz_rounded,
      'Take turns roasting',
      '3 rounds. You and your opponent pass the mic back and forth. '
          'Only the person with the mic can be heard.',
    ),
    const _Card(
      Icons.timer_outlined,
      '15 seconds a turn',
      'Your clock runs while you hold the mic. Stop talking and it passes '
          'to them. Leftover time does not carry over.',
    ),
    widget.mode == 'friend'
        ? const _Card(
            Icons.how_to_vote_outlined,
            'The crowd settles it',
            'Strangers watch the clip and vote on who was funnier. Roasting a '
                'friend does not count toward your global rank. Turn on "Keep it private" and nobody judges it.',
          )
        : const _Card(
            Icons.how_to_vote_outlined,
            'The crowd picks the winner',
            'Strangers watch the clip and vote within 24 hours. '
                'Win to climb the ranks.',
          ),
  ];

  @override
  void dispose() {
    _pager.dispose();
    super.dispose();
  }

  void _next() {
    if (_page < _cards.length - 1) {
      _pager.nextPage(
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOut,
      );
    } else {
      _finish();
    }
  }

  void _finish() {
    if (widget.onDone != null) {
      widget.onDone!();
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cards = _cards;
    final last = _page == cards.length - 1;
    final title = switch (widget.mode) {
      'friend' => 'Roast a Friend',
      'improv' => 'Riff Off',
      'intro' => 'Welcome',
      _ => 'Ranked',
    };
    final intro = widget.mode == 'intro';
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: Text(intro ? 'Welcome' : '$title rules'),
        actions: [
          TextButton(
            onPressed: _finish,
            child: Text(widget.replay ? 'Close' : 'Skip'),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: PageView.builder(
                controller: _pager,
                itemCount: cards.length,
                onPageChanged: (i) {
                  setState(() => _page = i);
                  // A little punch on the intro's last card.
                  if (intro && i == cards.length - 1) {
                    HapticFeedback.mediumImpact();
                  }
                },
                itemBuilder: (context, i) => _CardView(
                  card: cards[i],
                  step: i + 1,
                  of: cards.length,
                  // Each mode's signpost colour (Ranked purple, Riff Off
                  // cyan); the friend cards keep the brand pink.
                  accent: cards[i].accent ?? switch (widget.mode) {
                    'improv' => kRiffOffCyan,
                    'friend' => kBrandPink,
                    _ => kRankedPurple,
                  },
                ),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < cards.length; i++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    width: i == _page ? 22 : 8,
                    height: 8,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(4),
                      color: i == _page
                          ? Theme.of(context).colorScheme.primary
                          : Colors.white24,
                    ),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
              child: NeonActionButton(
                label: last
                    ? (widget.replay
                        ? 'Got it'
                        : intro
                            ? "LET'S GO"
                            : "Let's battle")
                    : 'Next',
                icon: last ? null : Icons.arrow_forward_rounded,
                onPressed: _next,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CardView extends StatelessWidget {
  const _CardView({
    required this.card,
    required this.step,
    required this.of,
    required this.accent,
  });
  final _Card card;
  final int step;
  final int of;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            '$step OF $of',
            style: text.labelLarge?.copyWith(
              color: Colors.white54,
              letterSpacing: 2,
            ),
          ),
          const SizedBox(height: 20),
          Container(
            width: 112,
            height: 112,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: accent.withValues(alpha: 0.14),
              border: Border.all(color: accent.withValues(alpha: 0.6)),
            ),
            child: Icon(card.icon, size: 56, color: accent),
          ),
          const SizedBox(height: 28),
          Text(
            card.title,
            textAlign: TextAlign.center,
            style: text.headlineMedium?.copyWith(fontWeight: FontWeight.w800),
          ),
          if (card.title2 != null)
            Text(
              card.title2!,
              textAlign: TextAlign.center,
              style: text.headlineMedium?.copyWith(
                fontWeight: FontWeight.w800,
                color: kRewardGold,
              ),
            ),
          const SizedBox(height: 14),
          Text(
            card.body,
            textAlign: TextAlign.center,
            style: text.titleMedium?.copyWith(height: 1.45, color: Colors.white70),
          ),
        ],
      ),
    );
  }
}
