import 'package:flutter/material.dart';

/// NeoDesk v4 Soft-3D Layered design tokens & reusable tactile UI primitives.
/// Soft misty cool-white canvas, top-lit floating cards with multi-layer blue-gray
/// shadows, recessed input wells, and low-contrast periwinkle accents.
class NeoGlassColors {
  NeoGlassColors._();

  // Soft periwinkle accent palette (harmonious, low-glare)
  static const Color accent = Color(0xFF6E87F2);
  static const Color accentDeep = Color(0xFF5770DF);
  static const Color accentCyan = Color(0xFF83B8F8);
  static const Color accentSoft = Color(0xFFEEF2FE);
  static const Color accentSoftBottom = Color(0xFFE2E9FE);

  static const LinearGradient accentGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xFFF3F6FF), accentSoftBottom],
  );

  // Layer 0: soft misty canvas
  static const Color canvasTop = Color(0xFFF2F4FA);
  static const Color canvasMid = Color(0xFFEAEEF7);
  static const Color canvasBottom = Color(0xFFE5EAF5);

  // Recessed well surface
  static const Color wellTop = Color(0xFFE3E8F3);
  static const Color wellBottom = Color(0xFFECEFF7);

  // Soft slate typography (reduced glare, clear hierarchy)
  static const Color inkPrimary = Color(0xFF2E3A4F);
  static const Color inkSecondary = Color(0xFF6E7B91);
  static const Color inkMuted = Color(0xFF7F8BA1);

  // Semantic low-saturation accents
  static const Color success = Color(0xFF4EC49E);
  static const Color successBg = Color(0x1F4EC49E);
  static const Color warning = Color(0xFFE09F4B);
  static const Color warningBg = Color(0x1FE09F4B);
  static const Color danger = Color(0xFFD9726B);
  static const Color dangerBg = Color(0xFFFCEEEB);

  // Blue-gray ambient shadow tint
  static const Color shadowTint = Color(0xFF4A5C8A);

  // Dark fallback tokens (if user manually switches to Dark Theme)
  static const Color darkCanvasTop = Color(0xFF101624);
  static const Color darkCanvasBottom = Color(0xFF172033);

  static Color primaryText(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFEBF0F8)
        : inkPrimary;
  }

  static Color secondaryText(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF99A7BD)
        : inkSecondary;
  }

  static Color mutedText(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF8391A8)
        : inkMuted;
  }

  /// Opaque surface for bottom sheets and dialogs so they match the canvas.
  static Color sheetSurface(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF1A2234)
        : canvasTop;
  }

  static Color glassSurface(BuildContext context, {double opacity = 0.96}) {
    if (Theme.of(context).brightness == Brightness.dark) {
      return const Color(0xFF1E293B).withOpacity(opacity);
    }
    return Colors.white.withOpacity(opacity);
  }

  static Color glassBorder(BuildContext context, {double opacity = 0.95}) {
    if (Theme.of(context).brightness == Brightness.dark) {
      return Colors.white.withOpacity(0.10);
    }
    return const Color(0xFF8295C6).withOpacity(0.16);
  }

  static Color glassHairline(BuildContext context) {
    if (Theme.of(context).brightness == Brightness.dark) {
      return Colors.white.withOpacity(0.08);
    }
    return const Color(0xFF8295C6).withOpacity(0.15);
  }
}

/// Layer 0 misty light canvas that lets floating white cards lift off with soft depth.
class NeoGlassBackground extends StatelessWidget {
  final Widget child;

  const NeoGlassBackground({Key? key, required this.child}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: isDark ? const [0.0, 1.0] : const [0.0, 0.52, 1.0],
          colors: isDark
              ? const [
                  NeoGlassColors.darkCanvasTop,
                  NeoGlassColors.darkCanvasBottom,
                ]
              : const [
                  NeoGlassColors.canvasTop,
                  NeoGlassColors.canvasMid,
                  NeoGlassColors.canvasBottom,
                ],
        ),
      ),
      child: child,
    );
  }
}

/// Layer 1 floating top-lit card with crisp rim highlight and multi-layer soft shadows.
class NeoGlassCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final double borderRadius;
  final double blurSigma;
  final double opacity;
  final Color? tintColor;
  final VoidCallback? onTap;

  const NeoGlassCard({
    Key? key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.margin,
    this.borderRadius = 16,
    this.blurSigma = 0,
    this.opacity = 1.0,
    this.tintColor,
    this.onTap,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(borderRadius);

    final decoration = BoxDecoration(
      borderRadius: radius,
      color: tintColor,
      gradient: tintColor == null
          ? LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: isDark
                  ? [
                      const Color(0xFF232F46).withOpacity(opacity),
                      const Color(0xFF1C2639).withOpacity(opacity),
                    ]
                  : [
                      Colors.white.withOpacity(opacity),
                      const Color(0xFFFAFBFD).withOpacity(opacity),
                    ],
            )
          : null,
      border: Border.all(
        color: isDark
            ? Colors.white.withOpacity(0.09)
            : const Color(0xFF8295C6).withOpacity(0.14),
        width: 1.0,
      ),
      boxShadow: isDark
          ? [
              BoxShadow(
                color: Colors.black.withOpacity(0.28),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ]
          : [
              BoxShadow(
                color: NeoGlassColors.shadowTint.withOpacity(0.055),
                blurRadius: 3,
                offset: const Offset(0, 1),
              ),
              BoxShadow(
                color: NeoGlassColors.shadowTint.withOpacity(0.105),
                blurRadius: 20,
                spreadRadius: -5,
                offset: const Offset(0, 8),
              ),
            ],
    );

    Widget content = Padding(padding: padding, child: child);
    if (onTap != null) {
      content = Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: content,
        ),
      );
    }

    return Container(
      margin: margin,
      decoration: decoration,
      child: ClipRRect(
        borderRadius: radius,
        child: content,
      ),
    );
  }
}

