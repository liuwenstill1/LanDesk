import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../common/neo_glass_theme.dart';
import '../../models/model.dart';
import 'touch_settings.dart';

/// HyperOS v9 session controls for NeoDesk mobile remote sessions:
/// - Floating white capsule toolbar (bottom in portrait, vertical right in
///   landscape), collapsible to a discreet pill so the remote screen stays open
/// - C4 "More" sheet with thick HyperOS sliders + C5 Gesture Cheat Sheet
String formatSessionDelayLabel(String? rawDelay, String? rawFps) {
  final delay = rawDelay?.trim() ?? '';
  if (delay.isEmpty) return '';
  final fpsZero = rawFps != null &&
      rawFps.replaceAll(' ', '').replaceAll('0', '').isEmpty;
  final display = fpsZero ? '0' : delay;
  if (display.toLowerCase().endsWith('ms')) return display;
  return '$display ms';
}

class LanSessionToolbar extends StatefulWidget {
  final FFI ffi;
  final LanDeskTouchSettings settings;
  final bool hidden;
  final VoidCallback onToggleTouchMode;
  final VoidCallback onToggleKeyboard;
  final VoidCallback onResetCanvas;
  final VoidCallback onToggleOrientation;
  final VoidCallback onToggleBottomBar;
  final VoidCallback? onDisconnect;

  const LanSessionToolbar({
    Key? key,
    required this.ffi,
    required this.settings,
    required this.hidden,
    required this.onToggleTouchMode,
    required this.onToggleKeyboard,
    required this.onResetCanvas,
    required this.onToggleOrientation,
    required this.onToggleBottomBar,
    this.onDisconnect,
  }) : super(key: key);

  @override
  State<LanSessionToolbar> createState() => _LanSessionToolbarState();
}

class _LanSessionToolbarState extends State<LanSessionToolbar> {
  final GlobalKey _barKey = GlobalKey();
  Rect? _blockedRect;
  bool _collapsed = false;

  @override
  void didUpdateWidget(covariant LanSessionToolbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _scheduleSyncBlockedRect();
  }

  @override
  void dispose() {
    _clearBlockedRect();
    super.dispose();
  }

  void _clearBlockedRect() {
    if (_blockedRect != null) {
      widget.ffi.cursorModel.removeBlockedRect(_blockedRect!);
      _blockedRect = null;
    }
  }

