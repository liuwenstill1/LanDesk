import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

Future<void> showHostSetupGuideSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => const _HostSetupGuideSheet(),
  );
}

class _HostSetupGuideSheet extends StatelessWidget {
  const _HostSetupGuideSheet();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      minChildSize: 0.55,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scrollController) {
        return DefaultTabController(
          length: 2,
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: theme.dividerColor.withOpacity(0.5),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 6),
                child: Row(
                  children: [
                    Icon(
                      Icons.menu_book_rounded,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'NeoDesk 电脑端连接指引',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            '安装 NeoDesk 电脑端即开箱支持局域网直连，也兼容官方 RustDesk 1.5.5',
                            style: TextStyle(fontSize: 12, color: Colors.grey),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Container(
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.white.withOpacity(0.06)
                        : Colors.black.withOpacity(0.05),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const TabBar(
                    indicatorSize: TabBarIndicatorSize.tab,
                    dividerColor: Colors.transparent,
                    tabs: [
                      Tab(
                        icon: Icon(Icons.desktop_windows_rounded, size: 18),
                        text: 'Windows 10 / 11',
                      ),
                      Tab(
                        icon: Icon(Icons.laptop_mac_rounded, size: 18),
                        text: 'macOS',
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: TabBarView(
                  children: [
                    _GuideTabBody(
                      scrollController: scrollController,
                      isMac: false,
                    ),
                    _GuideTabBody(
                      scrollController: scrollController,
                      isMac: true,
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _GuideTabBody extends StatelessWidget {
  final ScrollController scrollController;
  final bool isMac;

  const _GuideTabBody({
    required this.scrollController,
    required this.isMac,
  });

  void _copyDownloadUrl(BuildContext context) {
    Clipboard.setData(const ClipboardData(text: 'https://rustdesk.com/download'));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('已复制官网下载链接：https://rustdesk.com/download'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final cardBg = isDark
        ? Colors.white.withOpacity(0.05)
        : Colors.grey.withOpacity(0.08);

    return ListView(
      controller: scrollController,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        _StepCard(
          step: '1',
          title: isMac
              ? '安装官方 RustDesk 并授予系统权限'
              : '在电脑安装官方 RustDesk 1.5.5',
          backgroundColor: cardBg,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '在需要被控制的电脑上安装官方原版 RustDesk（推荐 1.5.5），确保电脑端软件处于打开或后台服务运行状态。',
                style: TextStyle(fontSize: 13.5, height: 1.45),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () => _copyDownloadUrl(context),
                icon: const Icon(Icons.copy_rounded, size: 16),
                label: const Text('复制官网下载地址 (rustdesk.com/download)'),
              ),
              if (isMac) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.amber.withOpacity(isDark ? 0.16 : 0.14),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.amber.withOpacity(0.45)),
                  ),
                  child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.security_rounded, color: Colors.amber, size: 18),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'macOS 必看：打开「系统设置 → 隐私与安全性」，必须为 RustDesk 同时开启【屏幕录制】和【辅助功能】权限，否则只能看不能点！',
                          style: TextStyle(fontSize: 12.5, height: 1.4),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        _StepCard(
          step: '2',
          title: '开启「允许直接 IP 访问」与「局域网发现」',
          backgroundColor: cardBg,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isMac
                    ? '打开电脑端 RustDesk → 点击右上角/左侧【设置】→【安全】→ 在安全开关区域：'
                    : '打开电脑端 RustDesk → 点击右上角【设置】→【安全】→ 先点击顶部「解锁安全设置」→ 找到：',
                style: const TextStyle(fontSize: 13.5, height: 1.45),
              ),
              const SizedBox(height: 8),
              const _BulletLine('勾选【允许直接 IP 访问】（默认端口 21118，开启后手机可免服务器秒连）'),
              const _BulletLine('确认不要勾选【拒绝局域网发现】（这样手机才能自动扫到这台电脑）'),
              if (!isMac)
                const _BulletLine('建议顺手在常规设置里开启「安装服务 / 开机自启」，这样连锁屏界面和管理员弹窗都能控制'),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _StepCard(
          step: '3',
          title: '设置固定密码，手机首次勾选记住密码',
          backgroundColor: cardBg,
          body: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _BulletLine('在电脑端【设置 → 安全 → 密码】中设置一个「固定密码」'),
              _BulletLine('确保手机和电脑连在同一个路由器 Wi-Fi（或同一局域网网段）下'),
              _BulletLine('回到手机端下拉刷新，看到绿点「可直连」后点击卡片，首次输入密码并勾选「记住密码」，以后就能一键秒连！'),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: theme.colorScheme.primaryContainer.withOpacity(isDark ? 0.25 : 0.45),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.help_outline_rounded,
                      size: 18, color: theme.colorScheme.primary),
                  const SizedBox(width: 6),
                  const Text(
                    '扫不到或连不上？快速排查',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const _BulletLine('手机连的是路由器主 Wi-Fi 还是访客 Wi-Fi？（访客网络通常会隔离局域网设备，请切到同网段 Wi-Fi）'),
              if (!isMac)
                const _BulletLine('Windows 防火墙：首次弹窗请允许 RustDesk 访问「专用网络」，或将当前 Wi-Fi 在 Windows 设置里改为「专用网络」'),
              const _BulletLine('部分企业路由器会拦截局域网广播（UDP 21119）：可点击首页「深度扫描网段」直接探测 21118 端口，或点右上角「+」手动输入电脑 IP'),
            ],
          ),
        ),
      ],
    );
  }
}

class _StepCard extends StatelessWidget {
  final String step;
  final String title;
  final Widget body;
  final Color backgroundColor;

  const _StepCard({
    required this.step,
    required this.title,
    required this.body,
    required this.backgroundColor,
  });

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 13,
                backgroundColor: primary,
                child: Text(
                  step,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          body,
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
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('• ', style: TextStyle(fontWeight: FontWeight.bold)),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 13, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }
}
