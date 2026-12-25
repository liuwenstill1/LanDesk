import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/neo_glass_theme.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/platform_model.dart';

const int kLanDefaultDirectPort = 21118;
const int kLanDefaultDiscoveryPort = 21119;
const double kLanDesktopPanelWidth = 380.0;

/// Represents a local IPv4 interface address on the LAN host.
class LanLocalAddress {
  final String ip;
  final String interfaceName;

  const LanLocalAddress({
    required this.ip,
    required this.interfaceName,
  });

  @override
  bool operator ==(Object other) =>
      other is LanLocalAddress &&
      other.ip == ip &&
      other.interfaceName == interfaceName;

  @override
  int get hashCode => Object.hash(ip, interfaceName);
}

/// Pure, unit-testable helper for ranking local LAN IPv4 addresses and ports.
class LanHostNetworkHelper {
  static final RegExp _ipv4Pattern = RegExp(
    r'^(?:(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)$',
  );

  static const int maxDeviceDisplayNameLength = 48;

  static String sanitizeDeviceDisplayName(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '').trim();
    if (cleaned.isEmpty) return '';
    final runes = cleaned.runes;
    if (runes.length <= maxDeviceDisplayNameLength) return cleaned;
    return String.fromCharCodes(runes.take(maxDeviceDisplayNameLength));
  }

  static int parseDirectPort(String raw) {
    final parsed = int.tryParse(raw.trim());
    if (parsed == null || parsed <= 0 || parsed > 65535) {
      return kLanDefaultDirectPort;
    }
    return parsed;
  }

  static String formatConnectTarget(String ip, int port) {
    final cleanIp = ip.trim();
    if (cleanIp.isEmpty) return '';
    return port == kLanDefaultDirectPort ? cleanIp : '$cleanIp:$port';
  }

  /// Scores an IPv4 address + interface name so primary physical LAN adapters
  /// appear first and virtual/VPN/link-local addresses appear last (or excluded).
  static int scoreIpv4Candidate(String ip, String interfaceName) {
    final cleanIp = ip.trim();
    if (!_ipv4Pattern.hasMatch(cleanIp)) return -1;
    final parts = cleanIp.split('.').map(int.parse).toList(growable: false);
    final a = parts[0];
    final b = parts[1];

    // Exclude loopback and unspecified.
    if (a == 127 || a == 0) return -1;
    // 198.18.0.0/15 is the benchmark range Clash / Surge use for their fake-IP
    // TUN adapter; a phone on the LAN can never reach it.
    if (a == 198 && (b == 18 || b == 19)) return -1;

    var score = 10;
    if (a == 192 && b == 168) {
      score += 60;
    } else if (a == 10) {
      score += 55;
    } else if (a == 172 && b >= 16 && b <= 31) {
      score += 45;
    } else if (a == 169 && b == 254) {
      // Link-local fallback.
      score = 1;
    }

    final lower = interfaceName.toLowerCase();
    final isVirtual = lower.contains('docker') ||
        lower.contains('veth') ||
        lower.contains('br-') ||
        lower.contains('vmnet') ||
        lower.contains('vbox') ||
        lower.contains('wsl') ||
        lower.contains('hyper-v') ||
        lower.contains('vethernet') ||
        lower.contains('utun') ||
        lower.contains('tailscale') ||
        lower.contains('zerotier') ||
        lower.contains('tun') ||
        lower.contains('tap') ||
        lower.contains('loopback') ||
        lower.contains('awdl') ||
        lower.contains('llw');

    if (isVirtual) {
      score -= 40;
    } else if (lower.startsWith('en') ||
        lower.startsWith('eth') ||
        lower.startsWith('wlan') ||
        lower.contains('wi-fi') ||
        lower.contains('wifi') ||
        lower.contains('ethernet') ||
        lower.contains('以太网')) {
      score += 15;
    }

    // Penalize common Docker default bridge subnet 172.17.x.x.
    if (a == 172 && b == 17) {
      score -= 25;
    }

    return score < 0 ? 0 : score;
  }

  static List<LanLocalAddress> sortCandidates(List<LanLocalAddress> raw) {
    final seen = <String>{};
    final scored = <(LanLocalAddress, int)>[];
    for (final item in raw) {
      if (!seen.add(item.ip)) continue;
      final s = scoreIpv4Candidate(item.ip, item.interfaceName);
      if (s < 0) continue;
      scored.add((item, s));
    }
    scored.sort((a, b) {
      final cmp = b.$2.compareTo(a.$2);
      if (cmp != 0) return cmp;
      return a.$1.ip.compareTo(b.$1.ip);
    });
    return scored.map((e) => e.$1).toList(growable: false);
  }

  static Future<List<LanLocalAddress>> detectLocalIpv4s() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      );
      final raw = <LanLocalAddress>[];
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          raw.add(LanLocalAddress(
            ip: addr.address,
            interfaceName: iface.name,
          ));
        }
      }
      return sortCandidates(raw);
    } catch (_) {
      return const [];
    }
  }
}