  void _scheduleSyncBlockedRect() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.hidden) {
        _clearBlockedRect();
        return;
      }
      final box = _barKey.currentContext?.findRenderObject();
      if (box is RenderBox && box.hasSize) {
        final pos = box.localToGlobal(Offset.zero);
        final rect =
            Rect.fromLTWH(pos.dx, pos.dy, box.size.width, box.size.height);
        if (_blockedRect != rect) {
          _clearBlockedRect();
          _blockedRect = rect;
          widget.ffi.cursorModel.addBlockedRect(rect);
        }
      }
    });
  }

  void _haptic() {
    if (widget.settings.hapticsEnabled) {
      HapticFeedback.selectionClick();
    }
  }

  void _disconnect() {
    _haptic();
    if (widget.onDisconnect != null) {
      widget.onDisconnect!();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  void _openMoreSheet() {
    _haptic();
    final qm = widget.ffi.qualityMonitorModel.data;
    final delayLabel = formatSessionDelayLabel(qm.delay, qm.fps);
    showNeoSheet<void>(
      context: context,
      builder: (ctx) => _SessionMoreSheet(
        peerName: NeoDeviceCard.formatDisplayName(_peerDisplayName()),
        delayLabel: delayLabel,
        settings: widget.settings,
        isTouchMode: widget.ffi.ffiModel.touchMode,
        onToggleTouchMode: () {
          widget.onToggleTouchMode();
          if (mounted) setState(() {});
        },
        onResetCanvas: widget.onResetCanvas,
        onToggleOrientation: widget.onToggleOrientation,
        onToggleBottomBar: widget.onToggleBottomBar,
        onOpenGestureHelp: _openGestureGuideSheet,
        onDisconnect: _disconnect,
      ),
    );
  }

  void _openGestureGuideSheet() {
    showNeoSheet<void>(
      context: context,
      builder: (ctx) => const _GestureGuideSheet(),
    );
  }

  String _peerDisplayName() {
    final hostname = widget.ffi.ffiModel.pi.hostname.trim();
    if (hostname.isNotEmpty) return hostname;
    final id = widget.ffi.id.trim();
    return id.isNotEmpty ? id : '远程电脑';
  }

  Widget _toolbarItem({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool active = false,
    bool danger = false,
    bool vertical = false,
  }) {
    final fg = danger
        ? NeoGlassColors.danger
        : (active ? NeoGlassColors.accent : NeoGlassColors.primaryText(context));
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () {
        _haptic();
        onTap();
      },
      child: Padding(
        padding: vertical
            ? const EdgeInsets.symmetric(horizontal: 9, vertical: 10)
            : const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 20, color: fg),
            if (!vertical) ...[
              const SizedBox(height: 2),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  color: fg,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.hidden) {
      _scheduleSyncBlockedRect();
      return const SizedBox.shrink();
    }

    _scheduleSyncBlockedRect();

    final mq = MediaQuery.of(context);
    final isLandscape = mq.size.width > mq.size.height;
    final isTouchMode = widget.ffi.ffiModel.touchMode;
    final bg = NeoGlassColors.sheetSurface(context).withOpacity(0.96);

    final items = <Widget>[
      _toolbarItem(
        icon: Icons.keyboard_outlined,
        label: '键盘',
        vertical: isLandscape,
        onTap: widget.onToggleKeyboard,
      ),
      _toolbarItem(
        icon: isTouchMode ? Icons.touch_app_rounded : Icons.mouse_outlined,
        label: isTouchMode ? '直触' : '触控板',
        active: true,
        vertical: isLandscape,
        onTap: () {
          widget.onToggleTouchMode();
          setState(() {});
        },
      ),
      _toolbarItem(
        icon: Icons.screen_rotation_rounded,
        label: isLandscape ? '竖屏' : '横屏',
        vertical: isLandscape,
        onTap: widget.onToggleOrientation,
      ),
      _toolbarItem(
        icon: Icons.more_horiz_rounded,
        label: '更多',
        vertical: isLandscape,
        onTap: _openMoreSheet,
      ),
      _toolbarItem(
        icon: Icons.close_rounded,
        label: '断开',
        danger: true,
        vertical: isLandscape,
        onTap: _disconnect,
      ),
    ];

    final Widget barContent;
    if (_collapsed) {
      barContent = InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () {
          _haptic();
          setState(() => _collapsed = false);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.tune_rounded,
                  size: 17, color: NeoGlassColors.accent),
              const SizedBox(width: 5),
              Text(
                '工具',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: NeoGlassColors.primaryText(context),
                ),
              ),
            ],
          ),
        ),
      );
    } else if (isLandscape) {
      barContent = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ...items,
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () {
              _haptic();
              setState(() => _collapsed = true);
            },
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Icon(Icons.keyboard_arrow_right_rounded,
                  size: 18, color: NeoGlassColors.mutedText(context)),
            ),
          ),
        ],
      );
    } else {
      barContent = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ...items,
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () {
              _haptic();
              setState(() => _collapsed = true);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
              child: Icon(Icons.keyboard_arrow_down_rounded,
                  size: 18, color: NeoGlassColors.mutedText(context)),
            ),
          ),
        ],
      );
    }

    final barShell = Material(
      key: _barKey,
      color: bg,
      borderRadius: BorderRadius.circular(24),
      elevation: 6,
      shadowColor: Colors.black.withOpacity(0.14),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: isLandscape
            ? const EdgeInsets.symmetric(vertical: 4, horizontal: 2)
            : const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: barContent,
      ),
    );

    return Stack(
      children: [
        if (isLandscape)
          Positioned(
            right: (mq.padding.right > 10 ? mq.padding.right : 10),
            top: 0,
            bottom: 0,
            child: Center(child: barShell),
          )
        else
          Positioned(
            left: 0,
            right: 0,
            bottom: (mq.padding.bottom > 10 ? mq.padding.bottom : 10) + 4,
            child: Center(child: barShell),
          ),
      ],
    );
  }
}

class _SessionMoreSheet extends StatefulWidget {
  final String peerName;
  final String delayLabel;
  final LanDeskTouchSettings settings;
  final bool isTouchMode;
  final VoidCallback onToggleTouchMode;
  final VoidCallback onResetCanvas;
  final VoidCallback onToggleOrientation;
  final VoidCallback onToggleBottomBar;
  final VoidCallback onOpenGestureHelp;
  final VoidCallback onDisconnect;

  const _SessionMoreSheet({
    required this.peerName,
    this.delayLabel = '',
    required this.settings,
    required this.isTouchMode,
    required this.onToggleTouchMode,
    required this.onResetCanvas,
    required this.onToggleOrientation,
    required this.onToggleBottomBar,
    required this.onOpenGestureHelp,
    required this.onDisconnect,
  });

  @override
  State<_SessionMoreSheet> createState() => _SessionMoreSheetState();
}

