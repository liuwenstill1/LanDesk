import 'package:flutter/material.dart';

import '../neo_glass_theme.dart';

/// NeoDesk v9 B2: connection progress shown as three steps instead of a
/// bare spinner. [current] is the index of the step still in progress;
/// steps before it are drawn as done.
class NeoConnectSteps extends StatelessWidget {
  static const labels = ['连接到设备', '验证身份', '打开远程画面'];

  final int current;
  final String? target;
  final String? note;

  const NeoConnectSteps({
    Key? key,
    required this.current,
    this.target,
    this.note,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 280),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '正在连接',
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w600,
              color: NeoGlassColors.inkPrimary,
            ),
          ),
          if (target != null && target!.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              target!,
              style: const TextStyle(
                  fontSize: 13, color: NeoGlassColors.inkMuted),
            ),
          ],
          const SizedBox(height: 18),
          for (var i = 0; i < labels.length; i++) _row(i),
          if (note != null && note!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              note!,
              style: const TextStyle(
                  fontSize: 12.5, color: NeoGlassColors.inkMuted),
            ),
          ],
        ],
      ),
    );
  }

  Widget _row(int i) {
    final done = i < current;
    final active = i == current;
    Widget mark;
    if (done) {
      mark = Container(
        width: 22,
        height: 22,
        decoration: const BoxDecoration(
          color: NeoGlassColors.accent,
          shape: BoxShape.circle,
        ),
        child: const Icon(Icons.check_rounded, size: 15, color: Colors.white),
      );
    } else if (active) {
      mark = const SizedBox(
        width: 22,
        height: 22,
        child: Padding(
          padding: EdgeInsets.all(2),
          child: CircularProgressIndicator(
            strokeWidth: 2.4,
            color: NeoGlassColors.accent,
          ),
        ),
      );
    } else {
      mark = Container(
        width: 22,
        height: 22,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: const Color(0xFFDDDFE4), width: 2),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        children: [
          mark,
          const SizedBox(width: 12),
          Text(
            labels[i],
            style: TextStyle(
              fontSize: 15,
              fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              color: done || active
                  ? NeoGlassColors.inkPrimary
                  : NeoGlassColors.inkMuted,
            ),
          ),
        ],
      ),
    );
  }
}
