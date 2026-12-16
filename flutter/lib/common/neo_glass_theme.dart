import 'package:flutter/material.dart';

/// NeoDesk "Light" design tokens and shared UI primitives.
///
/// Flat paper-white surfaces, 1px hairline borders, at most one faint shadow,
/// and a single solid accent that matches the outline app icon. The class and
/// widget names are kept from the earlier glass theme so call sites stay put.
class NeoGlassColors {
  NeoGlassColors._();

  static const Color accent = Color(0xFF5B74E8);
  static const Color accentDeep = Color(0xFF4A61D1);
  static const Color accentCyan = Color(0xFF7FB2F5);
  static const Color accentSoft = Color(0xFFEEF1FD);
  static const Color accentSoftBottom = Color(0xFFEEF1FD);

  static const LinearGradient accentGradient = LinearGradient(
    colors: [accentSoft, accentSoft],
  );

  static const Color canvasTop = Color(0xFFF5F6FA);
  static const Color canvasMid = Color(0xFFF5F6FA);
  static const Color canvasBottom = Color(0xFFF5F6FA);

  static const Color wellTop = Color(0xFFEEF0F5);
  static const Color wellBottom = Color(0xFFEEF0F5);

  static const Color inkPrimary = Color(0xFF23293A);
  static const Color inkSecondary = Color(0xFF5F6B80);
  static const Color inkMuted = Color(0xFF7F8BA1);

  static const Color success = Color(0xFF2FB487);
  static const Color successBg = Color(0x1F2FB487);
  static const Color warning = Color(0xFFE0952F);
  static const Color warningBg = Color(0x1FE0952F);
  static const Color danger = Color(0xFFDD5B52);
  static const Color dangerBg = Color(0xFFFDF0EF);

  static const Color shadowTint = Color(0xFF1F2A44);

  static const Color darkCanvasTop = Color(0xFF0F131C);
  static const Color darkCanvasBottom = Color(0xFF0F131C);

  static const Color _darkSurface = Color(0xFF171C27);
  static const Color _darkWell = Color(0xFF121722);

  static bool _dark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;

  static Color primaryText(BuildContext context) =>
      _dark(context) ? const Color(0xFFE8ECF3) : inkPrimary;

  static Color secondaryText(BuildContext context) =>
      _dark(context) ? const Color(0xFF9AA5B8) : inkSecondary;

  static Color mutedText(BuildContext context) =>
      _dark(context) ? const Color(0xFF7D889C) : inkMuted;

  /// Opaque surface for bottom sheets and dialogs so they match the canvas.
  static Color sheetSurface(BuildContext context) =>
      _dark(context) ? _darkSurface : Colors.white;

  static Color glassSurface(BuildContext context, {double opacity = 0.96}) =>
      (_dark(context) ? _darkSurface : Colors.white).withOpacity(opacity);

  static Color glassBorder(BuildContext context, {double opacity = 0.95}) =>
      _dark(context) ? Colors.white.withOpacity(0.07) : const Color(0xFFE4E7EE);

  static Color glassHairline(BuildContext context) =>
      _dark(context) ? Colors.white.withOpacity(0.06) : const Color(0xFFE9ECF2);
}

/// Flat canvas behind every page.
class NeoGlassBackground extends StatelessWidget {
  final Widget child;

  const NeoGlassBackground({Key? key, required this.child}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: NeoGlassColors._dark(context)
          ? NeoGlassColors.darkCanvasTop
          : NeoGlassColors.canvasTop,
      child: child,
    );
  }
}

