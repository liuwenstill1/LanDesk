import 'dart:ui';

import 'package:flutter/material.dart';

/// NeoDesk Light Glassmorphism design tokens & reusable frosted-glass primitives.
class NeoGlassColors {
  NeoGlassColors._();

  static const Color accent = Color(0xFF0A84FF);
  static const Color accentDeep = Color(0xFF0066D6);
  static const Color accentCyan = Color(0xFF38BDF8);
  static const Color accentSoft = Color(0xFFE6F2FF);

  static const LinearGradient accentGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [accent, accentCyan],
  );

  // Light glass canvas & ambient orbs
  static const Color canvasTop = Color(0xFFF4F8FF);
  static const Color canvasMid = Color(0xFFECF3FC);
  static const Color canvasBottom = Color(0xFFF8FAFE);
  static const Color orbSky = Color(0xFF93C5FD);
  static const Color orbLavender = Color(0xFFC7D2FE);
  static const Color orbAqua = Color(0xFFA7F3D0);

  // High-contrast crisp slate typography
  static const Color inkPrimary = Color(0xFF0F172A);
  static const Color inkSecondary = Color(0xFF475569);
  static const Color inkMuted = Color(0xFF64748B);

  // Semantic accents
  static const Color success = Color(0xFF059669);
  static const Color successBg = Color(0x1F10B981);
  static const Color warning = Color(0xFFD97706);
  static const Color warningBg = Color(0x1FF59E0B);
  static const Color danger = Color(0xFFDC2626);
  static const Color dangerBg = Color(0x1FEF4444);

  // Dark fallback tokens (if user manually picks Dark Theme)
  static const Color darkCanvasTop = Color(0xFF0E1525);
  static const Color darkCanvasBottom = Color(0xFF151E30);

  static Color primaryText(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFF1F5F9)
        : inkPrimary;
  }

  static Color secondaryText(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF94A3B8)
        : inkSecondary;
  }

  static Color mutedText(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF64748B)
        : inkMuted;
  }

  static Color glassSurface(BuildContext context, {double opacity = 0.74}) {
    if (Theme.of(context).brightness == Brightness.dark) {
      return const Color(0xFF1E293B).withOpacity(opacity);
    }
    return Colors.white.withOpacity(opacity);
  }

  static Color glassBorder(BuildContext context, {double opacity = 0.88}) {
    if (Theme.of(context).brightness == Brightness.dark) {
      return Colors.white.withOpacity(0.12);
    }
    return Colors.white.withOpacity(opacity);
  }

  static Color glassHairline(BuildContext context) {
    if (Theme.of(context).brightness == Brightness.dark) {
      return Colors.white.withOpacity(0.08);
    }
    return const Color(0xFFCBD5E1).withOpacity(0.45);
  }
}

/// Airy light-glass canvas with soft ambient pastel light orbs so frosted
/// cards rendered above it have authentic depth and luminance.
class NeoGlassBackground extends StatelessWidget {
  final Widget child;

  const NeoGlassBackground({Key? key, required this.child}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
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
        ),
        // Soft ambient top-left sky orb
        Positioned(
          top: -90,
          left: -70,
          child: _AmbientOrb(
            size: 280,
            color: (isDark ? NeoGlassColors.accent : NeoGlassColors.orbSky)
                .withOpacity(isDark ? 0.18 : 0.38),
          ),
        ),
        // Soft ambient top-right lavender orb
        Positioned(
          top: 40,
          right: -90,
          child: _AmbientOrb(
            size: 260,
            color: (isDark ? const Color(0xFF6366F1) : NeoGlassColors.orbLavender)
                .withOpacity(isDark ? 0.14 : 0.34),
          ),
        ),
        // Soft ambient bottom-right aqua orb
        Positioned(
          bottom: -100,
          right: -40,
          child: _AmbientOrb(
            size: 260,
            color: (isDark ? const Color(0xFF0EA5E9) : NeoGlassColors.orbAqua)
                .withOpacity(isDark ? 0.12 : 0.28),
          ),
        ),
        child,
      ],
    );
  }
}

class _AmbientOrb extends StatelessWidget {
  final double size;
  final Color color;

  const _AmbientOrb({required this.size, required this.color});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [
              color,
              color.withOpacity(0.0),
            ],
          ),
        ),
      ),
    );
  }
}

/// Frosted light-glass card with backdrop blur, specular white border, and
/// soft diffused elevation shadow.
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
    this.borderRadius = 20,
    this.blurSigma = 18,
    this.opacity = 0.74,
    this.tintColor,
    this.onTap,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(borderRadius);
    final fill = tintColor ?? NeoGlassColors.glassSurface(context, opacity: opacity);
    final border = NeoGlassColors.glassBorder(context);

    Widget content = ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: fill,
            borderRadius: radius,
            border: Border.all(color: border, width: 1.1),
          ),
          child: child,
        ),
      ),
    );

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
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.black.withOpacity(0.28)
                : const Color(0xFF1E3A5F).withOpacity(0.065),
            blurRadius: 22,
            spreadRadius: -4,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: content,
    );
  }
}

/// Compact frosted status pill with optional glowing live indicator dot.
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
        border: Border.all(color: color.withOpacity(0.22), width: 0.8),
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
                    color: color.withOpacity(0.45),
                    blurRadius: 4,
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

/// Primary oceanic-azure gradient pill button or frosted secondary glass button.
class NeoGlassButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool primary;
  final bool compact;

  const NeoGlassButton({
    Key? key,
    required this.label,
    this.icon,
    required this.onPressed,
    this.primary = true,
    this.compact = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final disabled = onPressed == null;
    final radius = BorderRadius.circular(compact ? 12 : 14);
    final pad = compact
        ? const EdgeInsets.symmetric(horizontal: 12, vertical: 7)
        : const EdgeInsets.symmetric(horizontal: 16, vertical: 11);

    if (primary) {
      return Opacity(
        opacity: disabled ? 0.45 : 1.0,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: NeoGlassColors.accentGradient,
            borderRadius: radius,
            boxShadow: disabled
                ? null
                : [
                    BoxShadow(
                      color: NeoGlassColors.accent.withOpacity(0.28),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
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
                      Icon(icon, size: compact ? 15 : 17, color: Colors.white),
                      const SizedBox(width: 6),
                    ],
                    Text(
                      label,
                      style: TextStyle(
                        color: Colors.white,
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
      );
    }

    return Opacity(
      opacity: disabled ? 0.45 : 1.0,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: isDark
              ? Colors.white.withOpacity(0.08)
              : Colors.white.withOpacity(0.75),
          borderRadius: radius,
          border: Border.all(
            color: isDark
                ? Colors.white.withOpacity(0.14)
                : const Color(0xFFCBD5E1).withOpacity(0.7),
          ),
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
                    Icon(
                      icon,
                      size: compact ? 15 : 17,
                      color: NeoGlassColors.primaryText(context),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Text(
                    label,
                    style: TextStyle(
                      color: NeoGlassColors.primaryText(context),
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
    );
  }
}

/// Crisp NeoDesk app icon mark rendered cleanly from assets/icon.png.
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
            color: NeoGlassColors.accent.withOpacity(0.18),
            blurRadius: 10,
            offset: const Offset(0, 3),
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
