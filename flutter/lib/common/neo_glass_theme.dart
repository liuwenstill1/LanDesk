import 'package:flutter/material.dart';

/// NeoDesk v9 "HyperOS Light" design tokens and shared UI primitives.
///
/// Light-grey canvas (#F5F5F7) + pure white large-radius cards (22px, zero
/// border, zero shadow) + clean HyperOS blue (#3482FF). Class and widget names
/// are kept stable so existing call sites automatically adopt the new palette.
class NeoGlassColors {
  NeoGlassColors._();

  static const double radiusCard = 22.0;
  static const double radiusSheet = 32.0;
  static const double radiusControl = 16.0;

  static const Color accent = Color(0xFF3482FF);
  static const Color accentDeep = Color(0xFF226CE8);
  static const Color accentCyan = Color(0xFF66A3FF);
  static const Color accentSoft = Color(0xFFEAF2FF);
  static const Color accentSoftBottom = Color(0xFFEAF2FF);

  static const LinearGradient accentGradient = LinearGradient(
    colors: [accentSoft, accentSoft],
  );

  static const Color canvasTop = Color(0xFFF5F5F7);
  static const Color canvasMid = Color(0xFFF5F5F7);
  static const Color canvasBottom = Color(0xFFF5F5F7);

  static const Color wellTop = Color(0xFFF2F3F5);
  static const Color wellBottom = Color(0xFFF2F3F5);

  static const Color inkPrimary = Color(0xFF000000);
  static const Color inkSecondary = Color(0xFF666666);
  static const Color inkMuted = Color(0xFF999999);

  static const Color success = Color(0xFF22B573);
  static const Color successBg = Color(0xFFE8F7EF);
  static const Color warning = Color(0xFFD9822B);
  static const Color warningBg = Color(0x1FD9822B);
  static const Color danger = Color(0xFFF23C3C);
  static const Color dangerBg = Color(0xFFFDECEC);

  static const Color shadowTint = Color(0xFF000000);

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

  static Color glassSurface(BuildContext context, {double opacity = 1.0}) =>
      (_dark(context) ? _darkSurface : Colors.white).withOpacity(opacity);

  static Color glassBorder(BuildContext context, {double opacity = 0.95}) =>
      _dark(context) ? Colors.white.withOpacity(0.07) : const Color(0xFFE9EAEE);

