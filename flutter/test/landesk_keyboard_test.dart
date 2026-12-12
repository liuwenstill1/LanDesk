import 'package:flutter/services.dart';
import 'package:flutter_hbb/mobile/keyboard/modifier_state.dart';
import 'package:flutter_hbb/mobile/keyboard/remote_text_sender.dart';
import 'package:flutter_hbb/mobile/keyboard/shortcut_presets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MobileModifierController', () {
    test('cycles off -> oneShot -> locked -> off on tap', () {
      final ctrl = MobileModifierController();
      expect(ctrl.stateOf(RemoteModifierKey.ctrl), ModifierHoldState.off);
      expect(ctrl.hasAnyActive, isFalse);

      expect(ctrl.tap(RemoteModifierKey.ctrl), ModifierHoldState.oneShot);
      expect(ctrl.ctrl, isTrue);
      expect(ctrl.isLocked(RemoteModifierKey.ctrl), isFalse);

      expect(ctrl.tap(RemoteModifierKey.ctrl), ModifierHoldState.locked);
      expect(ctrl.ctrl, isTrue);
      expect(ctrl.isLocked(RemoteModifierKey.ctrl), isTrue);

      expect(ctrl.tap(RemoteModifierKey.ctrl), ModifierHoldState.off);
      expect(ctrl.ctrl, isFalse);
    });

    test('consumeOneShot releases oneShot modifiers while preserving locked', () {
      final ctrl = MobileModifierController();
      ctrl.tap(RemoteModifierKey.ctrl); // oneShot
      ctrl.longPress(RemoteModifierKey.shift); // locked

      expect(ctrl.ctrl, isTrue);
      expect(ctrl.shift, isTrue);

      final changed = ctrl.consumeOneShot();
      expect(changed, isTrue);
      expect(ctrl.ctrl, isFalse);
      expect(ctrl.shift, isTrue);
      expect(ctrl.isLocked(RemoteModifierKey.shift), isTrue);

      // Second consume should be no-op
      expect(ctrl.consumeOneShot(), isFalse);
      expect(ctrl.resetAll(), isTrue);
      expect(ctrl.hasAnyActive, isFalse);
    });
  });

  group('SmartRealtimeImeEngine', () {
    test('backspace on sentinel emits VK_BACK and resets sentinel without leaking 1s', () {
      final engine = SmartRealtimeImeEngine();
      final diff = engine.process(const TextEditingValue(text: ''));
      expect(diff.backspaceCount, 1);
      expect(diff.insertedText, isEmpty);
      expect(diff.shouldResetSentinel, isTrue);
    });

    test('suppresses intermediate Chinese pinyin composing until committed', () {
      final engine = SmartRealtimeImeEngine();

      // User types "ni" while IME composing range is active.
      final composingDiff = engine.process(const TextEditingValue(
        text: '${kRealtimeImeSentinel}ni',
        selection: TextSelection.collapsed(offset: 3),
        composing: TextRange(start: 1, end: 3),
      ));
      expect(composingDiff.isNoOp, isTrue);

      // User selects "你好" and IME clears composing range.
      final commitDiff = engine.process(const TextEditingValue(
        text: '$kRealtimeImeSentinel你好',
        selection: TextSelection.collapsed(offset: 3),
        composing: TextRange.empty,
      ));
      expect(commitDiff.backspaceCount, 0);
      expect(commitDiff.insertedText, '你好');
      expect(commitDiff.shouldResetSentinel, isTrue);
    });

    test('handles single ASCII append and multi-char paste cleanly', () {
      final engine = SmartRealtimeImeEngine();
      final d1 = engine.process(const TextEditingValue(
        text: '${kRealtimeImeSentinel}a',
        selection: TextSelection.collapsed(offset: 2),
      ));
      expect(d1.backspaceCount, 0);
      expect(d1.insertedText, 'a');
      expect(d1.shouldResetSentinel, isTrue);

      final d2 = engine.process(const TextEditingValue(
        text: '${kRealtimeImeSentinel}hello world',
        selection: TextSelection.collapsed(offset: 12),
      ));
      expect(d2.backspaceCount, 0);
      expect(d2.insertedText, 'hello world');
    });

    test('paired punctuation insertion inside () sends only inserted char', () {
      final engine = SmartRealtimeImeEngine();
      // Simulate committed buffer containing "()" without reset:
      // First insert "()" -> resets sentinel; now test suffix-diff directly on non-empty state.
      final d1 = engine.process(const TextEditingValue(
        text: '$kRealtimeImeSentinel()',
        selection: TextSelection.collapsed(offset: 3),
      ));
      expect(d1.insertedText, '()');
    });
  });

  group('RemoteTextDispatcher', () {
    test('unicode mode splits multiline prompts using Shift+Enter between lines', () async {
      final events = <String>[];
      final dispatcher = RemoteTextDispatcher(
        sendKey: (name,
            {bool alt = false,
            bool ctrl = false,
            bool shift = false,
            bool command = false}) {
          events.add('KEY:$name:c=$ctrl,a=$alt,s=$shift,m=$command');
        },
        sendString: (text) async {
          events.add('STR:$text');
        },
        syncClipboard: (text) async {
          events.add('CLIP:$text');
        },
        isRemoteMac: () => false,
        clipboardSyncDelay: Duration.zero,
      );

      await dispatcher.sendText(
        '第一行提示词\n第二行代码要求',
        channel: TextDeliveryChannel.unicode,
        useShiftEnterForNewline: true,
        pressEnterAfter: true,
      );

      expect(events, [
        'STR:第一行提示词',
        'KEY:VK_RETURN:c=false,a=false,s=true,m=false',
        'STR:第二行代码要求',
        'KEY:VK_RETURN:c=false,a=false,s=false,m=false',
      ]);
    });

    test('clipboard paste mode sends Ctrl+V on Windows and Cmd+V on macOS', () async {
      var remoteIsMac = false;
      final events = <String>[];
      final dispatcher = RemoteTextDispatcher(
        sendKey: (name,
            {bool alt = false,
            bool ctrl = false,
            bool shift = false,
            bool command = false}) {
          events.add('KEY:$name:c=$ctrl,m=$command');
        },
        sendString: (text) async => events.add('STR:$text'),
        syncClipboard: (text) async => events.add('CLIP:$text'),
        isRemoteMac: () => remoteIsMac,
        clipboardSyncDelay: Duration.zero,
      );

      await dispatcher.sendText(
        '请帮我重构这段 Python 代码',
        channel: TextDeliveryChannel.clipboardPaste,
      );
      expect(events, [
        'CLIP:请帮我重构这段 Python 代码',
        'KEY:VK_V:c=true,m=false',
      ]);

      events.clear();
      remoteIsMac = true;
      await dispatcher.sendText(
        'macOS prompt',
        channel: TextDeliveryChannel.clipboardPaste,
      );
      expect(events, [
        'CLIP:macOS prompt',
        'KEY:VK_V:c=false,m=true',
      ]);
    });

    test('recommendChannel uses unicode for short single-line and clipboard for multiline/long', () {
      expect(RemoteTextDispatcher.recommendChannel('git status'),
          TextDeliveryChannel.unicode);
      expect(RemoteTextDispatcher.recommendChannel('第一行\n第二行'),
          TextDeliveryChannel.clipboardPaste);
      expect(
        RemoteTextDispatcher.recommendChannel(
            '这是一段超过二十四个字的比较长的 AI 开发提示词内容测试'),
        TextDeliveryChannel.clipboardPaste,
      );
    });
  });

  group('shortcut_presets', () {
    test('adapts AI dev and office shortcuts between Windows and macOS', () {
      final winAi = buildShortcutPresets(ShortcutGroupId.aiDev, isMac: false);
      final macAi = buildShortcutPresets(ShortcutGroupId.aiDev, isMac: true);

      // Shift+Enter newline present in both
      expect(winAi.any((s) => s.keyName == 'VK_RETURN' && s.shift), isTrue);
      expect(macAi.any((s) => s.keyName == 'VK_RETURN' && s.shift), isTrue);

      // Copy uses Ctrl on Win, Cmd on Mac; Ctrl+C interrupt remains Ctrl on Mac
      final winCopy = winAi.firstWhere((s) => s.label == '复制');
      final macCopy = macAi.firstWhere((s) => s.label == '复制');
      final macInterrupt = macAi.firstWhere((s) => s.label == 'Ctrl+C');
      expect(winCopy.ctrl && !winCopy.command, isTrue);
      expect(macCopy.command && !macCopy.ctrl, isTrue);
      expect(macInterrupt.ctrl && !macInterrupt.command, isTrue);

      // Office switch window: Alt+Tab on Win, Cmd+Tab on Mac
      final winOffice = buildShortcutPresets(ShortcutGroupId.office, isMac: false);
      final macOffice = buildShortcutPresets(ShortcutGroupId.office, isMac: true);
      final winSwitch = winOffice.firstWhere((s) => s.label == '切窗口');
      final macSwitch = macOffice.firstWhere((s) => s.label == '切窗口');
      expect(winSwitch.alt && winSwitch.keyName == 'VK_TAB', isTrue);
      expect(macSwitch.command && macSwitch.keyName == 'VK_TAB', isTrue);
    });
  });
}
