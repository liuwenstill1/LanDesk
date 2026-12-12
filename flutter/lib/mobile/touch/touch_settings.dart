import 'package:flutter/foundation.dart';

/// User-tunable touch & trackpad feel preferences for a mobile remote session.
class LanDeskTouchSettings extends ChangeNotifier {
  double _trackpadSensitivity;
  double _scrollSpeed;
  bool _naturalScroll;
  bool _directTouchFingerOffset;
  bool _hapticsEnabled;

  LanDeskTouchSettings({
    double trackpadSensitivity = 1.0,
    double scrollSpeed = 1.0,
    bool naturalScroll = true,
    bool directTouchFingerOffset = false,
    bool hapticsEnabled = true,
  })  : _trackpadSensitivity = trackpadSensitivity,
        _scrollSpeed = scrollSpeed,
        _naturalScroll = naturalScroll,
        _directTouchFingerOffset = directTouchFingerOffset,
        _hapticsEnabled = hapticsEnabled;

  double get trackpadSensitivity => _trackpadSensitivity;
  double get scrollSpeed => _scrollSpeed;
  bool get naturalScroll => _naturalScroll;
  bool get directTouchFingerOffset => _directTouchFingerOffset;
  bool get hapticsEnabled => _hapticsEnabled;

  set trackpadSensitivity(double value) {
    final clamped = value.clamp(0.5, 2.0);
    if (clamped != _trackpadSensitivity) {
      _trackpadSensitivity = clamped;
      notifyListeners();
    }
  }

  set scrollSpeed(double value) {
    final clamped = value.clamp(0.5, 2.0);
    if (clamped != _scrollSpeed) {
      _scrollSpeed = clamped;
      notifyListeners();
    }
  }

  set naturalScroll(bool value) {
    if (value != _naturalScroll) {
      _naturalScroll = value;
      notifyListeners();
    }
  }

  set directTouchFingerOffset(bool value) {
    if (value != _directTouchFingerOffset) {
      _directTouchFingerOffset = value;
      notifyListeners();
    }
  }

  set hapticsEnabled(bool value) {
    if (value != _hapticsEnabled) {
      _hapticsEnabled = value;
      notifyListeners();
    }
  }
}
