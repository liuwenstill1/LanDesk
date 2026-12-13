import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../common/neo_glass_theme.dart';
import '../../models/model.dart';
import 'touch_settings.dart';

/// Draggable edge-snapping floating control orb for NeoDesk mobile remote sessions.
/// Provides 1-tap switching between Trackpad / Direct Touch, Keyboard dock,
/// canvas reset, orientation toggle, live sensitivity tuning, and full menu.
class QuickControlBall extends StatefulWidget {
  final FFI ffi;
  final LanDeskTouchSettings settings;
  final bool hidden;
  final VoidCallback onToggleTouchMode;
  final VoidCallback onToggleKeyboard;
  final VoidCallback onResetCanvas;
  final VoidCallback onToggleOrientation;
  final VoidCallback onToggleBottomBar;

  const QuickControlBall({
    Key? key,
    required this.ffi,
    required this.settings,
    required this.hidden,
    required this.onToggleTouchMode,
    required this.onToggleKeyboard,
    required this.onResetCanvas,
    required this.onToggleOrientation,
    required this.onToggleBottomBar,
  }) : super(key: key);

  @override
  State<QuickControlBall> createState() => _QuickControlBallState();
}

class _QuickControlBallState extends State<QuickControlBall> {
  static const double _kOrbSize = 46.0;
  static const double _kEdgeMargin = 10.0;

  final GlobalKey _containerKey = GlobalKey();
  bool _dockedRight = true;
  double _topFraction = 0.42;
  bool _expanded = false;
  Rect? _blockedRect;

  @override
  void didUpdateWidget(covariant QuickControlBall oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.hidden && _expanded) {
      _expanded = false;
    }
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
      final box = _containerKey.currentContext?.findRenderObject();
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

  void _openTuningSheet() {
    setState(() => _expanded = false);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: NeoGlassColors.canvasTop,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => _TouchTuningSheet(
        settings: widget.settings,
        isTouchMode: widget.ffi.ffiModel.touchMode,
        onToggleTouchMode: () {
          widget.onToggleTouchMode();
        },
      ),
    );
  }

  Widget _actionIcon({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool highlighted = false,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () {
        _haptic();
        onTap();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 19,
              color: highlighted
                  ? NeoGlassColors.accent
                  : NeoGlassColors.inkPrimary,
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                color: highlighted
                    ? NeoGlassColors.accent
                    : NeoGlassColors.inkSecondary,
                fontSize: 10,
                fontWeight: FontWeight.w600,
              ),
            ),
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

    final size = MediaQuery.of(context).size;
    final safeHeight = (size.height - _kOrbSize - 110).clamp(40.0, size.height);
    final topPx =
        (_topFraction * safeHeight + 44).clamp(24.0, size.height - 96);
    final isTouchMode = widget.ffi.ffiModel.touchMode;

    _scheduleSyncBlockedRect();

    final orb = GestureDetector(
      onTap: () {
        _haptic();
        setState(() => _expanded = !_expanded);
      },
      onPanUpdate: (details) {
        if (_expanded) {
          setState(() => _expanded = false);
        }
        final nextTop = (topPx + details.delta.dy - 44) / safeHeight;
        setState(() {
          _topFraction = nextTop.clamp(0.0, 1.0);
          _dockedRight = details.globalPosition.dx >= size.width / 2;
        });
      },
      child: Container(
        width: _kOrbSize,
        height: _kOrbSize,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: _expanded
                  ? NeoGlassColors.accent.withOpacity(0.32)
                  : const Color(0xFF0F172A).withOpacity(0.18),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: ClipOval(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
            child: Container(
              decoration: BoxDecoration(
                gradient: _expanded ? NeoGlassColors.accentGradient : null,
                color: _expanded ? null : Colors.white.withOpacity(0.84),
                shape: BoxShape.circle,
                border: Border.all(
                  color: _expanded
                      ? Colors.white.withOpacity(0.55)
                      : Colors.white.withOpacity(0.95),
                  width: 1.3,
                ),
              ),
              child: Icon(
                _expanded
                    ? Icons.close_rounded
                    : (isTouchMode
                        ? Icons.touch_app_rounded
                        : Icons.mouse_rounded),
                color: _expanded ? Colors.white : NeoGlassColors.accent,
                size: 21,
              ),
            ),
          ),
        ),
      ),
    );

    final actionPill = Container(
      margin: EdgeInsets.only(
        left: _dockedRight ? 0 : 8,
        right: _dockedRight ? 8 : 0,
      ),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withOpacity(0.16),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.86),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white.withOpacity(0.95), width: 1.2),
            ),
            child: Material(
              color: Colors.transparent,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _actionIcon(
                    icon: isTouchMode
                        ? Icons.touch_app_rounded
                        : Icons.mouse_rounded,
                    label: isTouchMode ? '直触中' : '触控板',
                    highlighted: true,
                    onTap: () {
                      widget.onToggleTouchMode();
                      setState(() {});
                    },
                  ),
                  _actionIcon(
                    icon: Icons.keyboard_rounded,
                    label: '键盘',
                    onTap: () {
                      setState(() => _expanded = false);
                      widget.onToggleKeyboard();
                    },
                  ),
                  _actionIcon(
                    icon: Icons.fit_screen_rounded,
                    label: '复位',
                    onTap: () {
                      setState(() => _expanded = false);
                      widget.onResetCanvas();
                    },
                  ),
                  _actionIcon(
                    icon: Icons.screen_rotation_rounded,
                    label: '旋屏',
                    onTap: () {
                      setState(() => _expanded = false);
                      widget.onToggleOrientation();
                    },
                  ),
                  _actionIcon(
                    icon: Icons.tune_rounded,
                    label: '手感',
                    onTap: _openTuningSheet,
                  ),
                  _actionIcon(
                    icon: Icons.more_horiz_rounded,
                    label: '菜单',
                    onTap: () {
                      setState(() => _expanded = false);
                      widget.onToggleBottomBar();
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    return Positioned(
      top: topPx,
      left: _dockedRight ? null : _kEdgeMargin,
      right: _dockedRight ? _kEdgeMargin : null,
      child: KeyedSubtree(
        key: _containerKey,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: _dockedRight
              ? [if (_expanded) actionPill, orb]
              : [orb, if (_expanded) actionPill],
        ),
      ),
    );
  }
}

