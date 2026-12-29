import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common/neo_glass_theme.dart';
import 'package:flutter_hbb/mobile/lan/lan_home_page.dart';
import 'package:flutter_hbb/mobile/lan/lan_mobile_host_page.dart';
import 'package:flutter_hbb/mobile/pages/settings_page.dart';
import 'package:flutter_hbb/web/settings_page.dart';
import '../../common.dart';
import '../../models/platform_model.dart';
import '../../models/state_model.dart';
import 'connection_page.dart';

abstract class PageShape extends Widget {
  final String title = "";
  final Widget icon = Icon(null);
  final List<Widget> appBarActions = [];
}

class HomePage extends StatefulWidget {
  static final homeKey = GlobalKey<HomePageState>();

  HomePage() : super(key: homeKey);

  @override
  HomePageState createState() => HomePageState();
}

class HomePageState extends State<HomePage> {
  var _selectedIndex = 0;
  int get selectedIndex => _selectedIndex;
  final List<PageShape> _pages = [];
  final LanHomeController _lanController = LanHomeController();
  bool get isChatPageCurrentTab => false;

  void refreshPages() {
    setState(() {
      initPages();
    });
  }

  @override
  void initState() {
    super.initState();
    initPages();
  }

  void initPages() {
    _pages.clear();
    _pages.add(LanHomePage(controller: _lanController));
    if (isAndroid && !bind.isOutgoingOnly()) {
      _pages.add(LanMobileHostPage());
    }
    _pages.add(SettingsPage());
    if (_selectedIndex >= _pages.length) {
      _selectedIndex = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentPage = _pages.elementAt(_selectedIndex);
    return WillPopScope(
      onWillPop: () async {
        if (_selectedIndex != 0) {
          setState(() {
            _selectedIndex = 0;
          });
        } else {
          return true;
        }
        return false;
      },
      child: NeoGlassBackground(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: PreferredSize(
            preferredSize: const Size.fromHeight(60),
            child: Container(
              color: Theme.of(context).brightness == Brightness.dark
                  ? NeoGlassColors.darkCanvasTop
                  : NeoGlassColors.canvasTop,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(22, 8, 16, 0),
                  // Fixed height so tabs without action buttons keep the
                  // title at the same position as the device tab.
                  child: SizedBox(
                    height: 48,
                    child: Row(
                    children: [
                      appTitle(currentPage),
                      const Spacer(),
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 180),
                        child: Row(
                          key: ValueKey<int>(_selectedIndex),
                          mainAxisSize: MainAxisSize.min,
                          children: currentPage.appBarActions,
                        ),
                      ),
                    ],
                  ),
                  ),
                ),
              ),
            ),
          ),
          // IndexedStack keeps the device list alive so switching tabs does
          // not reload and rescan the LAN every time.
          body: IndexedStack(
            index: _selectedIndex,
            children: _pages,
          ),
          bottomNavigationBar: _pages.length >= 2
              ? _NeoGlassBottomNav(
                  key: navigationBarKey,
                  pages: _pages,
                  selectedIndex: _selectedIndex,
                  onSelect: (index) {
                    if (_selectedIndex != index) {
                      HapticFeedback.selectionClick();
                      setState(() => _selectedIndex = index);
                    }
                  },
                )
              : null,
        ),
      ),
    );
  }

  Widget appTitle(PageShape currentPage) {
    final text = _selectedIndex == 0 ? '我的电脑' : currentPage.title;
    return Text(
      text,
      style: TextStyle(
        fontSize: 28,
        fontWeight: FontWeight.w700,
        color: NeoGlassColors.primaryText(context),
        letterSpacing: -0.4,
        height: 1.1,
      ),
    );
  }
}

class _NeoGlassBottomNav extends StatelessWidget {
  final List<PageShape> pages;
  final int selectedIndex;
  final ValueChanged<int> onSelect;

  const _NeoGlassBottomNav({
    Key? key,
    required this.pages,
    required this.selectedIndex,
    required this.onSelect,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: isDark
            ? NeoGlassColors.sheetSurface(context)
            : Colors.white.withOpacity(0.98),
        border: Border(
          top: BorderSide(
            color: isDark
                ? Colors.white.withOpacity(0.08)
                : Colors.black.withOpacity(0.07),
            width: 0.5,
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 60,
          child: Row(
            children: List.generate(pages.length, (index) {
              final page = pages[index];
              final active = index == selectedIndex;
              final fg = active
                  ? NeoGlassColors.accent
                  : NeoGlassColors.mutedText(context);
              final label = index == 0 ? '设备' : page.title;
              return Expanded(
                child: Semantics(
                  button: true,
                  selected: active,
                  label: label,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onSelect(index),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          curve: Curves.easeOutCubic,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 3.5),
                          decoration: BoxDecoration(
                            color: active
                                ? (isDark
                                    ? NeoGlassColors.accent.withOpacity(0.20)
                                    : NeoGlassColors.accentSoft)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: IconTheme(
                            data: IconThemeData(size: 21, color: fg),
                            child: page.icon,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          label,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight:
                                active ? FontWeight.w600 : FontWeight.w500,
                            color: fg,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }
}

class WebHomePage extends StatelessWidget {
  final connectionPage =
      ConnectionPage(appBarActions: <Widget>[const WebSettingsPage()]);

  @override
  Widget build(BuildContext context) {
    stateGlobal.isInMainPage = true;
    handleUnilink(context);
    return Scaffold(
      // backgroundColor: MyTheme.grayBg,
      appBar: AppBar(
        centerTitle: true,
        title: Text("${bind.mainGetAppNameSync()} (Preview)"),
        actions: connectionPage.appBarActions,
      ),
      body: connectionPage,
    );
  }

  handleUnilink(BuildContext context) {
    if (webInitialLink.isEmpty) {
      return;
    }
    final link = webInitialLink;
    webInitialLink = '';
    final splitter = ["/#/", "/#", "#/", "#"];
    var fakelink = '';
    for (var s in splitter) {
      if (link.contains(s)) {
        var list = link.split(s);
        if (list.length < 2 || list[1].isEmpty) {
          return;
        }
        list.removeAt(0);
        fakelink = "rustdesk://${list.join(s)}";
        break;
      }
    }
    if (fakelink.isEmpty) {
      return;
    }
    final uri = Uri.tryParse(fakelink);
    if (uri == null) {
      return;
    }
    final args = urlLinkToCmdArgs(uri);
    if (args == null || args.isEmpty) {
      return;
    }
    bool isFileTransfer = false;
    bool isViewCamera = false;
    bool isTerminal = false;
    String? id;
    String? password;
    var loginMethod = '';
    for (int i = 0; i < args.length; i++) {
      switch (args[i]) {
        case '--connect':
        case '--play':
          id = args[i + 1];
          i++;
          break;
        case '--file-transfer':
          isFileTransfer = true;
          id = args[i + 1];
          i++;
          break;
        case '--view-camera':
          isViewCamera = true;
          id = args[i + 1];
          i++;
          break;
        case '--terminal':
          isTerminal = true;
          id = args[i + 1];
          i++;
          break;
        case '--terminal-admin':
          setEnvTerminalAdmin();
          isTerminal = true;
          id = args[i + 1];
          i++;
          break;
        case '--password':
          password = args[i + 1];
          i++;
          break;
        case '--request-approval':
          loginMethod = 'request-approval';
          break;
        default:
          break;
      }
    }
    if (id != null) {
      connect(context, id, 
        isFileTransfer: isFileTransfer, 
        isViewCamera: isViewCamera, 
        isTerminal: isTerminal,
        loginMethod: loginMethod,
        password: password);
    }
  }
}
