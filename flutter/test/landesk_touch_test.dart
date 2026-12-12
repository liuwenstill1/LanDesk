import 'package:flutter_hbb/mobile/touch/landesk_touch_engine.dart';
import 'package:flutter_hbb/mobile/touch/pointer_acceleration.dart';
import 'package:flutter_hbb/mobile/touch/touch_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PointerAccelerationCurve', () {
    test('provides damped precision gain at low speeds and higher gain on fast flicks', () {
      const curve = PointerAccelerationCurve();
      final slowGain = curve.gainForSpeed(50);
      final medGain = curve.gainForSpeed(380);
      final fastGain = curve.gainForSpeed(1200);

      expect(slowGain, lessThan(1.0));
      expect(medGain, greaterThan(slowGain));
      expect(fastGain, greaterThan(medGain));
      expect(fastGain, lessThanOrEqualTo(curve.maxGain));
    });

    test('applies sensitivity scaling and handles zero delta safely', () {
      const curve1x = PointerAccelerationCurve(sensitivity: 1.0);
      const curve15x = PointerAccelerationCurve(sensitivity: 1.5);

      expect(curve1x.apply(Offset.zero, 0.016), Offset.zero);

      final out1 = curve1x.apply(const Offset(10, 0), 0.016);
      final out15 = curve15x.apply(const Offset(10, 0), 0.016);
      expect(out1.dx, greaterThan(10));
      expect(out15.dx, closeTo(out1.dx * 1.5, 0.001));
    });
  });

  group('ScrollInertiaController', () {
    test('accumulates sub-pixel deltas and respects natural vs traditional direction', () {
      final emitted = <(int, int)>[];
      final controller = ScrollInertiaController(
        pixelsPerTick: 20.0,
        onWheel: (dx, dy) => emitted.add((dx, dy)),
      );

      final t0 = DateTime(2026, 12, 12, 10, 0, 0, 0);
      controller.feed(const Offset(0, 10), naturalScroll: true, now: t0);
      expect(emitted, isEmpty);

      controller.feed(
        const Offset(0, 12),
        naturalScroll: true,
        now: t0.add(const Duration(milliseconds: 16)),
      );
      expect(emitted, [(0, 1)]);

      emitted.clear();
      controller.reset();
      controller.feed(const Offset(0, 22), naturalScroll: false, now: t0);
      expect(emitted, [(0, -1)]);

      controller.dispose();
    });

    test('suppresses minor cross-axis wobble during dominant vertical or horizontal scroll', () {
      final emitted = <(int, int)>[];
      final controller = ScrollInertiaController(
        pixelsPerTick: 10.0,
        onWheel: (dx, dy) => emitted.add((dx, dy)),
      );

      final t0 = DateTime(2026, 12, 12, 10, 0, 0, 0);
      // Strong vertical drag with tiny horizontal jitter -> dx suppressed to 0
      controller.feed(const Offset(5, 25), naturalScroll: true, now: t0);
      expect(emitted, [(0, 2)]);

      emitted.clear();
      controller.reset();
      // Strong horizontal drag with tiny vertical jitter -> dy suppressed to 0
      controller.feed(const Offset(25, 4), naturalScroll: true, now: t0);
      expect(emitted, [(2, 0)]);

      controller.dispose();
    });

    test('coasts after fast flick release and stops immediately on stopInertia', () async {
      final emitted = <(int, int)>[];
      final controller = ScrollInertiaController(
        pixelsPerTick: 12.0,
        onWheel: (dx, dy) => emitted.add((dx, dy)),
      );

      final t0 = DateTime(2026, 12, 12, 10, 0, 0, 0);
      controller.feed(const Offset(0, 30), naturalScroll: true, now: t0);
      controller.feed(
        const Offset(0, 40),
        naturalScroll: true,
        now: t0.add(const Duration(milliseconds: 16)),
      );
      emitted.clear();

      controller.release();
      expect(controller.isCoasting, isTrue);

      await Future.delayed(const Duration(milliseconds: 70));
      expect(emitted, isNotEmpty);

      controller.stopInertia();
      expect(controller.isCoasting, isFalse);
      controller.dispose();
    });
  });

  group('classifyTwoFingerGesture', () {
    test('distinguishes pinch zoom, parallel scroll, and tap undecided zone', () {
      // Micro jitter stays undecided so 2-finger tap fires Right Click
      expect(
        classifyTwoFingerGesture(
          initialDistance: 120,
          currentDistance: 124,
          midpointTravel: 4,
        ),
        TwoFingerIntent.undecided,
      );

      // Parallel swipe -> scroll
      expect(
        classifyTwoFingerGesture(
          initialDistance: 120,
          currentDistance: 125,
          midpointTravel: 22,
        ),
        TwoFingerIntent.scroll,
      );

      // Pinch apart -> zoom
      expect(
        classifyTwoFingerGesture(
          initialDistance: 120,
          currentDistance: 155,
          midpointTravel: 6,
        ),
        TwoFingerIntent.pinchZoom,
      );

      // Pinch together -> zoom
      expect(
        classifyTwoFingerGesture(
          initialDistance: 140,
          currentDistance: 105,
          midpointTravel: 8,
        ),
        TwoFingerIntent.pinchZoom,
      );
    });
  });

  group('LanDeskTouchSettings', () {
    test('clamps sensitivity and scroll speed and notifies listeners', () {
      final settings = LanDeskTouchSettings();
      var notifications = 0;
      settings.addListener(() => notifications++);

      settings.trackpadSensitivity = 5.0;
      expect(settings.trackpadSensitivity, 2.0);
      settings.scrollSpeed = 0.1;
      expect(settings.scrollSpeed, 0.5);
      settings.naturalScroll = false;
      settings.directTouchFingerOffset = true;
      settings.hapticsEnabled = false;

      expect(notifications, 5);
      settings.dispose();
    });
  });
}
