import 'dart:async';

import 'package:flutter/material.dart';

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
  VoidCallback? openGuide;
}

class LanHomePage extends StatefulWidget implements PageShape {
  LanHomePage({Key? key, LanHomeController? controller})
      : controller = controller ?? LanHomeController(),
        super(key: key);

  final LanHomeController controller;

  @override
  final String title = '局域网';

  @override
  final Widget icon = const Icon(Icons.devices_rounded);

  @override
  List<Widget> get appBarActions => [
        IconButton(
          tooltip: '连接指引',
          icon: const Icon(Icons.help_outline_rounded, size: 22),
          onPressed: () => controller.openGuide?.call(),
        ),
        IconButton(
          tooltip: '手动添加 IP',
          icon: const Icon(Icons.add_circle_outline_rounded, size: 22),
          onPressed: () => controller.openAddDialog?.call(),
        ),
        IconButton(
          tooltip: '刷新扫描',
          icon: const Icon(Icons.refresh_rounded, size: 22),
          onPressed: () => controller.refresh?.call(),
        ),
      ];

  @override
  State<LanHomePage> createState() => _LanHomePageState();
}

class _LanHomePageState extends State<LanHomePage> {
  final LanHostStore _store = const LanHostStore();
  final LanScannerService _scanner = const LanScannerService();

