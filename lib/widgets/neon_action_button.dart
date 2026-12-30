import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// THE MAIN BUTTON - one per screen (design system v2, 2026-12-29).
///
/// Testers found the old lit gradient + gloss + glow competed with everything
/// else on screen, so the everyday main action is now a plain SOLID pill in
/// the brand pink (#FF2E9A), the same shape and size on every page. Glow is
/// for moments only: battle-screen buttons pass [lit] to keep their neon.
/// Gold buttons (rewards) pass gold [colors]; text turns dark on light fills.
class NeonActionButton extends StatefulWidget {
  const NeonActionButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.busy = false,
    this.colors = const [kBrandPink],
    this.glow = kBrandPink,
    this.compact = false,
    this.lit = false,
  });

  /// A shorter (48px) version for inside cards.
  final bool compact;

  final String label;
  final IconData? icon;

  /// Null disables the button (dimmed).
  final VoidCallback? onPressed;

  /// Shows a spinner in place of the label.
  final bool busy;

  /// Fill colour (the first entry; a second entry only matters when [lit]).
  final List<Color> colors;

  /// Halo colour when [lit].
  final Color glow;

  /// A big moment (battle screen): keep the neon gradient and glow.
  final bool lit;

  @override
  State<NeonActionButton> createState() => _NeonActionButtonState();
}

class _NeonActionButtonState extends State<NeonActionButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final enabled = widget.onPressed != null && !widget.busy;
    final height = widget.compact ? 48.0 : 52.0;
    final fill = widget.colors.first;
    final ink = fill.computeLuminance() > 0.5
        ? const Color(0xFF1A1300)
        : Colors.white;

    final label = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (widget.icon != null) ...[
          Icon(widget.icon, color: ink, size: widget.compact ? 19 : 21),
          const SizedBox(width: 8),
        ],
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              widget.label,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontFamily: p.display,
                color: ink,
                fontSize: widget.compact ? 16 : 17,
                letterSpacing: 0.3,
                height: 1,
                fontVariations: const [FontVariation('wght', 700)],
              ),
            ),
          ),
        ),
      ],
    );

    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      child: GestureDetector(
        onTapDown: enabled ? (_) => setState(() => _down = true) : null,
        onTapCancel: () => setState(() => _down = false),
        onTapUp: enabled ? (_) => setState(() => _down = false) : null,
        onTap: enabled ? widget.onPressed : null,
        child: AnimatedScale(
          scale: _down ? 0.97 : 1,
          duration: const Duration(milliseconds: 90),
          child: AnimatedOpacity(
            opacity: enabled || widget.busy ? 1 : 0.45,
            duration: const Duration(milliseconds: 150),
            child: Container(
              height: height,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              decoration: ShapeDecoration(
                shape: const StadiumBorder(),
                color: widget.lit ? null : fill,
                gradient: widget.lit && widget.colors.length > 1
                    ? LinearGradient(colors: widget.colors)
                    : null,
                shadows: widget.lit && enabled
                    ? [
                        BoxShadow(
                          color: widget.glow.withValues(alpha: 0.55),
                          blurRadius: 18,
                          offset: const Offset(0, 3),
                        ),
                      ]
                    : null,
              ),
              child: Center(
                child: widget.busy
                    ? SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: ink,
                        ),
                      )
                    : label,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