class _SessionMoreSheetState extends State<_SessionMoreSheet> {
  Widget _switchRow({
    required String title,
    String? subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14,
                    color: NeoGlassColors.primaryText(context),
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 12,
                      color: NeoGlassColors.mutedText(context),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          NeoSwitch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }

  late bool _touchMode = widget.isTouchMode;

  Widget _tile({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool active = false,
  }) {
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: active ? NeoGlassColors.accent : NeoGlassColors.wellTop,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Icon(
                icon,
                size: 21,
                color: active
                    ? Colors.white
                    : NeoGlassColors.primaryText(context),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                color: NeoGlassColors.secondaryText(context),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _thickSlider({
    required String label,
    required double value,
    required double min,
    required double max,
    required ValueChanged<double> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: NeoGlassColors.primaryText(context),
              ),
            ),
            Text(
              '${value.toStringAsFixed(1)}×',
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: NeoGlassColors.accent,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 24,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 0),
            overlayShape: SliderComponentShape.noOverlay,
            activeTrackColor: NeoGlassColors.accent,
            inactiveTrackColor: NeoGlassColors.wellTop,
            trackShape: const _RoundedPillSliderTrackShape(),
          ),
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.settings;
    final modeLabel = _touchMode ? '直接触控' : '触控板';
    final subtitle = widget.delayLabel.isNotEmpty
        ? '$modeLabel · 延迟 ${widget.delayLabel}'
        : '当前：$modeLabel模式';
    return NeoSheet(
      title: widget.peerName,
      subtitle: subtitle,
      cancelLabel: '收起',
      primaryLabel: '断开连接',
      primaryDanger: true,
      onPrimary: () {
        Navigator.of(context).pop();
        widget.onDisconnect();
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              _tile(
                icon: _touchMode
                    ? Icons.touch_app_rounded
                    : Icons.mouse_outlined,
                label: _touchMode ? '切触控板' : '切直触',
                active: true,
                onTap: () {
                  widget.onToggleTouchMode();
                  setState(() => _touchMode = !_touchMode);
                },
              ),
              _tile(
                icon: Icons.fit_screen_rounded,
                label: '画面复位',
                onTap: () {
                  Navigator.of(context).pop();
                  widget.onResetCanvas();
                },
              ),
              _tile(
                icon: Icons.touch_app_outlined,
                label: '手势速查',
                onTap: () {
                  Navigator.of(context).pop();
                  widget.onOpenGestureHelp();
                },
              ),
              _tile(
                icon: Icons.view_headline_rounded,
                label: '原生菜单',
                onTap: () {
                  Navigator.of(context).pop();
                  widget.onToggleBottomBar();
                },
              ),
            ],
          ),
          const SizedBox(height: 18),
          _thickSlider(
            label: '指针灵敏度',
            value: s.trackpadSensitivity,
            min: 0.5,
            max: 2.0,
            onChanged: (v) => setState(() => s.trackpadSensitivity = v),
          ),
          const SizedBox(height: 12),
          _thickSlider(
            label: '双指滚动速度',
            value: s.scrollSpeed,
            min: 0.5,
            max: 2.0,
            onChanged: (v) => setState(() => s.scrollSpeed = v),
          ),
          const SizedBox(height: 8),
          _switchRow(
            title: '自然滚动',
            value: s.naturalScroll,
            onChanged: (v) => setState(() => s.naturalScroll = v),
          ),
          _switchRow(
            title: '震动反馈',
            value: s.hapticsEnabled,
            onChanged: (v) => setState(() => s.hapticsEnabled = v),
          ),
          _switchRow(
            title: '直触防遮挡',
            subtitle: '直触时点击位置略微上移，方便点选小图标和表格',
            value: s.directTouchFingerOffset,
            onChanged: (v) => setState(() => s.directTouchFingerOffset = v),
          ),
        ],
      ),
    );
  }
}

class _GestureGuideSheet extends StatelessWidget {
  const _GestureGuideSheet();

  Widget _row(BuildContext context, IconData icon, String title, String desc) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: NeoGlassColors.accentSoft,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, size: 19, color: NeoGlassColors.accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: NeoGlassColors.primaryText(context),
                  ),
                ),
                Text(
                  desc,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: NeoGlassColors.mutedText(context),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return NeoSheet(
      title: '手势速查',
      primaryLabel: '知道了',
      onPrimary: () => Navigator.of(context).pop(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _row(context, Icons.touch_app_rounded, '单指滑动 / 轻点', '移动鼠标指针，轻点左键'),
          _row(context, Icons.ads_click_rounded, '双指轻点', '打开右键菜单'),
          _row(context, Icons.swap_vert_rounded, '双指上下滑动', '惯性平滑滚动页面'),
          _row(context, Icons.pinch_rounded, '双指捏合 / 展开', '缩放远程桌面画面'),
          _row(context, Icons.pan_tool_rounded, '三指滑动', '按住左键拖拽窗口或框选文字'),
        ],
      ),
    );
  }
}

class _RoundedPillSliderTrackShape extends RoundedRectSliderTrackShape {
  const _RoundedPillSliderTrackShape();

  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final trackHeight = sliderTheme.trackHeight ?? 24;
    final trackTop = offset.dy + (parentBox.size.height - trackHeight) / 2;
    return Rect.fromLTWH(offset.dx, trackTop, parentBox.size.width, trackHeight);
  }
}
