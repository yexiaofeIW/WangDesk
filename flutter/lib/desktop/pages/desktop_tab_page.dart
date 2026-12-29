import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/desktop_home_page.dart';
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart';
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart';
import 'package:flutter_hbb/managed/managed_gate.dart';
import 'package:flutter_hbb/managed/managed_session.dart';
import 'package:flutter_hbb/managed/managed_window.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:get/get.dart';
import 'package:window_manager/window_manager.dart';
// import 'package:flutter/services.dart';

import '../../common/shared_state.dart';

class DesktopTabPage extends StatefulWidget {
  const DesktopTabPage({Key? key}) : super(key: key);

  @override
  State<DesktopTabPage> createState() => _DesktopTabPageState();

  static void onAddSetting(
      {SettingsTabKey initialPage = SettingsTabKey.general}) {
    final session = ManagedSession.instance;
    if (!session.configured || !session.loggedIn) {
      if (session.configured) showToast(translate('Please log in'));
      return;
    }
    try {
      DesktopTabController tabController = Get.find<DesktopTabController>();
      unawaited(enterManagedSettingsWindow());
      tabController.add(TabInfo(
          key: kTabLabelSettingPage,
          label: kTabLabelSettingPage,
          selectedIcon: Icons.build_sharp,
          unselectedIcon: Icons.build_outlined,
          page: DesktopSettingPage(
            key: const ValueKey(kTabLabelSettingPage),
            initialTabkey: initialPage,
          )));
    } catch (e) {
      debugPrintStack(label: '$e');
    }
  }

  static Future<void> leaveSettings() async {
    final tabController = Get.find<DesktopTabController>();
    final homeIndex = tabController.state.value.tabs
        .indexWhere((tab) => tab.key == kTabLabelHomePage);
    if (homeIndex >= 0) {
      tabController.jumpTo(homeIndex);
    }
    await leaveManagedSettingsWindow();
  }
}

class _DesktopTabPageState extends State<DesktopTabPage> {
  final tabController = DesktopTabController(tabType: DesktopTabType.main);
  bool? _lastConfigured;
  bool? _lastLoggedIn;
  var _managedTabEpoch = 0;

  _DesktopTabPageState() {
    RemoteCountState.init();
    Get.put<DesktopTabController>(tabController);
    ManagedSession.instance.addListener(_onManagedSessionChanged);
    _syncManagedTabs();
    if (bind.isIncomingOnly()) {
      tabController.onSelected = (key) {
        if (key == kTabLabelHomePage) {
          windowManager.setSize(getIncomingOnlyHomeSize());
          setResizable(false);
        } else {
          windowManager.setSize(getIncomingOnlySettingsSize());
          setResizable(true);
        }
      };
    }
  }

  void _onManagedSessionChanged() {
    if (!mounted) return;
    _syncManagedTabs(fromListener: true);
  }

  void _syncManagedTabs({bool fromListener = false}) {
    final session = ManagedSession.instance;
    if (_lastConfigured == session.configured &&
        _lastLoggedIn == session.loggedIn) {
      return;
    }
    final wasLoggedIn = _lastLoggedIn;
    _lastConfigured = session.configured;
    _lastLoggedIn = session.loggedIn;
    if (wasLoggedIn == true && !session.loggedIn) {
      unawaited(leaveManagedSettingsWindow());
    }
    _managedTabEpoch++;
    tabController.clear();
    if (session.configured) {
      tabController.add(TabInfo(
          key: kTabLabelHomePage,
          label: kTabLabelHomePage,
          selectedIcon: Icons.home_sharp,
          unselectedIcon: Icons.home_outlined,
          closable: false,
          page: DesktopHomePage(
            key: const ValueKey(kTabLabelHomePage),
          )));
    } else {
      tabController.add(TabInfo(
          key: kTabLabelManagedGate,
          label: translate('Server'),
          closable: false,
          page: const ManagedGatePage(
            key: ValueKey(kTabLabelManagedGate),
          )));
    }
    if (fromListener) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    // HardwareKeyboard.instance.addHandler(_handleKeyEvent);
  }

  /*
  bool _handleKeyEvent(KeyEvent event) {
    if (!mouseIn && event is KeyDownEvent) {
      print('key down: ${event.logicalKey}');
      shouldBeBlocked(_block, canBeBlocked);
    }
    return false; // allow it to propagate
  }
  */

  @override
  void dispose() {
    // HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    ManagedSession.instance.removeListener(_onManagedSessionChanged);
    Get.delete<DesktopTabController>();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = ManagedSession.instance;
    final tabWidget = Container(
        child: Scaffold(
            backgroundColor: Theme.of(context).colorScheme.background,
            body: DesktopTab(
              key: ValueKey(_managedTabEpoch),
              controller: tabController,
              showMinimize: false,
              showMaximize: false,
              hideTabList: session.configured,
              tail: Offstage(
                offstage: !session.configured ||
                    !session.loggedIn ||
                    bind.isIncomingOnly() ||
                    bind.isDisableSettings(),
                child: ActionIcon(
                  message: 'Settings',
                  icon: IconFont.menu,
                  onTap: DesktopTabPage.onAddSetting,
                  isClose: false,
                ),
              ),
            )));
    return isMacOS || kUseCompatibleUiMode
        ? tabWidget
        : Obx(
            () => DragToResizeArea(
              resizeEdgeSize: stateGlobal.resizeEdgeSize.value,
              enableResizeEdges: windowManagerEnableResizeEdges,
              child: tabWidget,
            ),
          );
  }
}
