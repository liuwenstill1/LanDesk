import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show Offset;

/// Laptop-grade pointer acceleration curve tuned for controlling 1080p/2K/4K
/// desktop monitors from a phone touchscreen.
///
/// - Slow finger motion (< ~140 px/s): damped precision gain (`~0.75x`) so
///   hitting tiny IDE icons, window borders, and Excel cells feels rock-steady.
/// - Medium glide (140..620 px/s): smooth ramp (`0.75x -> 1.95x`).
/// - Fast flick (> 620 px/s): accelerated up to `2.9x` so a single thumb swipe
///   crosses a wide desktop display effortlessly.
class PointerAccelerationCurve {
  final double sensitivity;
  final double precisionGain;
  final double mediumGain;
  final double maxGain;
  final double lowSpeedThreshold;
  final double highSpeedThreshold;

  const PointerAccelerationCurve({
    this.sensitivity = 1.0,
    this.precisionGain = 0.78,
    this.mediumGain = 1.95,
    this.maxGain = 2.9,
    this.lowSpeedThreshold = 140.0,
    this.highSpeedThreshold = 620.0,
  });

  /// Computes the gain factor for an instantaneous finger speed in logical px/s.
  double gainForSpeed(double speedPxPerSec) {
    final s = speedPxPerSec.abs();
    double baseGain;
    if (s <= lowSpeedThreshold) {
      // Gentle micro-precision zone
      baseGain = precisionGain;
    } else if (s <= highSpeedThreshold) {
      // Smooth ease-in-out ramp between precision and medium glide
      final t = (s - lowSpeedThreshold) /
          (highSpeedThreshold - lowSpeedThreshold);
      final smooth = t * t * (3.0 - 2.0 * t);
      baseGain = precisionGain + (mediumGain - precisionGain) * smooth;
    } else {
      // Fast flick zone with asymptotic cap at maxGain
      final extra = (s - highSpeedThreshold) / 900.0;
      final boost = 1.0 - math.exp(-extra * 1.4);
      baseGain = mediumGain + (maxGain - mediumGain) * boost;
    }
    return baseGain * sensitivity.clamp(0.4, 2.5);
  }

  /// Transforms a raw finger [delta] over [dtSeconds] into an accelerated delta.
  Offset apply(Offset delta, double dtSeconds) {
    final dist = delta.distance;
    if (dist <= 0.0) return Offset.zero;
    final safeDt = dtSeconds.clamp(0.004, 0.06);
    final speed = dist / safeDt;
    final gain = gainForSpeed(speed);
    return Offset(delta.dx * gain, delta.dy * gain);
  }
}

typedef WheelDispatchFn = void Function(int dx, int dy);

/// Sub-pixel fractional wheel accumulator with exponential inertial coasting
/// and axis-bias smoothing so 2-finger scrolling feels like a real laptop trackpad.
class ScrollInertiaController {
  final WheelDispatchFn onWheel;
  final double pixelsPerTick;
  final double frictionPerFrame;
  final double stopVelocityPxPerSec;

  double _accumX = 0;
  double _accumY = 0;
  double _velocityX = 0; // px/sec
  double _velocityY = 0; // px/sec
  Timer? _coastTimer;
  DateTime? _lastMoveTime;

  ScrollInertiaController({
    required this.onWheel,
    this.pixelsPerTick = 18.0,
    this.frictionPerFrame = 0.89,
    this.stopVelocityPxPerSec = 45.0,
  });

  bool get isCoasting => _coastTimer != null;

  /// Feeds a 2-finger movement [delta] into the wheel accumulator.
  /// When [naturalScroll] is true, swiping fingers up scrolls content down
  /// (negative wheel delta on Windows/Linux).
  void feed(
    Offset delta, {
    required bool naturalScroll,
    double speedMultiplier = 1.0,
    DateTime? now,
  }) {
    stopInertia();
    final ts = now ?? DateTime.now();
    final dtSec = _lastMoveTime == null
        ? 0.016
        : (ts.difference(_lastMoveTime!).inMicroseconds / 1e6)
            .clamp(0.004, 0.08);
    _lastMoveTime = ts;

    final sign = naturalScroll ? 1.0 : -1.0;
    var dx = delta.dx * sign * speedMultiplier;
    var dy = delta.dy * sign * speedMultiplier;

    // Axis-lock bias: if scrolling strongly along one axis, suppress minor
    // cross-axis wobble so vertical code/doc scrolling stays dead straight.
    if (dy.abs() > dx.abs() * 2.2) {
      dx = 0;
    } else if (dx.abs() > dy.abs() * 2.2) {
      dy = 0;
    }

    // Exponentially smooth velocity estimate for inertial coasting.
    final instVx = dx / dtSec;
    final instVy = dy / dtSec;
    _velocityX = _velocityX * 0.45 + instVx * 0.55;
    _velocityY = _velocityY * 0.45 + instVy * 0.55;

    _accumulateAndEmit(dx, dy);
  }

  /// Starts smooth inertial coasting after fingers lift.
  void release() {
    _lastMoveTime = null;
    final speed = math.sqrt(_velocityX * _velocityX + _velocityY * _velocityY);
    if (speed < stopVelocityPxPerSec * 2.2) {
      _velocityX = 0;
      _velocityY = 0;
      return;
    }

    // Cap peak launch velocity so wild flicks don't scroll infinitely.
    const maxLaunch = 3200.0;
    if (speed > maxLaunch) {
      final scale = maxLaunch / speed;
      _velocityX *= scale;
      _velocityY *= scale;
    }

    _coastTimer?.cancel();
    const frameSec = 0.016;
    _coastTimer = Timer.periodic(const Duration(milliseconds: 16), (timer) {
      _velocityX *= frictionPerFrame;
      _velocityY *= frictionPerFrame;
      final remaining =
          math.sqrt(_velocityX * _velocityX + _velocityY * _velocityY);
      if (remaining < stopVelocityPxPerSec) {
        stopInertia();
        return;
      }
      _accumulateAndEmit(_velocityX * frameSec, _velocityY * frameSec);
    });
  }

  void _accumulateAndEmit(double dx, double dy) {
    _accumX += dx;
    _accumY += dy;

    var stepX = 0;
    var stepY = 0;
    if (_accumX.abs() >= pixelsPerTick) {
      stepX = (_accumX / pixelsPerTick).truncate();
      _accumX -= stepX * pixelsPerTick;
    }
    if (_accumY.abs() >= pixelsPerTick) {
      stepY = (_accumY / pixelsPerTick).truncate();
      _accumY -= stepY * pixelsPerTick;
    }
    if (stepX != 0 || stepY != 0) {
      onWheel(stepX, stepY);
    }
  }

  void stopInertia() {
    _coastTimer?.cancel();
    _coastTimer = null;
    _velocityX = 0;
    _velocityY = 0;
  }

  void reset() {
    stopInertia();
    _accumX = 0;
    _accumY = 0;
    _lastMoveTime = null;
  }

  void dispose() {
    reset();
  }
}