/// Soft recessed well for search inputs, segmented control tracks, and IP/password fields.
class NeoRecessedWell extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double borderRadius;

  const NeoRecessedWell({
    Key? key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    this.borderRadius = 13,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: isDark
              ? const [Color(0xFF131B2C), Color(0xFF172134)]
              : const [NeoGlassColors.wellTop, NeoGlassColors.wellBottom],
        ),
        border: Border.all(
          color: isDark
              ? Colors.white.withOpacity(0.06)
              : const Color(0xFF8295C6).withOpacity(0.16),
          width: 1.0,
        ),
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.white.withOpacity(0.85),
                  blurRadius: 0,
                  offset: const Offset(0, 1),
                ),
              ],
      ),
      child: child,
    );
  }
}

/// Compact soft status pill with optional softly glowing indicator dot.
class NeoGlassBadge extends StatelessWidget {
  final String label;
  final Color color;
  final bool showDot;
  final IconData? icon;

  const NeoGlassBadge({
    Key? key,
    required this.label,
    required this.color,
    this.showDot = false,
    this.icon,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withOpacity(0.20), width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showDot) ...[
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: color.withOpacity(0.32),
                    blurRadius: 4,
                    spreadRadius: 1,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
          ],
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: color,
              height: 1.1,
            ),
          ),
        ],
      ),
    );
  }
}

