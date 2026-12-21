import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../common.dart';
import '../../common/neo_glass_theme.dart';
import '../../models/platform_model.dart';
import '../pages/home_page.dart';
import 'host_setup_guide_sheet.dart';
import 'lan_host.dart';
import 'lan_scanner_service.dart';
import 'lan_wake_waiter.dart';

class LanHomeController {
  Future<void> Function()? refresh;
  Future<void> Function()? deepScan;
  VoidCallback? openAddDialog;
  VoidCallback? openSubnetSheet;
  VoidCallback? openGuide;
  VoidCallback? openSearchSheet;
  VoidCallback? openMoreSheet;
}

class LanHomePage extends StatefulWidget implements PageShape {
  LanHomePage({Key? key, LanHomeController? controller})
      : controller = controller ?? LanHomeController(),
        super(key: key);

  final LanHomeController controller;

  @override
  final String title = '设备';

  @override
  final Widget icon = const Icon(Icons.desktop_windows_rounded);

  @override
  List<Widget> get appBarActions => [
        IconButton(
          tooltip: '搜索或输入 IP',
          icon: const Icon(Icons.search_rounded, size: 23),
          onPressed: () => controller.openSearchSheet?.call(),
        ),
        IconButton(
          tooltip: '添加电脑',
          icon: const Icon(Icons.add_rounded, size: 26),
          onPressed: () => controller.openAddDialog?.call(),
        ),
        IconButton(
          tooltip: '更多操作',
          icon: const Icon(Icons.more_horiz_rounded, size: 24),
          onPressed: () => controller.openMoreSheet?.call(),
        ),
      ];

  @override
  State<LanHomePage> createState() => _LanHomePageState();
}

enum _HostFilter { all, online, offline }

class _LanHomePageState extends State<LanHomePage> {
  final LanHostStore _store = const LanHostStore();
  final LanSubnetStore _subnetStore = const LanSubnetStore();
  final LanScannerService _scanner = const LanScannerService();
  final TextEditingController _searchController = TextEditingController();

  List<LanHost> _hosts = <LanHost>[];
  List<String> _customSubnets = <String>[];
  LanNetworkInfo? _networkInfo;
  bool _loadingInitial = true;
  bool _isScanning = false;
  bool _isDeepScanning = false;
  int _deepScanDone = 0;
  int _deepScanTotal = 0;
  int _deepScanSubnetCount = 1;
  // The two scans are mutually exclusive and keep separate counters, so one
  // can never discard the other's results or leave its flag stuck on.
  int _fastScanGen = 0;
  int _deepScanGen = 0;
  String _searchQuery = '';
  _HostFilter _filter = _HostFilter.all;

  @override
  void initState() {
    super.initState();
    _attachController();
    _initLoadAndScan();
  }

