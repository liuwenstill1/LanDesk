import 'package:flutter/material.dart';

enum ShortcutGroupId {
  aiDev,
  office,
  symbols,
  fnKeys,
}

String shortcutGroupLabel(ShortcutGroupId id) {
  switch (id) {
    case ShortcutGroupId.aiDev:
      return 'AI开发';
    case ShortcutGroupId.office:
      return '办公';
    case ShortcutGroupId.symbols:
      return '符号/终端';
    case ShortcutGroupId.fnKeys:
      return 'F键';
  }
}

/// Defines a single tap shortcut button on the LanDesk mobile keyboard dock.
class RemoteShortcutSpec {
  final String label;
  final String? tooltip;
  final IconData? icon;

  /// Virtual key name in RustDesk `KEY_MAP` (e.g. `VK_ESCAPE`, `VK_RETURN`, `VK_C`).
  /// Mutually exclusive with [literalText].
  final String? keyName;

  /// Literal Unicode text injected directly via `sessionInputString` so coding
  /// symbols like `/`, `@`, `` ` `` work even when remote PC is in Chinese IME.
  final String? literalText;

  /// Explicit modifiers combined with [keyName].
  final bool ctrl;
  final bool alt;
  final bool shift;
  final bool command;

  /// Optional subtle accent highlight (e.g. Shift+Enter newline or Ctrl+C interrupt).
  final bool highlighted;

  const RemoteShortcutSpec({
    required this.label,
    this.tooltip,
    this.icon,
    this.keyName,
    this.literalText,
    this.ctrl = false,
    this.alt = false,
    this.shift = false,
    this.command = false,
    this.highlighted = false,
  }) : assert(keyName != null || literalText != null);

  bool get isLiteral => literalText != null;
}

