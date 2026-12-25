import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/neo_glass_theme.dart';
import 'package:flutter_hbb/desktop/lan/lan_desktop_host_panel.dart';
import 'package:flutter_hbb/mobile/lan/lan_host.dart';
import 'package:flutter_hbb/mobile/lan/lan_scanner_service.dart';
import 'package:flutter_hbb/models/platform_model.dart';

enum _DesktopHostFilter { all, windows, macos, android }

/// Soft-3D v4 Desktop LAN Controller panel (right pane of DesktopHomePage),
/// enabling Windows and macOS clients to discover and control other LAN hosts.
class LanDesktopControllerPanel extends StatefulWidget {
  final Widget? topSection;

  const LanDesktopControllerPanel({Key? key, this.topSection})
      : super(key: key);

  @override
  State<LanDesktopControllerPanel> createState() =>
      _LanDesktopControllerPanelState();
}

class _LanDesktopControllerPanelState extends State<LanDesktopControllerPanel> {
  final LanHostStore _store = const LanHostStore();
  final LanSubnetStore _subnetStore = const LanSubnetStore();
  final LanScannerService _scanner = const LanScannerService();
  final TextEditingController _targetController = TextEditingController();

  List<LanHost> _hosts = <LanHost>[];
  List<String> _customSubnets = <String>[];
  LanNetworkInfo? _networkInfo;
  bool _loading = true;
  bool _isScanning = false;
  bool _isDeepScanning = false;
  int _deepDone = 0;
  int _deepTotal = 0;
  int _deepSubnets = 1;
  int _fastScanGen = 0;
  int _deepScanGen = 0;
  _DesktopHostFilter _filter = _DesktopHostFilter.all;

  @override
  void initState() {
    super.initState();
    _initLoadAndScan();
  }

  @override
  void dispose() {
    _targetController.dispose();
    super.dispose();
  }

  Future<void> _initLoadAndScan() async {
    final saved = await _store.load();
    final subnets = await _subnetStore.load();
    final netInfo = await _scanner.detectNetworkInfo();
    if (!mounted) return;
    setState(() {
      _hosts = List<LanHost>.from(saved)..sort(compareLanHosts);
      _customSubnets = subnets;
      _networkInfo = netInfo;
      _loading = false;
    });
    await _runFastScan();
  }

  Future<String> _safeGetSelfId() async {
    try {
      return (await bind.mainGetMyId()).trim();
    } catch (_) {
      return '';
    }
  }

  Future<void> _runFastScan() async {
    if (_isScanning) return;
    final gen = ++_fastScanGen;
    if (mounted) setState(() => _isScanning = true);
    try {
      final netInfo = await _scanner.detectNetworkInfo();
      final selfId = await _safeGetSelfId();
      if (!mounted || gen != _fastScanGen) return;

      setState(() {
        _networkInfo = netInfo;
        _hosts = _hosts
            .map((h) => h.copyWith(
                  discoveredOnline: false,
                  directPortOpen: false,
                  clearLatencyMs: true,
                ))
            .toList()
          ..sort(compareLanHosts);
      });

      final probeFutures = <Future<void>>[];
      final probedKeys = <String>{};

      Future<void> probeEntry(String ip, int port, String rustdeskId) async {
        final key = LanHost.makeKey(ip: ip, port: port, rustdeskId: rustdeskId);
        if (!probedKeys.add(key)) return;
        final latency = await _scanner.probeDirectPort(ip, port);
        if (!mounted || gen != _fastScanGen) return;
        setState(() {
          _hosts = _hosts.map((h) {
            final matchId = rustdeskId.isNotEmpty && h.rustdeskId == rustdeskId;
            final matchAddr = h.ip == ip && h.port == port;
            if (matchId || matchAddr) {
              return h.copyWith(
                directPortOpen: latency != null,
                latencyMs: latency,
              );
            }
            return h;
          }).toList()
            ..sort(compareLanHosts);
        });
      }

      for (final h in List<LanHost>.from(_hosts)) {
        probeFutures.add(probeEntry(h.ip, h.port, h.rustdeskId));
      }

      await _scanner.discoverRustDeskHosts(
        selfId: selfId,
        extraSubnetPrefixes: _customSubnets,
        timeout: const Duration(milliseconds: 1800),
        onFound: (found) {
          if (!mounted || gen != _fastScanGen) return;
          final discovered = LanHost(
            key: LanHost.makeKey(
              ip: found.ip,
              port: kRustDeskDirectPort,
              rustdeskId: found.pong.id,
            ),
            ip: found.ip,
            port: kRustDeskDirectPort,
            rustdeskId: found.pong.id,
            hostname: found.pong.hostname,
            username: found.pong.username,
            platform: found.pong.platform,
            mac: found.pong.mac,
            discoveredOnline: true,
          );
          setState(() {
            _hosts = mergeDiscoveredHost(_hosts, discovered)
              ..sort(compareLanHosts);
          });
          probeFutures.add(
            probeEntry(found.ip, kRustDeskDirectPort, found.pong.id),
          );
        },
      );

      await Future.wait(probeFutures);
      if (mounted && gen == _fastScanGen) {
        setState(() {
          _hosts = dropUnverifiedBareHosts(_hosts)..sort(compareLanHosts);
        });
        await _store.save(_hosts);
      }
    } finally {
      if (mounted && gen == _fastScanGen) {
        setState(() => _isScanning = false);
      }
    }
  }