  static Color glassHairline(BuildContext context) =>
      _dark(context) ? Colors.white.withOpacity(0.06) : const Color(0xFFEDEDEF);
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

/// Pure white card separated from the light-grey canvas with a whisper-soft edge
/// and subtle diffuse elevation.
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
    this.borderRadius = NeoGlassColors.radiusCard,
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
        border: Border.all(
          color: isDark
              ? NeoGlassColors.glassBorder(context)
              : const Color(0x0B000000),
          width: 0.75,
        ),
        boxShadow: isDark
            ? null
            : const [
                BoxShadow(
                  color: Color(0x08000000),
                  blurRadius: 12,
                  offset: Offset(0, 2),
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
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    this.borderRadius = NeoGlassColors.radiusControl,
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
    final radius = BorderRadius.circular(compact ? 12 : NeoGlassColors.radiusControl);
    final pad = compact
        ? const EdgeInsets.symmetric(horizontal: 14, vertical: 9)
        : const EdgeInsets.symmetric(horizontal: 18, vertical: 13);

    final Color bg;
    final Color fg;
    if (danger) {
      bg = isDark
          ? NeoGlassColors.danger.withOpacity(0.16)
          : NeoGlassColors.dangerBg;
      fg = NeoGlassColors.danger;
    } else if (primary) {
      bg = NeoGlassColors.accent;
      fg = Colors.white;
    } else {
      bg = isDark ? const Color(0xFF1F2532) : NeoGlassColors.wellTop;
      fg = NeoGlassColors.primaryText(context);
    }

    return NeoPressScale(
      enabled: !disabled,
      child: Opacity(
        opacity: disabled ? 0.45 : 1.0,
        child: Material(
          color: bg,
          shape: RoundedRectangleBorder(borderRadius: radius),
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

/// Square icon button with subtle surface elevation, for headers and actions.
class NeoIconButton extends StatelessWidget {
  final IconData icon;
  final String? tooltip;
  final VoidCallback? onPressed;
  final double size;
  final Color? iconColor;
  final Color? backgroundColor;

  const NeoIconButton({
    Key? key,
    required this.icon,
    this.tooltip,
    this.onPressed,
    this.size = 38,
    this.iconColor,
    this.backgroundColor,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final isDark = NeoGlassColors._dark(context);
    final radius = BorderRadius.circular(12);
    final bg = backgroundColor ??
        (isDark ? const Color(0xFF1B2130) : Colors.white);
    final showHairline = !isDark && backgroundColor == null;
    final btn = Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: showHairline
            ? const BorderSide(color: Color(0x0F000000), width: 0.75)
            : BorderSide.none,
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

/// Smooth Apple/HyperOS-style capsule toggle switch replacing legacy Material 2 Switch.
class NeoSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;

  const NeoSwitch({
    Key? key,
    required this.value,
    required this.onChanged,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final isDark = NeoGlassColors._dark(context);
    final disabled = onChanged == null;
    final trackColor = value
        ? NeoGlassColors.accent
        : (isDark ? const Color(0xFF2B3242) : const Color(0xFFDFE2E8));

    return Semantics(
      toggled: value,
      enabled: !disabled,
      child: MouseRegion(
        cursor: disabled ? SystemMouseCursors.basic : SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: disabled ? null : () => onChanged!(!value),
          child: Opacity(
            opacity: disabled ? 0.45 : 1.0,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                width: 44,
                height: 26,
                padding: const EdgeInsets.all(2.5),
                decoration: BoxDecoration(
                  color: trackColor,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: AnimatedAlign(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  alignment:
                      value ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    width: 21,
                    height: 21,
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: Color(0x24000000),
                          blurRadius: 4,
                          offset: Offset(0, 1.5),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Soft-tinted square icon tile for settings, permissions, and control rows.
class NeoIconBadge extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;

  const NeoIconBadge({
    Key? key,
    required this.icon,
    required this.color,
    this.size = 34,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final isDark = NeoGlassColors._dark(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withOpacity(isDark ? 0.18 : 0.10),
        borderRadius: BorderRadius.circular(size * 0.30),
      ),
      child: Icon(icon, size: size * 0.52, color: color),
    );
  }
}

/// HyperOS / Apple-style segmented capsule tab bar for mode switching.
class NeoSegmentedTabs extends StatelessWidget {
  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onChanged;

  const NeoSegmentedTabs({
    Key? key,
    required this.labels,
    required this.selectedIndex,
    required this.onChanged,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final isDark = NeoGlassColors._dark(context);
    final trackColor =
        isDark ? const Color(0xFF1A202D) : const Color(0xFFE9EBF0);
    final activePill = isDark ? const Color(0xFF283144) : Colors.white;

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: trackColor,
        borderRadius: BorderRadius.circular(13),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: List.generate(labels.length, (index) {
          final active = index == selectedIndex;
          return MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (!active) onChanged(index);
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                padding:
                    const EdgeInsets.symmetric(horizontal: 15, vertical: 6.5),
                decoration: BoxDecoration(
                  color: active ? activePill : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: active && !isDark
                      ? const [
                          BoxShadow(
                            color: Color(0x14000000),
                            blurRadius: 6,
                            offset: Offset(0, 1.5),
                          ),
                        ]
                      : null,
                ),
                child: Text(
                  labels[index],
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    color: active
                        ? NeoGlassColors.primaryText(context)
                        : NeoGlassColors.secondaryText(context),
                  ),
                ),
              ),
            ),
          );
        }),
      ),
    );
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
    return ClipRRect(
      borderRadius: radius,
      child: Image.asset(
        'assets/icon.png',
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => Container(
          width: size,
          height: size,
          color: NeoGlassColors.accentSoft,
          child: Icon(
            Icons.desktop_windows_rounded,
            size: size * 0.56,
            color: NeoGlassColors.accent,
          ),
        ),
      ),
    );
  }
}

/// HyperOS-style floating bottom sheet (10px horizontal inset, 32px radius,
/// optional header, and standard Cancel + Primary action bar).
Future<T?> showNeoSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isDismissible = true,
  bool enableDrag = true,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withOpacity(0.32),
    builder: builder,
  );
}

class NeoSheet extends StatelessWidget {
  final String? title;
  final String? subtitle;
  final Widget child;
  final String? cancelLabel;
  final VoidCallback? onCancel;
  final String? primaryLabel;
  final VoidCallback? onPrimary;
  final bool primaryDanger;

  const NeoSheet({
    Key? key,
    this.title,
    this.subtitle,
    required this.child,
    this.cancelLabel,
    this.onCancel,
    this.primaryLabel,
    this.onPrimary,
    this.primaryDanger = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final bottomSafe = MediaQuery.of(context).padding.bottom;
    final hasActions = cancelLabel != null || primaryLabel != null;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        10,
        16,
        10,
        bottomInset + (bottomSafe > 14 ? bottomSafe : 14),
      ),
      child: Material(
        color: NeoGlassColors.sheetSurface(context),
        borderRadius: BorderRadius.circular(NeoGlassColors.radiusSheet),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (title != null)
                Text(
                  title!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    color: NeoGlassColors.primaryText(context),
                  ),
                ),
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  subtitle!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    color: NeoGlassColors.mutedText(context),
                  ),
                ),
              ],
              if (title != null || (subtitle != null && subtitle!.isNotEmpty))
                const SizedBox(height: 16),
              child,
              if (hasActions) ...[
                const SizedBox(height: 20),
                Row(
                  children: [
                    if (cancelLabel != null)
                      Expanded(
                        child: _NeoSheetActionButton(
                          label: cancelLabel!,
                          background: NeoGlassColors._dark(context)
                              ? const Color(0xFF1F2532)
                              : NeoGlassColors.wellTop,
                          foreground: NeoGlassColors.primaryText(context),
                          onPressed:
                              onCancel ?? () => Navigator.of(context).pop(),
                        ),
                      ),
                    if (cancelLabel != null && primaryLabel != null)
                      const SizedBox(width: 10),
                    if (primaryLabel != null)
                      Expanded(
                        child: _NeoSheetActionButton(
                          label: primaryLabel!,
                          background: primaryDanger
                              ? NeoGlassColors.danger
                              : NeoGlassColors.accent,
                          foreground: Colors.white,
                          onPressed: onPrimary,
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _NeoSheetActionButton extends StatelessWidget {
  final String label;
  final Color background;
  final Color foreground;
  final VoidCallback? onPressed;

  const _NeoSheetActionButton({
    required this.label,
    required this.background,
    required this.foreground,
    this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final disabled = onPressed == null;
    return NeoPressScale(
      enabled: !disabled,
      child: Opacity(
        opacity: disabled ? 0.45 : 1.0,
        child: Material(
          color: background,
          borderRadius: BorderRadius.circular(NeoGlassColors.radiusControl),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: SizedBox(
              height: 50,
              child: Center(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: foreground,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Hardware silhouette rendered purely with [CustomPaint] for v9 device cards.
enum NeoDeviceArtKind { monitor, laptop, miniPc, phone }

class NeoDeviceArt extends StatelessWidget {
  final NeoDeviceArtKind kind;
  final bool offline;
  final double width;

  const NeoDeviceArt({
    Key? key,
    required this.kind,
    this.offline = false,
    this.width = 62,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final height = width * 0.78;
    Widget art = CustomPaint(
      size: Size(width, height),
      painter: _NeoDeviceArtPainter(kind: kind, offline: offline),
    );
    if (offline) {
      art = Opacity(opacity: 0.48, child: art);
    }
    return SizedBox(width: width, height: height, child: art);
  }
}

class _NeoDeviceArtPainter extends CustomPainter {
  final NeoDeviceArtKind kind;
  final bool offline;

  const _NeoDeviceArtPainter({required this.kind, required this.offline});

  @override
  void paint(Canvas canvas, Size size) {
    switch (kind) {
      case NeoDeviceArtKind.monitor:
        _paintMonitor(canvas, size);
        break;
      case NeoDeviceArtKind.laptop:
        _paintLaptop(canvas, size);
        break;
      case NeoDeviceArtKind.miniPc:
        _paintMiniPc(canvas, size);
        break;
      case NeoDeviceArtKind.phone:
        _paintPhone(canvas, size);
        break;
    }
  }

  void _paintMonitor(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final screenH = h * 0.72;
    final bezel = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 0, w, screenH),
      Radius.circular(w * 0.08),
    );
    canvas.drawRRect(bezel, Paint()..color = const Color(0xFF18191C));

    final inset = (w * 0.035).clamp(1.5, 4.0);
    final innerRect = Rect.fromLTWH(
      inset,
      inset,
      w - inset * 2,
      screenH - inset * 2,
    );
    final inner = RRect.fromRectAndRadius(innerRect, Radius.circular(w * 0.05));
    final screenPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: offline
            ? const [Color(0xFFDADDE2), Color(0xFFC0C5CE)]
            : const [Color(0xFF8EC5FC), Color(0xFF3482FF)],
      ).createShader(innerRect);
    canvas.drawRRect(inner, screenPaint);

    // Subtle floating window silhouette inside monitor.
    if (!offline) {
      final winRect = Rect.fromLTWH(
        innerRect.left + innerRect.width * 0.14,
        innerRect.top + innerRect.height * 0.18,
        innerRect.width * 0.56,
        innerRect.height * 0.52,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(winRect, Radius.circular(w * 0.035)),
        Paint()..color = Colors.white.withOpacity(0.88),
      );
      final barRect = Rect.fromLTWH(
        innerRect.left,
        innerRect.bottom - innerRect.height * 0.14,
        innerRect.width,
        innerRect.height * 0.14,
      );
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          barRect,
          bottomLeft: Radius.circular(w * 0.05),
          bottomRight: Radius.circular(w * 0.05),
        ),
        Paint()..color = Colors.white.withOpacity(0.75),
      );
    }

    // Neck + base.
    final neckW = w * 0.18;
    final neckH = h * 0.16;
    canvas.drawRect(
      Rect.fromLTWH((w - neckW) / 2, screenH, neckW, neckH),
      Paint()..color = const Color(0xFFCDD0D6),
    );
    final baseW = w * 0.46;
    final baseH = (h * 0.08).clamp(2.5, 5.0);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH((w - baseW) / 2, screenH + neckH - 0.5, baseW, baseH),
        Radius.circular(baseH / 2),
      ),
      Paint()..color = const Color(0xFFB8BCC3),
    );
  }

  void _paintLaptop(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final lidW = w * 0.84;
    final lidLeft = (w - lidW) / 2;
    final lidH = h * 0.76;
    final bezel = RRect.fromRectAndCorners(
      Rect.fromLTWH(lidLeft, h * 0.06, lidW, lidH),
      topLeft: Radius.circular(w * 0.08),
      topRight: Radius.circular(w * 0.08),
      bottomLeft: const Radius.circular(1.5),
      bottomRight: const Radius.circular(1.5),
    );
    canvas.drawRRect(bezel, Paint()..color = const Color(0xFF18191C));

    final inset = (w * 0.035).clamp(1.5, 4.0);
    final innerRect = Rect.fromLTWH(
      lidLeft + inset,
      h * 0.06 + inset,
      lidW - inset * 2,
      lidH - inset * 2.2,
    );
    final screenPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: offline
            ? const [Color(0xFFDADDE2), Color(0xFFC2C6CE)]
            : const [Color(0xFFF6C698), Color(0xFFD9774B)],
      ).createShader(innerRect);
    canvas.drawRRect(
      RRect.fromRectAndRadius(innerRect, Radius.circular(w * 0.04)),
      screenPaint,
    );

    // Metallic deck base.
    final baseH = (h * 0.11).clamp(3.5, 6.0);
    final baseRect = Rect.fromLTWH(0, h * 0.06 + lidH, w, baseH);
    canvas.drawRRect(
      RRect.fromRectAndCorners(
        baseRect,
        topLeft: const Radius.circular(1.5),
        topRight: const Radius.circular(1.5),
        bottomLeft: Radius.circular(baseH),
        bottomRight: Radius.circular(baseH),
      ),
      Paint()..color = const Color(0xFFCFD2D8),
    );
  }

  void _paintMiniPc(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final boxW = w * 0.78;
    final boxH = boxW * 0.62;
    final left = (w - boxW) / 2;
    final top = (h - boxH) / 2;
    final bodyRect = Rect.fromLTWH(left, top, boxW, boxH);
    final body = RRect.fromRectAndRadius(bodyRect, Radius.circular(w * 0.14));
    final bodyPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFFFAFAFC), Color(0xFFE3E5E8)],
      ).createShader(bodyRect);
    canvas.drawRRect(body, bodyPaint);
    canvas.drawRRect(
      body,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = Colors.black.withOpacity(0.08),
    );

    // Status LED.
    canvas.drawCircle(
      Offset(left + boxW * 0.18, top + boxH * 0.72),
      (w * 0.042).clamp(2.0, 3.5),
      Paint()
        ..color = offline ? const Color(0xFFB5B9C0) : NeoGlassColors.success,
    );

    // Vent slots on right.
    final ventPaint = Paint()
      ..color = const Color(0xFFCED1D6)
      ..strokeWidth = (w * 0.024).clamp(1.2, 2.2)
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 4; i++) {
      final x = left + boxW * (0.58 + i * 0.09);
      canvas.drawLine(
        Offset(x, top + boxH * 0.34),
        Offset(x, top + boxH * 0.66),
        ventPaint,
      );
    }
  }

  void _paintPhone(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final phoneH = h * 0.94;
    final phoneW = phoneH * 0.56;
    final left = (w - phoneW) / 2;
    final top = (h - phoneH) / 2;
    final outer = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, top, phoneW, phoneH),
      Radius.circular(phoneW * 0.22),
    );
    canvas.drawRRect(outer, Paint()..color = const Color(0xFF1A1C22));

    final inset = (phoneW * 0.08).clamp(1.6, 3.4);
    final innerRect = Rect.fromLTWH(
      left + inset,
      top + inset,
      phoneW - inset * 2,
      phoneH - inset * 2,
    );
    final screenPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: offline
            ? const [Color(0xFFDADDE2), Color(0xFFC2C6CE)]
            : const [Color(0xFF81D4FA), Color(0xFF5B86FF)],
      ).createShader(innerRect);
    canvas.drawRRect(
      RRect.fromRectAndRadius(innerRect, Radius.circular(phoneW * 0.16)),
      screenPaint,
    );

    if (!offline) {
      // Camera punch-hole dot
      canvas.drawCircle(
        Offset(left + phoneW / 2, innerRect.top + phoneH * 0.08),
        (phoneW * 0.055).clamp(1.2, 2.2),
        Paint()..color = const Color(0xFF1A1C22).withOpacity(0.75),
      );
      // Home gesture bar
      final barW = phoneW * 0.36;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            left + (phoneW - barW) / 2,
            innerRect.bottom - phoneH * 0.08,
            barW,
            (phoneH * 0.035).clamp(1.4, 2.4),
          ),
          const Radius.circular(2),
        ),
        Paint()..color = Colors.white.withOpacity(0.85),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _NeoDeviceArtPainter oldDelegate) =>
      oldDelegate.kind != kind || oldDelegate.offline != offline;
}

/// HyperOS / Mi-Home style device grid card: name & status top-left, IP
/// bottom-left, hardware silhouette top-right, circular action button bottom-right.
class NeoDeviceCard extends StatefulWidget {
  final String name;
  final String statusLabel;
  final Color statusColor;
  final String footerText;
  final NeoDeviceArtKind artKind;
  final bool offline;
  final bool showStatusDot;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final GestureTapDownCallback? onSecondaryTapDown;
  final VoidCallback? onRenameTap;
  final String? renameTooltip;
  final VoidCallback? onActionTap;
  final IconData actionIcon;
  final String? actionTooltip;
  final bool actionPrimary;
  final VoidCallback? onSecondaryActionTap;
  final IconData? secondaryActionIcon;
  final String? secondaryActionTooltip;
  final bool compactActions;
  final double height;
  final double artWidth;

  const NeoDeviceCard({
    Key? key,
    required this.name,
    required this.statusLabel,
    required this.statusColor,
    required this.footerText,
    required this.artKind,
    this.offline = false,
    this.showStatusDot = true,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTapDown,
    this.onRenameTap,
    this.renameTooltip,
    this.onActionTap,
    this.actionIcon = Icons.arrow_forward_rounded,
    this.actionTooltip,
    this.actionPrimary = true,
    this.onSecondaryActionTap,
    this.secondaryActionIcon,
    this.secondaryActionTooltip,
    this.compactActions = false,
    this.height = 132,
    this.artWidth = 60,
  }) : super(key: key);

  static String formatDisplayName(String raw) {
    final trimmed = raw.trim();
    if (trimmed.length > 6 && trimmed.toLowerCase().endsWith('.local')) {
      return trimmed.substring(0, trimmed.length - 6);
    }
    return trimmed;
  }

  @override
  State<NeoDeviceCard> createState() => _NeoDeviceCardState();
}

class _NeoDeviceCardState extends State<NeoDeviceCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final isDark = NeoGlassColors._dark(context);
    final bg = isDark ? NeoGlassColors._darkSurface : Colors.white;
    final actionBg = widget.actionPrimary
        ? NeoGlassColors.accent
        : (isDark ? const Color(0xFF1F2532) : NeoGlassColors.wellTop);
    final actionFg = widget.actionPrimary
        ? Colors.white
        : NeoGlassColors.secondaryText(context);
    final hasSecondary = widget.onSecondaryActionTap != null &&
        widget.secondaryActionIcon != null;
    final dense = widget.height <= 110;
    final primarySize = dense ? 30.0 : (widget.compactActions ? 34.0 : 36.0);
    final secondarySize = dense ? 30.0 : (widget.compactActions ? 32.0 : 36.0);
    final secondaryRight = primarySize + 6.0;
    final footerRight =
        hasSecondary ? secondaryRight + secondarySize + 6.0 : primarySize + 8.0;
    final cardRadius =
        BorderRadius.circular(dense ? 16.0 : NeoGlassColors.radiusCard);

    Widget primaryBtn = NeoPressScale(
      enabled: widget.onActionTap != null,
      pressedScale: 0.90,
      child: Material(
        color: actionBg,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onActionTap,
          child: SizedBox(
            width: primarySize,
            height: primarySize,
            child: Icon(widget.actionIcon,
                size: dense ? 15.5 : (widget.compactActions ? 17 : 18),
                color: actionFg),
          ),
        ),
      ),
    );
    if (widget.actionTooltip != null && widget.actionTooltip!.isNotEmpty) {
      primaryBtn = Tooltip(message: widget.actionTooltip!, child: primaryBtn);
    }

    return MouseRegion(
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: NeoPressScale(
        enabled: widget.onTap != null,
        pressedScale: 0.98,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: cardRadius,
            border: Border.all(
              color: _hovered
                  ? NeoGlassColors.accent.withOpacity(0.32)
                  : (isDark
                      ? NeoGlassColors.glassBorder(context)
                      : const Color(0x0B000000)),
              width: _hovered ? 1.0 : 0.75,
            ),
            boxShadow: isDark
                ? null
                : [
                    BoxShadow(
                      color: _hovered
                          ? const Color(0x12000000)
                          : const Color(0x08000000),
                      blurRadius: _hovered ? 14 : 8,
                      offset: Offset(0, _hovered ? 3 : 1.5),
                    ),
                  ],
          ),
          child: Material(
            color: Colors.transparent,
            borderRadius: cardRadius,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: widget.onTap,
              onLongPress: widget.onLongPress,
              onSecondaryTapDown: widget.onSecondaryTapDown,
              child: SizedBox(
                height: widget.height,
                child: Padding(
                  padding: dense
                      ? const EdgeInsets.fromLTRB(12, 11, 10, 10)
                      : const EdgeInsets.fromLTRB(14, 14, 12, 12),
                  child: Stack(
                    children: [
                      Positioned(
                        right: 0,
                        top: 0,
                        child: NeoDeviceArt(
                          kind: widget.artKind,
                          offline: widget.offline,
                          width: widget.artWidth,
                        ),
                      ),
                      Positioned(
                        left: 0,
                        top: 0,
                        right: widget.artWidth + 6,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Tooltip(
                                    message: widget.name,
                                    child: Text(
                                      NeoDeviceCard.formatDisplayName(
                                          widget.name),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: dense ? 14 : 15,
                                        fontWeight: FontWeight.w600,
                                        height: 1.25,
                                        color: widget.offline
                                            ? NeoGlassColors.secondaryText(
                                                context)
                                            : NeoGlassColors.primaryText(
                                                context),
                                      ),
                                    ),
                                  ),
                                ),
                                if (widget.onRenameTap != null) ...[
                                  const SizedBox(width: 2),
                                  AnimatedOpacity(
                                    duration:
                                        const Duration(milliseconds: 140),
                                    opacity: _hovered ? 0.92 : 0.0,
                                    child: IgnorePointer(
                                      ignoring: !_hovered,
                                      child: Tooltip(
                                        message:
                                            widget.renameTooltip ?? '重命名备注',
                                        child: InkWell(
                                          borderRadius:
                                              BorderRadius.circular(6),
                                          onTap: widget.onRenameTap,
                                          child: Padding(
                                            padding: const EdgeInsets.all(2.5),
                                            child: Icon(
                                              Icons.edit_outlined,
                                              size: 13,
                                              color:
                                                  NeoGlassColors.secondaryText(
                                                      context),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            SizedBox(height: dense ? 3 : 4),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (widget.showStatusDot) ...[
                                  Container(
                                    width: 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: widget.statusColor,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                ],
                                Flexible(
                                  child: Text(
                                    widget.statusLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: dense ? 11.5 : 12,
                                      fontWeight: FontWeight.w500,
                                      color: widget.statusColor,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      Positioned(
                        left: 0,
                        bottom: dense ? 4 : 4,
                        right: footerRight,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            widget.footerText,
                            maxLines: 1,
                            softWrap: false,
                            style: TextStyle(
                              fontSize: dense ? 11.5 : 12,
                              fontFamily: dense ? 'monospace' : null,
                              color: NeoGlassColors.mutedText(context),
                            ),
                          ),
                        ),
                      ),
                      if (hasSecondary)
                        Positioned(
                          right: secondaryRight,
                          bottom: (primarySize - secondarySize) / 2,
                          child: Tooltip(
                            message: widget.secondaryActionTooltip ?? '',
                            child: NeoPressScale(
                              enabled: true,
                              pressedScale: 0.90,
                              child: Material(
                                color: isDark
                                    ? const Color(0xFF1F2532)
                                    : (_hovered
                                        ? Colors.white
                                        : NeoGlassColors.wellTop),
                                shape: const CircleBorder(),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  onTap: widget.onSecondaryActionTap,
                                  child: SizedBox(
                                    width: secondarySize,
                                    height: secondarySize,
                                    child: Icon(
                                      widget.secondaryActionIcon,
                                      size: dense
                                          ? 14.5
                                          : (widget.compactActions ? 16 : 17),
                                      color:
                                          NeoGlassColors.secondaryText(context),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: primaryBtn,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// HyperOS text tab label that turns bold with a crisp blue indicator pill.
class NeoTabText extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool compact;

  const NeoTabText({
    Key? key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.compact = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final activeSize = compact ? 13.5 : 17.5;
    final inactiveSize = compact ? 12.5 : 14.5;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
              vertical: compact ? 2 : 4, horizontal: 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                style: TextStyle(
                  fontSize: selected ? activeSize : inactiveSize,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected
                      ? NeoGlassColors.primaryText(context)
                      : NeoGlassColors.mutedText(context),
                ),
                child: Text(label),
              ),
              SizedBox(height: compact ? 2 : 3),
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                width: selected ? (compact ? 14 : 18) : 0,
                height: compact ? 2.5 : 3,
                decoration: BoxDecoration(
                  color: selected ? NeoGlassColors.accent : Colors.transparent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