/// Builds the adaptive shortcut list for [group] tailored to whether the remote
/// computer is macOS (`isMac == true`) or Windows/Linux (`isMac == false`).
List<RemoteShortcutSpec> buildShortcutPresets(
  ShortcutGroupId group, {
  required bool isMac,
}) {
  final primaryLabel = isMac ? '⌘' : 'Ctrl';

  switch (group) {
    case ShortcutGroupId.aiDev:
      return [
        const RemoteShortcutSpec(
          label: 'Esc',
          keyName: 'VK_ESCAPE',
          tooltip: '退出 / 取消',
        ),
        const RemoteShortcutSpec(
          label: 'Tab',
          keyName: 'VK_TAB',
          tooltip: '补全 / 缩进',
        ),
        const RemoteShortcutSpec(
          label: '换行',
          tooltip: 'Shift+Enter（AI对话/微信安全换行不发送）',
          keyName: 'VK_RETURN',
          shift: true,
          highlighted: true,
        ),
        const RemoteShortcutSpec(
          label: '回车',
          tooltip: 'Enter（发送 / 执行）',
          keyName: 'VK_RETURN',
        ),
        const RemoteShortcutSpec(
          label: 'Ctrl+C',
          tooltip: '中断终端命令 / 复制',
          keyName: 'VK_C',
          ctrl: true,
        ),
        RemoteShortcutSpec(
          label: '复制',
          tooltip: '$primaryLabel+C',
          keyName: 'VK_C',
          ctrl: !isMac,
          command: isMac,
        ),
        RemoteShortcutSpec(
          label: '粘贴',
          tooltip: '$primaryLabel+V',
          keyName: 'VK_V',
          ctrl: !isMac,
          command: isMac,
        ),
        RemoteShortcutSpec(
          label: '撤销',
          tooltip: '$primaryLabel+Z',
          keyName: 'VK_Z',
          ctrl: !isMac,
          command: isMac,
        ),
        RemoteShortcutSpec(
          label: '保存',
          tooltip: '$primaryLabel+S',
          keyName: 'VK_S',
          ctrl: !isMac,
          command: isMac,
        ),
        RemoteShortcutSpec(
          label: '$primaryLabel+K',
          tooltip: 'AI 行内编辑 / 清屏',
          keyName: 'VK_K',
          ctrl: !isMac,
          command: isMac,
        ),
        RemoteShortcutSpec(
          label: '$primaryLabel+L',
          tooltip: 'AI 对话面板 / 聚焦地址栏',
          keyName: 'VK_L',
          ctrl: !isMac,
          command: isMac,
        ),
        const RemoteShortcutSpec(
          label: '/',
          tooltip: '斜杠命令 /',
          literalText: '/',
        ),
        const RemoteShortcutSpec(
          label: '@',
          tooltip: '引用上下文 @',
          literalText: '@',
        ),
        const RemoteShortcutSpec(
          label: '←',
          icon: Icons.keyboard_arrow_left_rounded,
          keyName: 'VK_LEFT',
        ),
        const RemoteShortcutSpec(
          label: '↑',
          icon: Icons.keyboard_arrow_up_rounded,
          keyName: 'VK_UP',
        ),
        const RemoteShortcutSpec(
          label: '↓',
          icon: Icons.keyboard_arrow_down_rounded,
          keyName: 'VK_DOWN',
        ),
        const RemoteShortcutSpec(
          label: '→',
          icon: Icons.keyboard_arrow_right_rounded,
          keyName: 'VK_RIGHT',
        ),
        const RemoteShortcutSpec(
          label: '退格',
          icon: Icons.backspace_outlined,
          keyName: 'VK_BACK',
        ),
      ];

    case ShortcutGroupId.office:
      return [
        RemoteShortcutSpec(
          label: '全选',
          tooltip: '$primaryLabel+A',
          keyName: 'VK_A',
          ctrl: !isMac,
          command: isMac,
        ),
        RemoteShortcutSpec(
          label: '复制',
          tooltip: '$primaryLabel+C',
          keyName: 'VK_C',
          ctrl: !isMac,
          command: isMac,
        ),
        RemoteShortcutSpec(
          label: '粘贴',
          tooltip: '$primaryLabel+V',
          keyName: 'VK_V',
          ctrl: !isMac,
          command: isMac,
        ),
        RemoteShortcutSpec(
          label: '剪切',
          tooltip: '$primaryLabel+X',
          keyName: 'VK_X',
          ctrl: !isMac,
          command: isMac,
        ),
        RemoteShortcutSpec(
          label: '撤销',
          tooltip: '$primaryLabel+Z',
          keyName: 'VK_Z',
          ctrl: !isMac,
          command: isMac,
        ),
        RemoteShortcutSpec(
          label: '重做',
          tooltip: isMac ? '⌘+Shift+Z' : 'Ctrl+Y',
          keyName: isMac ? 'VK_Z' : 'VK_Y',
          ctrl: !isMac,
          shift: isMac,
          command: isMac,
        ),
        RemoteShortcutSpec(
          label: '查找',
          tooltip: '$primaryLabel+F',
          keyName: 'VK_F',
          ctrl: !isMac,
          command: isMac,
        ),
        RemoteShortcutSpec(
          label: '保存',
          tooltip: '$primaryLabel+S',
          keyName: 'VK_S',
          ctrl: !isMac,
          command: isMac,
        ),
        RemoteShortcutSpec(
          label: '切窗口',
          tooltip: isMac ? '⌘+Tab' : 'Alt+Tab',
          keyName: 'VK_TAB',
          alt: !isMac,
          command: isMac,
        ),
        RemoteShortcutSpec(
          label: '切输入法',
          tooltip: isMac ? '⌃+Space' : 'Win+Space',
          keyName: 'VK_SPACE',
          ctrl: isMac,
          command: !isMac,
        ),
        const RemoteShortcutSpec(
          label: 'Home',
          keyName: 'VK_HOME',
        ),
        const RemoteShortcutSpec(
          label: 'End',
          keyName: 'VK_END',
        ),
        const RemoteShortcutSpec(
          label: 'PgUp',
          keyName: 'VK_PRIOR',
        ),
        const RemoteShortcutSpec(
          label: 'PgDn',
          keyName: 'VK_NEXT',
        ),
        const RemoteShortcutSpec(
          label: 'Del',
          keyName: 'VK_DELETE',
        ),
      ];

    case ShortcutGroupId.symbols:
      return [
        const RemoteShortcutSpec(label: '/', literalText: '/'),
        const RemoteShortcutSpec(label: '@', literalText: '@'),
        const RemoteShortcutSpec(label: '`', literalText: '`'),
        const RemoteShortcutSpec(label: '-', literalText: '-'),
        const RemoteShortcutSpec(label: '_', literalText: '_'),
        const RemoteShortcutSpec(label: '\\', literalText: '\\'),
        const RemoteShortcutSpec(label: '|', literalText: '|'),
        const RemoteShortcutSpec(label: '~', literalText: '~'),
        const RemoteShortcutSpec(label: '#', literalText: '#'),
        const RemoteShortcutSpec(label: '\$', literalText: '\$'),
        const RemoteShortcutSpec(label: '"', literalText: '"'),
        const RemoteShortcutSpec(label: "'", literalText: "'"),
        const RemoteShortcutSpec(label: '(', literalText: '('),
        const RemoteShortcutSpec(label: ')', literalText: ')'),
        const RemoteShortcutSpec(label: '[', literalText: '['),
        const RemoteShortcutSpec(label: ']', literalText: ']'),
        const RemoteShortcutSpec(label: '{', literalText: '{'),
        const RemoteShortcutSpec(label: '}', literalText: '}'),
        const RemoteShortcutSpec(
          label: 'Ctrl+D',
          tooltip: '终端 EOF / 退出',
          keyName: 'VK_D',
          ctrl: true,
        ),
        const RemoteShortcutSpec(
          label: 'Ctrl+R',
          tooltip: '搜索历史命令',
          keyName: 'VK_R',
          ctrl: true,
        ),
        const RemoteShortcutSpec(
          label: 'Ctrl+L',
          tooltip: '终端清屏',
          keyName: 'VK_L',
          ctrl: true,
        ),
      ];

    case ShortcutGroupId.fnKeys:
      return [
        for (var i = 1; i <= 12; i++)
          RemoteShortcutSpec(label: 'F$i', keyName: 'VK_F$i'),
        const RemoteShortcutSpec(label: 'Ins', keyName: 'VK_INSERT'),
        if (!isMac)
          const RemoteShortcutSpec(label: 'PrtScr', keyName: 'VK_SNAPSHOT'),
        const RemoteShortcutSpec(label: '锁屏', keyName: 'LOCK_SCREEN'),
      ];
  }
}