  Future<void> _runDeepScan({List<String>? onlySubnets}) async {
    if (_isDeepScanning) return;
    final netInfo = await _scanner.detectNetworkInfo();
    final prefixes = <String>[];
    final seen = <String>{};

    if (onlySubnets != null && onlySubnets.isNotEmpty) {
      for (final s in onlySubnets) {
        final p = parseLanSubnetPrefix(s);
        if (p != null && seen.add(p)) prefixes.add(p);
      }
    } else {
      final autoP = netInfo.subnetPrefix;
      if (autoP != null && autoP.isNotEmpty && seen.add(autoP)) {
        prefixes.add(autoP);
      }
      for (final s in _customSubnets) {
        final p = parseLanSubnetPrefix(s);
        if (p != null && seen.add(p)) prefixes.add(p);
      }
    }

    if (prefixes.isEmpty) {
      showToast('未检测到局域网，请先添加自定义网段');
      return;
    }

    if (!mounted) return;
    final gen = ++_deepScanGen;
    setState(() {
      _networkInfo = netInfo;
      _isDeepScanning = true;
      _deepDone = 0;
      _deepTotal = prefixes.length * 254;
      _deepSubnets = prefixes.length;
    });

    try {
      final hits = await _scanner.scanSubnetsForDirectPortWithLatency(
        subnetPrefixes: prefixes,
        port: kRustDeskDirectPort,
        excludeIps: netInfo.allLocalIps.toSet(),
        concurrency: prefixes.length > 1 ? 48 : 36,
        onProgress: (done, total) {
          if (!mounted || gen != _deepScanGen) return;
          setState(() {
            _deepDone = done;
            _deepTotal = total;
          });
        },
      );

      if (!mounted || gen != _deepScanGen) return;
      setState(() {
        var next = List<LanHost>.from(_hosts);
        for (final hit in hits) {
          final candidate = LanHost(
            key: LanHost.makeKey(ip: hit.ip, port: kRustDeskDirectPort),
            ip: hit.ip,
            port: kRustDeskDirectPort,
            directPortOpen: true,
            latencyMs: hit.latencyMs,
          );
          next = mergeDiscoveredHost(next, candidate);
        }
        next.sort(compareLanHosts);
        _hosts = next;
      });
      await _store.save(_hosts);
      showToast(
        hits.isEmpty ? '未扫描到开放 21118 端口的主机' : '深度扫描发现 ${hits.length} 台可直连电脑',
      );
    } finally {
      if (mounted && gen == _deepScanGen) {
        setState(() => _isDeepScanning = false);
      }
    }
  }

