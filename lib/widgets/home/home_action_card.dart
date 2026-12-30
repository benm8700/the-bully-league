import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../neon_dialog.dart';

/// The shared Home mode button - Play, Watch, Main Stage.
///
/// All three boxes are the SAME size, centred down the middle, with the icon +
/// word centred inside. A [badge] (Main Stage's COMING SOON) drops over the
/// middle as a pop-up; a [footer] (Play's 2x line) rides along the TOP edge on
/// its own, without shifting the centred word.
///
/// Finish (2026-10-30): a proper glossy-glass button - a depth gradient body, a
/// top gloss reflection + inner edge highlight, a soft bottom shadow, a richer
/// icon glow and a tight lit edge, so these read as tactile buttons rather than
/// flat neon outlines. The known-good "icon tile beside the label" version is
/// preserved at commit 4e9e3fb.
class HomeActionCard extends StatelessWidget {
  const HomeActionCard({
    super.key,
    required this.label,
    required this.icon,
    required this.onTap,
    required this.accent,
    required this.accentEnd,
    this.subtitle,
    this.badge,
    this.footer,
    this.enabled = true,
    this.onInfo,
  });

  /// The big button word, e.g. "PLAY". Use "\n" to stack (Main Stage).
  final String label;

  /// The glowing icon inside the box (use [neonIcon]).
  final Widget icon;

  final VoidCallback onTap;

  /// The mode's primary neon colour - the gradient start, the icon, the label.
  final Color accent;

  /// The box border's cooler second colour.
  final Color accentEnd;

  /// A small description line along the BOTTOM of the box (Play's "Roast a
  /// stranger", Watch's line), in the display serif. Fits inside without
  /// changing the box or word size.
  final String? subtitle;

  /// An optional pop-up pill dropped over the middle of the box (Main Stage's
  /// COMING SOON), with a dim scrim behind it.
  final Widget? badge;

  /// An optional small line along the top of the box (Play's 2x line).
  final Widget? footer;

  /// When false the box can't be tapped (Main Stage while COMING SOON).
  final bool enabled;

  /// When set, a small "?" in the top-right corner opens a brief explainer.
  final VoidCallback? onInfo;

  static const double _radius = 18;

  /// The door's icon. DESIGN SYSTEM v2 (2026-12-29): a plain icon in the
  /// activity colour, no glow - the card draws its tinted tile.
  static Widget neonIcon(IconData icon, Color color) =>
      Icon(icon, color: color, size: 28);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    // DESIGN SYSTEM v2: every door is the same calm card - dark fill, a thin
    // edge in the activity colour, a tinted icon tile, white title, grey
    // subtitle, chevron. The activity colour is a signpost, not a glow
    // (testers: the glowing gradients competed with everything).
    final body = Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(14),
            ),
            child: icon,
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (footer != null) ...[footer!, const SizedBox(height: 4)],
                // Shrinks to fit rather than cutting off ("ROAST A FRI...").
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    label.replaceAll('\n', ' '),
                    maxLines: 1,
                    style: TextStyle(
                      fontFamily: p.display,
                      color: Colors.white,
                      fontSize: 22,
                      height: 1.05,
                      letterSpacing: 0.4,
                      fontVariations: const [FontVariation('wght', 800)],
                    ),
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    subtitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: kMutedText,
                      fontSize: 13,
                      height: 1.25,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (onInfo != null)
            IconButton(
              tooltip: 'What is this?',
              onPressed: onInfo,
              icon: const Icon(Icons.help_outline_rounded, size: 20),
              color: kMutedText,
              visualDensity: VisualDensity.compact,
            )
          else
            const Icon(Icons.chevron_right_rounded, color: kMutedText),
        ],
      ),
    );

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 96),
      child: Material(
        color: kCard.withValues(alpha: 0.94),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(_radius),
          side: BorderSide(
            color: accent.withValues(alpha: enabled ? 0.7 : 0.3),
            width: 1.5,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? onTap : null,
          splashColor: accent.withValues(alpha: 0.14),
          highlightColor: accent.withValues(alpha: 0.08),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Opacity(opacity: enabled ? 1 : 0.55, child: body),
              if (badge != null) IgnorePointer(child: badge!),
            ],
          ),
        ),
      ),
    );
  }
}

