import 'package:flutter/material.dart';

import '../../common/neo_glass_theme.dart';

Future<void> showHostSetupGuideSheet(BuildContext context) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => const _HostSetupGuidePage(),
    ),
  );
}

class _HostSetupGuidePage extends StatefulWidget {
  const _HostSetupGuidePage();

  @override
  State<_HostSetupGuidePage> createState() => _HostSetupGuidePageState();
}

class _HostSetupGuidePageState extends State<_HostSetupGuidePage> {
  bool _isMac = false;

  @override
  Widget build(BuildContext context) {
    final ink = NeoGlassColors.primaryText(context);
    final muted = NeoGlassColors.mutedText(context);
    return NeoGlassBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          iconTheme: IconThemeData(color: ink),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
              child: Text(
                '连接指引',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  color: ink,
                  letterSpacing: -0.4,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, 16),
              child: Text(
                '三步让手机在局域网内直连电脑',
                style: TextStyle(fontSize: 13, color: muted),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  NeoTabText(
                    label: 'Windows',
                    selected: !_isMac,
                    onTap: () => setState(() => _isMac = false),
                  ),
                  const SizedBox(width: 22),
                  NeoTabText(
                    label: 'macOS',
                    selected: _isMac,
                    onTap: () => setState(() => _isMac = true),
                  ),
                ],
              ),
            ),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: _GuideSteps(key: ValueKey(_isMac), isMac: _isMac),
            ),
          ],
        ),
      ),
    );
  }
}

class _GuideSteps extends StatelessWidget {
  final bool isMac;

  const _GuideSteps({Key? key, required this.isMac}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _StepCard(
          step: 1,
          title: isMac ? '在 Mac 上安装并打开 NeoDesk' : '在电脑上安装并打开 NeoDesk',
          lines: [
            isMac
                ? '安装 NeoDesk macOS 版后打开，保持应用在后台运行。'
                : '安装 NeoDesk Windows 版后打开，左侧面板显示「等待手机远程控制」即表示就绪。',
            if (!isMac) '如果显示「被控服务已停止」，点击右侧按钮启动服务。',
          ],
          note: isMac
              ? '必看：打开「系统设置 → 隐私与安全性」，为 NeoDesk 同时开启「屏幕录制」和「辅助功能」，否则只能看、不能点。'
              : null,
        ),
        const SizedBox(height: 10),
        const _StepCard(
          step: 2,
          title: '打开电脑端的两个开关',
          lines: [
            '「允许远程控制」：开放 TCP 21118 直连端口。',
            '「局域网自动发现」：让手机自动扫描到这台电脑（UDP 21119）。',
          ],
        ),
        const SizedBox(height: 10),
        const _StepCard(
          step: 3,
          title: '连接同一局域网，即点即连',
          lines: [
            '手机与电脑连接同一个 Wi-Fi，回到首页下拉刷新。',
            '看到绿点后点击设备卡片，免密码直接进入远程桌面。',
            '后续统一加密与授权将由 NanoPi Hub 集中管理。',
          ],
        ),
        const SizedBox(height: 14),
        NeoGlassCard(
          padding: const EdgeInsets.all(14),
          tintColor: isDark
              ? NeoGlassColors.accent.withOpacity(0.12)
              : NeoGlassColors.accentSoft,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.help_outline_rounded,
                      size: 18, color: NeoGlassColors.accentDeep),
                  const SizedBox(width: 6),
                  Text(
                    '扫不到或连不上？',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                      color: NeoGlassColors.primaryText(context),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const _BulletLine('确认手机连的不是「访客 Wi-Fi」，访客网络通常会隔离局域网设备。'),
              if (!isMac)
                const _BulletLine('Windows 防火墙首次弹窗时请允许 NeoDesk 访问「专用网络」，或把当前 Wi-Fi 设为专用网络。'),
              const _BulletLine('部分路由器会拦截局域网广播：可在首页点「深度扫描」，或点右上角「+」手动输入电脑 IP。'),
              const _BulletLine('电脑端用的是官方 RustDesk？在「设置 → 安全」中勾选「允许直接 IP 访问」即可。'),
            ],
          ),
        ),
      ],
    );
  }
}

class _StepCard extends StatelessWidget {
  final int step;
  final String title;
  final List<String> lines;
  final String? note;

  const _StepCard({
    required this.step,
    required this.title,
    required this.lines,
    this.note,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return NeoGlassCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 26,
                height: 26,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: NeoGlassColors.accentSoft,
                ),
                child: Text(
                  '$step',
                  style: const TextStyle(
                    color: NeoGlassColors.accent,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: NeoGlassColors.primaryText(context),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ...lines.map((l) => _BulletLine(l)),
          if (note != null) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: isDark
                    ? NeoGlassColors.warning.withOpacity(0.14)
                    : const Color(0xFFFFF6EA),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: NeoGlassColors.warning.withOpacity(0.35),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.security_rounded,
                      color: NeoGlassColors.warning, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      note!,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.45,
                        color: NeoGlassColors.primaryText(context),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _BulletLine extends StatelessWidget {
  final String text;

  const _BulletLine(this.text);

  @override
  Widget build(BuildContext context) {
    final color = NeoGlassColors.secondaryText(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 7, right: 8),
            child: Container(
              width: 4,
              height: 4,
              decoration: BoxDecoration(
                color: NeoGlassColors.accent.withOpacity(0.7),
                shape: BoxShape.circle,
              ),
            ),
          ),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 13, height: 1.5, color: color),
            ),
          ),
        ],
      ),
    );
  }
}
