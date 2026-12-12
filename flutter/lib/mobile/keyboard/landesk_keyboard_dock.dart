import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../common.dart';
import '../../consts.dart';
import '../../models/input_model.dart';
import '../../models/platform_model.dart';
import 'modifier_state.dart';
import 'remote_text_sender.dart';
import 'shortcut_presets.dart';

enum _InputDockMode {
  /// Visible multi-line prompt / Chinese composing box (zero IME garble).
  promptBar,

  /// Live keystroke forwarding via composing-aware zero-width sentinel diff.
  realtime,
}

enum _DeliveryPreference {
  /// Short single-line -> Unicode; long/multi-line -> Clipboard+Paste.
  auto,
  unicode,
  clipboardPaste,
}

class LanDeskKeyboardDock extends StatefulWidget {
  final SessionID sessionId;
  final bool showInputBar;
  final bool keyboardVisible;
  final bool forceShowToolbar;
  final VoidCallback onCloseKeyboard;
  final VoidCallback onRequestOpenKeyboard;
  final void Function(Rect? rect, double height, bool keyboardVisible)
      onOverlayChanged;

  const LanDeskKeyboardDock({
    Key? key,
    required this.sessionId,
    required this.showInputBar,
    required this.keyboardVisible,
    required this.forceShowToolbar,
    required this.onCloseKeyboard,
    required this.onRequestOpenKeyboard,
    required this.onOverlayChanged,
  }) : super(key: key);

  @override
  State<LanDeskKeyboardDock> createState() => LanDeskKeyboardDockState();
}

class LanDeskKeyboardDockState extends State<LanDeskKeyboardDock> {
  final GlobalKey _dockKey = GlobalKey();
  final MobileModifierController _modifiers = MobileModifierController();
  final SmartRealtimeImeEngine _realtimeEngine = SmartRealtimeImeEngine();

  final TextEditingController _promptController = TextEditingController();
  final FocusNode _promptFocusNode = FocusNode();

  final TextEditingController _realtimeController =
      TextEditingController(text: kRealtimeImeSentinel);
  final FocusNode _realtimeFocusNode = FocusNode();

  ShortcutGroupId _activeGroup = ShortcutGroupId.aiDev;
  _InputDockMode _inputMode = _InputDockMode.promptBar;
  _DeliveryPreference _deliveryPref = _DeliveryPreference.auto;
  bool _pinned = false;
  bool _isSendingText = false;
  bool _updatingRealtimeController = false;

  Rect? _lastReportedRect;
  double _lastReportedHeight = -1;
  bool _lastReportedKeyboardVisible = false;

  InputModel get _inputModel => gFFI.inputModel;
  bool get _isRemoteMac => gFFI.ffiModel.pi.platform == kPeerPlatformMacOS;

  late final RemoteTextDispatcher _dispatcher = RemoteTextDispatcher(
    sendKey: (
      name, {
      bool alt = false,
      bool ctrl = false,
      bool shift = false,
      bool command = false,
    }) {
      _dispatchRawKey(
        name,
        alt: alt,
        ctrl: ctrl,
        shift: shift,
        command: command,
      );
    },
    sendString: (text) async {
      if (!_inputModel.keyboardPerm || _inputModel.isViewCamera) return;
      await bind.sessionInputString(sessionId: widget.sessionId, value: text);
    },
    syncClipboard: (text) async {
      await Clipboard.setData(ClipboardData(text: text));
      if (isAndroid) {
        try {
          await gFFI.invokeMethod('try_sync_clipboard');
        } catch (_) {}
      }
    },
    isRemoteMac: () => _isRemoteMac,
  );

  @override
  void initState() {
    super.initState();
    _realtimeController.addListener(_onRealtimeTextChanged);
  }

