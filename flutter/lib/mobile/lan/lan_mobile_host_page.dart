import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/neo_glass_theme.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/lan/lan_desktop_host_panel.dart';
import 'package:flutter_hbb/mobile/pages/home_page.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:provider/provider.dart';

/// HyperOS v9 Android host ("本机被控") page.
/// Reuses RustDesk's native Android MediaProjection + Accessibility service
/// via [ServerModel] with NeoDesk's LAN-only passwordless UX.
class LanMobileHostPage extends StatefulWidget implements PageShape {
  @override
  final String title = '本机被控';

  @override
  final Widget icon = const Icon(Icons.smartphone_rounded);

  @override
  final List<Widget> appBarActions = const [];

  LanMobileHostPage({Key? key}) : super(key: key);

  @override
  State<LanMobileHostPage> createState() => _LanMobileHostPageState();
}

class _LanMobileHostPageState extends State<LanMobileHostPage>
    with WidgetsBindingObserver {
  List<LanLocalAddress> _addresses = const [];
  bool _loadingIps = true;
  bool _directEnabled = true;
  bool _lanDiscoveryEnabled = true;
  int _directPort = kLanDefaultDirectPort;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _syncState();
    _refreshAddresses();
    gFFI.invokeMethod('check_service');
    gFFI.serverModel.checkAndroidPermission();
    _pollTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      _syncState();
      _refreshAddresses();
      gFFI.serverModel.checkAndroidPermission();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      gFFI.invokeMethod('check_service');
      gFFI.serverModel.checkAndroidPermission();
      _refreshAddresses();
    }
  }

  void _syncState() {
    final direct = mainGetBoolOptionSync(kOptionDirectServer);
    final discovery = mainGetBoolOptionSync(kOptionEnableLanDiscovery);
    final port = LanHostNetworkHelper.parseDirectPort(
      bind.mainGetOptionSync(key: kOptionDirectAccessPort),
    );
    if (!mounted) return;
    if (direct != _directEnabled ||
        discovery != _lanDiscoveryEnabled ||
        port != _directPort) {
      setState(() {
        _directEnabled = direct;
        _lanDiscoveryEnabled = discovery;
        _directPort = port;
      });
    }
  }

  Future<void> _refreshAddresses() async {
    final list = await LanHostNetworkHelper.detectLocalIpv4s();
    if (!mounted) return;
    setState(() {
      _addresses = list;
      _loadingIps = false;
    });
  }

  void _copyAddress(String target) {
    if (target.isEmpty) return;
    Clipboard.setData(ClipboardData(text: target));
    showToast('已复制局域网地址: $target');
  }

  Future<void> _toggleDirectServer(bool value) async {
    await mainSetBoolOption(kOptionDirectServer, value);
    if (!mounted) return;
    setState(() => _directEnabled = value);
  }

  Future<void> _toggleLanDiscovery(bool value) async {
    await mainSetBoolOption(kOptionEnableLanDiscovery, value);
    if (!mounted) return;
    setState(() => _lanDiscoveryEnabled = value);
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: gFFI.serverModel,
      child: Consumer<ServerModel>(
        builder: (context, serverModel, _) {
          final isRunning = serverModel.isStart;
          final isReady = isRunning && _directEnabled;
          final primaryIp = _addresses.isNotEmpty ? _addresses.first.ip : '';
          final connectTarget =
              LanHostNetworkHelper.formatConnectTarget(primaryIp, _directPort);

          return RefreshIndicator(
            onRefresh: () async {
              gFFI.invokeMethod('check_service');
              await gFFI.serverModel.checkAndroidPermission();
              await _refreshAddresses();
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              children: [
                _buildStatusCard(
                  context: context,
                  serverModel: serverModel,
                  isRunning: isRunning,
                  isReady: isReady,
                  connectTarget: connectTarget,
                ),
                if (serverModel.clients.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _buildActiveClientsCard(context, serverModel),
                ],
                const SizedBox(height: 12),
                _buildPermissionsCard(context, serverModel),
                const SizedBox(height: 12),
                _buildLanOptionsCard(context),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildStatusCard({
    required BuildContext context,
    required ServerModel serverModel,
    required bool isRunning,
    required bool isReady,
    required String connectTarget,
  }) {
    final ink = NeoGlassColors.primaryText(context);
    final subtle = NeoGlassColors.secondaryText(context);
    final muted = NeoGlassColors.mutedText(context);
    final statusColor = isReady
        ? NeoGlassColors.success
        : (isRunning ? NeoGlassColors.warning : muted);
    final statusText = isReady
        ? '可以被连接'
        : (isRunning ? '局域网直连已关闭' : '被控服务未开启');

    return NeoGlassCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              NeoGlassBadge(
                label: statusText,
                color: statusColor,
                showDot: true,
              ),
              const Spacer(),
              const NeoGlassBadge(
                label: '即点即连',
                color: NeoGlassColors.success,
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text('本机局域网地址', style: TextStyle(fontSize: 12, color: muted)),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  _loadingIps
                      ? '正在检测...'
                      : (connectTarget.isNotEmpty ? connectTarget : '未连接 Wi-Fi'),
                  style: TextStyle(
                    fontSize: 26,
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
                backgroundColor: Theme.of(context).brightness == Brightness.dark
                    ? const Color(0xFF1F2532)
                    : NeoGlassColors.wellTop,
                onPressed: _refreshAddresses,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '端口 $_directPort · 局域网免密直连（授权由 NanoPi Hub 统一管理）',
            style: TextStyle(fontSize: 12, color: subtle),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              if (!isRunning)
                NeoGlassButton(
                  label: '开启被控服务',
                  icon: Icons.play_arrow_rounded,
                  compact: true,
                  onPressed: serverModel.toggleService,
                )
              else ...[
                NeoGlassButton(
                  label: '复制局域网地址',
                  icon: Icons.copy_rounded,
                  compact: true,
                  onPressed: connectTarget.isEmpty
                      ? null
                      : () => _copyAddress(connectTarget),
                ),
                NeoGlassButton(
                  label: '停止服务',
                  icon: Icons.stop_rounded,
                  primary: false,
                  danger: true,
                  compact: true,
                  onPressed: serverModel.toggleService,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildActiveClientsCard(
    BuildContext context,
    ServerModel serverModel,
  ) {
    final ink = NeoGlassColors.primaryText(context);
    final muted = NeoGlassColors.mutedText(context);
    return NeoGlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '当前已连接 (${serverModel.clients.length})',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: muted,
            ),
          ),
          const SizedBox(height: 8),
          ...serverModel.clients.map((client) {
            final title = client.name.isNotEmpty ? client.name : client.peerId;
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
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: ink,
                          ),
                        ),
                        Text(
                          client.isFileTransfer ? '文件传输会话' : '远程屏幕控制中',
                          style: TextStyle(fontSize: 12, color: muted),
                        ),
                      ],
                    ),
                  ),
                  NeoGlassButton(
                    label: '断开',
                    primary: false,
                    danger: true,
                    compact: true,
                    onPressed: () {
                      bind.cmCloseConnection(connId: client.id);
                      gFFI.invokeMethod('cancel_notification', client.id);
                    },
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildPermissionsCard(
    BuildContext context,
    ServerModel serverModel,
  ) {
    final hasAudioPermission = androidVersion >= 30;
    return NeoGlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildSwitchRow(
            context: context,
            icon: Icons.screen_share_rounded,
            iconColor: NeoGlassColors.accent,
            title: '屏幕画面共享',
            subtitle: '授权系统录屏后，电脑或其他手机可查看本机画面',
            value: serverModel.mediaOk,
            onChanged: (_) => serverModel.toggleService(),
          ),
          Divider(height: 1, color: NeoGlassColors.glassHairline(context)),
          _buildSwitchRow(
            context: context,
            icon: Icons.touch_app_rounded,
            iconColor: const Color(0xFF6366F1),
            title: '远程触控输入',
            subtitle: '开启无障碍服务以允许远端点击、滑动与输入',
            value: serverModel.inputOk,
            onChanged: (_) => serverModel.toggleInput(),
          ),
          Divider(height: 1, color: NeoGlassColors.glassHairline(context)),
          _buildSwitchRow(
            context: context,
            icon: Icons.folder_open_rounded,
            iconColor: const Color(0xFFF59E0B),
            title: '文件传输',
            subtitle: '允许局域网设备与本机互传文件',
            value: serverModel.fileOk,
            onChanged: (_) => serverModel.toggleFile(),
          ),
          if (hasAudioPermission) ...[
            Divider(height: 1, color: NeoGlassColors.glassHairline(context)),
            _buildSwitchRow(
              context: context,
              icon: Icons.graphic_eq_rounded,
              iconColor: const Color(0xFF10B981),
              title: '音频采集',
              subtitle: '将手机系统声音同步到主控端',
              value: serverModel.audioOk,
              onChanged: (_) => serverModel.toggleAudio(),
            ),
          ],
          Divider(height: 1, color: NeoGlassColors.glassHairline(context)),
          _buildSwitchRow(
            context: context,
            icon: Icons.content_paste_rounded,
            iconColor: const Color(0xFF0EA5A4),
            title: '剪贴板同步',
            subtitle: '在手机与主控端之间同步复制内容',
            value: serverModel.clipboardOk,
            onChanged: (_) => serverModel.toggleClipboard(),
          ),
        ],
      ),
    );
  }

  Widget _buildLanOptionsCard(BuildContext context) {
    return NeoGlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        children: [
          _buildSwitchRow(
            context: context,
            icon: Icons.wifi_tethering_rounded,
            iconColor: NeoGlassColors.accent,
            title: '允许局域网直连',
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
            subtitle: 'UDP $kLanDefaultDiscoveryPort · 让局域网内其他设备自动扫描到本机',
            value: _lanDiscoveryEnabled,
            onChanged: isOptionFixed(kOptionEnableLanDiscovery)
                ? null
                : _toggleLanDiscovery,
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
      padding: const EdgeInsets.symmetric(vertical: 10),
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
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 12, color: muted),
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
}
