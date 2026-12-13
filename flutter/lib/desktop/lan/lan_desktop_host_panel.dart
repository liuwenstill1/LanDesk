import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/desktop_home_page.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:provider/provider.dart';

const int kLanDefaultDirectPort = 21118;
const int kLanDefaultDiscoveryPort = 21119;
const double kLanDesktopPanelWidth = 360.0;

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

/// Minimal, LAN-only desktop host dashboard shown on Windows / macOS.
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
      permSet = (await bind.mainGetCommon(key: 'permanent-password-set')) ==
          'true';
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
    showToast('已复制 $label: $text');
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
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final cardColor = isDark ? const Color(0xFF23272F) : Colors.white;
    final borderColor = isDark
        ? Colors.white.withOpacity(0.08)
        : Colors.black.withOpacity(0.08);
    final subtleText = theme.textTheme.bodySmall?.color?.withOpacity(0.75);

    final isReady = !widget.svcStopped && _directEnabled;
    final primaryIp = _addresses.isNotEmpty ? _addresses.first.ip : '';
    final connectTarget =
        LanHostNetworkHelper.formatConnectTarget(primaryIp, _directPort);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeader(context, isDark),
          const SizedBox(height: 12),
          _buildNetworkCard(
            context: context,
            cardColor: cardColor,
            borderColor: borderColor,
            subtleText: subtleText,
            isReady: isReady,
            primaryIp: primaryIp,
            connectTarget: connectTarget,
          ),
          const SizedBox(height: 10),
          _buildPasswordCard(
            context: context,
            cardColor: cardColor,
            borderColor: borderColor,
            subtleText: subtleText,
          ),
          const SizedBox(height: 10),
          _buildQuickControlsCard(
            context: context,
            cardColor: cardColor,
            borderColor: borderColor,
            subtleText: subtleText,
          ),
          if (widget.helpCard != null) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: widget.helpCard!,
            ),
          ],
          const SizedBox(height: 12),
          _buildFooter(context),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context, bool isDark) {
    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: MyTheme.accent.withOpacity(isDark ? 0.22 : 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: const Icon(
            Icons.lan_rounded,
            color: MyTheme.accent,
            size: 20,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text(
                    'LanDesk',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.2,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFF10B981).withOpacity(0.14),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Text(
                      '仅局域网',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF059669),
                      ),
                    ),
                  ),
                ],
              ),
              Text(
                '局域网被控主机 · 手机端可直接发现连接',
                style: TextStyle(
                  fontSize: 11.5,
                  color: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.color
                      ?.withOpacity(0.7),
                ),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: '设置',
          onPressed: widget.onOpenSettings,
          icon: const Icon(Icons.settings_outlined, size: 20),
          visualDensity: VisualDensity.compact,
        ),
      ],
    );
  }

  Widget _buildNetworkCard({
    required BuildContext context,
    required Color cardColor,
    required Color borderColor,
    required Color? subtleText,
    required bool isReady,
    required String primaryIp,
    required String connectTarget,
  }) {
    final statusColor = widget.svcStopped
        ? const Color(0xFFEF4444)
        : (isReady ? const Color(0xFF10B981) : const Color(0xFFF59E0B));
    final statusLabel = widget.svcStopped
        ? '被控服务已停止'
        : (isReady
            ? '局域网直连运行中 · 端口 $_directPort'
            : '局域网直连已关闭');

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: statusColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  statusLabel,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: statusColor,
                  ),
                ),
              ),
              if (widget.svcStopped)
                TextButton(
                  onPressed: () => start_service(true),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 26),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('启动', style: TextStyle(fontSize: 12)),
                )
              else if (!_directEnabled)
                TextButton(
                  onPressed: () => _toggleDirectServer(true),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 26),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('立即开启', style: TextStyle(fontSize: 12)),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(Icons.computer_rounded, size: 15, color: subtleText),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '设备名: $_hostname',
                  style: TextStyle(fontSize: 12.5, color: subtleText),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: MyTheme.accent.withOpacity(0.08),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '本机局域网直连地址',
                        style: TextStyle(fontSize: 11, color: subtleText),
                      ),
                      const SizedBox(height: 2),
                      SelectableText(
                        _loadingIps
                            ? '正在检测局域网 IP...'
                            : (connectTarget.isNotEmpty
                                ? connectTarget
                                : '未检测到局域网 IP'),
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: '复制地址',
                  onPressed: connectTarget.isEmpty
                      ? null
                      : () => _copyText(connectTarget, '局域网地址'),
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  visualDensity: VisualDensity.compact,
                ),
                IconButton(
                  tooltip: '刷新 IP',
                  onPressed: _refreshAddresses,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),
          if (_addresses.length > 1) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: _addresses.skip(1).take(3).map((item) {
                final addr = LanHostNetworkHelper.formatConnectTarget(
                    item.ip, _directPort);
                return ActionChip(
                  label: Text(
                    addr,
                    style: const TextStyle(
                      fontSize: 11,
                      fontFamily: 'monospace',
                    ),
                  ),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onPressed: () => _copyText(addr, '备用 IP'),
                );
              }).toList(),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPasswordCard({
    required BuildContext context,
    required Color cardColor,
    required Color borderColor,
    required Color? subtleText,
  }) {
    return Consumer<ServerModel>(
      builder: (context, model, _) {
        final showOneTime = model.approveMode != 'click' &&
            model.verificationMethod != kUsePermanentPassword;
        final oneTimeText = model.serverPasswd.text.trim();

        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: cardColor,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: borderColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.lock_outline_rounded,
                      size: 16, color: MyTheme.accent),
                  const SizedBox(width: 6),
                  const Expanded(
                    child: Text(
                      '连接密码',
                      style:
                          TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      setPasswordDialog(notEmptyCallback: () {
                        _syncOptions();
                      });
                    },
                    icon: const Icon(Icons.key_rounded, size: 15),
                    label: Text(
                      _permanentPasswordSet ? '修改固定密码' : '设置固定密码',
                      style: const TextStyle(fontSize: 12),
                    ),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 28),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Icon(
                    _permanentPasswordSet
                        ? Icons.check_circle_rounded
                        : Icons.info_outline_rounded,
                    size: 15,
                    color: _permanentPasswordSet
                        ? const Color(0xFF10B981)
                        : const Color(0xFFF59E0B),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _permanentPasswordSet
                          ? '已启用固定密码，手机端可随时直连'
                          : '建议设置固定密码，手机免确认一键直连',
                      style: TextStyle(fontSize: 12, color: subtleText),
                    ),
                  ),
                ],
              ),
              if (showOneTime && oneTimeText.isNotEmpty) ...[
                const Divider(height: 16),
                Row(
                  children: [
                    Text(
                      '临时密码',
                      style: TextStyle(fontSize: 12, color: subtleText),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SelectableText(
                        oneTimeText,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '复制临时密码',
                      onPressed: () => _copyText(oneTimeText, '临时密码'),
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      visualDensity: VisualDensity.compact,
                    ),
                    IconButton(
                      tooltip: '刷新临时密码',
                      onPressed: () => bind.mainUpdateTemporaryPassword(),
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      visualDensity: VisualDensity.compact,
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

  Widget _buildQuickControlsCard({
    required BuildContext context,
    required Color cardColor,
    required Color borderColor,
    required Color? subtleText,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        children: [
          _buildSwitchRow(
            title: '允许局域网自动发现',
            subtitle: 'UDP $kLanDefaultDiscoveryPort · 手机端自动扫描此电脑',
            value: _lanDiscoveryEnabled,
            subtleText: subtleText,
            onChanged: isOptionFixed(kOptionEnableLanDiscovery)
                ? null
                : _toggleLanDiscovery,
          ),
          const Divider(height: 1),
          _buildSwitchRow(
            title: '允许局域网 IP 直连',
            subtitle: 'TCP $_directPort · 无需公网或中继服务器',
            value: _directEnabled,
            subtleText: subtleText,
            onChanged: isOptionFixed(kOptionDirectServer)
                ? null
                : _toggleDirectServer,
          ),
        ],
      ),
    );
  }

  Widget _buildSwitchRow({
    required String title,
    required String subtitle,
    required bool value,
    required Color? subtleText,
    required ValueChanged<bool>? onChanged,
  }) {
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
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w500),
                ),
                const SizedBox(height: 1),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 11, color: subtleText),
                ),
              ],
            ),
          ),
          Transform.scale(
            scale: 0.85,
            child: Switch(
              value: value,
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
          child: OutlinedButton.icon(
            onPressed: widget.onOpenSettings,
            icon: const Icon(Icons.tune_rounded, size: 16),
            label: const Text('更多设置'),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 10),
            ),
          ),
        ),
        const SizedBox(width: 10),
        OutlinedButton.icon(
          onPressed: widget.onQuit,
          icon: const Icon(Icons.power_settings_new_rounded, size: 16),
          label: const Text('退出'),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          ),
        ),
      ],
    );
  }
}