  @override
  void didUpdateWidget(covariant LanDeskKeyboardDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.showInputBar && !oldWidget.showInputBar) {
      _focusActiveInputField();
    } else if (!widget.showInputBar && oldWidget.showInputBar) {
      _promptFocusNode.unfocus();
      _realtimeFocusNode.unfocus();
      if (_modifiers.resetAll()) {
        _syncModifiersToInputModel();
      }
    }
  }

  @override
  void dispose() {
    _realtimeController.removeListener(_onRealtimeTextChanged);
    _promptController.dispose();
    _promptFocusNode.dispose();
    _realtimeController.dispose();
    _realtimeFocusNode.dispose();
    if (_modifiers.resetAll()) {
      _syncModifiersToInputModel();
    }
    widget.onOverlayChanged(null, 0, false);
    super.dispose();
  }

  void requestInputFocus() {
    _focusActiveInputField();
  }

  void releaseAllModifiers() {
    if (_modifiers.resetAll()) {
      _syncModifiersToInputModel();
      if (mounted) setState(() {});
    }
  }

  void _focusActiveInputField() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.showInputBar) return;
      if (_inputMode == _InputDockMode.promptBar) {
        _promptFocusNode.requestFocus();
      } else {
        _resetRealtimeSentinel();
        _realtimeFocusNode.requestFocus();
      }
    });
  }

  void _syncModifiersToInputModel() {
    _inputModel.ctrl = _modifiers.ctrl;
    _inputModel.alt = _modifiers.alt;
    _inputModel.shift = _modifiers.shift;
    _inputModel.command = _modifiers.command;
  }

  void _dispatchRawKey(
    String name, {
    bool alt = false,
    bool ctrl = false,
    bool shift = false,
    bool command = false,
  }) {
    if (!_inputModel.keyboardPerm || _inputModel.isViewCamera) return;
    bind.sessionInputKey(
      sessionId: widget.sessionId,
      name: name,
      down: false,
      press: true,
      alt: alt,
      ctrl: ctrl,
      shift: shift,
      command: command,
    );
  }

  void _sendShortcut(RemoteShortcutSpec spec) {
    if (!_inputModel.keyboardPerm || _inputModel.isViewCamera) return;
    HapticFeedback.selectionClick();

    if (spec.isLiteral) {
      final literal = spec.literalText!;
      if (_modifiers.hasAnyActive && literal.runes.length == 1) {
        _dispatchRawKey(
          literal,
          alt: _modifiers.alt,
          ctrl: _modifiers.ctrl,
          shift: _modifiers.shift,
          command: _modifiers.command,
        );
      } else {
        bind.sessionInputString(sessionId: widget.sessionId, value: literal);
      }
    } else {
      _dispatchRawKey(
        spec.keyName!,
        alt: spec.alt || _modifiers.alt,
        ctrl: spec.ctrl || _modifiers.ctrl,
        shift: spec.shift || _modifiers.shift,
        command: spec.command || _modifiers.command,
      );
    }

    if (_modifiers.consumeOneShot()) {
      _syncModifiersToInputModel();
      setState(() {});
    }
  }

  void _onTapModifier(RemoteModifierKey key) {
    HapticFeedback.selectionClick();
    _modifiers.tap(key);
    _syncModifiersToInputModel();
    setState(() {});
  }

  void _onLongPressModifier(RemoteModifierKey key) {
    HapticFeedback.mediumImpact();
    _modifiers.longPress(key);
    _syncModifiersToInputModel();
    setState(() {});
  }

  void _resetRealtimeSentinel() {
    _updatingRealtimeController = true;
    _realtimeEngine.reset();
    _realtimeController.value = const TextEditingValue(
      text: kRealtimeImeSentinel,
      selection: TextSelection.collapsed(offset: kRealtimeImeSentinel.length),
    );
    _updatingRealtimeController = false;
  }

  void _onRealtimeTextChanged() {
    if (_updatingRealtimeController || !widget.showInputBar) return;
    if (_inputMode != _InputDockMode.realtime) return;
    if (!_inputModel.keyboardInputAllowed) return;

    final diff = _realtimeEngine.process(_realtimeController.value);
    if (diff.shouldResetSentinel) {
      _resetRealtimeSentinel();
    }
    if (diff.isNoOp) return;

    for (var i = 0; i < diff.backspaceCount; i++) {
      _dispatchRawKey(
        'VK_BACK',
        alt: _modifiers.alt,
        ctrl: _modifiers.ctrl,
        shift: _modifiers.shift,
        command: _modifiers.command,
      );
    }

    final text = diff.insertedText;
    if (text.isNotEmpty) {
      if (text == '\n') {
        _dispatchRawKey(
          'VK_RETURN',
          alt: _modifiers.alt,
          ctrl: _modifiers.ctrl,
          shift: _modifiers.shift,
          command: _modifiers.command,
        );
      } else if (text == ' ') {
        _dispatchRawKey(
          'VK_SPACE',
          alt: _modifiers.alt,
          ctrl: _modifiers.ctrl,
          shift: _modifiers.shift,
          command: _modifiers.command,
        );
      } else if (text.runes.length == 1 &&
          text.codeUnitAt(0) >= 0x20 &&
          text.codeUnitAt(0) <= 0x7E) {
        if (_modifiers.hasAnyActive) {
          _dispatchRawKey(
            text,
            alt: _modifiers.alt,
            ctrl: _modifiers.ctrl,
            shift: _modifiers.shift,
            command: _modifiers.command,
          );
        } else {
          bind.sessionInputString(sessionId: widget.sessionId, value: text);
        }
      } else {
        bind.sessionInputString(sessionId: widget.sessionId, value: text);
      }
    }

    if (_modifiers.consumeOneShot()) {
      _syncModifiersToInputModel();
      if (mounted) setState(() {});
    }
  }

  TextDeliveryChannel _resolveChannel(String text) {
    switch (_deliveryPref) {
      case _DeliveryPreference.auto:
        return RemoteTextDispatcher.recommendChannel(text);
      case _DeliveryPreference.unicode:
        return TextDeliveryChannel.unicode;
      case _DeliveryPreference.clipboardPaste:
        return TextDeliveryChannel.clipboardPaste;
    }
  }

  String _deliveryLabel() {
    switch (_deliveryPref) {
      case _DeliveryPreference.auto:
        return '智能';
      case _DeliveryPreference.unicode:
        return '直输';
      case _DeliveryPreference.clipboardPaste:
        return '秒贴';
    }
  }

  void _cycleDeliveryPref() {
    HapticFeedback.selectionClick();
    setState(() {
      _deliveryPref = switch (_deliveryPref) {
        _DeliveryPreference.auto => _DeliveryPreference.unicode,
        _DeliveryPreference.unicode => _DeliveryPreference.clipboardPaste,
        _DeliveryPreference.clipboardPaste => _DeliveryPreference.auto,
      };
    });
  }

  Future<void> _sendPromptText({required bool pressEnterAfter}) async {
    if (_isSendingText) return;
    if (!_inputModel.keyboardInputAllowed) return;

    final raw = _promptController.text;
    if (raw.isEmpty) {
      if (pressEnterAfter) {
        HapticFeedback.selectionClick();
        _dispatchRawKey('VK_RETURN');
      }
      return;
    }

    HapticFeedback.lightImpact();
    setState(() => _isSendingText = true);
    try {
      final channel = _resolveChannel(raw);
      await _dispatcher.sendText(
        raw,
        channel: channel,
        useShiftEnterForNewline: true,
        pressEnterAfter: pressEnterAfter,
      );
      if (mounted) {
        _promptController.clear();
      }
    } finally {
      if (mounted) {
        setState(() => _isSendingText = false);
      }
    }
  }

  void _toggleInputMode() {
    HapticFeedback.selectionClick();
    setState(() {
      _inputMode = _inputMode == _InputDockMode.promptBar
          ? _InputDockMode.realtime
          : _InputDockMode.promptBar;
    });
    _focusActiveInputField();
  }

  void _scheduleReportOverlay(bool visible) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!visible) {
        if (_lastReportedRect != null ||
            _lastReportedHeight != 0 ||
            _lastReportedKeyboardVisible != widget.keyboardVisible) {
          _lastReportedRect = null;
          _lastReportedHeight = 0;
          _lastReportedKeyboardVisible = widget.keyboardVisible;
          widget.onOverlayChanged(null, 0, widget.keyboardVisible);
        }
        return;
      }

      final renderObj = _dockKey.currentContext?.findRenderObject();
      if (renderObj is RenderBox && renderObj.hasSize) {
        final size = renderObj.size;
        final pos = renderObj.localToGlobal(Offset.zero);
        final rect = Rect.fromLTWH(pos.dx, pos.dy, size.width, size.height);
        if (_lastReportedRect != rect ||
            _lastReportedHeight != size.height ||
            _lastReportedKeyboardVisible != widget.keyboardVisible) {
          _lastReportedRect = rect;
          _lastReportedHeight = size.height;
          _lastReportedKeyboardVisible = widget.keyboardVisible;
          widget.onOverlayChanged(rect, size.height, widget.keyboardVisible);
        }
      }
    });
  }

  Widget _buildModifierPill(RemoteModifierKey key, String label) {
    final holdState = _modifiers.stateOf(key);
    final Color bg;
    final Color border;
    final Color fg;

    switch (holdState) {
      case ModifierHoldState.off:
        bg = const Color(0xFF282C34);
        border = Colors.white.withOpacity(0.10);
        fg = Colors.white.withOpacity(0.92);
        break;
      case ModifierHoldState.oneShot:
        bg = const Color(0xFF2563EB);
        border = const Color(0xFF60A5FA);
        fg = Colors.white;
        break;
      case ModifierHoldState.locked:
        bg = const Color(0xFFD97706);
        border = const Color(0xFFFBBF24);
        fg = Colors.white;
        break;
    }

    return Padding(
      padding: const EdgeInsets.only(right: 5),
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: border, width: 1),
        ),
        child: InkWell(
          canRequestFocus: false,
          borderRadius: BorderRadius.circular(8),
          onTap: () => _onTapModifier(key),
          onLongPress: () => _onLongPressModifier(key),
          child: Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            alignment: Alignment.center,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: fg,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (holdState == ModifierHoldState.oneShot) ...[
                  const SizedBox(width: 3),
                  Container(
                    width: 5,
                    height: 5,
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                    ),
                  ),
                ] else if (holdState == ModifierHoldState.locked) ...[
                  const SizedBox(width: 3),
                  const Icon(Icons.lock_rounded, size: 11, color: Colors.white),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildShortcutPill(RemoteShortcutSpec spec) {
    final bg = spec.highlighted
        ? const Color(0xFF1D4ED8).withOpacity(0.85)
        : const Color(0xFF252932);
    final border = spec.highlighted
        ? const Color(0xFF60A5FA).withOpacity(0.7)
        : Colors.white.withOpacity(0.08);

    final button = Padding(
      padding: const EdgeInsets.only(right: 5),
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: border, width: 1),
        ),
        child: InkWell(
          canRequestFocus: false,
          borderRadius: BorderRadius.circular(8),
          onTap: () => _sendShortcut(spec),
          child: Container(
            height: 32,
            constraints: const BoxConstraints(minWidth: 34),
            padding: const EdgeInsets.symmetric(horizontal: 9),
            alignment: Alignment.center,
            child: spec.icon != null
                ? Icon(spec.icon, size: 17, color: Colors.white)
                : Text(
                    spec.label,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
          ),
        ),
      ),
    );

    if (spec.tooltip != null) {
      return Tooltip(message: spec.tooltip!, child: button);
    }
    return button;
  }

  Widget _buildHeaderStrip(bool isMac) {
    return SizedBox(
      height: 34,
      child: Row(
        children: [
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(left: 8),
              children: ShortcutGroupId.values.map((group) {
                final selected = _activeGroup == group;
                return Padding(
                  padding: const EdgeInsets.only(right: 6, top: 4, bottom: 4),
                  child: GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _activeGroup = group);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: selected
                            ? const Color(0xFF3B82F6).withOpacity(0.28)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: selected
                              ? const Color(0xFF60A5FA).withOpacity(0.75)
                              : Colors.white.withOpacity(0.12),
                        ),
                      ),
                      child: Text(
                        shortcutGroupLabel(group),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected
                              ? const Color(0xFF93C5FD)
                              : Colors.white70,
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          Container(
            margin: const EdgeInsets.only(right: 4),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.08),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              isMac ? 'Mac' : 'Win',
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (_modifiers.hasAnyActive)
            IconButton(
              tooltip: '清除修饰键',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              icon: const Icon(Icons.layers_clear_rounded,
                  size: 16, color: Colors.amberAccent),
              onPressed: releaseAllModifiers,
            ),
          if (!widget.showInputBar)
            IconButton(
              tooltip: '打开键盘输入框',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              icon: const Icon(Icons.keyboard_rounded,
                  size: 17, color: Colors.white70),
              onPressed: widget.onRequestOpenKeyboard,
            ),
          IconButton(
            tooltip: _pinned ? '取消固定快捷栏' : '固定快捷栏在底部',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            icon: Icon(
              _pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
              size: 16,
              color: _pinned ? const Color(0xFF60A5FA) : Colors.white60,
            ),
            onPressed: () {
              HapticFeedback.selectionClick();
              setState(() => _pinned = !_pinned);
            },
          ),
          IconButton(
            tooltip: '收起键盘',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 32),
            icon: const Icon(Icons.keyboard_hide_rounded,
                size: 18, color: Colors.white70),
            onPressed: () {
              HapticFeedback.selectionClick();
              if (!widget.showInputBar && _pinned) {
                setState(() => _pinned = false);
              }
              widget.onCloseKeyboard();
            },
          ),
        ],
      ),
    );
  }

  Widget _buildShortcutStrip(bool isMac) {
    final presets = buildShortcutPresets(_activeGroup, isMac: isMac);
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        children: [
          _buildModifierPill(RemoteModifierKey.ctrl, isMac ? '⌃' : 'Ctrl'),
          _buildModifierPill(RemoteModifierKey.alt, isMac ? '⌥' : 'Alt'),
          _buildModifierPill(RemoteModifierKey.shift, 'Shift'),
          _buildModifierPill(RemoteModifierKey.command, isMac ? '⌘' : 'Win'),
          Container(
            width: 1,
            margin: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
            color: Colors.white.withOpacity(0.16),
          ),
          ...presets.map(_buildShortcutPill),
        ],
      ),
    );
  }

  Widget _buildPromptOrRealtimeBar() {
    if (!widget.showInputBar) {
      return const SizedBox.shrink();
    }

    final isPrompt = _inputMode == _InputDockMode.promptBar;

    return Container(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: Colors.white.withOpacity(0.08)),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          // Mode switch chip: Prompt bar vs Realtime keystroke
          Padding(
            padding: const EdgeInsets.only(bottom: 2, right: 6),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: _toggleInputMode,
              child: Container(
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: isPrompt
                      ? const Color(0xFF1E3A8A).withOpacity(0.8)
                      : const Color(0xFF065F46).withOpacity(0.85),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: isPrompt
                        ? const Color(0xFF60A5FA).withOpacity(0.6)
                        : const Color(0xFF34D399).withOpacity(0.6),
                  ),
                ),
                alignment: Alignment.center,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isPrompt ? Icons.chat_bubble_outline_rounded : Icons.bolt_rounded,
                      size: 13,
                      color: Colors.white,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      isPrompt ? '直输' : '实时',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (isPrompt)
            Padding(
              padding: const EdgeInsets.only(bottom: 2, right: 6),
              child: Tooltip(
                message: '切换发送方式：智能(自动) / 直输(Unicode) / 秒贴(剪贴板)',
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: _cycleDeliveryPref,
                  child: Container(
                    height: 34,
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    decoration: BoxDecoration(
                      color: const Color(0xFF252932),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.white.withOpacity(0.12)),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      _deliveryLabel(),
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          Expanded(
            child: isPrompt
                ? TextField(
                    controller: _promptController,
                    focusNode: _promptFocusNode,
                    minLines: 1,
                    maxLines: 3,
                    keyboardType: TextInputType.multiline,
                    textInputAction: TextInputAction.newline,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      height: 1.35,
                    ),
                    cursorColor: const Color(0xFF60A5FA),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: const Color(0xFF232730),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      hintText: '输入中文 / AI 提示词（支持手机语音输入）...',
                      hintStyle: TextStyle(
                        color: Colors.white.withOpacity(0.42),
                        fontSize: 12.5,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide:
                            BorderSide(color: Colors.white.withOpacity(0.12)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide:
                            BorderSide(color: Colors.white.withOpacity(0.12)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(
                          color: Color(0xFF60A5FA),
                          width: 1.2,
                        ),
                      ),
                    ),
                  )
                : TextField(
                    controller: _realtimeController,
                    focusNode: _realtimeFocusNode,
                    maxLines: 1,
                    autocorrect: false,
                    keyboardType: TextInputType.text,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) {
                      _dispatchRawKey(
                        'VK_RETURN',
                        alt: _modifiers.alt,
                        ctrl: _modifiers.ctrl,
                        shift: _modifiers.shift,
                        command: _modifiers.command,
                      );
                      if (_modifiers.consumeOneShot()) {
                        _syncModifiersToInputModel();
                        setState(() {});
                      }
                      _resetRealtimeSentinel();
                      _realtimeFocusNode.requestFocus();
                    },
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13.5,
                    ),
                    cursorColor: const Color(0xFF34D399),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: const Color(0xFF1F2B26),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      hintText: '实时键入模式：敲字直传电脑（适合终端/代码）',
                      hintStyle: TextStyle(
                        color: Colors.white.withOpacity(0.55),
                        fontSize: 12,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(
                          color: const Color(0xFF34D399).withOpacity(0.45),
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(
                          color: Color(0xFF34D399),
                          width: 1.2,
                        ),
                      ),
                    ),
                  ),
          ),
          if (isPrompt) ...[
            const SizedBox(width: 6),
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: _isSendingText
                    ? null
                    : () => _sendPromptText(pressEnterAfter: false),
                child: Container(
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                  decoration: BoxDecoration(
                    color: const Color(0xFF2D3340),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.white.withOpacity(0.14)),
                  ),
                  alignment: Alignment.center,
                  child: const Text(
                    '上屏',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 5),
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: _isSendingText
                    ? null
                    : () => _sendPromptText(pressEnterAfter: true),
                child: Container(
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: _isSendingText
                        ? const Color(0xFF1E40AF)
                        : const Color(0xFF2563EB),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  alignment: Alignment.center,
                  child: _isSendingText
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          '发送',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final shouldShow = widget.showInputBar ||
        widget.forceShowToolbar ||
        _pinned ||
        _modifiers.hasAnyActive;

    _scheduleReportOverlay(shouldShow);

    if (!shouldShow) {
      return const SizedBox.shrink();
    }

    final isMac = _isRemoteMac;

    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        child: Material(
          key: _dockKey,
          color: const Color(0xF2151820),
          elevation: 10,
          child: Container(
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                  color: Colors.white.withOpacity(0.14),
                  width: 1,
                ),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildHeaderStrip(isMac),
                _buildShortcutStrip(isMac),
                _buildPromptOrRealtimeBar(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