  List<LanHost> _hosts = <LanHost>[];
  LanNetworkInfo? _networkInfo;
  bool _loadingInitial = true;
  bool _isScanning = false;
  bool _isDeepScanning = false;
  int _deepScanDone = 0;
  int _deepScanTotal = 0;
  int _scanGeneration = 0;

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
      oldWidget.controller.openGuide = null;
      _attachController();
    }
  }

  @override
  void dispose() {
    widget.controller.refresh = null;
    widget.controller.deepScan = null;
    widget.controller.openAddDialog = null;
    widget.controller.openGuide = null;
    super.dispose();
  }

  void _attachController() {
    widget.controller.refresh = _runFastScan;
    widget.controller.deepScan = _runDeepSubnetScan;
    widget.controller.openAddDialog = () => _showAddOrEditDialog();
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
    final netInfo = await _scanner.detectNetworkInfo();
    if (!mounted) return;
    setState(() {
      _hosts = List<LanHost>.from(saved)..sort(compareLanHosts);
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
    if (_isScanning) return;
    final gen = ++_scanGeneration;
    if (mounted) {
      setState(() {
        _isScanning = true;
      });
    }

    try {
      final netInfo = await _scanner.detectNetworkInfo();
      final selfId = await _safeGetSelfId();

      // Reset live scan flags on existing hosts for a fresh check.
      var working = _hosts
          .map((h) => h.copyWith(
                discoveredOnline: false,
                directPortOpen: false,
                clearLatencyMs: true,
              ))
          .toList();

      if (mounted && gen == _scanGeneration) {
        setState(() {
          _networkInfo = netInfo;
          _hosts = working..sort(compareLanHosts);
        });
      }

      // Kick off UDP 21119 broadcast discovery and probe each responder's 21118 port.
      final probeFutures = <Future<void>>[];
      final probedKeys = <String>{};

      Future<void> probeHostEntry(String ip, int port, String rustdeskId) async {
        final targetKey = LanHost.makeKey(ip: ip, port: port, rustdeskId: rustdeskId);
        if (!probedKeys.add(targetKey)) return;
        final latency = await _scanner.probeDirectPort(ip, port);
        if (!mounted || gen != _scanGeneration) return;
        setState(() {
          working = working.map((h) {
            final matchesId = rustdeskId.isNotEmpty && h.rustdeskId == rustdeskId;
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
          _hosts = working;
        });
      }

      // Probe known saved/manual hosts concurrently right away.
      for (final savedHost in working) {
        probeFutures.add(probeHostEntry(
          savedHost.ip,
          savedHost.port,
          savedHost.rustdeskId,
        ));
      }

      await _scanner.discoverRustDeskHosts(
        selfId: selfId,
        timeout: const Duration(milliseconds: 1800),
        onFound: (found) {
          if (!mounted || gen != _scanGeneration) return;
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
            working = mergeDiscoveredHost(working, discovered)..sort(compareLanHosts);
            _hosts = working;
          });
          probeFutures.add(probeHostEntry(
            found.ip,
            kRustDeskDirectPort,
            found.pong.id,
          ));
        },
      );

      await Future.wait(probeFutures);
      await _store.save(working);
    } finally {
      if (mounted && gen == _scanGeneration) {
        setState(() {
          _isScanning = false;
        });
      }
    }
  }

  Future<void> _runDeepSubnetScan() async {
    if (_isDeepScanning) return;
    final netInfo = await _scanner.detectNetworkInfo();
    final prefix = netInfo.subnetPrefix;
    if (prefix == null || prefix.isEmpty) {
      if (mounted) {
        setState(() => _networkInfo = netInfo);
      }
      _showMessage('未检测到局域网 Wi-Fi，请确认手机与电脑在同一局域网');
      return;
    }

    final gen = ++_scanGeneration;
    setState(() {
      _networkInfo = netInfo;
      _isDeepScanning = true;
      _deepScanDone = 0;
      _deepScanTotal = 254;
    });

    try {
      final openIps = await _scanner.scanSubnetForDirectPort(
        subnetPrefix: prefix,
        port: kRustDeskDirectPort,
        excludeIp: netInfo.localIp,
        onProgress: (done, total) {
          if (!mounted || gen != _scanGeneration) return;
          setState(() {
            _deepScanDone = done;
            _deepScanTotal = total;
          });
        },
      );

      if (!mounted || gen != _scanGeneration) return;

      var working = List<LanHost>.from(_hosts);
      for (final ip in openIps) {
        final latency = await _scanner.probeDirectPort(ip, kRustDeskDirectPort);
        final candidate = LanHost(
          key: LanHost.makeKey(ip: ip, port: kRustDeskDirectPort),
          ip: ip,
          port: kRustDeskDirectPort,
          directPortOpen: latency != null,
          latencyMs: latency,
        );
        working = mergeDiscoveredHost(working, candidate);
      }

      working.sort(compareLanHosts);
      setState(() {
        _hosts = working;
      });
      await _store.save(working);

      if (openIps.isEmpty) {
        _showMessage('网段 $prefix.0/24 未扫到开放 21118 端口的主机，请检查电脑防火墙与直连开关');
      } else {
        _showMessage('深度扫描完成，发现 ${openIps.length} 台支持直连的主机');
      }
    } finally {
      if (mounted && gen == _scanGeneration) {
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
          '请在电脑端 NeoDesk 主界面打开【局域网 IP 直连】开关（或在原版 RustDesk 安全设置中勾选「允许直接 IP 访问」）后下拉刷新即可秒连。',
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
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                host.displayName,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: Text(
                '${host.directTarget}${host.rustdeskId.isNotEmpty ? ' · ID ${host.rustdeskId}' : ''}',
              ),
            ),
            const Divider(height: 1),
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
              leading: const Icon(Icons.delete_outline_rounded, color: Colors.red),
              title: const Text('从列表移除', style: TextStyle(color: Colors.red)),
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

  Widget _buildStatusBanner(BuildContext context) {
    final net = _networkInfo;
    final readyCount =
        _hosts.where((h) => h.status == LanHostStatus.directReady).length;
    final hasLan = net?.hasLan == true;
    final ink = NeoGlassColors.primaryText(context);
    final subtle = NeoGlassColors.secondaryText(context);

    return NeoGlassCard(
      margin: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              NeoGlassBadge(
                label: hasLan ? '局域网 ${net!.localIp}' : '未连接局域网 Wi-Fi',
                color: hasLan ? NeoGlassColors.success : NeoGlassColors.warning,
                showDot: true,
              ),
              const Spacer(),
              Text(
                '在线 $readyCount / ${_hosts.length}',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: subtle,
                ),
              ),
            ],
          ),
          if (_isScanning || _isDeepScanning) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: _isDeepScanning && _deepScanTotal > 0
                    ? _deepScanDone / _deepScanTotal
                    : null,
                minHeight: 4,
                backgroundColor: NeoGlassColors.accent.withOpacity(0.14),
                valueColor:
                    const AlwaysStoppedAnimation<Color>(NeoGlassColors.accent),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _isDeepScanning
                  ? '深度扫描当前网段 ($_deepScanDone/$_deepScanTotal)...'
                  : '正在自动发现局域网内的 NeoDesk 主机...',
              style: TextStyle(fontSize: 12, color: subtle),
            ),
          ] else ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: NeoGlassButton(
                    label: '深度扫描',
                    icon: Icons.radar_rounded,
                    primary: false,
                    compact: true,
                    onPressed: _runDeepSubnetScan,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: NeoGlassButton(
                    label: '添加 IP',
                    icon: Icons.add_rounded,
                    primary: true,
                    compact: true,
                    onPressed: () => _showAddOrEditDialog(),
                  ),
                ),
                const SizedBox(width: 8),
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => showHostSetupGuideSheet(context),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      color: NeoGlassColors.glassSurface(context, opacity: 0.6),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: NeoGlassColors.glassHairline(context),
                      ),
                    ),
                    child: Icon(Icons.menu_book_outlined, size: 17, color: ink),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final ink = NeoGlassColors.primaryText(context);
    final subtle = NeoGlassColors.secondaryText(context);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
      children: [
        NeoGlassCard(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
          child: Column(
            children: [
              const NeoAppIcon(size: 64),
              const SizedBox(height: 16),
              Text(
                '暂未发现局域网电脑',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: ink,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '请确认 Win10 / Win11 / Mac 电脑与手机在同一 Wi-Fi 下，且电脑端已运行 NeoDesk。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: subtle, height: 1.55),
              ),
              const SizedBox(height: 22),
              SizedBox(
                width: double.infinity,
                child: NeoGlassButton(
                  label: '重新扫描局域网',
                  icon: Icons.refresh_rounded,
                  primary: true,
                  onPressed: _isScanning ? null : _runFastScan,
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: NeoGlassButton(
                  label: '深度扫描当前网段 (21118)',
                  icon: Icons.radar_rounded,
                  primary: false,
                  onPressed: _isDeepScanning ? null : _runDeepSubnetScan,
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: NeoGlassButton(
                  label: '手动输入电脑 IP 地址',
                  icon: Icons.add_rounded,
                  primary: false,
                  onPressed: () => _showAddOrEditDialog(),
                ),
              ),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () => showHostSetupGuideSheet(context),
                icon: const Icon(Icons.menu_book_outlined, size: 17),
                label: const Text('查看电脑端连接指引'),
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
    final subtle = NeoGlassColors.secondaryText(context);
    final platform = host.osPlatform;

    final Color osColor;
    final IconData osIcon;
    switch (platform) {
      case LanHostPlatform.windows:
        osColor = NeoGlassColors.accent;
        osIcon = Icons.desktop_windows_rounded;
        break;
      case LanHostPlatform.macos:
        osColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF334155);
        osIcon = Icons.laptop_mac_rounded;
        break;
      case LanHostPlatform.linux:
        osColor = const Color(0xFFEA580C);
        osIcon = Icons.terminal_rounded;
        break;
      case LanHostPlatform.unknown:
        osColor = const Color(0xFF475569);
        osIcon = Icons.computer_rounded;
        break;
    }

    final Color statusColor;
    final String statusText;
    switch (host.status) {
      case LanHostStatus.directReady:
        statusColor = NeoGlassColors.success;
        statusText =
            host.latencyMs != null ? '可直连 · ${host.latencyMs}ms' : '可直连';
        break;
      case LanHostStatus.needsDirectAccess:
        statusColor = NeoGlassColors.warning;
        statusText = '需开启直连';
        break;
      case LanHostStatus.offline:
        statusColor = NeoGlassColors.inkMuted;
        statusText = '离线';
        break;
    }

    final metaParts = <String>[host.directTarget];
    if (host.alias.trim().isNotEmpty &&
        host.hostname.trim().isNotEmpty &&
        host.hostname.trim() != host.alias.trim()) {
      metaParts.add(host.hostname.trim());
    }
    if (host.username.trim().isNotEmpty) {
      metaParts.add(host.username.trim());
    }

    return NeoGlassCard(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
      borderRadius: 18,
      onTap: () => _handlePrimaryTap(host),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onLongPress: () => _showHostMenu(host),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: osColor.withOpacity(0.11),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: osColor.withOpacity(0.18)),
              ),
              child: Icon(osIcon, color: osColor, size: 24),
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
                            size: 13, color: NeoGlassColors.accent),
                        const SizedBox(width: 4),
                      ],
                      Flexible(
                        child: Text(
                          host.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: ink,
                          ),
                        ),
                      ),
                      if (platform != LanHostPlatform.unknown) ...[
                        const SizedBox(width: 6),
                        NeoGlassBadge(
                          label: lanHostPlatformLabel(platform),
                          color: osColor,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    metaParts.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontFamily: 'monospace',
                      color: subtle,
                    ),
                  ),
                  const SizedBox(height: 6),
                  NeoGlassBadge(
                    label: statusText,
                    color: statusColor,
                    showDot: true,
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: '文件传输',
              icon: Icon(Icons.folder_open_rounded, size: 20, color: subtle),
              onPressed: () => _connectToTarget(
                host,
                targetId: host.directTarget,
                isFileTransfer: true,
              ),
            ),
            IconButton(
              tooltip: '更多操作',
              icon: Icon(Icons.more_horiz_rounded, size: 20, color: subtle),
              onPressed: () => _showHostMenu(host),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _buildStatusBanner(context),
        Expanded(
          child: RefreshIndicator(
            color: NeoGlassColors.accent,
            onRefresh: _runFastScan,
            child: _loadingInitial
                ? const Center(child: CircularProgressIndicator())
                : _hosts.isEmpty
                    ? _buildEmptyState(context)
                    : ListView.builder(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.only(bottom: 108),
                        itemCount: _hosts.length,
                        itemBuilder: (context, index) =>
                            _buildHostCard(context, _hosts[index]),
                      ),
          ),
        ),
      ],
    );
  }
}