/// The Main Stage gold, reused for the aspirational callout in a mode dialog.
const Color _kGold = Color(0xFFF8C73B);

/// A brief "what is this mode" dialog, used by the Home boxes' "?" buttons.
///
/// [highlight], when set, renders as an eye-catching callout beneath the body -
/// the Main Stage "prizes and fame" hook on the Play dialog (gold by default),
/// or the judges'-table hook on the Judge dialog. [highlightColor] tints it
/// (defaults to gold); [highlightLinkText] + [onHighlightTap] make a word
/// inside it a clickable link (which also closes the dialog first).
void showModeInfo(
  BuildContext context, {
  required String title,
  required String body,
  required Color accent,
  String? highlight,
  Color? highlightColor,
  String? highlightLinkText,
  VoidCallback? onHighlightTap,
}) {
  final p = context.palette;
  showDialog<void>(
    context: context,
    builder: (ctx) => NeonDialog(
      backgroundColor: kCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: kCardBorder),
      ),
      title: Text(
        title,
        style: TextStyle(
          fontFamily: p.display,
          color: accent,
          fontSize: 22,
          fontVariations: [
            const FontVariation('wght', 680),
            FontVariation('wdth', p.displayWidth),
            const FontVariation('opsz', 22),
          ],
        ),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            body,
            style: const TextStyle(
              color: Colors.white70,
              height: 1.4,
              fontSize: 14.5,
            ),
          ),
          if (highlight != null) ...[
            const SizedBox(height: 16),
            _HighlightCallout(
              text: highlight,
              color: highlightColor ?? _kGold,
              linkText: highlightLinkText,
              onTap: onHighlightTap == null
                  ? null
                  : () {
                      Navigator.of(ctx).pop();
                      onHighlightTap();
                    },
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Got it'),
        ),
      ],
    ),
  );
}

/// The aspirational callout inside a mode dialog: a tinted box with a trophy
/// and a line of text, optionally with one word turned into a brighter,
/// underlined link. Owns its tap recogniser so it is disposed cleanly.
class _HighlightCallout extends StatefulWidget {
  const _HighlightCallout({
    required this.text,
    required this.color,
    this.linkText,
    this.onTap,
  });

  final String text;
  final Color color;
  final String? linkText;
  final VoidCallback? onTap;

  @override
  State<_HighlightCallout> createState() => _HighlightCalloutState();
}

class _HighlightCalloutState extends State<_HighlightCallout> {
  TapGestureRecognizer? _recognizer;

  @override
  void initState() {
    super.initState();
    if (widget.linkText != null && widget.onTap != null) {
      _recognizer = TapGestureRecognizer()..onTap = widget.onTap;
    }
  }

  @override
  void dispose() {
    _recognizer?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color;
    final baseStyle = TextStyle(
      color: color,
      fontWeight: FontWeight.w700,
      height: 1.3,
      fontSize: 13.5,
    );

    final link = widget.linkText;
    final idx = link == null ? -1 : widget.text.indexOf(link);
    final Widget textWidget;
    if (link != null && idx >= 0 && _recognizer != null) {
      // The link word is brighter (lerped toward white) and underlined, so it
      // reads as tappable against the rest of the callout.
      final linkColor = Color.lerp(color, Colors.white, 0.4)!;
      textWidget = Text.rich(
        TextSpan(
          style: baseStyle,
          children: [
            TextSpan(text: widget.text.substring(0, idx)),
            TextSpan(
              text: link,
              style: TextStyle(
                color: linkColor,
                fontWeight: FontWeight.w900,
                decoration: TextDecoration.underline,
                decorationColor: linkColor,
              ),
              recognizer: _recognizer,
            ),
            TextSpan(text: widget.text.substring(idx + link.length)),
          ],
        ),
      );
    } else {
      textWidget = Text(widget.text, style: baseStyle);
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Icon(Icons.emoji_events, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(child: textWidget),
        ],
      ),
    );
  }
}
