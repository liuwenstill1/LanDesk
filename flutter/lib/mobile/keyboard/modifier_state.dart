enum RemoteModifierKey { ctrl, alt, shift, command }

enum ModifierHoldState {
  /// Not pressed.
  off,

  /// Active for the next single keystroke, then automatically released.
  oneShot,

  /// Locked active across multiple keystrokes until tapped again or reset.
  locked,
}

/// Manages 3-state mobile virtual modifier keys (`off` -> `oneShot` -> `locked` -> `off`)
/// so one-off shortcuts never get stuck, while multi-step combos (e.g. Shift+Arrows
/// or Alt+Tab) remain effortless.
class MobileModifierController {
  final Map<RemoteModifierKey, ModifierHoldState> _states = {
    RemoteModifierKey.ctrl: ModifierHoldState.off,
    RemoteModifierKey.alt: ModifierHoldState.off,
    RemoteModifierKey.shift: ModifierHoldState.off,
    RemoteModifierKey.command: ModifierHoldState.off,
  };

  ModifierHoldState stateOf(RemoteModifierKey key) =>
      _states[key] ?? ModifierHoldState.off;

  bool isActive(RemoteModifierKey key) => stateOf(key) != ModifierHoldState.off;

  bool isLocked(RemoteModifierKey key) => stateOf(key) == ModifierHoldState.locked;

  bool get hasAnyActive => _states.values.any((s) => s != ModifierHoldState.off);

  bool get hasAnyOneShot =>
      _states.values.any((s) => s == ModifierHoldState.oneShot);

  bool get ctrl => isActive(RemoteModifierKey.ctrl);
  bool get alt => isActive(RemoteModifierKey.alt);
  bool get shift => isActive(RemoteModifierKey.shift);
  bool get command => isActive(RemoteModifierKey.command);

  /// Cycles state on single tap: `off` -> `oneShot` -> `locked` -> `off`.
  ModifierHoldState tap(RemoteModifierKey key) {
    final next = switch (stateOf(key)) {
      ModifierHoldState.off => ModifierHoldState.oneShot,
      ModifierHoldState.oneShot => ModifierHoldState.locked,
      ModifierHoldState.locked => ModifierHoldState.off,
    };
    _states[key] = next;
    return next;
  }

  /// Long-press jumps directly to `locked` (or turns `off` if already locked).
  ModifierHoldState longPress(RemoteModifierKey key) {
    final next = stateOf(key) == ModifierHoldState.locked
        ? ModifierHoldState.off
        : ModifierHoldState.locked;
    _states[key] = next;
    return next;
  }

  /// Releases all `oneShot` modifiers after a keystroke is dispatched,
  /// leaving `locked` modifiers untouched. Returns `true` if any state changed.
  bool consumeOneShot() {
    var changed = false;
    for (final key in RemoteModifierKey.values) {
      if (_states[key] == ModifierHoldState.oneShot) {
        _states[key] = ModifierHoldState.off;
        changed = true;
      }
    }
    return changed;
  }

  /// Releases every modifier immediately (both oneShot and locked).
  bool resetAll() {
    var changed = false;
    for (final key in RemoteModifierKey.values) {
      if (_states[key] != ModifierHoldState.off) {
        _states[key] = ModifierHoldState.off;
        changed = true;
      }
    }
    return changed;
  }
}
