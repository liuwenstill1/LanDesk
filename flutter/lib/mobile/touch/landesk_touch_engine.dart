import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../common/widgets/remote_input.dart' show isSpecialHoldDragActive;
import '../../models/input_model.dart';
import '../../models/model.dart';
import 'pointer_acceleration.dart';
import 'touch_settings.dart';

enum TwoFingerIntent {
  undecided,
  scroll,
  pinchZoom,
}

/// Pure disambiguator between two-finger parallel scrolling and two-finger
/// pinch-to-zoom, avoiding mutual interference on touchscreens.
TwoFingerIntent classifyTwoFingerGesture({
  required double initialDistance,
  required double currentDistance,
  required double midpointTravel,
}) {
  final distDelta = (currentDistance - initialDistance).abs();
  final scaleRatioDelta = initialDistance > 24.0
      ? ((currentDistance / initialDistance) - 1.0).abs()
      : 0.0;

  if (distDelta > 16.0 || (scaleRatioDelta > 0.14 && distDelta > 10.0)) {
    return TwoFingerIntent.pinchZoom;
  }
  if (midpointTravel > 10.0) {
    return TwoFingerIntent.scroll;
  }
  return TwoFingerIntent.undecided;
}

class _TrackedPointer {
  final int id;
  final Offset downPos;
  final DateTime downTime;
  Offset lastPos;
  DateTime lastTime;

  _TrackedPointer({
    required this.id,
    required this.downPos,
    required this.downTime,
  })  : lastPos = downPos,
        lastTime = downTime;
}

enum _TouchPhase {
  idle,
  singleCandidate,
  trackpadMove,
  trackpadHoldDrag,
  directDrag,
  longPressDone,
  twoFingerCandidate,
  twoFingerScroll,
  twoFingerPinch,
  threeFingerDrag,
}

class _RippleEffect {
  final Offset position;
  final Color color;
  final DateTime createdAt;

  const _RippleEffect({
    required this.position,
    required this.color,
    required this.createdAt,
  });
}

/// Unified raw multi-pointer gesture engine for LanDesk mobile remote sessions.
///
/// Supports:
/// - **Trackpad mode (`!ffiModel.touchMode`)**:
///   - 1-finger drag: accelerated cursor movement + auto canvas pan
///   - 1-finger tap: left click (double-tap -> double click; tap-then-drag -> left drag)
///   - 2-finger tap: right click
///   - 2-finger swipe: smooth vertical/horizontal scrolling with inertial coasting
///   - 2-finger pinch: smooth zoom + canvas pan
///   - 3-finger drag: left-button hold & drag (text selection / window drag)
/// - **Direct Touch mode (`ffiModel.touchMode`)**:
///   - 1-finger tap: direct left click (with optional finger-offset compensation)
///   - 1-finger long-press (420ms): radial progress ring + haptic + right click
///   - 1-finger drag: direct left-button drag
///   - 2-finger tap: right click; 2-finger swipe: inertial scroll; 2-finger pinch: zoom
class LanDeskTouchSurface extends StatefulWidget {
  final FFI ffi;
  final LanDeskTouchSettings settings;
  final Widget child;

  const LanDeskTouchSurface({
    Key? key,
    required this.ffi,
    required this.settings,
    required this.child,
  }) : super(key: key);

  @override
  State<LanDeskTouchSurface> createState() => _LanDeskTouchSurfaceState();
}