/// Tactile soft-3D pastel pill button (primary = soft periwinkle pillow, secondary = frosted white pillow).
class NeoGlassButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool primary;
  final bool compact;
  final bool danger;

  const NeoGlassButton({
    Key? key,
    required this.label,
    this.icon,
    required this.onPressed,
    this.primary = true,
    this.compact = false,
    this.danger = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final disabled = onPressed == null;
    final radius = BorderRadius.circular(compact ? 10 : 12);
    final pad = compact
        ? const EdgeInsets.symmetric(horizontal: 14, vertical: 9)
        : const EdgeInsets.symmetric(horizontal: 16, vertical: 12);

    late final LinearGradient bg;
    late final Color borderCol;
    late final Color fgCol;
    late final Color shadowCol;

    if (danger) {
      bg = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: isDark
            ? [const Color(0xFF472529), const Color(0xFF3A1E22)]
            : const [Color(0xFFFFF7F6), Color(0xFFFCE8E6)],
      );
      borderCol = NeoGlassColors.danger.withOpacity(0.24);
      fgCol = NeoGlassColors.danger;
      shadowCol = NeoGlassColors.danger.withOpacity(0.16);
    } else if (primary) {
      bg = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: isDark
            ? [const Color(0xFF394B8B), const Color(0xFF2D3C73)]
            : const [Color(0xFFF3F6FF), NeoGlassColors.accentSoftBottom],
      );
      borderCol = NeoGlassColors.accent.withOpacity(isDark ? 0.40 : 0.25);
      fgCol = isDark ? const Color(0xFFDDE6FF) : NeoGlassColors.accentDeep;
      shadowCol = NeoGlassColors.accent.withOpacity(0.20);
    } else {
      bg = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: isDark
            ? [const Color(0xFF26324A), const Color(0xFF1F2A3E)]
            : const [Color(0xFFFFFFFF), Color(0xFFF1F4FA)],
      );
      borderCol = isDark
          ? Colors.white.withOpacity(0.12)
          : const Color(0xFF8295C6).withOpacity(0.22);
      fgCol = NeoGlassColors.primaryText(context);
      shadowCol = NeoGlassColors.shadowTint.withOpacity(0.10);
    }

    return NeoPressScale(
      enabled: !disabled,
      child: Opacity(
        opacity: disabled ? 0.48 : 1.0,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: bg,
            borderRadius: radius,
            border: Border.all(color: borderCol, width: 1.0),
            boxShadow: disabled
                ? null
                : [
                    BoxShadow(
                      color: shadowCol,
                      blurRadius: 6,
                      spreadRadius: -1,
                      offset: const Offset(0, 2),
                    ),
                  ],
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: radius,
              onTap: onPressed,
              child: Padding(
                padding: pad,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (icon != null) ...[
                      Icon(icon, size: compact ? 15 : 17, color: fgCol),
                      const SizedBox(width: 6),
                    ],
                    Text(
                      label,
                      style: TextStyle(
                        color: fgCol,
                        fontSize: compact ? 12.5 : 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Subtle press-down scale so buttons feel tactile. Uses a raw [Listener]
/// so it never competes with the child's own tap gestures.
class NeoPressScale extends StatefulWidget {
  final Widget child;
  final bool enabled;
  final double pressedScale;

  const NeoPressScale({
    Key? key,
    required this.child,
    this.enabled = true,
    this.pressedScale = 0.96,
  }) : super(key: key);

  @override
  State<NeoPressScale> createState() => _NeoPressScaleState();
}

class _NeoPressScaleState extends State<NeoPressScale> {
  bool _pressed = false;

  void _set(bool v) {
    if (!widget.enabled || _pressed == v) return;
    setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _pressed ? widget.pressedScale : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

/// Soft-3D tactile square-rounded icon button for headers and copy/refresh controls.
class NeoIconButton extends StatelessWidget {
  final IconData icon;
  final String? tooltip;
  final VoidCallback? onPressed;
  final double size;
  final Color? iconColor;

  const NeoIconButton({
    Key? key,
    required this.icon,
    this.tooltip,
    this.onPressed,
    this.size = 38,
    this.iconColor,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(10);
    final btn = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: isDark
              ? const [Color(0xFF26324A), Color(0xFF1F2A3E)]
              : const [Color(0xFFFFFFFF), Color(0xFFF2F5FC)],
        ),
        border: Border.all(
          color: isDark
              ? Colors.white.withOpacity(0.10)
              : const Color(0xFF8295C6).withOpacity(0.16),
        ),
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: NeoGlassColors.shadowTint.withOpacity(0.10),
                  blurRadius: 5,
                  offset: const Offset(0, 2),
                ),
              ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: radius,
          onTap: onPressed,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(
              icon,
              size: size * 0.50,
              color: iconColor ?? NeoGlassColors.secondaryText(context),
            ),
          ),
        ),
      ),
    );
    final Widget styled = NeoPressScale(
      enabled: onPressed != null,
      pressedScale: 0.92,
      child: Opacity(opacity: onPressed == null ? 0.45 : 1.0, child: btn),
    );
    if (tooltip != null && tooltip!.isNotEmpty) {
      return Tooltip(message: tooltip!, child: styled);
    }
    return styled;
  }
}

/// Miniature soft-3D remote desktop monitor preview badge for device cards.
class NeoMiniScreenThumbnail extends StatelessWidget {
  final IconData icon;
  final List<Color> gradientColors;
  final Color iconColor;
  final bool offline;

  const NeoMiniScreenThumbnail({
    Key? key,
    required this.icon,
    required this.gradientColors,
    required this.iconColor,
    this.offline = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: 50,
      height: 38,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: offline
              ? (isDark
                  ? const [Color(0xFF232C3F), Color(0xFF1B2333)]
                  : const [Color(0xFFECEFF6), Color(0xFFE1E6F0)])
              : gradientColors,
        ),
        border: Border.all(
          color: isDark ? Colors.white.withOpacity(0.14) : Colors.white,
          width: 1.5,
        ),
        boxShadow: offline
            ? null
            : [
                BoxShadow(
                  color: NeoGlassColors.shadowTint.withOpacity(0.16),
                  blurRadius: 8,
                  spreadRadius: -2,
                  offset: const Offset(0, 3),
                ),
              ],
      ),
      child: Stack(
        children: [
          Positioned(
            top: 4,
            left: 5,
            child: Row(
              children: [
                Container(
                  width: 3.5,
                  height: 3.5,
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.82),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 2.5),
                Container(
                  width: 3.5,
                  height: 3.5,
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.55),
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ),
          ),
          Center(
            child: Icon(
              icon,
              size: 18,
              color: offline
                  ? NeoGlassColors.mutedText(context)
                  : iconColor,
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              margin: const EdgeInsets.only(bottom: 3),
              width: 16,
              height: 2,
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(offline ? 0.45 : 0.85),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Crisp NeoDesk Cosmic Portal app icon rendered cleanly from assets/icon.png.
class NeoAppIcon extends StatelessWidget {
  final double size;

  const NeoAppIcon({Key? key, this.size = 36}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.24),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF556BB9).withOpacity(0.22),
            blurRadius: size > 40 ? 14 : 8,
            spreadRadius: -2,
            offset: Offset(0, size > 40 ? 5 : 2),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.24),
        child: Image.asset(
          'assets/icon.png',
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => Container(
            color: NeoGlassColors.accentSoft,
            child: Icon(
              Icons.desktop_windows_rounded,
              size: size * 0.56,
              color: NeoGlassColors.accent,
            ),
          ),
        ),
      ),
    );
  }
}