  Future<void> _connectDirectInput({bool isFileTransfer = false}) async {
    final raw = _targetController.text.trim();
    if (raw.isEmpty) {
      showToast('请输入目标电脑的局域网 IP 地址');
      return;
    }
    var ip = raw;
    var port = kRustDeskDirectPort;
    final colonIdx = raw.lastIndexOf(':');
    if (colonIdx > 0 && !raw.contains(']')) {
      final maybePort = int.tryParse(raw.substring(colonIdx + 1));
      if (maybePort != null && maybePort > 0 && maybePort <= 65535) {
        ip = raw.substring(0, colonIdx);
        port = maybePort;
      }
    }

    final candidate = LanHost(
      key: LanHost.makeKey(ip: ip, port: port),
      ip: ip,
      port: port,
      manuallyAdded: true,
      lastConnectedAt: DateTime.now().millisecondsSinceEpoch,
    );
    setState(() {
      _hosts = mergeDiscoveredHost(_hosts, candidate)..sort(compareLanHosts);
    });
    await _store.save(_hosts);
    if (!mounted) return;
    await connect(context, candidate.directTarget,
        isFileTransfer: isFileTransfer);
  }

  Future<void> _connectHost(LanHost host, {bool isFileTransfer = false}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    setState(() {
      _hosts = _hosts
          .map((h) => h.key == host.key ? h.copyWith(lastConnectedAt: now) : h)
          .toList()
        ..sort(compareLanHosts);
    });
    await _store.save(_hosts);
    if (host.alias.trim().isNotEmpty) {
      try {
        await bind.mainSetPeerAlias(
          id: host.directTarget,
          alias: host.alias.trim(),
        );
      } catch (_) {}
    }
    if (!mounted) return;
    await connect(context, host.directTarget, isFileTransfer: isFileTransfer);
  }

  Future<void> _renameHost(LanHost host, String rawAlias) async {
    final clean = LanHostNetworkHelper.sanitizeDeviceDisplayName(rawAlias);
    final updated = _hosts
        .map((h) => h.key == host.key ? h.copyWith(alias: clean) : h)
        .toList()
      ..sort(compareLanHosts);
    setState(() => _hosts = updated);
    await _store.save(updated);
    try {
      await bind.mainSetPeerAlias(id: host.directTarget, alias: clean);
    } catch (_) {}
    showToast(clean.isEmpty ? '已恢复显示对方设备名' : '已备注为「$clean」');
  }

  Future<void> _togglePinHost(LanHost host) async {
    final nextPinned = !host.pinned;
    final updated = _hosts
        .map((h) => h.key == host.key ? h.copyWith(pinned: nextPinned) : h)
        .toList()
      ..sort(compareLanHosts);
    setState(() => _hosts = updated);
    await _store.save(updated);
    showToast(nextPinned ? '已置顶「${host.displayName}」' : '已取消置顶');
  }

  Future<void> _removeHost(LanHost host) async {
    final updated = _hosts.where((h) => h.key != host.key).toList();
    setState(() => _hosts = updated);
    await _store.save(updated);
    showToast('已移除「${host.displayName}」');
  }

