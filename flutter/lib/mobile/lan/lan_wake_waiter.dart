import 'dart:async';

import 'package:flutter/material.dart';

import '../../common/neo_glass_theme.dart';
import 'lan_host.dart';
import 'lan_scanner_service.dart';

/// Shows a v9 HyperOS sheet that sends a Wake-on-LAN magic packet to [host],
/// polls its direct port every 3 seconds (up to 120 seconds), and returns
/// `true` as soon as the host comes online so the caller can auto-connect.
Future<bool?> showLanWakeWaiterSheet({
  required BuildContext context,
  required LanHost host,
  LanScannerService scanner = const LanScannerService(),
}) {
  return showNeoSheet<bool>(
    context: context,
    builder: (ctx) => _LanWakeWaiterSheet(host: host, scanner: scanner),
  );
}

class _LanWakeWaiterSheet extends StatefulWidget {
  final LanHost host;
  final LanScannerService scanner;

  const _LanWakeWaiterSheet({
    required this.host,
    required this.scanner,
  });

  @override
  State<_LanWakeWaiterSheet> createState() => _LanWakeWaiterSheetState();
}

class _LanWakeWaiterSheetState extends State<_LanWakeWaiterSheet> {
  static const int _kMaxWaitSeconds = 120;
  static const int _kPollIntervalSeconds = 3;

  Timer? _tickTimer;
  int _elapsedSeconds = 0;
  bool _wolSent = false;
  bool _wolFailed = false;
  bool _probing = false;
  bool _online = false;
  bool _timedOut = false;

  @override
  void initState() {
    super.initState();
    _startWakeFlow();
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    super.dispose();
  }

  Future<void> _startWakeFlow() async {
    _tickTimer?.cancel();
    setState(() {
      _elapsedSeconds = 0;
      _wolSent = false;
      _wolFailed = false;
      _online = false;
      _timedOut = false;
    });

    final ok = await widget.scanner.sendWakeOnLan(widget.host.mac);
    if (!mounted) return;
    setState(() {
      _wolSent = ok;
      _wolFailed = !ok;
    });
    if (!ok) return;

    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _online) return;
      final next = _elapsedSeconds + 1;
      if (next >= _kMaxWaitSeconds) {
        _tickTimer?.cancel();
        setState(() {
          _elapsedSeconds = _kMaxWaitSeconds;
          _timedOut = true;
        });
        return;
      }
      setState(() => _elapsedSeconds = next);
      if (next % _kPollIntervalSeconds == 0) {
        _probeOnce();
      }
    });
  }

  Future<void> _probeOnce() async {
    if (_probing || _online) return;
    _probing = true;
    try {
      final latency = await widget.scanner.probeDirectPort(
        widget.host.ip,
        widget.host.port,
        timeout: const Duration(milliseconds: 900),
      );
      if (!mounted) return;
      if (latency != null) {
        _tickTimer?.cancel();
        setState(() => _online = true);
        await Future<void>.delayed(const Duration(milliseconds: 420));
        if (mounted) {
          Navigator.of(context).pop(true);
        }
      }
    } finally {
      _probing = false;
    }
  }

  String _formatElapsed(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  Widget _stepRow({
    required BuildContext context,
    required String label,
    required String trailing,
    required bool done,
    required bool active,
  }) {
    final fg = done
        ? NeoGlassColors.success
        : (active
            ? NeoGlassColors.accent
            : NeoGlassColors.mutedText(context));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(
            done
                ? Icons.check_circle_rounded
                : (active
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_unchecked_rounded),
            size: 18,
            color: fg,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: active || done ? FontWeight.w600 : FontWeight.w400,
                color: NeoGlassColors.primaryText(context),
              ),
            ),
          ),
          Text(
            trailing,
            style: TextStyle(
              fontSize: 12.5,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final progress = (_elapsedSeconds / _kMaxWaitSeconds).clamp(0.0, 1.0);
    final title = _online
        ? '已唤醒，正在连接'
        : (_wolFailed
            ? '发送唤醒包失败'
            : (_timedOut ? '等待开机超时' : '正在唤醒 ${widget.host.displayName}'));
    final subtitle = _wolFailed
        ? '请检查手机是否连在同一局域网 Wi-Fi'
        : '${widget.host.directTarget} · ${widget.host.mac}';

    return NeoSheet(
      title: title,
      subtitle: subtitle,
      cancelLabel: '取消',
      primaryLabel: (_wolFailed || _timedOut) ? '重试唤醒' : null,
      onPrimary: (_wolFailed || _timedOut) ? _startWakeFlow : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 6),
          SizedBox(
            width: 86,
            height: 86,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox(
                  width: 86,
                  height: 86,
                  child: CircularProgressIndicator(
                    value: _online ? 1.0 : (_wolFailed ? 0.0 : progress),
                    strokeWidth: 5,
                    backgroundColor: NeoGlassColors.wellTop,
                    color: _online
                        ? NeoGlassColors.success
                        : (_wolFailed || _timedOut
                            ? NeoGlassColors.warning
                            : NeoGlassColors.accent),
                  ),
                ),
                if (_online)
                  const Icon(Icons.check_rounded,
                      size: 32, color: NeoGlassColors.success)
                else
                  Text(
                    _formatElapsed(_elapsedSeconds),
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      fontFamily: 'monospace',
                      color: NeoGlassColors.primaryText(context),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          NeoRecessedWell(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Column(
              children: [
                _stepRow(
                  context: context,
                  label: '发送局域网唤醒包',
                  trailing: _wolSent
                      ? '已发送'
                      : (_wolFailed ? '失败' : '发送中'),
                  done: _wolSent,
                  active: !_wolSent && !_wolFailed,
                ),
                _stepRow(
                  context: context,
                  label: '等待电脑开机上线',
                  trailing: _online
                      ? '已就绪'
                      : (_timedOut ? '超时' : '每 3 秒检测'),
                  done: _online,
                  active: _wolSent && !_online && !_timedOut,
                ),
                _stepRow(
                  context: context,
                  label: '自动连接远程桌面',
                  trailing: _online ? '启动中' : '等待',
                  done: false,
                  active: _online,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
