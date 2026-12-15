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

class LanHomeController {
  Future<void> Function()? refresh;
  Future<void> Function()? deepScan;
  VoidCallback? openAddDialog;
  VoidCallback? openSubnetSheet;
  VoidCallback? openGuide;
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
        NeoIconButton(
          tooltip: '自定义网段',
          icon: Icons.lan_outlined,
          onPressed: () => controller.openSubnetSheet?.call(),
        ),
        const SizedBox(width: 8),
        NeoIconButton(
          tooltip: '刷新扫描',
          icon: Icons.refresh_rounded,
          onPressed: () => controller.refresh?.call(),
        ),
        const SizedBox(width: 8),
        NeoIconButton(
          tooltip: '手动添加 IP',
          icon: Icons.add_rounded,
          onPressed: () => controller.openAddDialog?.call(),
        ),
      ];

  @override
  State<LanHomePage> createState() => _LanHomePageState();
}

enum _HostFilter { all, windows, macos }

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
    _searchController.dispose();
    super.dispose();
  }

  void _attachController() {
    widget.controller.refresh = _runFastScan;
    widget.controller.deepScan = () => _runDeepSubnetScan();
    widget.controller.openAddDialog = () => _showAddOrEditDialog();
    widget.controller.openSubnetSheet = _showCustomSubnetsSheet;
    widget.controller.openGuide = () => showHostSetupGuideSheet(context);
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
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('电脑尚未开启「允许直接 IP 访问」'),
        content: Text(
          '已发现「${host.displayName}」(${host.ip})，但它的 21118 直连端口未开放。\n\n'
          '请在电脑端 NeoDesk 左侧面板打开「允许远程控制」开关（官方 RustDesk 则在安全设置中勾选「允许直接 IP 访问」），然后下拉刷新即可直连。',
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              showHostSetupGuideSheet(context);
            },
            child: const Text('查看连接指引'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              _connectToTarget(host, targetId: host.directTarget);
            },
            child: const Text('仍尝试直连'),
          ),
        ],
      ),
    );
  }

  Future<void> _showOfflineHostDialog(LanHost host) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${host.displayName} 当前离线或不可达'),
        content: Text(
          '暂时无法连接 ${host.directTarget}。请确认电脑已开机、NeoDesk 正在运行且与手机在同一局域网。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          if (host.mac.isNotEmpty)
            TextButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                _triggerWol(host);
              },
              child: const Text('远程唤醒 (WoL)'),
            ),
          FilledButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              _connectToTarget(host, targetId: host.directTarget);
            },
            child: const Text('仍尝试直连'),
          ),
        ],
      ),
    );
  }

  Future<void> _triggerWol(LanHost host) async {
    if (host.mac.isEmpty) {
      _showMessage('该主机暂无网卡 MAC 地址记录，无法发送唤醒包');
      return;
    }
    final ok = await _scanner.sendWakeOnLan(host.mac);
    _showMessage(
      ok
          ? '已向 ${host.displayName} (${host.mac}) 发送局域网唤醒包'
          : '发送唤醒包失败，请检查网络连接',
    );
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

  Future<void> _deleteHost(LanHost host) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('移除主机'),
        content: Text('确定要从局域网列表移除「${host.displayName}」(${host.directTarget}) 吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: NeoGlassColors.danger,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('移除'),
          ),
        ],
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
        case LanHostPlatform.unknown:
          return '';
      }
    }

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            Future<void> submit(String mode) async {
              final ip = ipController.text.trim();
              final port = int.tryParse(portController.text.trim());
              if (!_isValidIpv4(ip)) {
                setDialogState(() => errorText = '请输入有效的局域网 IPv4 地址（如 192.168.1.50）');
                return;
              }
              if (port == null || port <= 0 || port > 65535) {
                setDialogState(() => errorText = '端口范围需在 1 ~ 65535 之间（默认 21118）');
                return;
              }
              Navigator.of(ctx).pop(mode);
            }

            return AlertDialog(
              title: Text(editing == null ? '手动添加局域网电脑' : '编辑主机备注与地址'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: aliasController,
                      decoration: const InputDecoration(
                        labelText: '设备备注名（可选）',
                        hintText: '例如：Win11 AI开发机 / Mac办公本',
                        prefixIcon: Icon(Icons.edit_note_rounded),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: ipController,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: '局域网 IP 地址',
                        hintText: _networkInfo?.subnetPrefix != null
                            ? '例如：${_networkInfo!.subnetPrefix}.100'
                            : '例如：192.168.1.100',
                        prefixIcon: const Icon(Icons.lan_outlined),
                        errorText: errorText,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: portController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: '直连端口',
                        hintText: '默认 21118',
                        prefixIcon: Icon(Icons.settings_ethernet_rounded),
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      '电脑系统',
                      style: TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children: [
                        ChoiceChip(
                          label: const Text('Windows'),
                          selected: selectedPlatform == LanHostPlatform.windows,
                          onSelected: (_) => setDialogState(
                              () => selectedPlatform = LanHostPlatform.windows),
                        ),
                        ChoiceChip(
                          label: const Text('macOS'),
                          selected: selectedPlatform == LanHostPlatform.macos,
                          onSelected: (_) => setDialogState(
                              () => selectedPlatform = LanHostPlatform.macos),
                        ),
                        ChoiceChip(
                          label: const Text('Linux'),
                          selected: selectedPlatform == LanHostPlatform.linux,
                          onSelected: (_) => setDialogState(
                              () => selectedPlatform = LanHostPlatform.linux),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('取消'),
                ),
                TextButton(
                  onPressed: () => submit('save'),
                  child: const Text('保存'),
                ),
                FilledButton(
                  onPressed: () => submit('connect'),
                  child: const Text('保存并连接'),
                ),
              ],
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

    final selected = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: NeoGlassColors.sheetSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: NeoGlassColors.mutedText(ctx).withOpacity(0.35),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            ListTile(
              title: Text(
                host.displayName,
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: NeoGlassColors.primaryText(ctx),
                ),
              ),
              subtitle: Text(
                '${host.directTarget}${host.rustdeskId.isNotEmpty ? ' · ID ${host.rustdeskId}' : ''}',
                style: TextStyle(
                  fontFamily: 'monospace',
                  color: NeoGlassColors.secondaryText(ctx),
                ),
              ),
            ),
            Divider(height: 1, color: NeoGlassColors.glassHairline(ctx)),
            ListTile(
              leading: const Icon(Icons.desktop_windows_rounded),
              title: const Text('连接桌面'),
              onTap: () => Navigator.of(ctx).pop('desktop'),
            ),
            ListTile(
              leading: const Icon(Icons.folder_open_rounded),
              title: const Text('文件传输'),
              onTap: () => Navigator.of(ctx).pop('file'),
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('修改备注 / 编辑主机'),
              onTap: () => Navigator.of(ctx).pop('edit'),
            ),
            ListTile(
              leading: Icon(
                  host.pinned ? Icons.push_pin : Icons.push_pin_outlined),
              title: Text(host.pinned ? '取消置顶' : '置顶主机'),
              onTap: () => Navigator.of(ctx).pop('pin'),
            ),
            if (host.mac.isNotEmpty)
              ListTile(
                leading: const Icon(Icons.power_settings_new_rounded),
                title: const Text('局域网唤醒 (WoL)'),
                onTap: () => Navigator.of(ctx).pop('wol'),
              ),
            if (hasPwd)
              ListTile(
                leading: const Icon(Icons.lock_reset_rounded),
                title: const Text('清除已记住的密码'),
                onTap: () => Navigator.of(ctx).pop('forget_pwd'),
              ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded,
                  color: NeoGlassColors.danger),
              title: const Text('从列表移除',
                  style: TextStyle(color: NeoGlassColors.danger)),
              onTap: () => Navigator.of(ctx).pop('delete'),
            ),
            const SizedBox(height: 8),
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
                  color: isDark
                      ? const Color(0xFF1A2234)
                      : NeoGlassColors.canvasTop,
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
      if (_filter == _HostFilter.windows &&
          h.osPlatform != LanHostPlatform.windows) {
        return false;
      }
      if (_filter == _HostFilter.macos &&
          h.osPlatform != LanHostPlatform.macos) {
        return false;
      }
      if (q.isEmpty) return true;
      return h.displayName.toLowerCase().contains(q) ||
          h.ip.toLowerCase().contains(q) ||
          h.hostname.toLowerCase().contains(q) ||
          h.username.toLowerCase().contains(q);
    }).toList();
  }

  Widget _buildTopControls(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final net = _networkInfo;
    final hasLan = net?.hasLan == true;
    final readyCount =
        _hosts.where((h) => h.status == LanHostStatus.directReady).length;
    final ink = NeoGlassColors.primaryText(context);
    final subtle = NeoGlassColors.secondaryText(context);
    final muted = NeoGlassColors.mutedText(context);
    final queryTrimmed = _searchQuery.trim();
    final canQuickConnectIp = _isValidIpv4(queryTrimmed);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Compact live LAN status + Custom Subnet entry
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: hasLan ? NeoGlassColors.success : NeoGlassColors.warning,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: (hasLan
                              ? NeoGlassColors.success
                              : NeoGlassColors.warning)
                          .withOpacity(0.32),
                      blurRadius: 4,
                      spreadRadius: 1.5,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  hasLan ? '局域网直连 · ${net!.localIp}' : '未连接局域网 Wi-Fi',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: subtle,
                    fontFamily: hasLan ? 'monospace' : null,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              NeoPressScale(
                child: InkWell(
                  onTap: _showCustomSubnetsSheet,
                  borderRadius: BorderRadius.circular(999),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                    decoration: BoxDecoration(
                      color: _customSubnets.isNotEmpty
                          ? NeoGlassColors.accent.withOpacity(0.12)
                          : (isDark
                              ? Colors.white.withOpacity(0.06)
                              : Colors.white.withOpacity(0.75)),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: _customSubnets.isNotEmpty
                            ? NeoGlassColors.accent.withOpacity(0.28)
                            : NeoGlassColors.glassHairline(context),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.tune_rounded,
                          size: 13,
                          color: _customSubnets.isNotEmpty
                              ? NeoGlassColors.accentDeep
                              : subtle,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _customSubnets.isNotEmpty
                              ? '网段 (${_customSubnets.length})'
                              : '自定义网段',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: _customSubnets.isNotEmpty
                                ? NeoGlassColors.accentDeep
                                : subtle,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (!hasLan && net != null) ...[
            const SizedBox(height: 10),
            _buildNoLanBanner(context),
          ],
          const SizedBox(height: 10),

          // Recessed Search / Direct IP Well
          NeoRecessedWell(
            padding: const EdgeInsets.fromLTRB(12, 3, 4, 3),
            child: SizedBox(
              // Fixed height so the field doesn't jump when the 直连 button appears.
              height: 40,
              child: Row(
                children: [
                  Icon(Icons.search_rounded, size: 18, color: muted),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      style: TextStyle(fontSize: 13.5, color: ink),
                      decoration: InputDecoration(
                        isDense: true,
                        border: InputBorder.none,
                        hintText: '搜索设备或直接输入 IP 地址',
                        hintStyle: TextStyle(fontSize: 13, color: muted),
                        contentPadding: const EdgeInsets.symmetric(vertical: 8),
                      ),
                      onChanged: (v) => setState(() => _searchQuery = v),
                      textInputAction: TextInputAction.go,
                      onSubmitted: (v) {
                        final t = v.trim();
                        if (_isValidIpv4(t)) {
                          _quickConnectIp(t);
                        }
                      },
                    ),
                  ),
                  if (canQuickConnectIp)
                    NeoGlassButton(
                      label: '直连',
                      icon: Icons.bolt_rounded,
                      primary: true,
                      compact: true,
                      onPressed: () => _quickConnectIp(queryTrimmed),
                    )
                  else if (_searchQuery.isNotEmpty)
                    SizedBox(
                      width: 36,
                      height: 36,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        tooltip: '清除',
                        icon: Icon(Icons.cancel_rounded, size: 18, color: muted),
                        onPressed: () {
                          _searchController.clear();
                          FocusScope.of(context).unfocus();
                          setState(() => _searchQuery = '');
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),

          // Recessed Segmented Control (全部 / Windows / Mac)
          NeoRecessedWell(
            padding: const EdgeInsets.all(4),
            borderRadius: 12,
            child: Row(
              children: [
                _buildSegmentPill(
                  context,
                  label: '全部 (${_hosts.length})',
                  active: _filter == _HostFilter.all,
                  onTap: () => setState(() => _filter = _HostFilter.all),
                ),
                _buildSegmentPill(
                  context,
                  label: 'Windows',
                  active: _filter == _HostFilter.windows,
                  onTap: () => setState(() => _filter = _HostFilter.windows),
                ),
                _buildSegmentPill(
                  context,
                  label: 'Mac',
                  active: _filter == _HostFilter.macos,
                  onTap: () => setState(() => _filter = _HostFilter.macos),
                ),
              ],
            ),
          ),

          // Scanning progress banner or quick action row
          const SizedBox(height: 10),
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: (_isScanning || _isDeepScanning)
                  ? _buildScanBanner(context, subtle)
                  : _buildQuickActionRow(context, readyCount, subtle, muted),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNoLanBanner(BuildContext context) {
    return NeoGlassCard(
      key: const ValueKey('no-lan'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      borderRadius: 14,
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
              '手机未连接 Wi-Fi，自动发现不可用。请连接与电脑相同的 Wi-Fi，或直接输入电脑 IP。',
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

  Widget _buildLinkButton({
    required String label,
    IconData? icon,
    required Color color,
    FontWeight weight = FontWeight.w600,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 15, color: color),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: TextStyle(fontSize: 12.5, fontWeight: weight, color: color),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickActionRow(
    BuildContext context,
    int readyCount,
    Color subtle,
    Color muted,
  ) {
    return Row(
      key: const ValueKey('quick-actions'),
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            color: readyCount > 0 ? NeoGlassColors.success : muted,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          '$readyCount 台可直连',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: subtle,
          ),
        ),
        const Spacer(),
        _buildLinkButton(
          label: '深度扫描',
          icon: Icons.manage_search_rounded,
          color: NeoGlassColors.accentDeep,
          onTap: () => _runDeepSubnetScan(),
        ),
        _buildLinkButton(
          label: '连接指引',
          icon: Icons.help_outline_rounded,
          color: subtle,
          weight: FontWeight.w500,
          onTap: () => showHostSetupGuideSheet(context),
        ),
      ],
    );
  }

  Widget _buildScanBanner(BuildContext context, Color subtle) {
    return NeoGlassCard(
      key: const ValueKey('scan-banner'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      borderRadius: 14,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: _isDeepScanning && _deepScanTotal > 0
                  ? _deepScanDone / _deepScanTotal
                  : null,
              minHeight: 4,
              backgroundColor: NeoGlassColors.accent.withOpacity(0.14),
              valueColor: const AlwaysStoppedAnimation<Color>(
                NeoGlassColors.accent,
              ),
            ),
          ),
          const SizedBox(height: 7),
          Row(
            children: [
              Expanded(
                child: Text(
                  _isDeepScanning
                      ? '正在深度扫描 $_deepScanSubnetCount 个网段…'
                      : '正在自动发现局域网内的 NeoDesk 电脑…',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: subtle),
                ),
              ),
              if (_isDeepScanning && _deepScanTotal > 0)
                Text(
                  '${(_deepScanDone * 100 / _deepScanTotal).round()}%',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: NeoGlassColors.accentDeep,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSegmentPill(
    BuildContext context, {
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Expanded(
      child: Semantics(
        button: true,
        selected: active,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (!active) HapticFeedback.selectionClick();
            onTap();
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(vertical: 9),
            decoration: active
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(9),
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: isDark
                          ? const [Color(0xFF2A3650), Color(0xFF232E45)]
                          : const [Color(0xFFFFFFFF), Color(0xFFF7F9FE)],
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: isDark
                            ? Colors.black.withOpacity(0.25)
                            : NeoGlassColors.shadowTint.withOpacity(0.12),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  )
                : null,
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: active
                    ? NeoGlassColors.primaryText(context)
                    : NeoGlassColors.secondaryText(context),
              ),
            ),
          ),
        ),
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
        : NeoGlassColors.shadowTint.withOpacity(0.08);
    Widget block(double w, double h) => Container(
          width: w,
          height: h,
          decoration: BoxDecoration(
            color: bar,
            borderRadius: BorderRadius.circular(6),
          ),
        );
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(top: 14, bottom: 108),
      children: List.generate(3, (i) {
        return NeoGlassCard(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
          padding: const EdgeInsets.fromLTRB(12, 13, 12, 13),
          child: Row(
            children: [
              block(50, 38),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    block(120.0 - i * 18, 12),
                    const SizedBox(height: 8),
                    block(170, 10),
                  ],
                ),
              ),
              block(56, 32),
            ],
          ),
        );
      }),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final ink = NeoGlassColors.primaryText(context);
    final subtle = NeoGlassColors.secondaryText(context);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
      children: [
        NeoGlassCard(
          padding: const EdgeInsets.fromLTRB(22, 26, 22, 22),
          child: Column(
            children: [
              const NeoAppIcon(size: 62),
              const SizedBox(height: 14),
              Text(
                '暂未发现局域网电脑',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: ink,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '请确认 Win10 / Win11 / Mac 电脑已运行 NeoDesk。跨子网或虚拟局域网可通过「自定义网段」扫描。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: subtle, height: 1.55),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: NeoGlassButton(
                  label: '深度扫描网段 (21118)',
                  icon: Icons.radar_rounded,
                  primary: true,
                  onPressed: _isDeepScanning ? null : () => _runDeepSubnetScan(),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: NeoGlassButton(
                      label: '添加网段',
                      icon: Icons.lan_outlined,
                      primary: false,
                      compact: true,
                      onPressed: _showCustomSubnetsSheet,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: NeoGlassButton(
                      label: '添加 IP',
                      icon: Icons.add_rounded,
                      primary: false,
                      compact: true,
                      onPressed: () => _showAddOrEditDialog(),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildHostCard(BuildContext context, LanHost host) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = NeoGlassColors.primaryText(context);
    final muted = NeoGlassColors.mutedText(context);
    final platform = host.osPlatform;
    final isOffline = host.status == LanHostStatus.offline;
    final isReady = host.status == LanHostStatus.directReady;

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

    final subtitleParts = <String>[host.directTarget];
    if (isReady && host.latencyMs != null) {
      subtitleParts.add('延迟 ${host.latencyMs}ms');
    } else if (host.status == LanHostStatus.needsDirectAccess) {
      subtitleParts.add('需开启直连');
    } else if (isOffline) {
      subtitleParts.add('离线');
    }

    return NeoGlassCard(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
      borderRadius: 16,
      opacity: isOffline ? 0.86 : 1.0,
      onTap: () {
        HapticFeedback.selectionClick();
        _handlePrimaryTap(host);
      },
      child: Semantics(
        label: '${host.displayName}，${subtitleParts.join('，')}',
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onLongPress: () {
            HapticFeedback.mediumImpact();
            _showHostMenu(host);
          },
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
                        if (host.pinned) ...[
                          const Icon(Icons.push_pin_rounded,
                              size: 12, color: NeoGlassColors.accent),
                          const SizedBox(width: 4),
                        ],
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
                          const SizedBox(width: 6),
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
                      subtitleParts.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontFamily: 'monospace',
                        color: host.status == LanHostStatus.needsDirectAccess
                            ? NeoGlassColors.warning
                            : muted,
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
                  onPressed: () => _triggerWol(host),
                )
              else
                NeoGlassButton(
                  label: '连接',
                  primary: !isOffline,
                  compact: true,
                  onPressed: () => _handlePrimaryTap(host),
                ),
              SizedBox(
                width: 36,
                height: 40,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  tooltip: '更多操作',
                  icon: Icon(Icons.more_vert_rounded, size: 20, color: muted),
                  onPressed: () => _showHostMenu(host),
                ),
              ),
            ],
          ),
        ),
      ),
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

  Widget _buildSectionTitle(
    BuildContext context,
    String title,
    String? right, {
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    final muted = NeoGlassColors.mutedText(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
      child: Row(
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: NeoGlassColors.secondaryText(context),
            ),
          ),
          const Spacer(),
          if (right != null)
            Text(
              right,
              style: TextStyle(
                fontSize: 11.5,
                fontFamily: 'monospace',
                color: muted,
              ),
            ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(width: 10),
            GestureDetector(
              onTap: onAction,
              child: Text(
                actionLabel,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: NeoGlassColors.accentDeep,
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
    final filtered = _filteredHosts();
    final onlineHosts = filtered
        .where((h) => h.status != LanHostStatus.offline)
        .toList();
    final offlineHosts = filtered
        .where((h) => h.status == LanHostStatus.offline)
        .toList();
    final hasPrunableOffline = _hosts.any(
      (h) => h.status == LanHostStatus.offline && !h.pinned && !h.manuallyAdded,
    );

    // Flatten sections into a lightweight item list for ListView.builder.
    final listItems = <Object>[];
    if (onlineHosts.isNotEmpty) {
      listItems.add(('online_header', onlineHosts.length));
      listItems.addAll(onlineHosts);
    }
    if (offlineHosts.isNotEmpty) {
      listItems.add(('offline_header', offlineHosts.length));
      listItems.addAll(offlineHosts);
    }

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
                            padding: const EdgeInsets.fromLTRB(16, 24, 16, 108),
                            children: [
                              NeoGlassCard(
                                padding: const EdgeInsets.all(20),
                                child: Column(
                                  children: [
                                    Icon(Icons.search_off_rounded,
                                        size: 30,
                                        color: NeoGlassColors.mutedText(context)),
                                    const SizedBox(height: 8),
                                    Text(
                                      '没有匹配当前筛选条件的设备',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        color: NeoGlassColors.secondaryText(
                                            context),
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                    NeoGlassButton(
                                      label: '清除筛选',
                                      icon: Icons.filter_alt_off_rounded,
                                      primary: false,
                                      compact: true,
                                      onPressed: () {
                                        _searchController.clear();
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
                        : ListView.builder(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.only(bottom: 108),
                            itemCount: listItems.length,
                            itemBuilder: (context, index) {
                              final item = listItems[index];
                              if (item is LanHost) {
                                return _buildHostCard(context, item);
                              }
                              final header = item as (String, int);
                              if (header.$1 == 'online_header') {
                                return _buildSectionTitle(
                                  context,
                                  '在线电脑',
                                  '${header.$2} 台',
                                );
                              }
                              return _buildSectionTitle(
                                context,
                                '离线电脑',
                                '${header.$2} 台',
                                actionLabel:
                                    hasPrunableOffline ? '清理离线' : null,
                                onAction: hasPrunableOffline
                                    ? _pruneOfflineHosts
                                    : null,
                              );
                            },
                          ),
          ),
        ),
      ],
    );
  }
}