  Future<void> _showRenameRemoteHostDialog(LanHost host) async {
    final ctrl = TextEditingController(text: host.alias);
    final rawHostname = host.hostname.trim();
    final defaultLabel =
        rawHostname.isNotEmpty && rawHostname.toLowerCase() != 'unknown'
            ? NeoDeviceCard.formatDisplayName(rawHostname)
            : host.directTarget;
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final ink = NeoGlassColors.primaryText(ctx);
        final subtle = NeoGlassColors.secondaryText(ctx);
        final muted = NeoGlassColors.mutedText(ctx);
        return AlertDialog(
          backgroundColor: NeoGlassColors.sheetSurface(ctx),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
          ),
          titlePadding: const EdgeInsets.fromLTRB(22, 20, 22, 8),
          contentPadding: const EdgeInsets.fromLTRB(22, 4, 22, 16),
          actionsPadding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
          title: Text(
            '重命名设备备注',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: ink,
            ),
          ),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '为 ${host.directTarget} 设置本地备注名，留空将自动显示对方本机名（$defaultLabel）。',
                  style: TextStyle(fontSize: 12.5, color: subtle, height: 1.45),
                ),
                const SizedBox(height: 14),
                NeoRecessedWell(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                  borderRadius: 12,
                  child: TextField(
                    controller: ctrl,
                    autofocus: true,
                    maxLength: LanHostNetworkHelper.maxDeviceDisplayNameLength,
                    buildCounter: (
                      _, {
                      required int currentLength,
                      required bool isFocused,
                      required int? maxLength,
                    }) =>
                        null,
                    style: TextStyle(fontSize: 13.5, color: ink),
                    decoration: InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      hintText: defaultLabel,
                      hintStyle: TextStyle(fontSize: 13, color: muted),
                      contentPadding: const EdgeInsets.symmetric(vertical: 9),
                    ),
                    onSubmitted: (v) => Navigator.of(ctx).pop(v),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            if (host.alias.trim().isNotEmpty)
              NeoGlassButton(
                label: '恢复默认',
                primary: false,
                compact: true,
                onPressed: () => Navigator.of(ctx).pop(''),
              ),
            NeoGlassButton(
              label: '取消',
              primary: false,
              compact: true,
              onPressed: () => Navigator.of(ctx).pop(),
            ),
            NeoGlassButton(
              label: '保存',
              primary: true,
              compact: true,
              onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            ),
          ],
        );
      },
    );
    ctrl.dispose();
    if (result != null) {
      await _renameHost(host, result);
    }
  }

  Future<void> _showHostContextMenu(
    LanHost host,
    Offset globalPosition,
  ) async {
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final isOffline = host.status == LanHostStatus.offline;
    final canWake = isOffline && host.mac.isNotEmpty;
    final ink = NeoGlassColors.primaryText(context);

    PopupMenuItem<String> item(
      String value,
      IconData icon,
      String label, {
      bool danger = false,
    }) {
      final fg = danger ? NeoGlassColors.danger : ink;
      return PopupMenuItem<String>(
        value: value,
        height: 36,
        child: Row(
          children: [
            Icon(icon, size: 16, color: fg),
            const SizedBox(width: 9),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: fg,
              ),
            ),
          ],
        ),
      );
    }

    final selected = await showMenu<String>(
      context: context,
      color: NeoGlassColors.sheetSurface(context),
      elevation: 6,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      position: RelativeRect.fromRect(
        Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 1, 1),
        Offset.zero & overlay.size,
      ),
      items: <PopupMenuEntry<String>>[
        item(
          canWake ? 'wol' : 'connect',
          canWake
              ? Icons.power_settings_new_rounded
              : Icons.arrow_forward_rounded,
          canWake ? '局域网唤醒' : '连接桌面',
        ),
        if (!isOffline)
          item('file', Icons.folder_open_rounded, '文件传输'),
        const PopupMenuDivider(height: 6),
        item('rename', Icons.edit_outlined, '重命名备注'),
        item(
          'pin',
          host.pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
          host.pinned ? '取消置顶' : '置顶设备',
        ),
        const PopupMenuDivider(height: 6),
        item('remove', Icons.delete_outline_rounded, '移除设备', danger: true),
      ],
    );

    if (!mounted || selected == null) return;
    switch (selected) {
      case 'wol':
        final ok = await _scanner.sendWakeOnLan(host.mac);
        showToast(ok ? '已发送局域网唤醒包' : '发送唤醒包失败');
        break;
      case 'connect':
        await _connectHost(host);
        break;
      case 'file':
        await _connectHost(host, isFileTransfer: true);
        break;
      case 'rename':
        await _showRenameRemoteHostDialog(host);
        break;
      case 'pin':
        await _togglePinHost(host);
        break;
      case 'remove':
        await _removeHost(host);
        break;
    }
  }

  Future<void> _pruneOffline() async {
    final before = _hosts.length;
    final next = pruneOfflineHosts(_hosts);
    final removed = before - next.length;
    if (removed <= 0) {
      showToast('没有可清理的自动发现离线设备');
      return;
    }
    setState(() => _hosts = next);
    await _store.save(next);
    showToast('已清理 $removed 台离线设备');
  }

  Future<void> _showCustomSubnetsDialog() async {
    final ctrl = TextEditingController();
    String? err;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          final ink = NeoGlassColors.primaryText(ctx);
          final subtle = NeoGlassColors.secondaryText(ctx);

          Future<void> add() async {
            final parsed = parseLanSubnetPrefixes(ctrl.text);
            if (parsed.isEmpty) {
              setDlgState(() => err = '格式无效，例如 192.168.10.0/24 或 10.0.1');
              return;
            }
            final next = List<String>.from(_customSubnets);
            for (final p in parsed) {
              if (!next.contains(p)) next.add(p);
            }
            await _subnetStore.save(next);
            if (mounted) setState(() => _customSubnets = next);
            ctrl.clear();
            setDlgState(() => err = null);
          }

          return AlertDialog(
            backgroundColor: NeoGlassColors.sheetSurface(ctx),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
            ),
            titlePadding: const EdgeInsets.fromLTRB(22, 20, 22, 8),
            contentPadding: const EdgeInsets.fromLTRB(22, 4, 22, 16),
            actionsPadding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
            title: Text(
              '自定义扫描网段',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: ink,
              ),
            ),
            content: SizedBox(
              width: 390,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '支持跨子网或虚拟局域网（如 192.168.10.0/24、10.0.1），多个网段可用逗号分隔。',
                    style: TextStyle(fontSize: 12.5, color: subtle, height: 1.45),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: NeoRecessedWell(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 2),
                          borderRadius: 12,
                          child: TextField(
                            controller: ctrl,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontFamily: 'monospace',
                              color: ink,
                            ),
                            decoration: InputDecoration(
                              isDense: true,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              filled: false,
                              hintText: '192.168.10.0/24',
                              hintStyle: TextStyle(
                                fontSize: 13,
                                color: NeoGlassColors.mutedText(ctx),
                                fontFamily: 'monospace',
                              ),
                              contentPadding:
                                  const EdgeInsets.symmetric(vertical: 9),
                            ),
                            onSubmitted: (_) => add(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      NeoGlassButton(
                        label: '添加',
                        compact: true,
                        onPressed: add,
                      ),
                    ],
                  ),
                  if (err != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      err!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: NeoGlassColors.danger,
                      ),
                    ),
                  ],
                  if (_customSubnets.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _customSubnets.map((prefix) {
                        return InputChip(
                          backgroundColor: NeoGlassColors.wellTop,
                          side: BorderSide.none,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          label: Text(
                            formatSubnetCidr(prefix),
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 12,
                              color: ink,
                            ),
                          ),
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            _runDeepScan(onlySubnets: <String>[prefix]);
                          },
                          onDeleted: () async {
                            final next = _customSubnets
                                .where((s) => s != prefix)
                                .toList();
                            await _subnetStore.save(next);
                            if (mounted) {
                              setState(() => _customSubnets = next);
                            }
                            setDlgState(() {});
                          },
                        );
                      }).toList(),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              NeoGlassButton(
                label: '关闭',
                primary: false,
                compact: true,
                onPressed: () => Navigator.of(ctx).pop(),
              ),
              NeoGlassButton(
                label: '扫描全部网段',
                icon: Icons.radar_rounded,
                compact: true,
                onPressed: () {
                  Navigator.of(ctx).pop();
                  _runDeepScan();
                },
              ),
            ],
          );
        },
      ),
    );
    ctrl.dispose();
  }

  List<LanHost> _filteredHosts() {
    return _hosts.where((h) {
      if (_filter == _DesktopHostFilter.windows &&
          h.osPlatform != LanHostPlatform.windows) {
        return false;
      }
      if (_filter == _DesktopHostFilter.macos &&
          h.osPlatform != LanHostPlatform.macos) {
        return false;
      }
      if (_filter == _DesktopHostFilter.android &&
          h.osPlatform != LanHostPlatform.android) {
        return false;
      }
      return true;
    }).toList();
  }

  NeoDeviceArtKind _artKindFor(LanHostPlatform p) {
    switch (p) {
      case LanHostPlatform.macos:
        return NeoDeviceArtKind.laptop;
      case LanHostPlatform.linux:
        return NeoDeviceArtKind.miniPc;
      case LanHostPlatform.android:
        return NeoDeviceArtKind.phone;
      case LanHostPlatform.windows:
      case LanHostPlatform.unknown:
        return NeoDeviceArtKind.monitor;
    }
  }

  Widget _buildV9DesktopDeviceCard(BuildContext context, LanHost host) {
    final isOffline = host.status == LanHostStatus.offline;
    final isReady = host.status == LanHostStatus.directReady;
    final canWake = isOffline && host.mac.isNotEmpty;
    final baseStatus = isReady
        ? (host.latencyMs != null ? '在线 ${host.latencyMs} ms' : '在线')
        : (host.status == LanHostStatus.needsDirectAccess ? '需开直连' : '离线');
    final statusLabel = host.pinned ? '置顶 · $baseStatus' : baseStatus;
    final statusColor = isReady
        ? NeoGlassColors.success
        : (host.status == LanHostStatus.needsDirectAccess
            ? NeoGlassColors.warning
            : NeoGlassColors.mutedText(context));

    return NeoDeviceCard(
      name: host.displayName,
      statusLabel: statusLabel,
      statusColor: statusColor,
      footerText: host.directTarget,
      artKind: _artKindFor(host.osPlatform),
      offline: isOffline,
      showStatusDot: !isOffline,
      height: 100,
      artWidth: 46,
      compactActions: true,
      actionIcon: canWake
          ? Icons.power_settings_new_rounded
          : Icons.arrow_forward_rounded,
      actionTooltip: canWake ? '局域网唤醒' : '连接桌面',
      actionPrimary: !isOffline,
      secondaryActionIcon: isOffline ? null : Icons.folder_open_rounded,
      secondaryActionTooltip: '文件传输',
      onSecondaryActionTap: isOffline
          ? null
          : () => _connectHost(host, isFileTransfer: true),
      onTap: () => _connectHost(host),
      onLongPress: () => _showRenameRemoteHostDialog(host),
      onSecondaryTapDown: (details) =>
          _showHostContextMenu(host, details.globalPosition),
      onRenameTap: () => _showRenameRemoteHostDialog(host),
      renameTooltip: '重命名备注',
      onActionTap: () async {
        if (canWake) {
          final ok = await _scanner.sendWakeOnLan(host.mac);
          showToast(ok ? '已发送局域网唤醒包' : '发送唤醒包失败');
        } else {
          await _connectHost(host);
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = NeoGlassColors.primaryText(context);
    final subtle = NeoGlassColors.secondaryText(context);
    final muted = NeoGlassColors.mutedText(context);
    final filtered = _filteredHosts();
    final hasPrunable = _hosts.any(
      (h) => h.status == LanHostStatus.offline && !h.pinned && !h.manuallyAdded,
    );
    final subnetLabel = _networkInfo?.subnetPrefix != null
        ? '${formatSubnetCidr(_networkInfo!.subnetPrefix!)}'
            '${_customSubnets.isNotEmpty ? ' +${_customSubnets.length}' : ''}'
        : (_customSubnets.isNotEmpty
            ? '自定义网段 (${_customSubnets.length})'
            : '自定义网段');

    return NeoGlassBackground(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.topSection != null) ...[
              widget.topSection!,
              const SizedBox(height: 10),
            ],

            // Slim Spotlight-style Direct IP quick-connect bar
            NeoGlassCard(
              borderRadius: 14,
              padding: const EdgeInsets.fromLTRB(12, 5, 5, 5),
              child: Row(
                children: [
                  const Icon(
                    Icons.bolt_rounded,
                    size: 17,
                    color: NeoGlassColors.accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _targetController,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontFamily: 'monospace',
                        color: ink,
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        hintText: '输入局域网 IP 直连，例如 192.168.31.10',
                        hintStyle: TextStyle(
                          fontSize: 12.5,
                          color: muted,
                          fontFamily: 'monospace',
                        ),
                        contentPadding:
                            const EdgeInsets.symmetric(vertical: 8),
                      ),
                      onSubmitted: (_) => _connectDirectInput(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  NeoGlassButton(
                    label: '连接',
                    icon: Icons.arrow_forward_rounded,
                    primary: true,
                    compact: true,
                    onPressed: () => _connectDirectInput(),
                  ),
                  const SizedBox(width: 6),
                  NeoGlassButton(
                    label: '传文件',
                    icon: Icons.folder_open_rounded,
                    primary: false,
                    compact: true,
                    onPressed: () => _connectDirectInput(isFileTransfer: true),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 11),

            // Compact filter row + inline subnet pill & scan actions
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                NeoTabText(
                  label: '全部 (${_hosts.length})',
                  selected: _filter == _DesktopHostFilter.all,
                  compact: true,
                  onTap: () =>
                      setState(() => _filter = _DesktopHostFilter.all),
                ),
                const SizedBox(width: 14),
                NeoTabText(
                  label: 'Windows',
                  selected: _filter == _DesktopHostFilter.windows,
                  compact: true,
                  onTap: () =>
                      setState(() => _filter = _DesktopHostFilter.windows),
                ),
                const SizedBox(width: 14),
                NeoTabText(
                  label: 'Mac',
                  selected: _filter == _DesktopHostFilter.macos,
                  compact: true,
                  onTap: () =>
                      setState(() => _filter = _DesktopHostFilter.macos),
                ),
                if (_hosts.any((h) => h.osPlatform == LanHostPlatform.android) ||
                    _filter == _DesktopHostFilter.android) ...[
                  const SizedBox(width: 14),
                  NeoTabText(
                    label: 'Android',
                    selected: _filter == _DesktopHostFilter.android,
                    compact: true,
                    onTap: () =>
                        setState(() => _filter = _DesktopHostFilter.android),
                  ),
                ],
                const Spacer(),
                if (_isDeepScanning)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Text(
                      '扫描 $_deepSubnets 网段 ${(_deepTotal > 0 ? (_deepDone * 100 / _deepTotal).round() : 0)}%',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: NeoGlassColors.accent,
                      ),
                    ),
                  )
                else if (_isScanning)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Text(
                      '扫描中...',
                      style: TextStyle(fontSize: 11.5, color: muted),
                    ),
                  ),
                Tooltip(
                  message: '管理自定义扫描网段',
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: Material(
                      color: isDark
                          ? const Color(0xFF1A202D)
                          : const Color(0xFFE9EBF0),
                      borderRadius: BorderRadius.circular(8),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: _showCustomSubnetsDialog,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 5),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.lan_outlined,
                                  size: 13, color: subtle),
                              const SizedBox(width: 4),
                              Text(
                                subnetLabel,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontFamily: 'monospace',
                                  color: subtle,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                NeoIconButton(
                  tooltip: '深度扫描网段',
                  icon: Icons.radar_rounded,
                  size: 28,
                  onPressed: _isDeepScanning ? null : () => _runDeepScan(),
                ),
                const SizedBox(width: 5),
                NeoIconButton(
                  tooltip: '快速刷新',
                  icon: Icons.refresh_rounded,
                  size: 28,
                  onPressed: _isScanning ? null : _runFastScan,
                ),
                if (hasPrunable && !_isScanning && !_isDeepScanning) ...[
                  const SizedBox(width: 5),
                  NeoIconButton(
                    tooltip: '清理离线设备',
                    icon: Icons.cleaning_services_outlined,
                    size: 28,
                    onPressed: _pruneOffline,
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),

            // Discovered & saved LAN devices compact grid
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : filtered.isEmpty
                      ? Center(
                          child: NeoGlassCard(
                            borderRadius: 16,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 22, vertical: 16),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const NeoDeviceArt(
                                  kind: NeoDeviceArtKind.monitor,
                                  width: 56,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  '暂未发现其他局域网设备',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                    color: ink,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '可在上方直接输入 IP 连接，或点击深度扫描发现同网段设备',
                                  textAlign: TextAlign.center,
                                  style:
                                      TextStyle(fontSize: 11.5, color: subtle),
                                ),
                                const SizedBox(height: 10),
                                NeoGlassButton(
                                  label: '深度扫描网段',
                                  icon: Icons.radar_rounded,
                                  primary: true,
                                  compact: true,
                                  onPressed: _isDeepScanning
                                      ? null
                                      : () => _runDeepScan(),
                                ),
                              ],
                            ),
                          ),
                        )
                      : GridView.builder(
                          gridDelegate:
                              const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 230,
                            mainAxisExtent: 100,
                            mainAxisSpacing: 10,
                            crossAxisSpacing: 10,
                          ),
                          itemCount: filtered.length,
                          itemBuilder: (context, index) =>
                              _buildV9DesktopDeviceCard(
                                  context, filtered[index]),
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