  @override
  void didUpdateWidget(covariant LanHomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.refresh = null;
      oldWidget.controller.deepScan = null;
      oldWidget.controller.openAddDialog = null;
      oldWidget.controller.openSubnetSheet = null;
      oldWidget.controller.openGuide = null;
      oldWidget.controller.openSearchSheet = null;
      oldWidget.controller.openMoreSheet = null;
      _attachController();
    }
  }

  @override
  void dispose() {
    widget.controller.refresh = null;
    widget.controller.deepScan = null;
    widget.controller.openAddDialog = null;
    widget.controller.openSubnetSheet = null;
    widget.controller.openGuide = null;
    widget.controller.openSearchSheet = null;
    widget.controller.openMoreSheet = null;
    _searchController.dispose();
    super.dispose();
  }

  void _attachController() {
    widget.controller.refresh = _runFastScan;
    widget.controller.deepScan = () => _runDeepSubnetScan();
    widget.controller.openAddDialog = () => _showAddOrEditDialog();
    widget.controller.openSubnetSheet = _showCustomSubnetsSheet;
    widget.controller.openGuide = () => showHostSetupGuideSheet(context);
    widget.controller.openSearchSheet = _showSearchSheet;
    widget.controller.openMoreSheet = _showMoreMenuSheet;
  }

  void _showMessage(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  Future<void> _initLoadAndScan() async {
    final saved = await _store.load();
    final savedSubnets = await _subnetStore.load();
    final netInfo = await _scanner.detectNetworkInfo();
    if (!mounted) return;
    setState(() {
      _hosts = List<LanHost>.from(saved)..sort(compareLanHosts);
      _customSubnets = savedSubnets;
      _networkInfo = netInfo;
      _loadingInitial = false;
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
    if (_isScanning || _isDeepScanning) return;
    final gen = ++_fastScanGen;
    if (mounted) {
      setState(() {
        _isScanning = true;
      });
    }

    try {
      final netInfo = await _scanner.detectNetworkInfo();
      final selfId = await _safeGetSelfId();

      if (!mounted || gen != _fastScanGen) return;

      // Keep the previous status visible while probing so cards don't all
      // flash to "offline" at the start of every refresh. Probes overwrite the
      // port state; hosts not re-discovered are cleared at the end.
      final foundIds = <String>{};
      final foundIps = <String>{};
      setState(() {
        _networkInfo = netInfo;
      });

      final probeFutures = <Future<void>>[];
      final probedKeys = <String>{};

      Future<void> probeHostEntry(String ip, int port, String rustdeskId) async {
        final targetKey =
            LanHost.makeKey(ip: ip, port: port, rustdeskId: rustdeskId);
        if (!probedKeys.add(targetKey)) return;
        final latency = await _scanner.probeDirectPort(ip, port);
        if (!mounted || gen != _fastScanGen) return;
        setState(() {
          _hosts = _hosts.map((h) {
            final matchesId =
                rustdeskId.isNotEmpty && h.rustdeskId == rustdeskId;
            final matchesAddr = h.ip == ip && h.port == port;
            if (matchesId || matchesAddr) {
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

      // Probe known saved/manual hosts concurrently right away.
      final initialTargets = List<LanHost>.from(_hosts);
      for (final savedHost in initialTargets) {
        probeFutures.add(probeHostEntry(
          savedHost.ip,
          savedHost.port,
          savedHost.rustdeskId,
        ));
      }

      await _scanner.discoverRustDeskHosts(
        selfId: selfId,
        extraSubnetPrefixes: _customSubnets,
        timeout: const Duration(milliseconds: 1800),
        onFound: (found) {
          if (!mounted || gen != _fastScanGen) return;
          if (found.pong.id.isNotEmpty) foundIds.add(found.pong.id);
          foundIps.add(found.ip);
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
          probeFutures.add(probeHostEntry(
            found.ip,
            kRustDeskDirectPort,
            found.pong.id,
          ));
        },
      );

      await Future.wait(probeFutures);
      if (!mounted || gen != _fastScanGen) return;
      setState(() {
        _hosts = _hosts.map((h) {
          final seen =
              (h.rustdeskId.isNotEmpty && foundIds.contains(h.rustdeskId)) ||
                  foundIps.contains(h.ip);
          return seen || !h.discoveredOnline
              ? h
              : h.copyWith(discoveredOnline: false);
        }).toList();
        _hosts = dropUnverifiedBareHosts(_hosts)..sort(compareLanHosts);
      });
      await _store.save(_hosts);
    } catch (e) {
      debugPrint('LAN fast scan failed: $e');
      _showMessage('扫描局域网失败，请检查 Wi-Fi 连接后下拉重试');
    } finally {
      if (mounted && gen == _fastScanGen) {
        setState(() {
          _isScanning = false;
        });
      }
    }
  }

  /// Deep-scans TCP 21118 across the current Wi-Fi subnet plus any saved custom
  /// subnets (or only [onlySubnets] when explicitly requested).
  Future<void> _runDeepSubnetScan({List<String>? onlySubnets}) async {
    if (_isDeepScanning) return;
    if (_isScanning) {
      _showMessage('正在自动发现中，请稍候再深度扫描');
      return;
    }
    final netInfo = await _scanner.detectNetworkInfo();
    final targetPrefixes = <String>[];
    final seen = <String>{};

    if (onlySubnets != null && onlySubnets.isNotEmpty) {
      for (final s in onlySubnets) {
        final p = parseLanSubnetPrefix(s);
        if (p != null && seen.add(p)) targetPrefixes.add(p);
      }
    } else {
      final autoPrefix = netInfo.subnetPrefix;
      if (autoPrefix != null && autoPrefix.isNotEmpty && seen.add(autoPrefix)) {
        targetPrefixes.add(autoPrefix);
      }
      for (final s in _customSubnets) {
        final p = parseLanSubnetPrefix(s);
        if (p != null && seen.add(p)) targetPrefixes.add(p);
      }
    }

    if (targetPrefixes.isEmpty) {
      if (mounted) {
        setState(() => _networkInfo = netInfo);
      }
      _showMessage('未检测到局域网 Wi-Fi，可先点击右上角添加自定义网段');
      return;
    }

    if (!mounted || _isScanning || _isDeepScanning) return;
    final gen = ++_deepScanGen;
    HapticFeedback.lightImpact();
    setState(() {
      _networkInfo = netInfo;
      _isDeepScanning = true;
      _deepScanDone = 0;
      _deepScanTotal = targetPrefixes.length * 254;
      _deepScanSubnetCount = targetPrefixes.length;
    });

    try {
      final openResults = await _scanner.scanSubnetsForDirectPortWithLatency(
        subnetPrefixes: targetPrefixes,
        port: kRustDeskDirectPort,
        excludeIps: netInfo.allLocalIps.toSet(),
        concurrency: targetPrefixes.length > 1 ? 48 : 36,
        onProgress: (done, total) {
          if (!mounted || gen != _deepScanGen) return;
          setState(() {
            _deepScanDone = done;
            _deepScanTotal = total;
          });
        },
      );

      if (!mounted || gen != _deepScanGen) return;

      // Merge into current live _hosts (preserves any user edits made during scan)
      // and reuse latency measured during the scan without re-probing.
      setState(() {
        var next = List<LanHost>.from(_hosts);
        for (final hit in openResults) {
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

      final rangeDesc = targetPrefixes.length == 1
          ? formatSubnetCidr(targetPrefixes.first)
          : '${targetPrefixes.length} 个网段';
      if (openResults.isEmpty) {
        _showMessage('$rangeDesc 未扫到开放 21118 端口的主机，请检查电脑防火墙与直连开关');
      } else {
        _showMessage('深度扫描完成（$rangeDesc），发现 ${openResults.length} 台可直连电脑');
      }
    } catch (e) {
      debugPrint('LAN deep scan failed: $e');
      _showMessage('深度扫描失败，请检查网络后重试');
    } finally {
      if (mounted && gen == _deepScanGen) {
        setState(() {
          _isDeepScanning = false;
        });
      }
    }
  }

  Future<void> _connectToTarget(
    LanHost host, {
    required String targetId,
    bool isFileTransfer = false,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final updated = _hosts.map((h) {
      if (h.key == host.key) {
        return h.copyWith(lastConnectedAt: now);
      }
      return h;
    }).toList()
      ..sort(compareLanHosts);

    setState(() {
      _hosts = updated;
    });
    await _store.save(updated);

    if (host.alias.trim().isNotEmpty) {
      try {
        await bind.mainSetPeerAlias(id: targetId, alias: host.alias.trim());
      } catch (_) {}
    }

    if (!mounted) return;
    await connect(context, targetId, isFileTransfer: isFileTransfer);
  }

  Future<void> _handlePrimaryTap(LanHost host) async {
    switch (host.status) {
      case LanHostStatus.directReady:
        await _connectToTarget(host, targetId: host.directTarget);
        break;
      case LanHostStatus.needsDirectAccess:
        await _showNeedsDirectAccessDialog(host);
        break;
      case LanHostStatus.offline:
        if (host.manuallyAdded) {
          await _connectToTarget(host, targetId: host.directTarget);
        } else {
          await _showOfflineHostDialog(host);
        }
        break;
    }
  }

  Future<void> _showNeedsDirectAccessDialog(LanHost host) async {
    await _showUnreachableSheet(host, needsDirectAccess: true);
  }

  Future<void> _showOfflineHostDialog(LanHost host) async {
    await _showUnreachableSheet(host, needsDirectAccess: false);
  }

  /// Unified v9 B3 diagnostic sheet for unreachable / direct-access-off hosts.
  Future<void> _showUnreachableSheet(
    LanHost host, {
    required bool needsDirectAccess,
  }) async {
    final selected = await showNeoSheet<String>(
      context: context,
      builder: (ctx) {
        Widget actionRow({
          required IconData icon,
          required String title,
          required String sub,
          required String value,
          bool highlight = false,
        }) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(
              color: highlight
                  ? NeoGlassColors.accentSoft
                  : NeoGlassColors.wellTop,
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => Navigator.of(ctx).pop(value),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  child: Row(
                    children: [
                      Icon(
                        icon,
                        size: 20,
                        color: highlight
                            ? NeoGlassColors.accent
                            : NeoGlassColors.primaryText(ctx),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                                color: highlight
                                    ? NeoGlassColors.accent
                                    : NeoGlassColors.primaryText(ctx),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              sub,
                              style: TextStyle(
                                fontSize: 12,
                                color: NeoGlassColors.mutedText(ctx),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                        color: NeoGlassColors.mutedText(ctx),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        return NeoSheet(
          title: '${host.displayName} 暂时连不上',
          subtitle: needsDirectAccess
              ? '已发现 ${host.ip}，但 21118 直连端口未开放，请在电脑端开启「允许远程控制」'
              : '无法连通 ${host.directTarget}，请确认电脑已开机且与手机在同一局域网',
          cancelLabel: '关闭',
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!needsDirectAccess && host.mac.isNotEmpty)
                actionRow(
                  icon: Icons.power_settings_new_rounded,
                  title: '唤醒这台电脑',
                  sub: '发送 WoL 唤醒包，开机后自动连接',
                  value: 'wol',
                  highlight: true,
                ),
              actionRow(
                icon: Icons.bolt_rounded,
                title: '仍尝试直接连接',
                sub: '直接连接 ${host.directTarget}',
                value: 'connect',
                highlight: needsDirectAccess || host.mac.isEmpty,
              ),
              actionRow(
                icon: Icons.menu_book_outlined,
                title: '查看连接指引',
                sub: '检查防火墙与电脑端直连开关',
                value: 'guide',
              ),
            ],
          ),
        );
      },
    );

    if (!mounted || selected == null) return;
    switch (selected) {
      case 'wol':
        await _triggerWol(host);
        break;
      case 'connect':
        await _connectToTarget(host, targetId: host.directTarget);
        break;
      case 'guide':
        await showHostSetupGuideSheet(context);
        break;
    }
  }

  Future<void> _triggerWol(LanHost host) async {
    if (host.mac.isEmpty) {
      _showMessage('该主机暂无网卡 MAC 地址记录，无法发送唤醒包');
      return;
    }
    final cameOnline = await showLanWakeWaiterSheet(
      context: context,
      host: host,
      scanner: _scanner,
    );
    if (cameOnline == true && mounted) {
      await _connectToTarget(host, targetId: host.directTarget);
    }
  }

  Future<void> _togglePin(LanHost host) async {
    final updated = _hosts.map((h) {
      if (h.key == host.key) {
        return h.copyWith(pinned: !h.pinned);
      }
      return h;
    }).toList()
      ..sort(compareLanHosts);
    setState(() => _hosts = updated);
    await _store.save(updated);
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

  Future<void> _deleteHost(LanHost host) async {
    final confirmed = await showNeoSheet<bool>(
      context: context,
      builder: (ctx) => NeoSheet(
        title: '移除「${host.displayName}」？',
        subtitle: '${host.directTarget} · 仅从本机列表移除，不会影响电脑端设置',
        cancelLabel: '取消',
        primaryLabel: '移除',
        primaryDanger: true,
        onPrimary: () => Navigator.of(ctx).pop(true),
        child: Center(
          child: Container(
            width: 56,
            height: 56,
            decoration: const BoxDecoration(
              color: NeoGlassColors.dangerBg,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.delete_outline_rounded,
              color: NeoGlassColors.danger,
              size: 26,
            ),
          ),
        ),
      ),
    );
    if (confirmed != true) return;
    final updated = _hosts.where((h) => h.key != host.key).toList();
    setState(() => _hosts = updated);
    await _store.save(updated);
  }

  Future<void> _forgetHostPassword(LanHost host) async {
    await bind.mainForgetPassword(id: host.directTarget);
    if (host.rustdeskId.isNotEmpty) {
      await bind.mainForgetPassword(id: host.rustdeskId);
    }
    _showMessage('已清除「${host.displayName}」记住的密码');
  }

  bool _isValidIpv4(String input) {
    final parts = input.trim().split('.');
    if (parts.length != 4) return false;
    for (final p in parts) {
      final v = int.tryParse(p);
      if (v == null || v < 0 || v > 255) return false;
    }
    return true;
  }

  Future<void> _showAddOrEditDialog({LanHost? editing}) async {
    final ipController = TextEditingController(text: editing?.ip ?? '');
    final portController = TextEditingController(
      text: (editing?.port ?? kRustDeskDirectPort).toString(),
    );
    final aliasController = TextEditingController(text: editing?.alias ?? '');
    var selectedPlatform = editing?.osPlatform ?? LanHostPlatform.windows;
    if (selectedPlatform == LanHostPlatform.unknown) {
      selectedPlatform = LanHostPlatform.windows;
    }
    String? errorText;

    String platformString(LanHostPlatform p) {
      switch (p) {
        case LanHostPlatform.windows:
          return 'Windows';
        case LanHostPlatform.macos:
          return 'macOS';
        case LanHostPlatform.linux:
          return 'Linux';
        case LanHostPlatform.android:
          return 'Android';
        case LanHostPlatform.unknown:
          return '';
      }
    }

    final action = await showNeoSheet<String>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            Future<void> submit(String mode) async {
              final ip = ipController.text.trim();
              final port = int.tryParse(portController.text.trim());
              if (!_isValidIpv4(ip)) {
                setDialogState(
                    () => errorText = '请输入有效的局域网 IPv4 地址（如 192.168.1.50）');
                return;
              }
              if (port == null || port <= 0 || port > 65535) {
                setDialogState(
                    () => errorText = '端口范围需在 1 ~ 65535 之间（默认 21118）');
                return;
              }
              Navigator.of(ctx).pop(mode);
            }

            Widget platformCard(LanHostPlatform p, String label) {
              final active = selectedPlatform == p;
              return Expanded(
                child: GestureDetector(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setDialogState(() => selectedPlatform = p);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    decoration: BoxDecoration(
                      color: active
                          ? NeoGlassColors.accentSoft
                          : NeoGlassColors.wellTop,
                      borderRadius: BorderRadius.circular(16),
                      border: active
                          ? Border.all(
                              color: NeoGlassColors.accent, width: 1.5)
                          : null,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        NeoDeviceArt(kind: _artKindFor(p), width: 38),
                        const SizedBox(height: 6),
                        Text(
                          label,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight:
                                active ? FontWeight.w600 : FontWeight.w500,
                            color: active
                                ? NeoGlassColors.accent
                                : NeoGlassColors.secondaryText(ctx),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }

            Widget flatField({
              required TextEditingController controller,
              required String label,
              required String hint,
              TextInputType? keyboardType,
            }) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: NeoGlassColors.mutedText(ctx),
                    ),
                  ),
                  const SizedBox(height: 6),
                  NeoRecessedWell(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                    child: TextField(
                      controller: controller,
                      keyboardType: keyboardType,
                      style: TextStyle(
                        fontSize: 15,
                        color: NeoGlassColors.primaryText(ctx),
                      ),
                      decoration: InputDecoration(
                        border: InputBorder.none,
                        hintText: hint,
                        hintStyle: TextStyle(
                          fontSize: 14,
                          color: NeoGlassColors.mutedText(ctx),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            }

            return NeoSheet(
              title: editing == null ? '添加电脑' : '编辑电脑',
              cancelLabel: '取消',
              primaryLabel: editing == null ? '保存并连接' : '保存',
              onPrimary: () => submit(editing == null ? 'connect' : 'save'),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      platformCard(LanHostPlatform.windows, 'Windows'),
                      const SizedBox(width: 6),
                      platformCard(LanHostPlatform.macos, 'macOS'),
                      const SizedBox(width: 6),
                      platformCard(LanHostPlatform.linux, 'Linux'),
                      const SizedBox(width: 6),
                      platformCard(LanHostPlatform.android, 'Android'),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 3,
                        child: flatField(
                          controller: ipController,
                          label: 'IP 地址',
                          hint: _networkInfo?.subnetPrefix != null
                              ? '${_networkInfo!.subnetPrefix}.100'
                              : '192.168.1.100',
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: flatField(
                          controller: portController,
                          label: '端口',
                          hint: '21118',
                          keyboardType: TextInputType.number,
                        ),
                      ),
                    ],
                  ),
                  if (errorText != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      errorText!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: NeoGlassColors.danger,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  flatField(
                    controller: aliasController,
                    label: '设备备注名（可选）',
                    hint: '例如：主力开发机 / MacBook Pro',
                  ),
                ],
              ),
            );
          },
        );
      },
    );

    if (action == null) {
      ipController.dispose();
      portController.dispose();
      aliasController.dispose();
      return;
    }

    final ip = ipController.text.trim();
    final port = int.parse(portController.text.trim());
    final alias = aliasController.text.trim();
    final platform = platformString(selectedPlatform);

    ipController.dispose();
    portController.dispose();
    aliasController.dispose();

    late LanHost savedHost;
    if (editing != null) {
      savedHost = editing.copyWith(
        key: editing.rustdeskId.isEmpty
            ? LanHost.makeKey(ip: ip, port: port)
            : editing.key,
        ip: ip,
        port: port,
        alias: alias,
        platform: platform,
      );
      final updated = _hosts.map((h) => h.key == editing.key ? savedHost : h).toList()
        ..sort(compareLanHosts);
      setState(() => _hosts = updated);
      await _store.save(updated);
    } else {
      final candidate = LanHost(
        key: LanHost.makeKey(ip: ip, port: port),
        ip: ip,
        port: port,
        alias: alias,
        platform: platform,
        manuallyAdded: true,
      );
      final merged = mergeDiscoveredHost(_hosts, candidate)
          .map((h) {
            if (h.ip == ip && h.port == port) {
              return h.copyWith(
                alias: alias.isNotEmpty ? alias : h.alias,
                platform: platform,
                manuallyAdded: true,
              );
            }
            return h;
          })
          .toList()
        ..sort(compareLanHosts);
      savedHost = merged.firstWhere((h) => h.ip == ip && h.port == port);
      setState(() => _hosts = merged);
      await _store.save(merged);
    }

    if (alias.isNotEmpty) {
      try {
        await bind.mainSetPeerAlias(id: savedHost.directTarget, alias: alias);
      } catch (_) {}
    }

    // Probe the newly added/updated address immediately.
    final latency = await _scanner.probeDirectPort(savedHost.ip, savedHost.port);
    if (mounted) {
      setState(() {
        _hosts = _hosts.map((h) {
          if (h.key == savedHost.key) {
            savedHost = h.copyWith(
              directPortOpen: latency != null,
              latencyMs: latency,
            );
            return savedHost;
          }
          return h;
        }).toList()
          ..sort(compareLanHosts);
      });
      await _store.save(_hosts);
    }

    if (action == 'connect' && mounted) {
      await _connectToTarget(savedHost, targetId: savedHost.directTarget);
    }
  }

  Future<void> _showHostMenu(LanHost host) async {
    bool hasPwd = false;
    try {
      hasPwd = await bind.mainPeerHasPassword(id: host.directTarget);
    } catch (_) {}
    if (!mounted) return;

    final isOffline = host.status == LanHostStatus.offline;
    final isReady = host.status == LanHostStatus.directReady;
    final primaryAction = (isOffline && host.mac.isNotEmpty) ? 'wol' : 'desktop';
    final primaryLabel = (isOffline && host.mac.isNotEmpty) ? '局域网唤醒' : '连接桌面';

    Widget chip(String text, {bool green = false}) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: BoxDecoration(
          color: green ? NeoGlassColors.successBg : NeoGlassColors.wellTop,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: green
                ? NeoGlassColors.success
                : NeoGlassColors.secondaryText(context),
          ),
        ),
      );
    }

    Widget actionTile({
      required BuildContext ctx,
      required IconData icon,
      required String label,
      required String value,
      bool danger = false,
    }) {
      final fg = danger
          ? NeoGlassColors.danger
          : NeoGlassColors.primaryText(ctx);
      return Expanded(
        child: NeoPressScale(
          pressedScale: 0.94,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.of(ctx).pop(value),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: danger
                        ? NeoGlassColors.dangerBg
                        : NeoGlassColors.wellTop,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Icon(icon, size: 22, color: fg),
                ),
                const SizedBox(height: 7),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: danger
                        ? NeoGlassColors.danger
                        : NeoGlassColors.secondaryText(ctx),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final selected = await showNeoSheet<String>(
      context: context,
      builder: (ctx) => NeoSheet(
        title: NeoDeviceCard.formatDisplayName(host.displayName),
        subtitle:
            '${lanHostPlatformLabel(host.osPlatform)} · ${host.directTarget}',
        cancelLabel: '取消',
        primaryLabel: primaryLabel,
        onPrimary: () => Navigator.of(ctx).pop(primaryAction),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 4),
            NeoDeviceArt(
              kind: _artKindFor(host.osPlatform),
              offline: isOffline,
              width: 140,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.center,
              children: [
                if (isReady)
                  chip(
                    host.latencyMs != null
                        ? '在线 ${host.latencyMs} ms'
                        : '在线可直连',
                    green: true,
                  )
                else if (host.status == LanHostStatus.needsDirectAccess)
                  chip('需开启直连')
                else
                  chip('离线'),
                if (hasPwd) chip('密码已记住'),
                if (host.mac.isNotEmpty) chip('可唤醒'),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                actionTile(
                  ctx: ctx,
                  icon: Icons.folder_open_rounded,
                  label: '文件传输',
                  value: 'file',
                ),
                actionTile(
                  ctx: ctx,
                  icon: host.pinned
                      ? Icons.star_rounded
                      : Icons.star_outline_rounded,
                  label: host.pinned ? '取消置顶' : '置顶',
                  value: 'pin',
                ),
                actionTile(
                  ctx: ctx,
                  icon: Icons.edit_outlined,
                  label: '编辑',
                  value: 'edit',
                ),
                actionTile(
                  ctx: ctx,
                  icon: Icons.delete_outline_rounded,
                  label: '移除',
                  value: 'delete',
                  danger: true,
                ),
              ],
            ),
            if (hasPwd || (!isOffline && host.mac.isNotEmpty)) ...[
              const SizedBox(height: 14),
              Wrap(
                spacing: 12,
                alignment: WrapAlignment.center,
                children: [
                  if (hasPwd)
                    TextButton.icon(
                      onPressed: () => Navigator.of(ctx).pop('forget_pwd'),
                      icon: const Icon(Icons.lock_reset_rounded, size: 16),
                      label: const Text('清除已记住密码',
                          style: TextStyle(fontSize: 12.5)),
                    ),
                  if (!isOffline && host.mac.isNotEmpty)
                    TextButton.icon(
                      onPressed: () => Navigator.of(ctx).pop('wol'),
                      icon: const Icon(Icons.power_settings_new_rounded,
                          size: 16),
                      label:
                          const Text('发送唤醒包', style: TextStyle(fontSize: 12.5)),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );

    if (!mounted || selected == null) return;
    switch (selected) {
      case 'desktop':
        await _connectToTarget(host, targetId: host.directTarget);
        break;
      case 'file':
        await _connectToTarget(host,
            targetId: host.directTarget, isFileTransfer: true);
        break;
      case 'edit':
        await _showAddOrEditDialog(editing: host);
        break;
      case 'pin':
        await _togglePin(host);
        break;
      case 'wol':
        await _triggerWol(host);
        break;
      case 'forget_pwd':
        await _forgetHostPassword(host);
        break;
      case 'delete':
        await _deleteHost(host);
        break;
    }
  }

  Future<void> _showCustomSubnetsSheet() async {
    final inputController = TextEditingController();
    String? errorText;
    final currentAuto = _networkInfo?.subnetPrefix;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final isDark = Theme.of(ctx).brightness == Brightness.dark;
            final ink = NeoGlassColors.primaryText(ctx);
            final subtle = NeoGlassColors.secondaryText(ctx);
            final muted = NeoGlassColors.mutedText(ctx);

            Future<void> addSubnets() async {
              final raw = inputController.text.trim();
              if (raw.isEmpty) {
                setSheetState(() => errorText = '请输入网段，例如 192.168.10.0/24 或 10.0.1');
                return;
              }
              final parsed = parseLanSubnetPrefixes(raw);
              if (parsed.isEmpty) {
                setSheetState(
                    () => errorText = '格式无效，支持 192.168.10.0/24、192.168.10 或 10.0.1.*');
                return;
              }
              final next = List<String>.from(_customSubnets);
              var addedCount = 0;
              for (final p in parsed) {
                if (!next.contains(p)) {
                  next.add(p);
                  addedCount++;
                }
              }
              await _subnetStore.save(next);
              if (mounted) {
                setState(() => _customSubnets = next);
              }
              inputController.clear();
              setSheetState(() {
                errorText = addedCount == 0 ? '该网段已在列表中' : null;
              });
            }

            Future<void> removeSubnet(String prefix) async {
              final next = _customSubnets.where((s) => s != prefix).toList();
              await _subnetStore.save(next);
              if (mounted) {
                setState(() => _customSubnets = next);
              }
              setSheetState(() {});
            }

            return Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(ctx).viewInsets.bottom,
              ),
              child: Container(
                decoration: BoxDecoration(
                  color: NeoGlassColors.sheetSurface(ctx),
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(24)),
                  border: Border.all(
                    color: NeoGlassColors.glassBorder(ctx),
                  ),
                ),
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Center(
                          child: Container(
                            width: 36,
                            height: 4,
                            decoration: BoxDecoration(
                              color: muted.withOpacity(0.35),
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Text(
                              '自定义扫描网段',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                color: ink,
                              ),
                            ),
                            const Spacer(),
                            if (currentAuto != null && currentAuto.isNotEmpty)
                              NeoGlassBadge(
                                label: '当前 ${formatSubnetCidr(currentAuto)}',
                                color: NeoGlassColors.success,
                                showDot: true,
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '适用于跨路由器子网、公司多网段或虚拟局域网（如 EasyTier / Tailscale）。输入网段前缀即可扫描该段 21118 直连端口。',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: subtle,
                            height: 1.45,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: NeoRecessedWell(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 2),
                                child: TextField(
                                  controller: inputController,
                                  keyboardType: TextInputType.url,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontFamily: 'monospace',
                                    color: ink,
                                  ),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    border: InputBorder.none,
                                    hintText: '例如 192.168.10.0/24 或 10.0.1',
                                    hintStyle: TextStyle(
                                      fontSize: 13,
                                      color: muted,
                                      fontFamily: 'monospace',
                                    ),
                                  ),
                                  onSubmitted: (_) => addSubnets(),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            NeoGlassButton(
                              label: '添加',
                              icon: Icons.add_rounded,
                              primary: true,
                              compact: true,
                              onPressed: addSubnets,
                            ),
                          ],
                        ),
                        if (errorText != null) ...[
                          const SizedBox(height: 6),
                          Text(
                            errorText!,
                            style: const TextStyle(
                              fontSize: 12,
                              color: NeoGlassColors.danger,
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),
                        if (_customSubnets.isEmpty)
                          NeoGlassCard(
                            padding: const EdgeInsets.all(14),
                            child: Row(
                              children: [
                                Icon(Icons.info_outline_rounded,
                                    size: 18, color: muted),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    '暂未添加自定义网段，深度扫描默认仅扫描当前 Wi-Fi 网段。',
                                    style: TextStyle(fontSize: 12.5, color: subtle),
                                  ),
                                ),
                              ],
                            ),
                          )
                        else ...[
                          Text(
                            '已保存的自定义网段（点标签可单独扫描）',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: subtle,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: _customSubnets.map((prefix) {
                              return InputChip(
                                label: Text(
                                  formatSubnetCidr(prefix),
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: ink,
                                  ),
                                ),
                                backgroundColor: isDark
                                    ? const Color(0xFF243048)
                                    : Colors.white,
                                side: BorderSide(
                                  color: NeoGlassColors.accent.withOpacity(0.28),
                                ),
                                deleteIconColor: subtle,
                                onPressed: () {
                                  Navigator.of(ctx).pop();
                                  _runDeepSubnetScan(onlySubnets: <String>[prefix]);
                                },
                                onDeleted: () => removeSubnet(prefix),
                              );
                            }).toList(),
                          ),
                        ],
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: NeoGlassButton(
                                label: '关闭',
                                primary: false,
                                onPressed: () => Navigator.of(ctx).pop(),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              flex: 2,
                              child: NeoGlassButton(
                                label: '立即扫描全部网段',
                                icon: Icons.radar_rounded,
                                primary: true,
                                onPressed: () {
                                  Navigator.of(ctx).pop();
                                  _runDeepSubnetScan();
                                },
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    inputController.dispose();
  }

  List<LanHost> _filteredHosts() {
    final q = _searchQuery.trim().toLowerCase();
    return _hosts.where((h) {
      if (_filter == _HostFilter.online &&
          h.status == LanHostStatus.offline) {
        return false;
      }
      if (_filter == _HostFilter.offline &&
          h.status != LanHostStatus.offline) {
        return false;
      }
      if (q.isEmpty) return true;
      return h.displayName.toLowerCase().contains(q) ||
          h.ip.toLowerCase().contains(q) ||
          h.hostname.toLowerCase().contains(q) ||
          h.username.toLowerCase().contains(q);
    }).toList();
  }

  Future<void> _showMoreMenuSheet() async {
    final hasPrunable = _hosts.any(
      (h) => h.status == LanHostStatus.offline && !h.pinned && !h.manuallyAdded,
    );
    final selected = await showNeoSheet<String>(
      context: context,
      builder: (ctx) {
        Widget row(IconData icon, String title, String sub, String value) {
          return ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            leading: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: NeoGlassColors.wellTop,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, size: 20, color: NeoGlassColors.primaryText(ctx)),
            ),
            title: Text(
              title,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: NeoGlassColors.primaryText(ctx),
              ),
            ),
            subtitle: Text(
              sub,
              style: TextStyle(
                fontSize: 12,
                color: NeoGlassColors.mutedText(ctx),
              ),
            ),
            onTap: () => Navigator.of(ctx).pop(value),
          );
        }

        return NeoSheet(
          title: '更多操作',
          cancelLabel: '关闭',
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              row(
                Icons.radar_rounded,
                '深度扫描网段',
                '逐个探测 21118 端口，穿透路由器广播限制',
                'deep_scan',
              ),
              row(
                Icons.lan_outlined,
                '扫描网段管理',
                _customSubnets.isNotEmpty
                    ? '已配置 ${_customSubnets.length} 个自定义网段'
                    : '添加跨网段或 VPN 子网',
                'subnets',
              ),
              row(
                Icons.menu_book_outlined,
                '连接指引',
                '查看 Windows / macOS 电脑端准备步骤',
                'guide',
              ),
              if (hasPrunable)
                row(
                  Icons.cleaning_services_outlined,
                  '清理离线设备',
                  '移除未置顶且非手动添加的离线主机',
                  'prune',
                ),
            ],
          ),
        );
      },
    );
    if (!mounted || selected == null) return;
    switch (selected) {
      case 'deep_scan':
        await _runDeepSubnetScan();
        break;
      case 'subnets':
        await _showCustomSubnetsSheet();
        break;
      case 'guide':
        await showHostSetupGuideSheet(context);
        break;
      case 'prune':
        await _pruneOfflineHosts();
        break;
    }
  }

  Future<void> _showSearchSheet() async {
    final ctrl = TextEditingController(text: _searchQuery);
    await showNeoSheet<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final q = ctrl.text.trim();
            final qLower = q.toLowerCase();
            final isIp = _isValidIpv4(q);
            final matches = _hosts.where((h) {
              if (qLower.isEmpty) return true;
              return h.displayName.toLowerCase().contains(qLower) ||
                  h.ip.toLowerCase().contains(qLower) ||
                  h.hostname.toLowerCase().contains(qLower);
            }).take(6).toList();

            return NeoSheet(
              title: '搜索或输入 IP 直连',
              cancelLabel: '关闭',
              primaryLabel: isIp ? '连接 $q' : null,
              onPrimary: isIp
                  ? () {
                      Navigator.of(ctx).pop();
                      _quickConnectIp(q);
                    }
                  : null,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  NeoRecessedWell(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                    child: Row(
                      children: [
                        Icon(Icons.search_rounded,
                            size: 19, color: NeoGlassColors.mutedText(ctx)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: ctrl,
                            autofocus: true,
                            style: TextStyle(
                              fontSize: 15,
                              color: NeoGlassColors.primaryText(ctx),
                            ),
                            decoration: InputDecoration(
                              border: InputBorder.none,
                              hintText: '搜索设备名或输入如 192.168.31.10',
                              hintStyle: TextStyle(
                                fontSize: 14,
                                color: NeoGlassColors.mutedText(ctx),
                              ),
                            ),
                            textInputAction: TextInputAction.go,
                            onChanged: (_) => setSheetState(() {}),
                            onSubmitted: (v) {
                              final t = v.trim();
                              if (_isValidIpv4(t)) {
                                Navigator.of(ctx).pop();
                                _quickConnectIp(t);
                              }
                            },
                          ),
                        ),
                        if (q.isNotEmpty)
                          GestureDetector(
                            onTap: () {
                              ctrl.clear();
                              setSheetState(() {});
                            },
                            child: Icon(Icons.cancel_rounded,
                                size: 18, color: NeoGlassColors.mutedText(ctx)),
                          ),
                      ],
                    ),
                  ),
                  if (matches.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    ...matches.map((h) {
                      final online = h.status == LanHostStatus.directReady;
                      return ListTile(
                        dense: true,
                        contentPadding:
                            const EdgeInsets.symmetric(horizontal: 4),
                        leading: NeoDeviceArt(
                          kind: _artKindFor(h.osPlatform),
                          offline: !online,
                          width: 34,
                        ),
                        title: Text(
                          NeoDeviceCard.formatDisplayName(h.displayName),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: NeoGlassColors.primaryText(ctx),
                          ),
                        ),
                        subtitle: Text(
                          h.directTarget,
                          style: TextStyle(
                            fontSize: 12,
                            fontFamily: 'monospace',
                            color: NeoGlassColors.mutedText(ctx),
                          ),
                        ),
                        trailing: Text(
                          online
                              ? (h.latencyMs != null
                                  ? '${h.latencyMs} ms'
                                  : '在线')
                              : '离线',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: online
                                ? NeoGlassColors.success
                                : NeoGlassColors.mutedText(ctx),
                          ),
                        ),
                        onTap: () {
                          Navigator.of(ctx).pop();
                          _handlePrimaryTap(h);
                        },
                      );
                    }),
                  ] else if (!isIp) ...[
                    const SizedBox(height: 16),
                    Text(
                      '没有匹配的已保存设备，可直接输入局域网 IPv4 地址连接',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: NeoGlassColors.mutedText(ctx),
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
    ctrl.dispose();
  }

  Widget _buildTopControls(BuildContext context) {
    final net = _networkInfo;
    final hasLan = net?.hasLan == true;
    final onlineCount =
        _hosts.where((h) => h.status != LanHostStatus.offline).length;
    final offlineCount = _hosts.length - onlineCount;
    final muted = NeoGlassColors.mutedText(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 2, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            hasLan
                ? '本机 ${net!.localIp}${_customSubnets.isNotEmpty ? ' · +${_customSubnets.length} 网段' : ''}'
                : '未连接局域网 Wi-Fi',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, color: muted),
          ),
          if (!hasLan && net != null) ...[
            const SizedBox(height: 10),
            _buildNoLanBanner(context),
          ],
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              NeoTabText(
                label: '全部',
                selected: _filter == _HostFilter.all,
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _filter = _HostFilter.all);
                },
              ),
              const SizedBox(width: 20),
              NeoTabText(
                label: '在线 $onlineCount',
                selected: _filter == _HostFilter.online,
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _filter = _HostFilter.online);
                },
              ),
              const SizedBox(width: 20),
              NeoTabText(
                label: '离线 $offlineCount',
                selected: _filter == _HostFilter.offline,
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _filter = _HostFilter.offline);
                },
              ),
              const Spacer(),
              if (_isScanning || _isDeepScanning)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: NeoGlassColors.accent,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _isDeepScanning && _deepScanTotal > 0
                          ? (_deepScanSubnetCount > 1
                              ? '扫 $_deepScanSubnetCount 网段 ${(_deepScanDone * 100 / _deepScanTotal).round()}%'
                              : '扫描中 ${(_deepScanDone * 100 / _deepScanTotal).round()}%')
                          : '扫描中',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: NeoGlassColors.accent,
                      ),
                    ),
                  ],
                )
              else
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    _runFastScan();
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.refresh_rounded, size: 15, color: muted),
                        const SizedBox(width: 4),
                        Text(
                          '刷新',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildNoLanBanner(BuildContext context) {
    return NeoGlassCard(
      key: const ValueKey('no-lan'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      borderRadius: 16,
      tintColor: Theme.of(context).brightness == Brightness.dark
          ? NeoGlassColors.warning.withOpacity(0.14)
          : const Color(0xFFFFF6EA),
      child: Row(
        children: [
          const Icon(Icons.wifi_off_rounded,
              size: 18, color: NeoGlassColors.warning),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '手机未连接 Wi-Fi，请连接与电脑相同的 Wi-Fi，或点右上角搜索直接输入 IP。',
              style: TextStyle(
                fontSize: 12.5,
                height: 1.4,
                color: NeoGlassColors.primaryText(context),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _quickConnectIp(String ip) async {
    FocusScope.of(context).unfocus();
    HapticFeedback.lightImpact();
    LanHost? known;
    for (final h in _hosts) {
      if (h.ip == ip) {
        known = h;
        break;
      }
    }
    if (known != null) {
      await _connectToTarget(known, targetId: known.directTarget);
    } else {
      await connect(context, ip);
    }
  }

  Widget _buildSkeletonList(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bar = isDark
        ? Colors.white.withOpacity(0.07)
        : NeoGlassColors.wellTop;
    Widget block(double w, double h) => Container(
          width: w,
          height: h,
          decoration: BoxDecoration(
            color: bar,
            borderRadius: BorderRadius.circular(8),
          ),
        );
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: [
        NeoGlassCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              block(double.infinity, 108),
              const SizedBox(height: 14),
              block(140, 14),
              const SizedBox(height: 8),
              block(100, 11),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: NeoGlassCard(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    block(80, 14),
                    const SizedBox(height: 8),
                    block(60, 11),
                    const SizedBox(height: 44),
                    block(70, 11),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: NeoGlassCard(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    block(80, 14),
                    const SizedBox(height: 8),
                    block(60, 11),
                    const SizedBox(height: 44),
                    block(70, 11),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final ink = NeoGlassColors.primaryText(context);
    final subtle = NeoGlassColors.secondaryText(context);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        NeoGlassCard(
          padding: const EdgeInsets.fromLTRB(22, 28, 22, 24),
          child: Column(
            children: [
              const NeoDeviceArt(kind: NeoDeviceArtKind.monitor, width: 106),
              const SizedBox(height: 16),
              Text(
                '还没有发现电脑',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: ink,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '确保电脑已打开 NeoDesk，并和手机连在同一个 Wi-Fi 下。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: subtle, height: 1.5),
              ),
              const SizedBox(height: 22),
              Row(
                children: [
                  Expanded(
                    child: NeoGlassButton(
                      label: '按 IP 添加',
                      primary: false,
                      onPressed: () => _showAddOrEditDialog(),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: NeoGlassButton(
                      label: '扫描局域网',
                      primary: true,
                      onPressed:
                          _isDeepScanning ? null : () => _runDeepSubnetScan(),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: () => showHostSetupGuideSheet(context),
                child: const Text('查看连接指引', style: TextStyle(fontSize: 13)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _shortIpLabel(LanHost host) {
    final parts = host.ip.split('.');
    if (parts.length == 4) {
      return '${parts[2]}.${parts[3]}';
    }
    return host.directTarget;
  }

  Widget _buildHeroHostCard(BuildContext context, LanHost host) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isReady = host.status == LanHostStatus.directReady;
    final statusText = isReady
        ? (host.latencyMs != null ? '在线 ${host.latencyMs} ms' : '在线可直连')
        : '需开启直连';
    final statusColor =
        isReady ? NeoGlassColors.success : NeoGlassColors.warning;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
      child: NeoPressScale(
        pressedScale: 0.985,
        child: Material(
          color: isDark ? const Color(0xFF171C27) : Colors.white,
          borderRadius: BorderRadius.circular(NeoGlassColors.radiusCard),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              _showHostMenu(host);
            },
            onLongPress: () {
              HapticFeedback.mediumImpact();
              _showHostMenu(host);
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    height: 112,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: host.osPlatform == LanHostPlatform.macos
                            ? const [Color(0xFFF6E3CE), Color(0xFFE9C2A6)]
                            : const [Color(0xFFEAF2FF), Color(0xFFCDE2FC)],
                      ),
                    ),
                    child: Stack(
                      children: [
                        Center(
                          child: NeoDeviceArt(
                            kind: _artKindFor(host.osPlatform),
                            width: 116,
                          ),
                        ),
                        Positioned(
                          top: 10,
                          left: 10,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 9, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.42),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              host.pinned ? '置顶电脑' : '最近可直连',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 12, 8, 0),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                NeoDeviceCard.formatDisplayName(
                                    host.displayName),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: NeoGlassColors.primaryText(context),
                                ),
                              ),
                              const SizedBox(height: 3),
                              Row(
                                children: [
                                  Container(
                                    width: 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: statusColor,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    statusText,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w500,
                                      color: statusColor,
                                    ),
                                  ),
                                  Text(
                                    ' · ${_shortIpLabel(host)}',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color:
                                          NeoGlassColors.mutedText(context),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        NeoIconButton(
                          tooltip: '文件传输',
                          icon: Icons.folder_open_rounded,
                          size: 38,
                          backgroundColor: isDark
                              ? const Color(0xFF1F2532)
                              : NeoGlassColors.wellTop,
                          onPressed: () {
                            HapticFeedback.lightImpact();
                            _connectToTarget(
                              host,
                              targetId: host.directTarget,
                              isFileTransfer: true,
                            );
                          },
                        ),
                        const SizedBox(width: 8),
                        NeoPressScale(
                          child: Material(
                            color: NeoGlassColors.accent,
                            borderRadius: BorderRadius.circular(18),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () {
                                HapticFeedback.lightImpact();
                                _handlePrimaryTap(host);
                              },
                              child: const Padding(
                                padding: EdgeInsets.symmetric(
                                    horizontal: 16, vertical: 9),
                                child: Text(
                                  '继续使用',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGridHostCard(BuildContext context, LanHost host) {
    final isOffline = host.status == LanHostStatus.offline;
    final isReady = host.status == LanHostStatus.directReady;
    final statusLabel = isReady
        ? (host.latencyMs != null ? '在线 ${host.latencyMs} ms' : '在线')
        : (host.status == LanHostStatus.needsDirectAccess ? '需开直连' : '离线');
    final statusColor = isReady
        ? NeoGlassColors.success
        : (host.status == LanHostStatus.needsDirectAccess
            ? NeoGlassColors.warning
            : NeoGlassColors.mutedText(context));
    final canWake = isOffline && host.mac.isNotEmpty;

    return NeoDeviceCard(
      name: host.displayName,
      statusLabel: statusLabel,
      statusColor: statusColor,
      footerText: _shortIpLabel(host),
      artKind: _artKindFor(host.osPlatform),
      offline: isOffline,
      showStatusDot: !isOffline,
      actionIcon: canWake
          ? Icons.power_settings_new_rounded
          : Icons.arrow_forward_rounded,
      actionTooltip: canWake ? '局域网唤醒' : '连接桌面',
      actionPrimary: !isOffline,
      compactActions: true,
      secondaryActionIcon: isOffline ? null : Icons.folder_open_rounded,
      secondaryActionTooltip: '文件传输',
      onSecondaryActionTap: isOffline
          ? null
          : () {
              HapticFeedback.lightImpact();
              _connectToTarget(
                host,
                targetId: host.directTarget,
                isFileTransfer: true,
              );
            },
      onTap: () {
        HapticFeedback.selectionClick();
        _showHostMenu(host);
      },
      onLongPress: () {
        HapticFeedback.mediumImpact();
        _showHostMenu(host);
      },
      onActionTap: () {
        HapticFeedback.lightImpact();
        if (canWake) {
          _triggerWol(host);
        } else {
          _handlePrimaryTap(host);
        }
      },
    );
  }

  Future<void> _pruneOfflineHosts() async {
    final before = _hosts.length;
    final next = pruneOfflineHosts(_hosts);
    final removed = before - next.length;
    if (removed <= 0) {
      _showMessage('没有可清理的自动发现离线设备（置顶和手动添加的会保留）');
      return;
    }
    setState(() => _hosts = next);
    await _store.save(next);
    _showMessage('已清理 $removed 台离线设备');
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredHosts();
    final showHero = _filter != _HostFilter.offline &&
        filtered.isNotEmpty &&
        filtered.first.status != LanHostStatus.offline;
    final heroHost = showHero ? filtered.first : null;
    final gridHosts = showHero ? filtered.sublist(1) : filtered;

    return Column(
      children: [
        _buildTopControls(context),
        Expanded(
          child: RefreshIndicator(
            color: NeoGlassColors.accent,
            onRefresh: _runFastScan,
            child: _loadingInitial
                ? _buildSkeletonList(context)
                : _hosts.isEmpty
                    ? _buildEmptyState(context)
                    : filtered.isEmpty
                        ? ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.fromLTRB(16, 20, 16, 32),
                            children: [
                              NeoGlassCard(
                                padding: const EdgeInsets.all(22),
                                child: Column(
                                  children: [
                                    Icon(Icons.desktop_access_disabled_rounded,
                                        size: 32,
                                        color: NeoGlassColors.mutedText(context)),
                                    const SizedBox(height: 8),
                                    Text(
                                      _filter == _HostFilter.online
                                          ? '当前没有在线电脑'
                                          : '当前没有离线电脑',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 14,
                                        color: NeoGlassColors.secondaryText(
                                            context),
                                      ),
                                    ),
                                    const SizedBox(height: 14),
                                    NeoGlassButton(
                                      label: '查看全部',
                                      primary: false,
                                      compact: true,
                                      onPressed: () {
                                        setState(() {
                                          _searchQuery = '';
                                          _filter = _HostFilter.all;
                                        });
                                      },
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          )
                        : CustomScrollView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            slivers: [
                              if (heroHost != null)
                                SliverToBoxAdapter(
                                  child: _buildHeroHostCard(context, heroHost),
                                ),
                              if (gridHosts.isNotEmpty)
                                SliverPadding(
                                  padding:
                                      const EdgeInsets.fromLTRB(16, 0, 16, 24),
                                  sliver: SliverGrid(
                                    gridDelegate:
                                        const SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: 2,
                                      mainAxisSpacing: 10,
                                      crossAxisSpacing: 10,
                                      mainAxisExtent: 132,
                                    ),
                                    delegate: SliverChildBuilderDelegate(
                                      (context, index) => _buildGridHostCard(
                                        context,
                                        gridHosts[index],
                                      ),
                                      childCount: gridHosts.length,
                                    ),
                                  ),
                                ),
                            ],
                          ),
          ),
        ),
      ],
    );
  }
}
