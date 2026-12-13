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

class _LanDesktopHostPanelState extends State<LanDesktopHostPanel> {
  List<LanLocalAddress> _addresses = const [];
  bool _loadingIps = true;
  bool _directEnabled = true;
  bool _lanDiscoveryEnabled = true;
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
        port != _directPort ||
        permSet != _permanentPasswordSet;
    if (changed) {
      setState(() {
        _directEnabled = directEnabled;
        _lanDiscoveryEnabled = lanDiscovery;
        _directPort = port;
        _permanentPasswordSet = permSet;
      });
      widget.onLayoutChanged?.call();
    }
  }

  Future<void> _refreshAddresses() async {
    final list = await LanHostNetworkHelper.detectLocalIpv4s();
    if (!mounted) return;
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

  @override
  Widget build(BuildContext context) {
    final isReady = !widget.svcStopped && _directEnabled;
    final primaryIp = _addresses.isNotEmpty ? _addresses.first.ip : '';
    final connectTarget =
        LanHostNetworkHelper.formatConnectTarget(primaryIp, _directPort);

    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeader(context),
          const SizedBox(height: 14),
          _buildNetworkCard(
            context: context,
            isReady: isReady,
            connectTarget: connectTarget,
          ),
          const SizedBox(height: 12),
          _buildPasswordCard(context),
          const SizedBox(height: 12),
          _buildQuickControlsCard(context),
          if (widget.helpCard != null) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: widget.helpCard!,
            ),
          ],
          const SizedBox(height: 14),
          _buildFooter(context),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final ink = NeoGlassColors.primaryText(context);
    final subtle = NeoGlassColors.secondaryText(context);
    return Row(
      children: [
        const NeoAppIcon(size: 40),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'NeoDesk',
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      color: ink,
                      letterSpacing: -0.2,
                    ),
                  ),
                  const SizedBox(width: 8),
                  const NeoGlassBadge(
                    label: '仅局域网',
                    color: NeoGlassColors.accent,
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                '轻盈局域网被控主机',
                style: TextStyle(fontSize: 12, color: subtle),
              ),
            ],
          ),
        ),
        _GlassIconBtn(
          tooltip: '设置',
          icon: Icons.settings_outlined,
          onTap: widget.onOpenSettings,
        ),
      ],
    );
  }

  Widget _buildNetworkCard({
    required BuildContext context,
    required bool isReady,
    required String connectTarget,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = NeoGlassColors.primaryText(context);
    final subtle = NeoGlassColors.secondaryText(context);
    final statusColor = widget.svcStopped
        ? NeoGlassColors.danger
        : (isReady ? NeoGlassColors.success : NeoGlassColors.warning);
    final statusLabel = widget.svcStopped
        ? '被控服务已停止'
        : (isReady ? '局域网直连就绪 · $_directPort' : '局域网直连已关闭');

    return NeoGlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              NeoGlassBadge(
                label: statusLabel,
                color: statusColor,
                showDot: true,
              ),
              const Spacer(),
              if (widget.svcStopped)
                NeoGlassButton(
                  label: '启动',
                  compact: true,
                  onPressed: () => start_service(true),
                )
              else if (!_directEnabled)
                NeoGlassButton(
                  label: '开启',
                  compact: true,
                  onPressed: () => _toggleDirectServer(true),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(Icons.laptop_mac_rounded, size: 15, color: subtle),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _hostname,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: subtle,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: isDark
                  ? Colors.white.withOpacity(0.06)
                  : NeoGlassColors.accent.withOpacity(0.07),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isDark
                    ? Colors.white.withOpacity(0.08)
                    : NeoGlassColors.accent.withOpacity(0.14),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '本机局域网 IP',
                        style: TextStyle(fontSize: 11, color: subtle),
                      ),
                      const SizedBox(height: 2),
                      SelectableText(
                        _loadingIps
                            ? '正在检测...'
                            : (connectTarget.isNotEmpty
                                ? connectTarget
                                : '未连接局域网'),
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          fontFamily: 'monospace',
                          color: ink,
                          letterSpacing: 0.3,
                        ),
                      ),
                    ],
                  ),
                ),
                _GlassIconBtn(
                  tooltip: '复制地址',
                  icon: Icons.copy_rounded,
                  size: 32,
                  iconSize: 16,
                  onTap: connectTarget.isEmpty
                      ? null
                      : () => _copyText(connectTarget, '局域网地址'),
                ),
                const SizedBox(width: 6),
                _GlassIconBtn(
                  tooltip: '刷新 IP',
                  icon: Icons.refresh_rounded,
                  size: 32,
                  iconSize: 16,
                  onTap: _refreshAddresses,
                ),
              ],
            ),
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
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => _copyText(addr, '备用 IP'),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withOpacity(0.07)
                          : Colors.white.withOpacity(0.75),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: NeoGlassColors.glassHairline(context),
                      ),
                    ),
                    child: Text(
                      addr,
                      style: TextStyle(
                        fontSize: 11,
                        fontFamily: 'monospace',
                        color: subtle,
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPasswordCard(BuildContext context) {
    final ink = NeoGlassColors.primaryText(context);
    final subtle = NeoGlassColors.secondaryText(context);

    return Consumer<ServerModel>(
      builder: (context, model, _) {
        final showOneTime = model.approveMode != 'click' &&
            model.verificationMethod != kUsePermanentPassword;
        final oneTimeText = model.serverPasswd.text.trim();

        return NeoGlassCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: NeoGlassColors.accent.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(
                      Icons.key_rounded,
                      size: 16,
                      color: NeoGlassColors.accent,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '连接密码',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: ink,
                      ),
                    ),
                  ),
                  NeoGlassButton(
                    label: _permanentPasswordSet ? '修改密码' : '设置固定密码',
                    compact: true,
                    primary: !_permanentPasswordSet,
                    onPressed: () {
                      setPasswordDialog(notEmptyCallback: _syncOptions);
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Icon(
                    _permanentPasswordSet
                        ? Icons.verified_rounded
                        : Icons.info_outline_rounded,
                    size: 15,
                    color: _permanentPasswordSet
                        ? NeoGlassColors.success
                        : NeoGlassColors.warning,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _permanentPasswordSet
                          ? '已设置固定密码，手机端可随时直连'
                          : '设置固定密码后，手机无需电脑端确认即可直连',
                      style: TextStyle(fontSize: 12, color: subtle),
                    ),
                  ),
                ],
              ),
              if (showOneTime && oneTimeText.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Divider(
                    height: 1,
                    color: NeoGlassColors.glassHairline(context),
                  ),
                ),
                Row(
                  children: [
                    Text(
                      '临时密码',
                      style: TextStyle(fontSize: 12, color: subtle),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SelectableText(
                        oneTimeText,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          fontFamily: 'monospace',
                          color: ink,
                          letterSpacing: 1.0,
                        ),
                      ),
                    ),
                    _GlassIconBtn(
                      tooltip: '复制临时密码',
                      icon: Icons.copy_rounded,
                      size: 30,
                      iconSize: 15,
                      onTap: () => _copyText(oneTimeText, '临时密码'),
                    ),
                    const SizedBox(width: 4),
                    _GlassIconBtn(
                      tooltip: '刷新临时密码',
                      icon: Icons.refresh_rounded,
                      size: 30,
                      iconSize: 15,
                      onTap: () => bind.mainUpdateTemporaryPassword(),
                    ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildQuickControlsCard(BuildContext context) {
    return NeoGlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        children: [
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
            title: '局域网 IP 直连',
            subtitle: 'TCP $_directPort · 纯本地局域网直连，不走公网',
            value: _directEnabled,
            onChanged: isOptionFixed(kOptionDirectServer)
                ? null
                : _toggleDirectServer,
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
    final subtle = NeoGlassColors.secondaryText(context);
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
                  style: TextStyle(fontSize: 11.5, color: subtle),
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
    return Row(
      children: [
        Expanded(
          child: NeoGlassButton(
            label: '更多设置',
            icon: Icons.tune_rounded,
            primary: false,
            onPressed: widget.onOpenSettings,
          ),
        ),
        const SizedBox(width: 10),
        NeoGlassButton(
          label: '退出',
          icon: Icons.power_settings_new_rounded,
          primary: false,
          onPressed: widget.onQuit,
        ),
      ],
    );
  }
}

class _GlassIconBtn extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final VoidCallback? onTap;
  final double size;
  final double iconSize;

  const _GlassIconBtn({
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.size = 36,
    this.iconSize = 18,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: isDark
            ? Colors.white.withOpacity(0.08)
            : Colors.white.withOpacity(0.8),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: NeoGlassColors.glassHairline(context)),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(
              icon,
              size: iconSize,
              color: onTap == null
                  ? NeoGlassColors.mutedText(context)
                  : NeoGlassColors.primaryText(context),
            ),
          ),
        ),
      ),
    );
  }
}
