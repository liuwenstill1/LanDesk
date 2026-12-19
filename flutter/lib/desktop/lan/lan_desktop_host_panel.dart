import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/neo_glass_theme.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/desktop_home_page.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:provider/provider.dart';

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
  final VoidCallback onOpenSettings;
  final VoidCallback onQuit;
  final VoidCallback? onLayoutChanged;

  const LanDesktopHostPanel({
    Key? key,
    required this.svcStopped,
    required this.helpCard,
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
  bool _permanentPasswordSet = false;
  int _directPort = kLanDefaultDirectPort;
  String _hostname = '';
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

  Future<void> _syncOptions() async {
    final directEnabled = mainGetBoolOptionSync(kOptionDirectServer);
    final lanDiscovery = mainGetBoolOptionSync(kOptionEnableLanDiscovery);
    final whitelistRaw = bind.mainGetOptionSync(key: 'whitelist').trim();
    final lanWhitelist =
        whitelistRaw.isNotEmpty && whitelistRaw != kLanWhitelistAllowAll;
    final port = LanHostNetworkHelper.parseDirectPort(
      bind.mainGetOptionSync(key: kOptionDirectAccessPort),
    );
    var permSet = _permanentPasswordSet;
    try {
      permSet =
          (await bind.mainGetCommon(key: 'permanent-password-set')) == 'true';
    } catch (_) {}

    if (!mounted) return;
    final changed = directEnabled != _directEnabled ||
        lanDiscovery != _lanDiscoveryEnabled ||
        lanWhitelist != _lanWhitelistEnabled ||
        port != _directPort ||
        permSet != _permanentPasswordSet;
    if (changed) {
      setState(() {
        _directEnabled = directEnabled;
        _lanDiscoveryEnabled = lanDiscovery;
        _lanWhitelistEnabled = lanWhitelist;
        _directPort = port;
        _permanentPasswordSet = permSet;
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

  @override
  Widget build(BuildContext context) {
    final isReady = !widget.svcStopped && _directEnabled;
    final primaryIp = _addresses.isNotEmpty ? _addresses.first.ip : '';
    final connectTarget =
        LanHostNetworkHelper.formatConnectTarget(primaryIp, _directPort);

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 18),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 620;
          final leftCard = _buildV9HostIdentityCard(
            context: context,
            isReady: isReady,
            connectTarget: connectTarget,
          );
          final rightColumn = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildQuickControlsCard(context),
              if (widget.helpCard != null) ...[
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius:
                      BorderRadius.circular(NeoGlassColors.radiusCard),
                  child: widget.helpCard!,
                ),
              ],
            ],
          );

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 11, child: leftCard),
                    const SizedBox(width: 14),
                    Expanded(flex: 9, child: rightColumn),
                  ],
                )
              else ...[
                leftCard,
                const SizedBox(height: 12),
                rightColumn,
              ],
              const SizedBox(height: 14),
              _buildFooter(context),
            ],
          );
        },
      ),
    );
  }

  Widget _buildPasswordDigits(BuildContext context, String text) {
    final chars = text.split('');
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: chars.map((ch) {
        return Container(
          width: 30,
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: NeoGlassColors.wellTop,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            ch,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              fontFamily: 'monospace',
              color: NeoGlassColors.primaryText(context),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildV9HostIdentityCard({
    required BuildContext context,
    required bool isReady,
    required String connectTarget,
  }) {
    final ink = NeoGlassColors.primaryText(context);
    final subtle = NeoGlassColors.secondaryText(context);
    final muted = NeoGlassColors.mutedText(context);
    final statusColor = widget.svcStopped
        ? NeoGlassColors.danger
        : (isReady ? NeoGlassColors.success : NeoGlassColors.warning);
    final statusText = widget.svcStopped
        ? '被控服务已停止'
        : (isReady ? '可以被连接' : '局域网直连已关闭');

    return Consumer<ServerModel>(
      builder: (context, model, _) {
        final showOneTime = model.approveMode != 'click' &&
            model.verificationMethod != kUsePermanentPassword;
        final oneTimeText = model.serverPasswd.text.trim();

        return NeoGlassCard(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                color: statusColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              statusText,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: statusColor,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Text(
                          '本机地址',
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
                    width: 62,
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
                        letterSpacing: -0.4,
                      ),
                    ),
                  ),
                  NeoIconButton(
                    tooltip: '刷新 IP',
                    icon: Icons.refresh_rounded,
                    size: 34,
                    onPressed: _refreshAddresses,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '端口 $_directPort · $_hostname',
                style: TextStyle(fontSize: 12, color: muted),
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
              Row(
                children: [
                  Text(
                    '访问密码',
                    style: TextStyle(fontSize: 12, color: muted),
                  ),
                  const Spacer(),
                  Text(
                    _permanentPasswordSet ? '已设固定密码' : '临时密码',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: _permanentPasswordSet
                          ? NeoGlassColors.success
                          : subtle,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (showOneTime && oneTimeText.isNotEmpty)
                _buildPasswordDigits(context, oneTimeText)
              else
                Text(
                  _permanentPasswordSet
                      ? '已启用固定密码，手机可直接连接'
                      : '点击下方按钮设置固定密码',
                  style: TextStyle(fontSize: 13, color: subtle),
                ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  if (widget.svcStopped)
                    NeoGlassButton(
                      label: '启动本地服务',
                      compact: true,
                      onPressed: () => start_service(true),
                    )
                  else if (!_directEnabled)
                    NeoGlassButton(
                      label: '开启远程控制',
                      compact: true,
                      onPressed: () => _toggleDirectServer(true),
                    )
                  else
                    NeoGlassButton(
                      label: showOneTime && oneTimeText.isNotEmpty
                          ? '复制地址和密码'
                          : '复制局域网地址',
                      icon: Icons.copy_rounded,
                      compact: true,
                      onPressed: connectTarget.isEmpty
                          ? null
                          : () {
                              final clip = showOneTime && oneTimeText.isNotEmpty
                                  ? '$connectTarget  密码: $oneTimeText'
                                  : connectTarget;
                              _copyText(clip, '连接信息');
                            },
                    ),
                  if (showOneTime && oneTimeText.isNotEmpty)
                    NeoGlassButton(
                      label: '换一个密码',
                      icon: Icons.refresh_rounded,
                      primary: false,
                      compact: true,
                      onPressed: () => bind.mainUpdateTemporaryPassword(),
                    ),
                  NeoGlassButton(
                    label: _permanentPasswordSet ? '修改固定密码' : '设固定密码',
                    primary: false,
                    compact: true,
                    onPressed: () {
                      setPasswordDialog(notEmptyCallback: _syncOptions);
                    },
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildQuickControlsCard(BuildContext context) {
    return NeoGlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Column(
        children: [
          _buildSwitchRow(
            context: context,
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
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) {
    final ink = NeoGlassColors.primaryText(context);
    final muted = NeoGlassColors.mutedText(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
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
          Transform.scale(
            scale: 0.86,
            child: Switch(
              value: value,
              activeColor: NeoGlassColors.accent,
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFooter(BuildContext context) {
    final muted = NeoGlassColors.mutedText(context);
    return Row(
      children: [
        NeoGlassButton(
          label: '设置',
          icon: Icons.tune_rounded,
          primary: false,
          compact: true,
          onPressed: widget.onOpenSettings,
        ),
        const SizedBox(width: 8),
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
