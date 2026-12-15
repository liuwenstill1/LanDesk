import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/neo_glass_theme.dart';
import 'package:flutter_hbb/mobile/lan/lan_host.dart';
import 'package:flutter_hbb/mobile/lan/lan_scanner_service.dart';
import 'package:flutter_hbb/models/platform_model.dart';

enum _DesktopHostFilter { all, windows, macos }

/// Soft-3D v4 Desktop LAN Controller panel (right pane of DesktopHomePage),
/// enabling Windows and macOS clients to discover and control other LAN hosts.
class LanDesktopControllerPanel extends StatefulWidget {
  const LanDesktopControllerPanel({Key? key}) : super(key: key);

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
    if (!mounted) return;
    await connect(context, host.directTarget, isFileTransfer: isFileTransfer);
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
            title: const Text('自定义扫描网段'),
            content: SizedBox(
              width: 380,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '支持跨子网或虚拟局域网（如 192.168.10.0/24、10.0.1），多个网段可用逗号分隔。',
                    style: TextStyle(fontSize: 12.5, color: subtle),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: ctrl,
                          decoration: InputDecoration(
                            hintText: '192.168.10.0/24',
                            errorText: err,
                          ),
                          onSubmitted: (_) => add(),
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
                  if (_customSubnets.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _customSubnets.map((prefix) {
                        return InputChip(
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
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('关闭'),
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
      return true;
    }).toList();
  }

  Widget _buildHostCard(BuildContext context, LanHost host) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = NeoGlassColors.primaryText(context);
    final muted = NeoGlassColors.mutedText(context);
    final isOffline = host.status == LanHostStatus.offline;
    final isReady = host.status == LanHostStatus.directReady;
    final platform = host.osPlatform;

    final List<Color> thumbColors;
    final Color osColor;
    final IconData osIcon;
    switch (platform) {
      case LanHostPlatform.windows:
        thumbColors = isDark
            ? const [Color(0xFF2B3A63), Color(0xFF213152)]
            : const [Color(0xFFE7EEFF), Color(0xFFD8E5FD), Color(0xFFD2F0FB)];
        osColor = NeoGlassColors.accent;
        osIcon = Icons.desktop_windows_rounded;
        break;
      case LanHostPlatform.macos:
        thumbColors = isDark
            ? const [Color(0xFF333655), Color(0xFF262B45)]
            : const [Color(0xFFEFEAFE), Color(0xFFE2E9FE), Color(0xFFFCEAF4)];
        osColor = isDark ? const Color(0xFFC0CBE0) : const Color(0xFF5D6B84);
        osIcon = Icons.laptop_mac_rounded;
        break;
      case LanHostPlatform.linux:
        thumbColors = isDark
            ? const [Color(0xFF3E342D), Color(0xFF2F2824)]
            : const [Color(0xFFFFF1E6), Color(0xFFFCE5D5)];
        osColor = const Color(0xFFD98245);
        osIcon = Icons.terminal_rounded;
        break;
      case LanHostPlatform.unknown:
        thumbColors = isDark
            ? const [Color(0xFF2B3447), Color(0xFF222A3B)]
            : const [Color(0xFFEAF0FC), Color(0xFFDFE7F7)];
        osColor = NeoGlassColors.secondaryText(context);
        osIcon = Icons.computer_rounded;
        break;
    }

    final meta = <String>[host.directTarget];
    if (isReady && host.latencyMs != null) {
      meta.add('${host.latencyMs}ms');
    } else if (isOffline) {
      meta.add('离线');
    }

    return NeoGlassCard(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      borderRadius: 16,
      opacity: isOffline ? 0.76 : 1.0,
      onTap: () => _connectHost(host),
      child: Row(
        children: [
          NeoMiniScreenThumbnail(
            icon: osIcon,
            gradientColors: thumbColors,
            iconColor: osColor,
            offline: isOffline,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        host.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: isOffline
                              ? NeoGlassColors.secondaryText(context)
                              : ink,
                        ),
                      ),
                    ),
                    if (isReady) ...[
                      const SizedBox(width: 7),
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: NeoGlassColors.success,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: NeoGlassColors.success.withOpacity(0.32),
                              blurRadius: 4,
                              spreadRadius: 1,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  meta.join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontFamily: 'monospace',
                    color: muted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (isOffline && host.mac.isNotEmpty)
            NeoGlassButton(
              label: '唤醒',
              primary: false,
              compact: true,
              onPressed: () async {
                final ok = await _scanner.sendWakeOnLan(host.mac);
                showToast(ok ? '已发送局域网唤醒包' : '发送唤醒包失败');
              },
            )
          else ...[
            NeoIconButton(
              tooltip: '文件传输',
              icon: Icons.folder_open_rounded,
              size: 32,
              onPressed: () => _connectHost(host, isFileTransfer: true),
            ),
            const SizedBox(width: 8),
            NeoGlassButton(
              label: '连接桌面',
              primary: !isOffline,
              compact: true,
              onPressed: () => _connectHost(host),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFilterPill(
    BuildContext context, {
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: active
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: isDark
                        ? const [Color(0xFF2A3650), Color(0xFF232E45)]
                        : const [Color(0xFFFFFFFF), Color(0xFFF7F9FE)],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: NeoGlassColors.shadowTint.withOpacity(0.10),
                      blurRadius: 5,
                      offset: const Offset(0, 2),
                    ),
                  ],
                )
              : null,
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: active
                  ? NeoGlassColors.primaryText(context)
                  : NeoGlassColors.secondaryText(context),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ink = NeoGlassColors.primaryText(context);
    final subtle = NeoGlassColors.secondaryText(context);
    final muted = NeoGlassColors.mutedText(context);
    final filtered = _filteredHosts();
    final hasPrunable = _hosts.any(
      (h) => h.status == LanHostStatus.offline && !h.pinned && !h.manuallyAdded,
    );

    return NeoGlassBackground(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Row(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '控制局域网电脑',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _networkInfo?.subnetPrefix != null
                          ? '当前网段 ${formatSubnetCidr(_networkInfo!.subnetPrefix!)}'
                              '${_customSubnets.isNotEmpty ? ' + ${_customSubnets.length} 个自定义网段' : ''}'
                          : '输入目标电脑的局域网 IP 即可直连',
                      style: TextStyle(fontSize: 12, color: subtle),
                    ),
                  ],
                ),
                const Spacer(),
                NeoGlassButton(
                  label: _customSubnets.isNotEmpty
                      ? '网段 (${_customSubnets.length})'
                      : '自定义网段',
                  icon: Icons.lan_outlined,
                  primary: false,
                  compact: true,
                  onPressed: _showCustomSubnetsDialog,
                ),
                const SizedBox(width: 8),
                NeoIconButton(
                  tooltip: '深度扫描网段',
                  icon: Icons.radar_rounded,
                  onPressed: _isDeepScanning ? null : () => _runDeepScan(),
                ),
                const SizedBox(width: 8),
                NeoIconButton(
                  tooltip: '快速刷新',
                  icon: Icons.refresh_rounded,
                  onPressed: _isScanning ? null : _runFastScan,
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Direct IP connect card
            NeoGlassCard(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: NeoRecessedWell(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 2),
                      borderRadius: 11,
                      child: TextField(
                        controller: _targetController,
                        style: TextStyle(
                          fontSize: 14,
                          fontFamily: 'monospace',
                          color: ink,
                        ),
                        decoration: InputDecoration(
                          isDense: true,
                          border: InputBorder.none,
                          hintText: '输入局域网 IP，例如 192.168.1.23',
                          hintStyle: TextStyle(
                            fontSize: 13,
                            color: muted,
                            fontFamily: 'monospace',
                          ),
                          contentPadding:
                              const EdgeInsets.symmetric(vertical: 9),
                        ),
                        onSubmitted: (_) => _connectDirectInput(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  NeoGlassButton(
                    label: '连接桌面',
                    icon: Icons.desktop_windows_rounded,
                    primary: true,
                    compact: true,
                    onPressed: () => _connectDirectInput(),
                  ),
                  const SizedBox(width: 8),
                  NeoIconButton(
                    tooltip: '文件传输',
                    icon: Icons.folder_open_rounded,
                    onPressed: () => _connectDirectInput(isFileTransfer: true),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Filter row + scan progress
            Row(
              children: [
                SizedBox(
                  width: 240,
                  child: NeoRecessedWell(
                    padding: const EdgeInsets.all(3),
                    borderRadius: 10,
                    child: Row(
                      children: [
                        _buildFilterPill(
                          context,
                          label: '全部 (${_hosts.length})',
                          active: _filter == _DesktopHostFilter.all,
                          onTap: () =>
                              setState(() => _filter = _DesktopHostFilter.all),
                        ),
                        _buildFilterPill(
                          context,
                          label: 'Windows',
                          active: _filter == _DesktopHostFilter.windows,
                          onTap: () => setState(
                              () => _filter = _DesktopHostFilter.windows),
                        ),
                        _buildFilterPill(
                          context,
                          label: 'Mac',
                          active: _filter == _DesktopHostFilter.macos,
                          onTap: () => setState(
                              () => _filter = _DesktopHostFilter.macos),
                        ),
                      ],
                    ),
                  ),
                ),
                const Spacer(),
                if (_isDeepScanning)
                  Text(
                    '深度扫描 $_deepSubnets 个网段 ($_deepDone/$_deepTotal)...',
                    style: TextStyle(fontSize: 12, color: subtle),
                  )
                else if (_isScanning)
                  Text(
                    '正在扫描局域网...',
                    style: TextStyle(fontSize: 12, color: subtle),
                  )
                else if (hasPrunable)
                  TextButton(
                    onPressed: _pruneOffline,
                    child: const Text(
                      '清理离线设备',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),

            // Discovered & saved LAN computers list
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : filtered.isEmpty
                      ? Center(
                          child: NeoGlassCard(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 28, vertical: 24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.radar_rounded,
                                    size: 34, color: muted),
                                const SizedBox(height: 10),
                                Text(
                                  '暂未发现其他局域网电脑',
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w600,
                                    color: ink,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  '可在上方直接输入 IP 连接，或点击「深度扫描网段」发现同网段电脑。',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontSize: 12, color: subtle),
                                ),
                                const SizedBox(height: 14),
                                NeoGlassButton(
                                  label: '深度扫描网段 (21118)',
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
                      : ListView.builder(
                          itemCount: filtered.length,
                          itemBuilder: (context, index) =>
                              _buildHostCard(context, filtered[index]),
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