/// White card with a hairline border and one faint shadow.
class NeoGlassCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final double borderRadius;
  final double opacity;
  final Color? tintColor;
  final VoidCallback? onTap;

  const NeoGlassCard({
    Key? key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.margin,
    this.borderRadius = 14,
    this.opacity = 1.0,
    this.tintColor,
    this.onTap,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final isDark = NeoGlassColors._dark(context);
    final radius = BorderRadius.circular(borderRadius);
    final base = tintColor ??
        (isDark ? NeoGlassColors._darkSurface : Colors.white)
            .withOpacity(opacity);

    Widget content = Padding(padding: padding, child: child);
    if (onTap != null) {
      content = Material(
        color: Colors.transparent,
        child: InkWell(borderRadius: radius, onTap: onTap, child: content),
      );
    }

    return Container(
      margin: margin,
      decoration: BoxDecoration(
        color: base,
        borderRadius: radius,
        border: Border.all(color: NeoGlassColors.glassBorder(context)),
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: NeoGlassColors.shadowTint.withOpacity(0.035),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
      ),
      child: ClipRRect(borderRadius: radius, child: content),
    );
  }
}

/// Flat tinted field for search inputs, segmented tracks and IP displays.
class NeoRecessedWell extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double borderRadius;

  const NeoRecessedWell({
    Key? key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    this.borderRadius = 12,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: NeoGlassColors._dark(context)
            ? NeoGlassColors._darkWell
            : NeoGlassColors.wellTop,
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      child: child,
    );
  }
}

/// Small status pill with an optional dot.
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
        color: color.withOpacity(0.10),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showDot) ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
          ],
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: color,
                height: 1.1,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Primary = solid accent, secondary = white with hairline, danger = soft red.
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
    final isDark = NeoGlassColors._dark(context);
    final disabled = onPressed == null;
    final radius = BorderRadius.circular(compact ? 9 : 11);
    final pad = compact
        ? const EdgeInsets.symmetric(horizontal: 14, vertical: 9)
        : const EdgeInsets.symmetric(horizontal: 16, vertical: 12);

    final Color bg;
    final Color fg;
    final Color? border;
    if (danger) {
      bg = isDark
          ? NeoGlassColors.danger.withOpacity(0.16)
          : NeoGlassColors.dangerBg;
      fg = NeoGlassColors.danger;
      border = null;
    } else if (primary) {
      bg = NeoGlassColors.accent;
      fg = Colors.white;
      border = null;
    } else {
      bg = isDark ? const Color(0xFF1F2532) : Colors.white;
      fg = NeoGlassColors.primaryText(context);
      border = NeoGlassColors.glassBorder(context);
    }

    return NeoPressScale(
      enabled: !disabled,
      child: Opacity(
        opacity: disabled ? 0.45 : 1.0,
        child: Material(
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: border == null ? BorderSide.none : BorderSide(color: border),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: Padding(
              padding: pad,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: compact ? 15 : 17, color: fg),
                    const SizedBox(width: 6),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: fg,
                        fontSize: compact ? 12.5 : 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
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

/// Square icon button with a hairline border, for headers and copy/refresh.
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
    final isDark = NeoGlassColors._dark(context);
    final radius = BorderRadius.circular(10);
    final btn = Material(
      color: isDark ? const Color(0xFF1B2130) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: NeoGlassColors.glassBorder(context)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: SizedBox(
          width: size,
          height: size,
          child: Icon(
            icon,
            size: size * 0.48,
            color: iconColor ?? NeoGlassColors.secondaryText(context),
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

/// Flat tinted tile with the host's OS icon, used on device cards.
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
    final isDark = NeoGlassColors._dark(context);
    final Color bg;
    if (offline) {
      bg = isDark ? NeoGlassColors._darkWell : NeoGlassColors.wellTop;
    } else {
      bg = gradientColors.isNotEmpty
          ? gradientColors.first
          : NeoGlassColors.accentSoft;
    }
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Icon(
        icon,
        size: 21,
        color: offline ? NeoGlassColors.mutedText(context) : iconColor,
      ),
    );
  }
}

/// The NeoDesk outline app icon from assets/icon.png.
class NeoAppIcon extends StatelessWidget {
  final double size;

  const NeoAppIcon({Key? key, this.size = 36}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(size * 0.225);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(color: NeoGlassColors.glassBorder(context)),
      ),
      child: ClipRRect(
        borderRadius: radius,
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
