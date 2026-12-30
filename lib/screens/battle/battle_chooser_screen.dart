import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../../widgets/home/daily_window_strip.dart';
import '../../widgets/home/home_action_card.dart';
import '../friends/challenge_screen.dart';

/// THE BATTLE SCREEN (2026-12-29, developer's call): Home has ONE "Battle"
/// door, and this is where you pick what kind. Roast a Friend sits first on
/// purpose - it is the growth engine and never hits an empty lobby.
///
/// Ranked Riff Off only opens while `config/faceOff.enabled` is true; until
/// then its card is shown greyed with COMING SOON so nobody queues into a line
/// that is switched off. Friend Riff Offs live on the Roast a Friend screen
/// (the Roast battle | Riff Off switch) and work either way.
class BattleChooserScreen extends StatefulWidget {
  const BattleChooserScreen({super.key, required this.startMatch});

  /// Home's own start-a-match flow (entitlement check, setup, consent, camera
  /// check, queue) - passed in so there is exactly one copy of it.
  final Future<void> Function(BuildContext context, String mode) startMatch;

  @override
  State<BattleChooserScreen> createState() => _BattleChooserScreenState();
}

class _BattleChooserScreenState extends State<BattleChooserScreen> {
  bool _riffOffOpen = false;

  @override
  void initState() {
    super.initState();
    FirebaseFirestore.instance
        .collection('config')
        // The live config doc keeps its original id (renaming it would
        // need a data migration); it is the Riff Off switch.
        .doc('faceOff')
        .get()
        .then((snap) {
          if (mounted) {
            setState(() => _riffOffOpen = snap.data()?['enabled'] == true);
          }
        })
        .catchError((_) {}); // unreadable = closed
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Battle')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          HomeActionCard(
            label: 'ROAST A FRIEND',
            icon: HomeActionCard.neonIcon(Icons.group, kBrandPink),
            accent: kBrandPink,
            accentEnd: kBrandPink,
            subtitle: 'Challenge someone you know',
            onTap: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const ChallengeScreen())),
            onInfo: () => showModeInfo(
              context,
              title: 'Roast a friend',
              body:
                  'Pick someone you know and challenge them by text or '
                  'username, to a Roast Battle or a Riff Off. If they are not '
                  'on the app yet, your challenge is waiting when they join. '
                  'No intro video or selfie needed.',
              highlight:
                  'Strangers judge it and settle who won. Roasting a friend '
                  'does not count toward your global rank.',
              accent: kBrandPink,
            ),
          ),
          const SizedBox(height: 18),
          HomeActionCard(
            label: 'RANKED ROAST',
            icon: HomeActionCard.neonIcon(Icons.mic, kRankedPurple),
            accent: kRankedPurple,
            accentEnd: kRankedPurple,
            subtitle: 'Take turns roasting a stranger',
            footer: const DailyWindowStrip(compact: true, color: kRankedPurple),
            onTap: () => widget.startMatch(context, 'ranked'),
            onInfo: () => showModeInfo(
              context,
              title: 'Ranked Roast Battle',
              body:
                  "You're matched with a random stranger. Take turns "
                  'roasting, 15 seconds a turn, 3 rounds. The crowd votes on '
                  'who won.',
              highlight: 'Counts toward your global rank. Win to climb.',
              accent: kRankedPurple,
            ),
          ),
          const SizedBox(height: 18),
          HomeActionCard(
            label: 'RANKED RIFF OFF',
            icon: HomeActionCard.neonIcon(Icons.flash_on, kRiffOffCyan),
            accent: kRiffOffCyan,
            accentEnd: kRiffOffCyan,
            subtitle: 'Same prompts, same time, vs a stranger',
            enabled: _riffOffOpen,
            badge: _riffOffOpen ? null : const _ComingSoon(),
            footer: _riffOffOpen
                ? const DailyWindowStrip(compact: true, color: kRiffOffCyan)
                : null,
            onTap: () => widget.startMatch(context, 'improv'),
            onInfo: () => showModeInfo(
              context,
              title: 'Ranked Riff Off',
              body:
                  'You and a random stranger get the same 3 prompts and riff '
                  'on each one at the same time, 15 seconds each. You can\'t '
                  'see or hear each other. The crowd watches both sets and '
                  'votes on who was funnier.',
              highlight:
                  'Counts toward your Riff Off rank, separate from your '
                  'roast rank.',
              accent: kRiffOffCyan,
            ),
          ),
        ],
      ),
    );
  }
}

class _ComingSoon extends StatelessWidget {
  const _ComingSoon();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: kControlBorder),
      ),
      child: const Text(
        'COMING SOON',
        style: TextStyle(
          color: kSoftText,
          fontWeight: FontWeight.w800,
          fontSize: 12,
          letterSpacing: 1.2,
        ),
      ),
    );
  }
}
