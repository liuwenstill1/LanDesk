import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common/neo_glass_theme.dart';
import 'package:flutter_hbb/mobile/lan/lan_home_page.dart';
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
          extendBody: true,
          appBar: PreferredSize(
            preferredSize: const Size.fromHeight(62),
            child: Container(
              decoration: BoxDecoration(
                color: NeoGlassColors.glassSurface(context, opacity: 0.78),
                border: Border(
                  bottom: BorderSide(
                    color: NeoGlassColors.glassHairline(context),
                    width: 0.8,
                  ),
                ),
              ),
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      appTitle(),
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
          // IndexedStack keeps the device list alive so switching tabs does
          // not reload and rescan the LAN every time.
          body: IndexedStack(
            index: _selectedIndex,
            children: _pages,
          ),
          bottomNavigationBar: _pages.length >= 2
              ? SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(40, 6, 40, 12),
                    child: _NeoGlassBottomNav(
                      key: navigationBarKey,
                      pages: _pages,
                      selectedIndex: _selectedIndex,
                      onSelect: (index) {
                        if (_selectedIndex != index) {
                          HapticFeedback.selectionClick();
                          setState(() => _selectedIndex = index);
                        }
                      },
                    ),
                  ),
                )
              : null,
        ),
      ),
    );
  }

  Widget appTitle() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const NeoAppIcon(size: 34),
        const SizedBox(width: 10),
        Text(
          'NeoDesk',
          style: TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w700,
            color: NeoGlassColors.primaryText(context),
            letterSpacing: -0.3,
          ),
        ),
      ],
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
      height: 56,
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: isDark
              ? const [Color(0xFF243048), Color(0xFF1D273B)]
              : [
                  Colors.white.withOpacity(0.95),
                  const Color(0xFFF6F8FD).withOpacity(0.92),
                ],
        ),
        border: Border.all(
          color: isDark
              ? Colors.white.withOpacity(0.10)
              : const Color(0xFF8295C6).withOpacity(0.16),
          width: 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.black.withOpacity(0.32)
                : NeoGlassColors.shadowTint.withOpacity(0.16),
            blurRadius: 20,
            spreadRadius: -4,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: List.generate(pages.length, (index) {
          final page = pages[index];
          final active = index == selectedIndex;
          final activeFg = isDark
              ? const Color(0xFFDDE6FF)
              : NeoGlassColors.accentDeep;
          return Expanded(
            child: Semantics(
              button: true,
              selected: active,
              label: page.title,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onSelect(index),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  decoration: BoxDecoration(
                    gradient: active
                        ? LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: isDark
                                ? const [Color(0xFF394B8B), Color(0xFF2D3C73)]
                                : const [Color(0xFFEEF2FE), Color(0xFFE3EAFF)],
                          )
                        : null,
                    borderRadius: BorderRadius.circular(22),
                    border: active
                        ? Border.all(
                            color: NeoGlassColors.accent.withOpacity(0.22),
                            width: 0.8,
                          )
                        : null,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconTheme(
                        data: IconThemeData(
                          size: 19,
                          color: active
                              ? activeFg
                              : NeoGlassColors.secondaryText(context),
                        ),
                        child: page.icon,
                      ),
                      const SizedBox(width: 7),
                      Text(
                        page.title,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                          color: active
                              ? activeFg
                              : NeoGlassColors.secondaryText(context),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }),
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