class _LanDeskTouchSurfaceState extends State<LanDeskTouchSurface>
    with SingleTickerProviderStateMixin {
  static const double _kMoveSlop = 8.5;
  static const double _kDirectFingerOffsetY = -28.0;
  static const int _kDoubleTapWindowMs = 280;
  static const int _kTwoFingerTapMaxMs = 280;
  static const int _kLongPressRingDelayMs = 110;
  static const int _kLongPressDurationMs = 420;

  final Map<int, _TrackedPointer> _pointers = {};
  final Set<int> _ignoredPointers = {};

  _TouchPhase _phase = _TouchPhase.idle;
  bool _leftButtonHeld = false;

  // Double-tap-and-drag state (Trackpad mode)
  DateTime? _lastSingleTapTime;
  Offset? _lastSingleTapPos;
  bool _armedTapHoldDrag = false;

  // Two-finger tracking
  Offset _twoFingerInitMid = Offset.zero;
  Offset _twoFingerLastMid = Offset.zero;
  double _twoFingerInitDist = 0;
  double _twoFingerLastDist = 0;
  DateTime? _twoFingerDownTime;

  // Three-finger tracking
  Offset _threeFingerLastMid = Offset.zero;

  // Long-press right-click radial progress indicator
  Timer? _longPressDelayTimer;
  late final AnimationController _longPressAnim;
  Offset? _longPressAnchor;

  // Brief click ripple feedback
  _RippleEffect? _ripple;
  Timer? _rippleTimer;

  late final ScrollInertiaController _scrollInertia;

  FFI get _ffi => widget.ffi;
  FfiModel get _ffiModel => _ffi.ffiModel;
  InputModel get _inputModel => _ffi.inputModel;
  bool get _isDirectTouch => _ffiModel.touchMode;

  @override
  void initState() {
    super.initState();
    _scrollInertia = ScrollInertiaController(
      onWheel: (dx, dy) {
        _inputModel.scrollXY(dx, dy);
      },
    );
    _longPressAnim = AnimationController(
      vsync: this,
      duration: const Duration(
        milliseconds: _kLongPressDurationMs - _kLongPressRingDelayMs,
      ),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          _triggerDirectLongPressRightClick();
        }
      });
  }

  @override
  void dispose() {
    _cancelLongPress();
    _rippleTimer?.cancel();
    _scrollInertia.dispose();
    _longPressAnim.dispose();
    _releaseLeftIfHeld();
    super.dispose();
  }

  bool _isTouchKind(PointerDeviceKind kind) {
    return kind == PointerDeviceKind.touch ||
        kind == PointerDeviceKind.stylus ||
        kind == PointerDeviceKind.invertedStylus;
  }

  void _hapticLight() {
    if (widget.settings.hapticsEnabled) {
      HapticFeedback.selectionClick();
    }
  }

  void _hapticMedium() {
    if (widget.settings.hapticsEnabled) {
      HapticFeedback.mediumImpact();
    }
  }

  void _showRipple(Offset pos, Color color) {
    _rippleTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _ripple = _RippleEffect(
        position: pos,
        color: color,
        createdAt: DateTime.now(),
      );
    });
    _rippleTimer = Timer(const Duration(milliseconds: 220), () {
      if (mounted) {
        setState(() => _ripple = null);
      }
    });
  }

  Offset _applyDirectOffset(Offset localPos) {
    if (!_isDirectTouch || !widget.settings.directTouchFingerOffset) {
      return localPos;
    }
    return Offset(
      localPos.dx,
      math.max(0.0, localPos.dy + _kDirectFingerOffsetY),
    );
  }

  Future<void> _pressLeft() async {
    if (_leftButtonHeld) return;
    _leftButtonHeld = true;
    await _inputModel.sendMouse('down', MouseButtons.left);
  }

  Future<void> _releaseLeftIfHeld() async {
    if (!_leftButtonHeld) return;
    _leftButtonHeld = false;
    await _inputModel.sendMouse('up', MouseButtons.left);
  }

  void _startLongPressWatch(Offset anchor) {
    _cancelLongPress();
    _longPressAnchor = anchor;
    _longPressDelayTimer = Timer(
      const Duration(milliseconds: _kLongPressRingDelayMs),
      () {
        if (!mounted || _phase != _TouchPhase.singleCandidate) return;
        setState(() {});
        _longPressAnim.forward(from: 0.0);
      },
    );
  }

  void _cancelLongPress() {
    _longPressDelayTimer?.cancel();
    _longPressDelayTimer = null;
    if (_longPressAnim.isAnimating || _longPressAnim.value > 0) {
      _longPressAnim.stop();
      _longPressAnim.reset();
    }
    if (_longPressAnchor != null) {
      _longPressAnchor = null;
      if (mounted) setState(() {});
    }
  }

  Future<void> _triggerDirectLongPressRightClick() async {
    if (_phase != _TouchPhase.singleCandidate) return;
    final anchor = _longPressAnchor;
    _cancelLongPress();
    if (anchor == null) return;

    _phase = _TouchPhase.longPressDone;
    final target = _applyDirectOffset(anchor);
    final moved = await _ffi.cursorModel.move(target.dx, target.dy);
    if (!moved) return;
    _hapticMedium();
    _showRipple(target, const Color(0xFFF59E0B));
    await _inputModel.tap(MouseButtons.right);
  }

  Future<void> _ensureCursorVisibleForTrackpad(BuildContext context) async {
    final offset = _ffi.cursorModel.offset;
    final visible = _ffi.cursorModel.getVisibleRect().inflate(1);
    if (!visible.contains(offset)) {
      final size = MediaQuery.of(context).size;
      await _ffi.cursorModel.move(size.width / 2, size.height / 2);
    }
  }

  Offset _midpointOf(List<_TrackedPointer> pts) {
    var sx = 0.0;
    var sy = 0.0;
    for (final p in pts) {
      sx += p.lastPos.dx;
      sy += p.lastPos.dy;
    }
    return Offset(sx / pts.length, sy / pts.length);
  }

  double _distanceBetween(_TrackedPointer a, _TrackedPointer b) {
    return (a.lastPos - b.lastPos).distance;
  }

  void _onPointerDown(PointerDownEvent e) {
    if (!_isTouchKind(e.kind)) return;

    // Respect blocked UI overlays (keyboard dock, quick-ball, floating mouse).
    if (_ffi.cursorModel.shouldBlock(e.localPosition.dx, e.localPosition.dy) ||
        isSpecialHoldDragActive) {
      _ignoredPointers.add(e.pointer);
      return;
    }

    // Any new touch cancels inertial scrolling immediately.
    _scrollInertia.stopInertia();

    final now = DateTime.now();
    _pointers[e.pointer] = _TrackedPointer(
      id: e.pointer,
      downPos: e.localPosition,
      downTime: now,
    );

    final count = _pointers.length;
    if (count == 1) {
      _phase = _TouchPhase.singleCandidate;
      _armedTapHoldDrag = false;

      if (!_isDirectTouch &&
          _lastSingleTapTime != null &&
          _lastSingleTapPos != null &&
          now.difference(_lastSingleTapTime!).inMilliseconds <=
              _kDoubleTapWindowMs &&
          (e.localPosition - _lastSingleTapPos!).distance < 36.0) {
        _armedTapHoldDrag = true;
      }

      if (_isDirectTouch && !_ffiModel.isPeerMobile) {
        _startLongPressWatch(e.localPosition);
      }
    } else if (count == 2) {
      _cancelLongPress();
      _releaseLeftIfHeld();
      final pts = _pointers.values.toList();
      _twoFingerInitMid = _midpointOf(pts);
      _twoFingerLastMid = _twoFingerInitMid;
      _twoFingerInitDist = _distanceBetween(pts[0], pts[1]);
      _twoFingerLastDist = _twoFingerInitDist;
      _twoFingerDownTime = now;
      _phase = _TouchPhase.twoFingerCandidate;
    } else if (count == 3) {
      _cancelLongPress();
      _scrollInertia.stopInertia();
      final pts = _pointers.values.toList();
      _threeFingerLastMid = _midpointOf(pts);
      _phase = _TouchPhase.threeFingerDrag;
      _hapticMedium();
      _pressLeft();
      if (mounted) setState(() {});
    }
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (_ignoredPointers.contains(e.pointer)) return;
    final tracked = _pointers[e.pointer];
    if (tracked == null) return;

    final now = DateTime.now();
    final dtSec =
        (now.difference(tracked.lastTime).inMicroseconds / 1e6).clamp(0.004, 0.06);
    final rawDelta = e.localPosition - tracked.lastPos;
    tracked.lastPos = e.localPosition;
    tracked.lastTime = now;

    if (rawDelta == Offset.zero) return;

    switch (_phase) {
      case _TouchPhase.singleCandidate:
        final movedDist = (e.localPosition - tracked.downPos).distance;
        if (movedDist < _kMoveSlop) return;
        _cancelLongPress();

        if (_isDirectTouch) {
          _phase = _TouchPhase.directDrag;
          final pointerId = e.pointer;
          final startTarget = _applyDirectOffset(tracked.downPos);
          final curTarget = _applyDirectOffset(e.localPosition);
          () async {
            final ok =
                await _ffi.cursorModel.move(startTarget.dx, startTarget.dy);
            if (!ok ||
                !mounted ||
                _phase != _TouchPhase.directDrag ||
                !_pointers.containsKey(pointerId)) {
              return;
            }
            if (!_inputModel.relativeMouseMode.value) {
              await _pressLeft();
              if (!mounted ||
                  _phase != _TouchPhase.directDrag ||
                  !_pointers.containsKey(pointerId)) {
                await _releaseLeftIfHeld();
                return;
              }
            }
            await _ffi.cursorModel.move(curTarget.dx, curTarget.dy);
          }();
        } else if (_armedTapHoldDrag) {
          _phase = _TouchPhase.trackpadHoldDrag;
          final pointerId = e.pointer;
          _hapticLight();
          () async {
            await _ensureCursorVisibleForTrackpad(context);
            if (!mounted ||
                _phase != _TouchPhase.trackpadHoldDrag ||
                !_pointers.containsKey(pointerId)) {
              return;
            }
            await _pressLeft();
            if (!mounted ||
                _phase != _TouchPhase.trackpadHoldDrag ||
                !_pointers.containsKey(pointerId)) {
              await _releaseLeftIfHeld();
              return;
            }
            await _moveTrackpadDelta(rawDelta, dtSec, e.localPosition);
          }();
        } else {
          _phase = _TouchPhase.trackpadMove;
          () async {
            await _ensureCursorVisibleForTrackpad(context);
            await _moveTrackpadDelta(rawDelta, dtSec, e.localPosition);
          }();
        }
        break;

      case _TouchPhase.trackpadMove:
      case _TouchPhase.trackpadHoldDrag:
        _moveTrackpadDelta(rawDelta, dtSec, e.localPosition);
        break;

      case _TouchPhase.directDrag:
        if (_inputModel.relativeMouseMode.value) {
          _inputModel.sendMobileRelativeMouseMove(rawDelta.dx, rawDelta.dy);
        } else {
          final target = _applyDirectOffset(e.localPosition);
          _ffi.cursorModel.move(target.dx, target.dy);
        }
        break;

      case _TouchPhase.twoFingerCandidate:
        if (_pointers.length < 2) return;
        final pts = _pointers.values.toList();
        final curMid = _midpointOf(pts);
        final curDist = _distanceBetween(pts[0], pts[1]);
        final intent = classifyTwoFingerGesture(
          initialDistance: _twoFingerInitDist,
          currentDistance: curDist,
          midpointTravel: (curMid - _twoFingerInitMid).distance,
        );
        if (intent == TwoFingerIntent.pinchZoom) {
          _phase = _TouchPhase.twoFingerPinch;
          _twoFingerLastMid = curMid;
          _twoFingerLastDist = curDist;
        } else if (intent == TwoFingerIntent.scroll) {
          _phase = _TouchPhase.twoFingerScroll;
          final delta = curMid - _twoFingerLastMid;
          _twoFingerLastMid = curMid;
          _scrollInertia.feed(
            delta,
            naturalScroll: widget.settings.naturalScroll,
            speedMultiplier: widget.settings.scrollSpeed,
            now: now,
          );
        }
        break;

      case _TouchPhase.twoFingerScroll:
        if (_pointers.length < 2) return;
        final pts = _pointers.values.toList();
        final curMid = _midpointOf(pts);
        final delta = curMid - _twoFingerLastMid;
        _twoFingerLastMid = curMid;
        if (delta != Offset.zero) {
          _scrollInertia.feed(
            delta,
            naturalScroll: widget.settings.naturalScroll,
            speedMultiplier: widget.settings.scrollSpeed,
            now: now,
          );
        }
        break;

      case _TouchPhase.twoFingerPinch:
        if (_pointers.length < 2) return;
        if (_ffi.canvasModel.locked) return;
        final pts = _pointers.values.toList();
        final curMid = _midpointOf(pts);
        final curDist = _distanceBetween(pts[0], pts[1]);
        final deltaMid = curMid - _twoFingerLastMid;
        if (_twoFingerLastDist > 12.0 && curDist > 12.0) {
          final scaleFactor = curDist / _twoFingerLastDist;
          _ffi.canvasModel.updateScale(scaleFactor, curMid);
        }
        _ffi.canvasModel.panX(deltaMid.dx);
        _ffi.canvasModel.panY(deltaMid.dy);
        _twoFingerLastMid = curMid;
        _twoFingerLastDist = curDist;
        break;

      case _TouchPhase.threeFingerDrag:
        if (_pointers.length < 2) return;
        final pts = _pointers.values.toList();
        final curMid = _midpointOf(pts);
        final delta = curMid - _threeFingerLastMid;
        _threeFingerLastMid = curMid;
        if (delta != Offset.zero) {
          _moveTrackpadDelta(delta, dtSec, curMid);
        }
        break;

      case _TouchPhase.idle:
      case _TouchPhase.longPressDone:
        break;
    }
  }

  Future<void> _moveTrackpadDelta(
    Offset rawDelta,
    double dtSec,
    Offset localPosition,
  ) async {
    final curve = PointerAccelerationCurve(
      sensitivity: widget.settings.trackpadSensitivity,
    );
    final acc = curve.apply(rawDelta, dtSec);
    if (_inputModel.relativeMouseMode.value) {
      await _inputModel.sendMobileRelativeMouseMove(acc.dx, acc.dy);
    } else {
      await _ffi.cursorModel.updatePan(acc, localPosition, false);
    }
  }

  void _onPointerUpOrCancel(PointerEvent e, {required bool cancelled}) {
    if (_ignoredPointers.remove(e.pointer)) return;
    final tracked = _pointers.remove(e.pointer);
    if (tracked == null) return;

    final remaining = _pointers.length;
    final now = DateTime.now();

    if (cancelled) {
      _cancelLongPress();
      _scrollInertia.stopInertia();
      if (remaining == 0) {
        _releaseLeftIfHeld();
        _phase = _TouchPhase.idle;
        if (mounted) setState(() {});
      }
      return;
    }

    switch (_phase) {
      case _TouchPhase.singleCandidate:
        _cancelLongPress();
        if (remaining == 0) {
          _handleSingleTap(e.localPosition, now);
          _phase = _TouchPhase.idle;
        }
        break;

      case _TouchPhase.trackpadMove:
        if (remaining == 0) {
          _phase = _TouchPhase.idle;
        }
        break;

      case _TouchPhase.trackpadHoldDrag:
      case _TouchPhase.directDrag:
        if (remaining == 0) {
          _releaseLeftIfHeld();
          _phase = _TouchPhase.idle;
        }
        break;

      case _TouchPhase.twoFingerCandidate:
        if (remaining == 0) {
          final elapsed = _twoFingerDownTime != null
              ? now.difference(_twoFingerDownTime!).inMilliseconds
              : 9999;
          if (elapsed <= _kTwoFingerTapMaxMs) {
            _hapticLight();
            _showRipple(_twoFingerInitMid, const Color(0xFFF59E0B));
            _inputModel.tap(MouseButtons.right);
          }
          _phase = _TouchPhase.idle;
        }
        break;

      case _TouchPhase.twoFingerScroll:
        if (remaining < 2) {
          _scrollInertia.release();
          if (remaining == 0) {
            _phase = _TouchPhase.idle;
          }
        }
        break;

      case _TouchPhase.twoFingerPinch:
        if (remaining == 0) {
          _phase = _TouchPhase.idle;
        }
        break;

      case _TouchPhase.threeFingerDrag:
        if (remaining < 2) {
          _releaseLeftIfHeld();
          if (remaining == 0) {
            _phase = _TouchPhase.idle;
          }
          if (mounted) setState(() {});
        }
        break;

      case _TouchPhase.longPressDone:
      case _TouchPhase.idle:
        if (remaining == 0) {
          _phase = _TouchPhase.idle;
        }
        break;
    }
  }

  Future<void> _handleSingleTap(Offset localPos, DateTime now) async {
    _lastSingleTapTime = now;
    _lastSingleTapPos = localPos;
    _hapticLight();

    if (_isDirectTouch) {
      final target = _applyDirectOffset(localPos);
      final moved = await _ffi.cursorModel.move(target.dx, target.dy);
      if (!moved) return;
      _showRipple(target, const Color(0xFF3B82F6));
      await _inputModel.tap(MouseButtons.left);
    } else {
      _showRipple(localPos, const Color(0xFF3B82F6));
      await _inputModel.tap(MouseButtons.left);
    }
  }

  @override
  Widget build(BuildContext context) {
    final showThreeFingerBadge = _phase == _TouchPhase.threeFingerDrag;
    final showLongPressRing =
        _longPressAnchor != null && _longPressAnim.value > 0.01;

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: (e) => _onPointerUpOrCancel(e, cancelled: false),
      onPointerCancel: (e) => _onPointerUpOrCancel(e, cancelled: true),
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          if (_ripple != null)
            IgnorePointer(
              child: CustomPaint(
                painter: _TapRipplePainter(
                  center: _ripple!.position,
                  color: _ripple!.color,
                ),
              ),
            ),
          if (showLongPressRing)
            IgnorePointer(
              child: AnimatedBuilder(
                animation: _longPressAnim,
                builder: (_, __) => CustomPaint(
                  painter: _LongPressRingPainter(
                    center: _applyDirectOffset(_longPressAnchor!),
                    progress: _longPressAnim.value,
                  ),
                ),
              ),
            ),
          if (showThreeFingerBadge)
            IgnorePointer(
              child: Align(
                alignment: Alignment.topCenter,
                child: Container(
                  margin: const EdgeInsets.only(top: 14),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xDD1E293B),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: const Color(0xFF60A5FA).withOpacity(0.75),
                    ),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.drag_indicator_rounded,
                          size: 15, color: Color(0xFF60A5FA)),
                      SizedBox(width: 6),
                      Text(
                        '三指框选 / 拖拽中',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _TapRipplePainter extends CustomPainter {
  final Offset center;
  final Color color;

  const _TapRipplePainter({
    required this.center,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint()
      ..color = color.withOpacity(0.22)
      ..style = PaintingStyle.fill;
    final stroke = Paint()
      ..color = color.withOpacity(0.75)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    canvas.drawCircle(center, 18, fill);
    canvas.drawCircle(center, 18, stroke);
  }

  @override
  bool shouldRepaint(covariant _TapRipplePainter oldDelegate) =>
      oldDelegate.center != center || oldDelegate.color != color;
}

class _LongPressRingPainter extends CustomPainter {
  final Offset center;
  final double progress;

  const _LongPressRingPainter({
    required this.center,
    required this.progress,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const radius = 26.0;
    final bgPaint = Paint()
      ..color = Colors.white.withOpacity(0.25)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5;
    final fgPaint = Paint()
      ..color = const Color(0xFFF59E0B)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, radius, bgPaint);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress.clamp(0.0, 1.0),
      false,
      fgPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _LongPressRingPainter oldDelegate) =>
      oldDelegate.center != center || oldDelegate.progress != progress;
}