class _TouchTuningSheet extends StatefulWidget {
  final LanDeskTouchSettings settings;
  final bool isTouchMode;
  final VoidCallback onToggleTouchMode;

  const _TouchTuningSheet({
    required this.settings,
    required this.isTouchMode,
    required this.onToggleTouchMode,
  });

  @override
  State<_TouchTuningSheet> createState() => _TouchTuningSheetState();
}

class _TouchTuningSheetState extends State<_TouchTuningSheet> {
  late bool _isTouchMode = widget.isTouchMode;

  @override
  Widget build(BuildContext context) {
    final s = widget.settings;
    return AnimatedBuilder(
      animation: s,
      builder: (context, _) {
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.withOpacity(0.4),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      '触控手感与手势速查',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(
                        value: false,
                        icon: Icon(Icons.mouse_rounded, size: 16),
                        label: Text('触控板'),
                      ),
                      ButtonSegment(
                        value: true,
                        icon: Icon(Icons.touch_app_rounded, size: 16),
                        label: Text('直触'),
                      ),
                    ],
                    selected: {_isTouchMode},
                    onSelectionChanged: (selection) {
                      final next = selection.first;
                      if (next != _isTouchMode) {
                        widget.onToggleTouchMode();
                        setState(() => _isTouchMode = next);
                      }
                    },
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  const Text('触控板指针灵敏度'),
                  const Spacer(),
                  Text('${s.trackpadSensitivity.toStringAsFixed(2)}x',
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                ],
              ),
              Slider(
                min: 0.5,
                max: 2.0,
                divisions: 15,
                value: s.trackpadSensitivity,
                onChanged: (v) => s.trackpadSensitivity = v,
              ),
              Row(
                children: [
                  const Text('双指滚轮速度'),
                  const Spacer(),
                  Text('${s.scrollSpeed.toStringAsFixed(2)}x',
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                ],
              ),
              Slider(
                min: 0.5,
                max: 2.0,
                divisions: 15,
                value: s.scrollSpeed,
                onChanged: (v) => s.scrollSpeed = v,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('自然滚动方向'),
                subtitle: const Text('双指上滑页面向下滚动（同手机与 MacBook 习惯）'),
                value: s.naturalScroll,
                onChanged: (v) => s.naturalScroll = v,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('直触模式防手指遮挡偏移'),
                subtitle: const Text('点击位置略微上移，方便精准点选小图标和表格'),
                value: s.directTouchFingerOffset,
                onChanged: (v) => s.directTouchFingerOffset = v,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('手势震动反馈'),
                value: s.hapticsEnabled,
                onChanged: (v) => s.hapticsEnabled = v,
              ),
              const Divider(height: 20),
              const Text(
                '手势速查',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const _GestureHintRow('单指滑动', '触控板：带加速度精准移动鼠标 / 直触：按住拖拽'),
              const _GestureHintRow('单指轻点 / 双击', '左键单击 / 双击（触控板下双击不松可拖拽）'),
              const _GestureHintRow('双指轻点', '鼠标右键（触控板与直触模式均支持）'),
              const _GestureHintRow('双指同向滑', '带惯性的上下/左右丝滑滚轮（看代码、Excel）'),
              const _GestureHintRow('双指捏合', '自由放大/缩小画面并拖动视野'),
              const _GestureHintRow('三指拖动', '按住左键框选文字、拖动窗口（类 Mac 三指拖移）'),
              const _GestureHintRow('直触长按', '出现进度环震动后弹出右键菜单'),
            ],
          ),
        );
      },
    );
  }
}

class _GestureHintRow extends StatelessWidget {
  final String gesture;
  final String action;

  const _GestureHintRow(this.gesture, this.action);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              gesture,
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 12.5,
              ),
            ),
          ),
          Expanded(
            child: Text(
              action,
              style: const TextStyle(fontSize: 12.5, color: Colors.grey),
            ),
          ),
        ],
      ),
    );
  }
}