/// Minimal NeoDesk Light Glassmorphism desktop host dashboard (Windows & macOS).
class LanDesktopHostPanel extends StatefulWidget {
  final bool svcStopped;
  final Widget? helpCard;
  final double? minHeight;
  final bool compactStrip;
  final VoidCallback onOpenSettings;
  final VoidCallback onQuit;
  final VoidCallback? onLayoutChanged;

  const LanDesktopHostPanel({
    Key? key,
    required this.svcStopped,
    required this.helpCard,
    this.minHeight,
    this.compactStrip = false,
    required this.onOpenSettings,
    required this.onQuit,
    this.onLayoutChanged,
  }) : super(key: key);

  @override
  State<LanDesktopHostPanel> createState() => _LanDesktopHostPanelState();
}

// An empty value removes the option and falls back to the LAN-only default
// set in global_init, so "off" must be the explicit allow-all entry that
// Connection::check_whitelist honours.
const String kLanWhitelistAllowAll = '0.0.0.0';

const String kDefaultLanIpWhitelist =
    '10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,100.64.0.0/10,127.0.0.1/32,::1/128,fc00::/7,fe80::/10';

class _LanDesktopHostPanelState extends State<LanDesktopHostPanel> {
  List<LanLocalAddress> _addresses = const [];
  bool _loadingIps = true;
  bool _directEnabled = true;
  bool _lanDiscoveryEnabled = true;
  bool _lanWhitelistEnabled = true;
  int _directPort = kLanDefaultDirectPort;
  String _hostname = '';
  String _customName = '';
  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();
    _hostname = _safeHostname();
    _syncOptions();
    _refreshAddresses();
    _refreshTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _syncOptions();
      _refreshAddresses();
    });
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  String _safeHostname() {
    try {
      final h = Platform.localHostname.trim();
      return h.isEmpty ? '本机电脑' : h;
    } catch (_) {
      return '本机电脑';
    }
  }

  String get _defaultDisplayName => NeoDeviceCard.formatDisplayName(_hostname);

  String get _effectiveDisplayName =>
      _customName.isNotEmpty ? _customName : _defaultDisplayName;

  Future<void> _syncOptions() async {
    final directEnabled = mainGetBoolOptionSync(kOptionDirectServer);
    final lanDiscovery = mainGetBoolOptionSync(kOptionEnableLanDiscovery);
    final whitelistRaw = bind.mainGetOptionSync(key: 'whitelist').trim();
    final lanWhitelist =
        whitelistRaw.isNotEmpty && whitelistRaw != kLanWhitelistAllowAll;
    final port = LanHostNetworkHelper.parseDirectPort(
      bind.mainGetOptionSync(key: kOptionDirectAccessPort),
    );
    final customName = LanHostNetworkHelper.sanitizeDeviceDisplayName(
      bind.mainGetOptionSync(key: kOptionDeviceDisplayName),
    );

    if (!mounted) return;
    final changed = directEnabled != _directEnabled ||
        lanDiscovery != _lanDiscoveryEnabled ||
        lanWhitelist != _lanWhitelistEnabled ||
        port != _directPort ||
        customName != _customName;
    if (changed) {
      setState(() {
        _directEnabled = directEnabled;
        _lanDiscoveryEnabled = lanDiscovery;
        _lanWhitelistEnabled = lanWhitelist;
        _directPort = port;
        _customName = customName;
      });
      widget.onLayoutChanged?.call();
    }
  }

  Future<void> _refreshAddresses() async {
    final list = await LanHostNetworkHelper.detectLocalIpv4s();
    if (!mounted) return;
    // Polled every 5 s: skip the rebuild and window resize when nothing moved.
    final unchanged = !_loadingIps &&
        list.length == _addresses.length &&
        List.generate(list.length, (i) => list[i].ip == _addresses[i].ip)
            .every((same) => same);
    if (unchanged) return;
    setState(() {
      _addresses = list;
      _loadingIps = false;
    });
    widget.onLayoutChanged?.call();
  }

  void _copyText(String text, String label) {
    if (text.isEmpty) return;
    Clipboard.setData(ClipboardData(text: text));
    showToast('已复制$label: $text');
  }

  Future<void> _toggleDirectServer(bool value) async {
    await mainSetBoolOption(kOptionDirectServer, value);
    if (!mounted) return;
    setState(() {
      _directEnabled = value;
    });
  }

  Future<void> _toggleLanDiscovery(bool value) async {
    await mainSetBoolOption(kOptionEnableLanDiscovery, value);
    if (!mounted) return;
    setState(() {
      _lanDiscoveryEnabled = value;
    });
  }

  Future<void> _toggleLanWhitelist(bool value) async {
    await bind.mainSetOption(
      key: 'whitelist',
      value: value ? kDefaultLanIpWhitelist : kLanWhitelistAllowAll,
    );
    if (!mounted) return;
    setState(() {
      _lanWhitelistEnabled = value;
    });
  }

  Future<void> _saveCustomName(String raw) async {
    final clean = LanHostNetworkHelper.sanitizeDeviceDisplayName(raw);
    await bind.mainSetOption(key: kOptionDeviceDisplayName, value: clean);
    if (!mounted) return;
    setState(() {
      _customName = clean;
    });
    showToast(
      clean.isEmpty ? '已恢复默认主机名（$_defaultDisplayName）' : '已将本机重命名为「$clean」',
    );
  }

  Future<void> _showRenameHostDialog() async {
    final ctrl = TextEditingController(text: _customName);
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
            '重命名本机',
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
                  '局域网内的手机和其他电脑在扫描或连接本机时，将同步显示此名称。留空可恢复默认主机名（$_defaultDisplayName）。',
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
                      hintText: '例如：书房主机、公司电脑',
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
            if (_customName.isNotEmpty)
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
      await _saveCustomName(result);
    }
  }

  Widget _buildRenameableHostNameChip(
    BuildContext context, {
    bool compact = false,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subtle = NeoGlassColors.secondaryText(context);
    final bg = isDark ? const Color(0xFF1F2532) : NeoGlassColors.wellTop;
    return Tooltip(
      message: '点击重命名本机（局域网设备将同步显示）',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Material(
          color: bg,
          borderRadius: BorderRadius.circular(compact ? 7 : 8),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: _showRenameHostDialog,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 6.5 : 8,
                vertical: compact ? 2 : 3,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: compact ? 140 : 200),
                    child: Text(
                      _effectiveDisplayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: compact ? 11.5 : 12,
                        fontWeight: FontWeight.w600,
                        color: subtle,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.edit_outlined,
                    size: compact ? 11.5 : 12.5,
                    color: NeoGlassColors.accent,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isReady = !widget.svcStopped && _directEnabled;
    final primaryIp = _addresses.isNotEmpty ? _addresses.first.ip : '';
    final connectTarget =
        LanHostNetworkHelper.formatConnectTarget(primaryIp, _directPort);

    if (widget.compactStrip) {
      return _buildCompactStrip(
        context: context,
        isReady: isReady,
        connectTarget: connectTarget,
      );
    }

    final safeMinH = (widget.minHeight != null && widget.minHeight!.isFinite)
        ? widget.minHeight!
        : 0.0;

    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: safeMinH),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 620;
            final leftCard = _buildV9HostIdentityCard(
              context: context,
              isReady: isReady,
              connectTarget: connectTarget,
            );
            final rightCard = _buildQuickControlsCard(context);
            final hasHelp = widget.helpCard != null;

            final mainGrid = wide
                ? IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(flex: 11, child: leftCard),
                        const SizedBox(width: 14),
                        Expanded(
                          flex: 10,
                          child: hasHelp
                              ? Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    rightCard,
                                    const SizedBox(height: 12),
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(
                                          NeoGlassColors.radiusCard),
                                      child: widget.helpCard!,
                                    ),
                                  ],
                                )
                              : rightCard,
                        ),
                      ],
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      leftCard,
                      const SizedBox(height: 12),
                      rightCard,
                      if (hasHelp) ...[
                        const SizedBox(height: 12),
                        ClipRRect(
                          borderRadius:
                              BorderRadius.circular(NeoGlassColors.radiusCard),
                          child: widget.helpCard!,
                        ),
                      ],
                    ],
                  );

            final contentMinH =
                safeMinH > 0 ? (safeMinH - 26).clamp(0.0, double.infinity) : 0.0;

            return ConstrainedBox(
              constraints: BoxConstraints(minHeight: contentMinH),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  mainGrid,
                  Padding(
                    padding: const EdgeInsets.only(top: 18),
                    child: _buildFooter(context),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildV9HostIdentityCard({
    required BuildContext context,
    required bool isReady,
    required String connectTarget,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = NeoGlassColors.primaryText(context);
    final subtle = NeoGlassColors.secondaryText(context);
    final muted = NeoGlassColors.mutedText(context);
    final statusColor = widget.svcStopped
        ? NeoGlassColors.danger
        : (isReady ? NeoGlassColors.success : NeoGlassColors.warning);
    final statusText = widget.svcStopped
        ? '被控服务已停止'
        : (isReady ? '可以被连接' : '局域网直连已关闭');

    return NeoGlassCard(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        NeoGlassBadge(
                          label: statusText,
                          color: statusColor,
                          showDot: true,
                        ),
                        const SizedBox(height: 16),
                        Text(
                          '本机局域网地址',
                          style: TextStyle(fontSize: 12, color: muted),
                        ),
                      ],
                    ),
                  ),
                  NeoDeviceArt(
                    kind: Platform.isMacOS
                        ? NeoDeviceArtKind.laptop
                        : NeoDeviceArtKind.monitor,
                    offline: !isReady,
                    width: 66,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      _loadingIps
                          ? '正在检测...'
                          : (connectTarget.isNotEmpty
                              ? connectTarget
                              : '未连接局域网'),
                      style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w700,
                        fontFamily: 'monospace',
                        color: isReady ? ink : muted,
                        letterSpacing: -0.5,
                      ),
                    ),
                  ),
                  NeoIconButton(
                    tooltip: '刷新 IP',
                    icon: Icons.refresh_rounded,
                    size: 34,
                    backgroundColor: isDark
                        ? const Color(0xFF1F2532)
                        : NeoGlassColors.wellTop,
                    onPressed: _refreshAddresses,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  _buildRenameableHostNameChip(context),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      '· 端口 $_directPort',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: muted),
                    ),
                  ),
                ],
              ),
              if (_addresses.length > 1) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: _addresses.skip(1).take(3).map((item) {
                    final addr = LanHostNetworkHelper.formatConnectTarget(
                        item.ip, _directPort);
                    return InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => _copyText(addr, '备用 IP'),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: NeoGlassColors.wellTop,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          addr,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontFamily: 'monospace',
                            color: subtle,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
              const SizedBox(height: 18),
              NeoRecessedWell(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                borderRadius: 14,
                child: Row(
                  children: [
                    const NeoIconBadge(
                      icon: Icons.verified_user_outlined,
                      color: NeoGlassColors.success,
                      size: 30,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                '局域网免密直连',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: ink,
                                ),
                              ),
                              const SizedBox(width: 6),
                              const NeoGlassBadge(
                                label: '即点即连',
                                color: NeoGlassColors.success,
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '加密与授权将由 NanoPi Hub 统一管理',
                            style: TextStyle(fontSize: 11.5, color: muted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              if (widget.svcStopped)
                NeoGlassButton(
                  label: '启动本地服务',
                  icon: Icons.play_arrow_rounded,
                  compact: true,
                  onPressed: () => start_service(true),
                )
              else if (!_directEnabled)
                NeoGlassButton(
                  label: '开启远程控制',
                  icon: Icons.power_settings_new_rounded,
                  compact: true,
                  onPressed: () => _toggleDirectServer(true),
                )
              else
                NeoGlassButton(
                  label: '复制局域网地址',
                  icon: Icons.copy_rounded,
                  compact: true,
                  onPressed: connectTarget.isEmpty
                      ? null
                      : () => _copyText(connectTarget, '局域网地址'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildQuickControlsCard(BuildContext context) {
    return NeoGlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _buildSwitchRow(
            context: context,
            icon: Icons.desktop_windows_rounded,
            iconColor: NeoGlassColors.accent,
            title: '允许远程控制',
            subtitle: 'TCP $_directPort · 纯本地局域网直连，不走公网',
            value: _directEnabled,
            onChanged: isOptionFixed(kOptionDirectServer)
                ? null
                : _toggleDirectServer,
          ),
          Divider(height: 1, color: NeoGlassColors.glassHairline(context)),
          _buildSwitchRow(
            context: context,
            icon: Icons.radar_rounded,
            iconColor: const Color(0xFF0EA5A4),
            title: '局域网自动发现',
            subtitle: 'UDP $kLanDefaultDiscoveryPort · 手机端自动扫描此电脑',
            value: _lanDiscoveryEnabled,
            onChanged: isOptionFixed(kOptionEnableLanDiscovery)
                ? null
                : _toggleLanDiscovery,
          ),
          Divider(height: 1, color: NeoGlassColors.glassHairline(context)),
          _buildSwitchRow(
            context: context,
            icon: Icons.shield_outlined,
            iconColor: const Color(0xFF5B67F1),
            title: '仅允许局域网设备连入',
            subtitle: '拦截公网 IPv4 / IPv6，仅放行私网与虚拟局域网',
            value: _lanWhitelistEnabled,
            onChanged: isOptionFixed('whitelist') ? null : _toggleLanWhitelist,
          ),
        ],
      ),
    );
  }

  Widget _buildSwitchRow({
    required BuildContext context,
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) {
    final ink = NeoGlassColors.primaryText(context);
    final muted = NeoGlassColors.mutedText(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Row(
        children: [
          NeoIconBadge(icon: icon, color: iconColor, size: 34),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 11.5, color: muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          NeoSwitch(
            value: value,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }

  Widget _buildCompactStrip({
    required BuildContext context,
    required bool isReady,
    required String connectTarget,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = NeoGlassColors.primaryText(context);
    final muted = NeoGlassColors.mutedText(context);
    final statusColor = widget.svcStopped
        ? NeoGlassColors.danger
        : (isReady ? NeoGlassColors.success : NeoGlassColors.warning);
    final statusTail = widget.svcStopped
        ? '· 被控服务已停止 · 点击右侧启动'
        : (isReady ? '· 端口 $_directPort · 免密即点即连' : '· 局域网直连已关闭');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        NeoGlassCard(
          borderRadius: 16,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 520;
              final identityBlock = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: statusColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Tooltip(
                        message: connectTarget.isEmpty
                            ? '未检测到局域网 IP'
                            : '点击复制本机地址',
                        child: MouseRegion(
                          cursor: connectTarget.isEmpty
                              ? SystemMouseCursors.basic
                              : SystemMouseCursors.click,
                          child: GestureDetector(
                            onTap: connectTarget.isEmpty
                                ? null
                                : () => _copyText(connectTarget, '局域网地址'),
                            child: Text(
                              _loadingIps
                                  ? '正在检测...'
                                  : (connectTarget.isNotEmpty
                                      ? connectTarget
                                      : '未连接局域网'),
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                fontFamily: 'monospace',
                                letterSpacing: -0.4,
                                color: isReady ? ink : muted,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (connectTarget.isNotEmpty)
                        NeoIconButton(
                          tooltip: '复制局域网地址',
                          icon: Icons.copy_rounded,
                          size: 26,
                          backgroundColor: isDark
                              ? const Color(0xFF1F2532)
                              : NeoGlassColors.wellTop,
                          onPressed: () => _copyText(connectTarget, '局域网地址'),
                        ),
                      const SizedBox(width: 4),
                      NeoIconButton(
                        tooltip: '刷新 IP',
                        icon: Icons.refresh_rounded,
                        size: 26,
                        backgroundColor: isDark
                            ? const Color(0xFF1F2532)
                            : NeoGlassColors.wellTop,
                        onPressed: _refreshAddresses,
                      ),
                      if (widget.svcStopped) ...[
                        const SizedBox(width: 8),
                        NeoGlassButton(
                          label: '启动服务',
                          compact: true,
                          onPressed: () => start_service(true),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      _buildRenameableHostNameChip(context, compact: true),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          statusTail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: muted),
                        ),
                      ),
                      if (_addresses.length > 1) ...[
                        const SizedBox(width: 8),
                        ..._addresses.skip(1).take(2).map((item) {
                          final addr = LanHostNetworkHelper.formatConnectTarget(
                              item.ip, _directPort);
                          return Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: Tooltip(
                              message: '点击复制备用 IP (${item.interfaceName})',
                              child: InkWell(
                                borderRadius: BorderRadius.circular(6),
                                onTap: () => _copyText(addr, '备用 IP'),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 1.5),
                                  decoration: BoxDecoration(
                                    color: isDark
                                        ? const Color(0xFF1F2532)
                                        : NeoGlassColors.wellTop,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    addr,
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontFamily: 'monospace',
                                      color: muted,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        }),
                      ],
                    ],
                  ),
                ],
              );

              final togglePills = Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _buildCompactTogglePill(
                    context: context,
                    label: '远程控制',
                    tooltip: 'TCP $_directPort · 允许局域网设备远程控制此电脑',
                    activeColor: NeoGlassColors.accent,
                    value: _directEnabled,
                    onChanged: isOptionFixed(kOptionDirectServer)
                        ? null
                        : _toggleDirectServer,
                  ),
                  _buildCompactTogglePill(
                    context: context,
                    label: '自动发现',
                    tooltip: 'UDP $kLanDefaultDiscoveryPort · 允许手机与其他电脑自动发现本机',
                    activeColor: const Color(0xFF0EA5A4),
                    value: _lanDiscoveryEnabled,
                    onChanged: isOptionFixed(kOptionEnableLanDiscovery)
                        ? null
                        : _toggleLanDiscovery,
                  ),
                  _buildCompactTogglePill(
                    context: context,
                    label: '仅局域网',
                    tooltip: '拦截公网 IPv4/IPv6，仅放行私网与虚拟局域网',
                    activeColor: const Color(0xFF5B67F1),
                    value: _lanWhitelistEnabled,
                    onChanged:
                        isOptionFixed('whitelist') ? null : _toggleLanWhitelist,
                  ),
                ],
              );

              if (narrow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    identityBlock,
                    const SizedBox(height: 8),
                    togglePills,
                  ],
                );
              }

              return Row(
                children: [
                  Expanded(child: identityBlock),
                  const SizedBox(width: 10),
                  togglePills,
                ],
              );
            },
          ),
        ),
        if (widget.helpCard != null) ...[
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: widget.helpCard!,
          ),
        ],
      ],
    );
  }

  Widget _buildCompactTogglePill({
    required BuildContext context,
    required String label,
    required String tooltip,
    required Color activeColor,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final disabled = onChanged == null;
    final bg = value
        ? activeColor.withOpacity(isDark ? 0.22 : 0.11)
        : (isDark ? const Color(0xFF1F2532) : NeoGlassColors.wellTop);
    final fg = value ? activeColor : NeoGlassColors.mutedText(context);

    return Tooltip(
      message: tooltip,
      child: MouseRegion(
        cursor: disabled ? SystemMouseCursors.basic : SystemMouseCursors.click,
        child: NeoPressScale(
          enabled: !disabled,
          pressedScale: 0.95,
          child: Opacity(
            opacity: disabled ? 0.45 : 1.0,
            child: Material(
              color: bg,
              borderRadius: BorderRadius.circular(10),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: disabled ? null : () => onChanged(!value),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: fg,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: fg,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFooter(BuildContext context) {
    final muted = NeoGlassColors.mutedText(context);
    return Row(
      children: [
        NeoGlassButton(
          label: '退出',
          icon: Icons.power_settings_new_rounded,
          primary: false,
          danger: true,
          compact: true,
          onPressed: widget.onQuit,
        ),
        const Spacer(),
        Text(
          'v$version · 纯局域网',
          style: TextStyle(
            fontSize: 11.5,
            fontFamily: 'monospace',
            color: muted,
          ),
        ),
      ],
    );
  }
}
