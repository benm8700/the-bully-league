import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../screens/moderation/report_screen.dart';
import '../screens/settings/blocked_players_screen.dart' show confirmBlock;
import 'neon_dialog.dart';

/// One person a [ReportBlockButton] can act on.
typedef ReportBlockPerson = ({String uid, String name});

/// REPORT + BLOCK, EVERYWHERE TWO PLAYERS MEET (Apple guideline 1.2).
///
/// One quiet icon that opens a small neon sheet with "Report NAME" (the
/// existing [ReportScreen], pre-filled with the person and the battle when
/// there is one) and "Block NAME" (the shared [confirmBlock] dialog, then
/// `setBlocked`). Deliberately a tucked-away icon, not a prominent flag - the
/// same discipline as the feed's ⋮ - so it costs almost no room on screens
/// where the video is the point.
///
/// Your own uid is always filtered out, so a list of both players works on a
/// screen you might be in yourself. Renders nothing when nobody is left.
class ReportBlockButton extends StatelessWidget {
  const ReportBlockButton({
    super.key,
    required this.people,
    this.matchId,
    this.onBlocked,
    this.icon = Icons.more_horiz_rounded,
    this.size = 22,
    this.color,
    this.backdrop = false,
  });

  final List<ReportBlockPerson> people;

  /// The battle, if there is one, attached to the report for context.
  final String? matchId;

  /// Called after a block went through, e.g. to leave the screen.
  final ValueChanged<String>? onBlocked;

  final IconData icon;
  final double size;
  final Color? color;

  /// A small dark disc behind the icon, for use over live video.
  final bool backdrop;

  @override
  Widget build(BuildContext context) {
    final me = FirebaseAuth.instance.currentUser?.uid;
    final others = people
        .where((p) => p.uid.isNotEmpty && p.uid != me)
        .toList();
    if (others.isEmpty) return const SizedBox.shrink();
    final button = IconButton(
      icon: Icon(icon, size: size, color: color),
      tooltip: 'Report or block',
      visualDensity: VisualDensity.compact,
      onPressed: () => showReportBlockSheet(
        context,
        people: others,
        matchId: matchId,
        onBlocked: onBlocked,
      ),
    );
    if (!backdrop) return button;
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.black.withValues(alpha: 0.35),
      ),
      child: button,
    );
  }
}

/// Opens the report screen for [uid]; [matchId] is optional (a profile or a
/// challenge has no battle).
Future<void> openReport(BuildContext context, String uid, {String? matchId}) {
  return Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => ReportScreen(reportedUserId: uid, matchId: matchId),
    ),
  );
}

/// Confirms and applies a block, never throwing (a dropped connection shows
/// a friendly snackbar rather than an exception). True if it went through.
Future<bool> blockPlayer(BuildContext context, String uid, String name) async {
  try {
    return await confirmBlock(context, uid, name);
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Couldn't block them. Try again.")),
      );
    }
    return false;
  }
}

/// The sheet behind [ReportBlockButton]: Report and Block per person.
Future<void> showReportBlockSheet(
  BuildContext context, {
  required List<ReportBlockPerson> people,
  String? matchId,
  ValueChanged<String>? onBlocked,
}) async {
  final picked = await showNeonSheet<(String, ReportBlockPerson)>(
    context: context,
    showDragHandle: true,
    builder: (sheetCtx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final p in people) ...[
            ListTile(
              leading: const Icon(Icons.flag_outlined),
              title: Text('Report ${p.name}'),
              onTap: () => Navigator.of(sheetCtx).pop(('report', p)),
            ),
            ListTile(
              leading: const Icon(Icons.block),
              title: Text('Block ${p.name}'),
              onTap: () => Navigator.of(sheetCtx).pop(('block', p)),
            ),
          ],
        ],
      ),
    ),
  );
  if (picked == null || !context.mounted) return;
  final (action, person) = picked;
  if (action == 'report') {
    await openReport(context, person.uid, matchId: matchId);
  } else if (await blockPlayer(context, person.uid, person.name)) {
    onBlocked?.call(person.uid);
  }
}
