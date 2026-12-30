import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher_string.dart';

import '../common.dart';
import '../common/formatter/id_formatter.dart' show formatID;
import '../models/platform_model.dart' show bind;
import 'managed_api.dart';
import 'managed_session.dart';

const _mBlue = Color(0xFF0B5CFF);
const _mCyan = Color(0xFF00B8D9);
const _mInk = Color(0xFF101B2D);
const _mMuted = Color(0xFF6C7A91);
const _mBg = Color(0xFFF3F7FE);
const _mLine = Color(0xFFDDE6F5);
const _mDanger = Color(0xFFE5484D);
const _mSuccess = Color(0xFF15A77B);

ThemeData _mobileTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: _mBlue,
    brightness: Brightness.light,
  ).copyWith(
    primary: _mBlue,
    onPrimary: Colors.white,
    secondary: _mCyan,
    surface: Colors.white,
    onSurface: _mInk,
    error: _mDanger,
    surfaceTint: Colors.transparent,
  );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: _mBg,
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: _mInk, displayColor: _mInk),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: const Color(0xFFF7F9FD),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      hintStyle: TextStyle(
        color: _mMuted.withOpacity(0.7),
        fontSize: 15,
      ),
      prefixIconColor: _mMuted,
      suffixIconColor: _mMuted,
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: _mLine),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: _mBlue, width: 1.6),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: _mDanger),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: _mDanger, width: 1.6),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        foregroundColor: Colors.white,
        backgroundColor: _mBlue,
        disabledBackgroundColor: _mBlue.withOpacity(0.35),
        disabledForegroundColor: Colors.white70,
        minimumSize: const Size.fromHeight(52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17)),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        elevation: 0,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: _mInk,
        side: const BorderSide(color: _mLine),
        minimumSize: const Size.fromHeight(52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17)),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: _mBlue,
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: _mInk,
      contentTextStyle: TextStyle(color: Colors.white, fontSize: 14),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(14)),
      ),
    ),
  );
}

String _mobileErrorText(Object error) {
  if (error is ManagedApiException) return error.displayText;
  final text = error.toString();
  return text.startsWith('Exception: ') ? text.substring(11) : text;
}

void _mobileSnack(BuildContext context, String message) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(SnackBar(content: Text(message)));
}

class _MobileGlow extends StatelessWidget {
  const _MobileGlow({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [color, color.withOpacity(0)],
          ),
        ),
      ),
    );
  }
}

class _MobileBackdrop extends StatelessWidget {
  const _MobileBackdrop({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFF9FCFF), Color(0xFFECF4FF)],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            top: -130,
            right: -100,
            child: _MobileGlow(
              size: 330,
              color: _mBlue.withOpacity(0.13),
            ),
          ),
          Positioned(
            bottom: -170,
            left: -110,
            child: _MobileGlow(
              size: 360,
              color: _mCyan.withOpacity(0.11),
            ),
          ),
          child,
        ],
      ),
    );
  }
}

Widget _mobileLogo(double size) {
  final radius = BorderRadius.circular(size * 0.23);
  return Container(
    decoration: BoxDecoration(
      borderRadius: radius,
      boxShadow: [
        BoxShadow(
          color: _mBlue.withOpacity(0.2),
          blurRadius: size * 0.35,
          offset: Offset(0, size * 0.12),
        ),
      ],
    ),
    child: ClipRRect(
      borderRadius: radius,
      child: loadIcon(size),
    ),
  );
}

class _MobileNotice extends StatelessWidget {
  const _MobileNotice(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFECEC),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.error_outline_rounded, color: _mDanger, size: 19),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                color: Color(0xFF9E2B2F),
                fontSize: 13,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MobileBrandLine extends StatelessWidget {
  const _MobileBrandLine({this.trailing});

  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _mobileLogo(34),
        const SizedBox(width: 10),
        const Text(
          'WangDesk',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        const Spacer(),
        if (trailing != null) trailing!,
      ],
    );
  }
}

class _MobileSheetFrame extends StatelessWidget {
  const _MobileSheetFrame({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 10, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFFD7DFEC),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(height: 14),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileIconButton extends StatelessWidget {
  const _MobileIconButton({
    required this.icon,
    required this.tooltip,
    this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withOpacity(0.9),
      shape: const CircleBorder(),
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, size: 21),
        color: _mInk,
        constraints: const BoxConstraints.tightFor(width: 42, height: 42),
        padding: EdgeInsets.zero,
      ),
    );
  }
}

class _MobileServerCard extends StatelessWidget {
  const _MobileServerCard();

  @override
  Widget build(BuildContext context) {
    final session = ManagedSession.instance;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.82),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: const Color(0xFFEAF2FF),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.cloud_done_outlined, color: _mBlue),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  session.serverName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                const Text(
                  '服务器已配置',
                  style: TextStyle(fontSize: 12, color: _mMuted),
                ),
              ],
            ),
          ),
          const Icon(Icons.verified_rounded, color: _mSuccess, size: 20),
        ],
      ),
    );
  }
}

class ManagedMobileGate extends StatelessWidget {
  const ManagedMobileGate({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: ManagedSession.instance,
      builder: (context, _) {
        final session = ManagedSession.instance;
        final Widget page;
        if (!session.configured) {
          page =
              const _MobileWelcomePage(key: ValueKey('managed-mobile-welcome'));
        } else if (!session.loggedIn) {
          page = const _MobileLoginPage(key: ValueKey('managed-mobile-login'));
        } else {
          page = const _MobileHomePage(key: ValueKey('managed-mobile-home'));
        }
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.dark.copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.white,
            systemNavigationBarIconBrightness: Brightness.dark,
          ),
          child: Theme(data: _mobileTheme(), child: page),
        );
      },
    );
  }
}

class _MobileWelcomePage extends StatefulWidget {
  const _MobileWelcomePage({Key? key}) : super(key: key);

  @override
  State<_MobileWelcomePage> createState() => _MobileWelcomePageState();
}

class _MobileWelcomePageState extends State<_MobileWelcomePage> {
  bool _busy = false;
  String? _error;

  Future<void> _continueWithDingTalk() async {
    if (_busy) return;
    final navigator = Navigator.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ManagedSession.instance.configureServer(kManagedDefaultServer);
      final loggedIn = await showManagedMobileDingTalkAuthSheet(
        navigator.context,
      );
      if (loggedIn != true &&
          !ManagedSession.instance.loggedIn &&
          ManagedSession.instance.configured) {
        await ManagedSession.instance.logout(clearServer: true);
      }
    } catch (error) {
      if (mounted) setState(() => _error = _mobileErrorText(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _manualServer() {
    showManagedMobileServerSheet(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: _MobileBackdrop(
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 18, 24, 24),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: math.max(0, constraints.maxHeight - 42),
                  ),
                  child: IntrinsicHeight(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _MobileBrandLine(
                          trailing: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.8),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: const Text(
                              '企业版',
                              style: TextStyle(
                                fontSize: 11,
                                color: _mMuted,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                        const Spacer(),
                        Center(child: _mobileLogo(92)),
                        const SizedBox(height: 30),
                        const Text(
                          '让办公电脑\n随时在手边',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 31,
                            fontWeight: FontWeight.w800,
                            height: 1.2,
                            letterSpacing: -0.5,
                          ),
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          '用企业钉钉授权登录，自动连接你的工作空间。',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: _mMuted,
                            fontSize: 15,
                            height: 1.5,
                          ),
                        ),
                        const Spacer(),
                        if (_error != null) ...[
                          _MobileNotice(_error!),
                          const SizedBox(height: 12),
                        ],
                        FilledButton.icon(
                          onPressed: _busy ? null : _continueWithDingTalk,
                          icon: _busy
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.flash_on_rounded),
                          label: Text(_busy ? '正在连接…' : '使用企业钉钉登录'),
                        ),
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: _busy ? null : _manualServer,
                          child: const Text('手动输入服务器地址'),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          '仅限本企业内部成员使用',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: _mMuted),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _MobileLoginPage extends StatefulWidget {
  const _MobileLoginPage({Key? key}) : super(key: key);

  @override
  State<_MobileLoginPage> createState() => _MobileLoginPageState();
}

class _MobileLoginPageState extends State<_MobileLoginPage> {
  bool _busy = false;

  Future<void> _dingTalkLogin() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await showManagedMobileDingTalkAuthSheet(context);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _passwordLogin() {
    showManagedMobilePasswordSheet(context);
  }

  void _changeServer() {
    showManagedMobileServerSheet(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: _MobileBackdrop(
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 18, 24, 24),
            children: [
              const _MobileBrandLine(),
              const SizedBox(height: 48),
              const Text(
                '欢迎回来',
                style: TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                '使用企业钉钉授权登录，继续管理你的设备。',
                style: TextStyle(fontSize: 15, color: _mMuted, height: 1.5),
              ),
              const SizedBox(height: 26),
              const _MobileServerCard(),
              const SizedBox(height: 26),
              FilledButton.icon(
                onPressed: _busy ? null : _dingTalkLogin,
                icon: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.flash_on_rounded),
                label: Text(_busy ? '正在打开钉钉…' : '钉钉授权登录'),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _busy ? null : _passwordLogin,
                icon: const Icon(Icons.person_outline_rounded),
                label: const Text('使用账号密码登录'),
              ),
              const SizedBox(height: 12),
              Center(
                child: TextButton(
                  onPressed: _busy ? null : _changeServer,
                  child: const Text('更换服务器'),
                ),
              ),
              const SizedBox(height: 20),
              const Text(
                '首次登录会自动创建 WangDesk 账号；仅限本企业内部成员。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: _mMuted, height: 1.4),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileHomePage extends StatefulWidget {
  const _MobileHomePage({Key? key}) : super(key: key);

  @override
  State<_MobileHomePage> createState() => _MobileHomePageState();
}

class _MobileHomePageState extends State<_MobileHomePage> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    return WillPopScope(
      onWillPop: () async {
        if (_index != 0) {
          setState(() => _index = 0);
          return false;
        }
        return true;
      },
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: IndexedStack(
            index: _index,
            children: [
              _MobileDevicesTab(
                onOpenSettings: () => setState(() => _index = 1),
              ),
              const _MobileSettingsTab(),
            ],
          ),
        ),
        bottomNavigationBar: NavigationBar(
          height: 67,
          selectedIndex: _index,
          onDestinationSelected: (value) => setState(() => _index = value),
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          indicatorColor: const Color(0xFFE5EFFF),
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.devices_outlined),
              selectedIcon: Icon(Icons.devices_rounded, color: _mBlue),
              label: '设备',
            ),
            NavigationDestination(
              icon: Icon(Icons.tune_outlined),
              selectedIcon: Icon(Icons.tune_rounded, color: _mBlue),
              label: '设置',
            ),
          ],
        ),
      ),
    );
  }
}

class _MobileDevicesTab extends StatefulWidget {
  const _MobileDevicesTab({required this.onOpenSettings});

  final VoidCallback onOpenSettings;

  @override
  State<_MobileDevicesTab> createState() => _MobileDevicesTabState();
}

class _MobileDevicesTabState extends State<_MobileDevicesTab> {
  final _searchController = TextEditingController();
  String _query = '';
  String? _connectingId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ManagedSession.instance.refreshLocalDeviceId());
      unawaited(ManagedSession.instance.refreshDevices());
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final session = ManagedSession.instance;
    await session.refreshDevices();
    if (!mounted) return;
    final error = session.devicesError;
    if (error != null) _mobileSnack(context, '刷新失败：$error');
  }

  Future<void> _connect(ManagedDevice device) async {
    if (_connectingId != null) return;
    HapticFeedback.selectionClick();
    setState(() => _connectingId = device.rustdeskId);
    try {
      await connect(context, device.rustdeskId);
    } catch (error) {
      if (mounted) _mobileSnack(context, '无法连接：${_mobileErrorText(error)}');
    } finally {
      if (mounted) setState(() => _connectingId = null);
    }
  }

  List<ManagedDevice> _visibleDevices(ManagedSession session) {
    final localId = session.localDeviceId.trim();
    final query = _query.trim().toLowerCase();
    final compactQuery = query.replaceAll(RegExp(r'\s+'), '');
    final devices = session.devices.where((device) {
      if (device.rustdeskId.trim() == localId) return false;
      if (query.isEmpty) return true;
      final id = device.rustdeskId.replaceAll(RegExp(r'\s+'), '').toLowerCase();
      return device.name.toLowerCase().contains(query) ||
          device.alias.toLowerCase().contains(query) ||
          device.username.toLowerCase().contains(query) ||
          device.hostname.toLowerCase().contains(query) ||
          id.contains(compactQuery);
    }).toList();
    devices.sort((a, b) {
      final online =
          (b.online == true ? 1 : 0).compareTo(a.online == true ? 1 : 0);
      if (online != 0) return online;
      final aName = _deviceTitle(a).toLowerCase();
      final bName = _deviceTitle(b).toLowerCase();
      return aName.compareTo(bName);
    });
    return devices;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: ManagedSession.instance,
      builder: (context, _) {
        final session = ManagedSession.instance;
        final devices = _visibleDevices(session);
        final onlineCount = devices.where((d) => d.online == true).length;
        final hasError = session.devicesError != null;
        return RefreshIndicator(
          color: _mBlue,
          backgroundColor: Colors.white,
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
            children: [
              Row(
                children: [
                  _mobileLogo(32),
                  const SizedBox(width: 9),
                  const Text(
                    'WangDesk',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  _MobileIconButton(
                    icon: Icons.refresh_rounded,
                    tooltip: '刷新设备',
                    onPressed: session.loadingDevices ? null : _refresh,
                  ),
                  const SizedBox(width: 7),
                  _MobileIconButton(
                    icon: Icons.settings_outlined,
                    tooltip: '设置',
                    onPressed: widget.onOpenSettings,
                  ),
                ],
              ),
              const SizedBox(height: 26),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const Expanded(
                    child: Text(
                      '我的设备',
                      style: TextStyle(
                        fontSize: 31,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.4,
                      ),
                    ),
                  ),
                  if (devices.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE7F8F2),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        '$onlineCount 台在线',
                        style: const TextStyle(
                          color: _mSuccess,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                '选择一台设备，开始远程连接',
                style: TextStyle(fontSize: 14, color: _mMuted),
              ),
              const SizedBox(height: 18),
              TextField(
                controller: _searchController,
                onChanged: (value) => setState(() => _query = value),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: '搜索设备名称或 ID',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清空',
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _query = '');
                          },
                          icon: const Icon(Icons.close_rounded, size: 18),
                        ),
                ),
              ),
              if (session.updateAvailable) ...[
                const SizedBox(height: 12),
                _MobileUpdateBanner(
                  version: session.latestVersion,
                  onTap: () => showManagedMobileUpdateSheet(context),
                ),
              ],
              if (hasError) ...[
                const SizedBox(height: 12),
                _MobileNotice('设备加载失败：${session.devicesError}'),
              ],
              const SizedBox(height: 14),
              if (devices.isEmpty && session.loadingDevices)
                const _MobileCenteredLoader()
              else if (devices.isEmpty)
                _MobileDeviceEmpty(onRefresh: _refresh)
              else
                ...devices.map((device) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _MobileDeviceCard(
                      device: device,
                      connecting: _connectingId == device.rustdeskId,
                      onTap:
                          _connectingId == null ? () => _connect(device) : null,
                    ),
                  );
                }),
            ],
          ),
        );
      },
    );
  }
}

String _deviceTitle(ManagedDevice device) {
  if (device.alias.trim().isNotEmpty) return device.alias.trim();
  if (device.name.trim().isNotEmpty) return device.name.trim();
  if (device.hostname.trim().isNotEmpty) return device.hostname.trim();
  return formatID(device.rustdeskId);
}

IconData _platformIcon(String platform) {
  final value = platform.toLowerCase();
  if (value.contains('mac')) return Icons.desktop_mac_rounded;
  if (value.contains('linux')) return Icons.computer_rounded;
  if (value.contains('android') || value.contains('ios')) {
    return Icons.phone_iphone_rounded;
  }
  return Icons.desktop_windows_rounded;
}

class _MobileDeviceCard extends StatelessWidget {
  const _MobileDeviceCard({
    required this.device,
    required this.connecting,
    required this.onTap,
  });

  final ManagedDevice device;
  final bool connecting;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final online = device.online == true;
    final subtitleParts = <String>[
      formatID(device.rustdeskId),
      if (device.username.trim().isNotEmpty) device.username.trim(),
    ];
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(21),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(21),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(21),
            border: Border.all(color: const Color(0xFFE9EEF8)),
          ),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFFE6F1FF), Color(0xFFEAF8FF)],
                  ),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Icon(
                  _platformIcon(device.platform),
                  color: _mBlue,
                  size: 24,
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _deviceTitle(device),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: online ? _mSuccess : const Color(0xFFB4BECA),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          online ? '在线' : '离线',
                          style: TextStyle(
                            fontSize: 11,
                            color: online ? _mSuccess : _mMuted,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      subtitleParts.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: _mMuted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              if (connecting)
                const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                const Icon(Icons.chevron_right_rounded, color: _mMuted),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileCenteredLoader extends StatelessWidget {
  const _MobileCenteredLoader();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 64),
      child: Center(child: CircularProgressIndicator(strokeWidth: 2.5)),
    );
  }
}

class _MobileDeviceEmpty extends StatelessWidget {
  const _MobileDeviceEmpty({required this.onRefresh});

  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 40, 24, 36),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.7),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white),
      ),
      child: Column(
        children: [
          Container(
            width: 66,
            height: 66,
            decoration: const BoxDecoration(
              color: Color(0xFFEAF2FF),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.devices_other_rounded,
                size: 30, color: _mBlue),
          ),
          const SizedBox(height: 16),
          const Text(
            '还没有可连接的设备',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 7),
          const Text(
            '当前账号下还没有其他设备，请联系管理员或稍后刷新。',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: _mMuted, height: 1.5),
          ),
          const SizedBox(height: 18),
          TextButton.icon(
            onPressed: onRefresh,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('刷新设备'),
          ),
        ],
      ),
    );
  }
}

class _MobileUpdateBanner extends StatelessWidget {
  const _MobileUpdateBanner({required this.version, required this.onTap});

  final String version;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFEAF3FF),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.system_update_alt_rounded,
                    size: 19, color: _mBlue),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '发现新版本 v$version',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: _mBlue,
                      ),
                    ),
                    const SizedBox(height: 2),
                    const Text(
                      '查看更新内容',
                      style: TextStyle(fontSize: 12, color: _mMuted),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: _mBlue),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileSection extends StatelessWidget {
  const _MobileSection({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 8, bottom: 8),
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 13,
              color: _mMuted,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: const Color(0xFFE9EEF8)),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(21),
            child: Column(children: children),
          ),
        ),
      ],
    );
  }
}

class _MobileSettingTile extends StatelessWidget {
  const _MobileSettingTile({
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.iconColor = _mBlue,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: iconColor.withOpacity(0.09),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, size: 20, color: iconColor),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        subtitle!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: _mMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null) trailing!,
              if (onTap != null)
                const Icon(Icons.chevron_right_rounded, color: _mMuted),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileSettingsTab extends StatefulWidget {
  const _MobileSettingsTab({Key? key}) : super(key: key);

  @override
  State<_MobileSettingsTab> createState() => _MobileSettingsTabState();
}

class _MobileSettingsTabState extends State<_MobileSettingsTab> {
  Future<void> _changeServer() async {
    await showManagedMobileServerSheet(context);
  }

  Future<void> _changeId() async {
    final changed = await showManagedMobileChangeIdSheet(context);
    if (changed == true && mounted) {
      _mobileSnack(context, '本机 ID 已更新');
    }
  }

  Future<void> _bindDingTalk() async {
    final result = await showManagedMobileDingTalkAuthSheet(
      context,
      binding: true,
    );
    if (result == true && mounted) _mobileSnack(context, '钉钉账号已绑定');
  }

  Future<void> _checkUpdate() async {
    final session = ManagedSession.instance;
    if (session.checkingUpdate) return;
    final error = await session.checkForUpdate();
    if (!mounted) return;
    if (error != null) {
      _mobileSnack(context, '检查更新失败：$error');
    } else if (session.updateAvailable) {
      await showManagedMobileUpdateSheet(context);
    } else {
      _mobileSnack(context, '当前已是最新版本');
    }
  }

  Future<void> _logout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('退出登录'),
        content: const Text(
          '退出后需要重新用钉钉授权或账号密码登录。\n下次仍会保留当前服务器配置。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size(72, 40),
              padding: const EdgeInsets.symmetric(horizontal: 18),
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('退出'),
          ),
        ],
      ),
    );
    if (ok == true) await ManagedSession.instance.logout();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: ManagedSession.instance,
      builder: (context, _) {
        final session = ManagedSession.instance;
        final user = session.user;
        final userLabel = user?.label ?? 'WangDesk 用户';
        final username = user?.username ?? '';
        final initial = userLabel.trim().isEmpty
            ? 'W'
            : userLabel.trim().substring(0, 1).toUpperCase();
        final version = session.currentVersion.isEmpty
            ? '检查中'
            : 'v${session.currentVersion}';
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          children: [
            Row(
              children: [
                _mobileLogo(32),
                const SizedBox(width: 9),
                const Text(
                  'WangDesk',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                const Text(
                  '设置',
                  style: TextStyle(fontSize: 14, color: _mMuted),
                ),
              ],
            ),
            const SizedBox(height: 24),
            const Text(
              '设置',
              style: TextStyle(
                fontSize: 31,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              '账号、连接和设备偏好',
              style: TextStyle(fontSize: 14, color: _mMuted),
            ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFFEAF3FF), Color(0xFFF5FBFF)],
                ),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: Colors.white),
              ),
              child: Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(
                      color: _mBlue,
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      initial,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          userLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (username.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            '@$username',
                            style: const TextStyle(
                              fontSize: 12,
                              color: _mMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (session.dingTalkBound)
                    const Icon(Icons.verified_rounded, color: _mSuccess),
                ],
              ),
            ),
            const SizedBox(height: 22),
            _MobileSection(
              title: '连接与设备',
              children: [
                _MobileSettingTile(
                  icon: Icons.cloud_outlined,
                  title: '服务器',
                  subtitle: session.serverName,
                  onTap: _changeServer,
                ),
                _MobileSettingTile(
                  icon: Icons.fingerprint_rounded,
                  title: '本机 ID',
                  subtitle: session.localDeviceId.isEmpty
                      ? '正在读取…'
                      : formatID(session.localDeviceId),
                  onTap: _changeId,
                ),
              ],
            ),
            const SizedBox(height: 18),
            _MobileSection(
              title: '账号',
              children: [
                _MobileSettingTile(
                  icon: session.dingTalkBound
                      ? Icons.link_rounded
                      : Icons.link_off_rounded,
                  title: '钉钉绑定',
                  subtitle: session.dingTalkBound
                      ? (session.dingTalkNick.isNotEmpty
                          ? '已绑定 · ${session.dingTalkNick}'
                          : '已绑定钉钉账号')
                      : '未绑定，点击绑定企业钉钉',
                  onTap: session.dingTalkBound ? null : _bindDingTalk,
                  iconColor: session.dingTalkBound ? _mSuccess : _mBlue,
                ),
                _MobileSettingTile(
                  icon: Icons.system_update_alt_rounded,
                  title: '检查更新',
                  subtitle: session.updateAvailable
                      ? '发现新版本 v${session.latestVersion}'
                      : '当前版本 $version',
                  trailing: session.checkingUpdate
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : null,
                  onTap: session.checkingUpdate ? null : _checkUpdate,
                ),
              ],
            ),
            if (session.updateAvailable) ...[
              const SizedBox(height: 16),
              _MobileUpdateBanner(
                version: session.latestVersion,
                onTap: () => showManagedMobileUpdateSheet(context),
              ),
            ],
            const SizedBox(height: 24),
            SizedBox(
              height: 50,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: _mDanger,
                  side: const BorderSide(color: Color(0xFFF3C7C8)),
                ),
                onPressed: _logout,
                icon: const Icon(Icons.logout_rounded, size: 19),
                label: const Text('退出登录'),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'WangDesk $version',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: _mMuted),
            ),
          ],
        );
      },
    );
  }
}

Future<bool?> showManagedMobileDingTalkAuthSheet(
  BuildContext context, {
  bool binding = false,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => Theme(
      data: _mobileTheme(),
      child: _MobileDingTalkAuthSheet(binding: binding),
    ),
  );
}

class _MobileDingTalkAuthSheet extends StatefulWidget {
  const _MobileDingTalkAuthSheet({required this.binding});

  final bool binding;

  @override
  State<_MobileDingTalkAuthSheet> createState() =>
      _MobileDingTalkAuthSheetState();
}

class _MobileDingTalkAuthSheetState extends State<_MobileDingTalkAuthSheet>
    with WidgetsBindingObserver {
  ManagedDingTalkStart? _start;
  Timer? _timer;
  DateTime? _expiresAt;
  bool _starting = true;
  bool _polling = false;
  bool _done = false;
  String? _error;
  String _hint = '正在创建钉钉授权请求…';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _begin();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _poll();
  }

  Future<void> _begin() async {
    _timer?.cancel();
    if (mounted) {
      setState(() {
        _starting = true;
        _done = false;
        _error = null;
        _start = null;
        _hint = '正在创建钉钉授权请求…';
      });
    }
    try {
      final session = ManagedSession.instance;
      final start = widget.binding
          ? await session.startDingTalkBind()
          : await session.startDingTalkLogin();
      if (!mounted) return;
      _start = start;
      _expiresAt = DateTime.now().add(Duration(seconds: start.expiresIn));
      setState(() {
        _starting = false;
        _hint = '已打开钉钉，请在钉钉中确认授权';
      });
      await _openDingTalk();
      _timer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
      _poll();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _error = _mobileErrorText(error);
      });
    }
  }

  Future<void> _openDingTalk() async {
    final start = _start;
    if (start == null) return;
    final opened = await launchUrlString(
      start.authorizeUrl,
      mode: LaunchMode.externalApplication,
    );
    if (!opened && mounted) {
      setState(() => _error = '未能打开钉钉授权页面，请点击「重新打开钉钉」重试');
    }
  }

  Future<void> _poll() async {
    final start = _start;
    if (start == null || _polling || _done) return;
    final expiresAt = _expiresAt;
    if (expiresAt != null && DateTime.now().isAfter(expiresAt)) {
      _timer?.cancel();
      if (mounted) setState(() => _error = '钉钉授权已过期，请重新获取');
      return;
    }
    _polling = true;
    try {
      final session = ManagedSession.instance;
      final result = await session.pollDingTalk(start.state, start.pollToken);
      if (!mounted) return;
      if (result.status == 'success') {
        _done = true;
        _timer?.cancel();
        if (widget.binding) {
          try {
            await session.refreshDingTalkBinding();
          } catch (_) {}
          if (mounted) Navigator.of(context).pop(true);
        } else {
          final login = result.login;
          if (login == null) {
            setState(() {
              _error = '服务器返回的登录结果无效';
              _done = false;
            });
            return;
          }
          await session.completeDingTalkLogin(login);
          if (mounted) Navigator.of(context).pop(true);
        }
      } else if (result.status == 'error' || result.status == 'expired') {
        _done = true;
        _timer?.cancel();
        setState(() => _error = result.message ??
            (result.status == 'expired' ? '钉钉授权已过期，请重新获取' : '钉钉授权失败，请重试'));
      }
    } catch (_) {
      if (mounted) setState(() => _hint = '网络不稳定，正在继续查询授权结果…');
    } finally {
      _polling = false;
    }
  }

  void _retry() {
    _begin();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = widget.binding ? '绑定钉钉账号' : '钉钉授权登录';
    return _MobileSheetFrame(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: const Color(0xFFEAF3FF),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.verified_user_rounded,
              color: _mBlue,
              size: 34,
            ),
          ),
          const SizedBox(height: 18),
          Text(
            title,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 9),
          Text(
            widget.binding
                ? '在钉钉中确认后，会把当前钉钉账号绑定到你的 WangDesk 账号。'
                : '已为你打开钉钉授权页面。确认授权后会自动返回并进入我的设备。',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 14,
              color: _mMuted,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 20),
          if (_error != null) ...[
            _MobileNotice(_error!),
            const SizedBox(height: 10),
          ],
          if (_starting)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: CircularProgressIndicator(strokeWidth: 2.5),
            )
          else if (_done)
            const SizedBox(height: 8)
          else
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 9),
                  Flexible(
                    child: Text(
                      _hint,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: _mMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: _start == null
                ? null
                : () {
                    if (_error != null || _done) {
                      _retry();
                    } else {
                      _openDingTalk();
                    }
                  },
            icon: const Icon(Icons.open_in_new_rounded, size: 18),
            label: Text(_error == null ? '重新打开钉钉' : '重新获取授权'),
          ),
          const SizedBox(height: 6),
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
        ],
      ),
    );
  }
}

Future<bool?> showManagedMobilePasswordSheet(BuildContext context) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => Theme(
      data: _mobileTheme(),
      child: const _MobilePasswordSheet(),
    ),
  );
}

class _MobilePasswordSheet extends StatefulWidget {
  const _MobilePasswordSheet();

  @override
  State<_MobilePasswordSheet> createState() => _MobilePasswordSheetState();
}

class _MobilePasswordSheetState extends State<_MobilePasswordSheet> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final username = _username.text.trim();
    final password = _password.text;
    if (username.isEmpty || password.isEmpty) {
      setState(() => _error = '请输入账号和密码');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ManagedSession.instance.login(username, password);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) setState(() => _error = _mobileErrorText(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: _MobileSheetFrame(
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '账号密码登录',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              const Text(
                '使用已加入 WangDesk 的账号登录',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: _mMuted),
              ),
              const SizedBox(height: 18),
              if (_error != null) ...[
                _MobileNotice(_error!),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: _username,
                enabled: !_busy,
                autofocus: true,
                textInputAction: TextInputAction.next,
                autofillHints: const [AutofillHints.username],
                decoration: const InputDecoration(
                  labelText: '账号',
                  prefixIcon: Icon(Icons.person_outline_rounded),
                ),
              ),
              const SizedBox(height: 11),
              TextField(
                controller: _password,
                enabled: !_busy,
                obscureText: _obscure,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
                autofillHints: const [AutofillHints.password],
                decoration: InputDecoration(
                  labelText: '密码',
                  prefixIcon: const Icon(Icons.lock_outline_rounded),
                  suffixIcon: IconButton(
                    tooltip: _obscure ? '显示密码' : '隐藏密码',
                    onPressed: () => setState(() => _obscure = !_obscure),
                    icon: Icon(
                      _obscure
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _busy ? null : _submit,
                child: Text(_busy ? '正在登录…' : '登录'),
              ),
              const SizedBox(height: 4),
              TextButton(
                onPressed:
                    _busy ? null : () => Navigator.of(context).pop(false),
                child: const Text('取消'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<bool?> showManagedMobileServerSheet(BuildContext context) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => Theme(
      data: _mobileTheme(),
      child: const _MobileServerSheet(),
    ),
  );
}

class _MobileServerSheet extends StatefulWidget {
  const _MobileServerSheet();

  @override
  State<_MobileServerSheet> createState() => _MobileServerSheetState();
}

class _MobileServerSheetState extends State<_MobileServerSheet> {
  final _controller = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final address = _controller.text.trim();
    if (address.isEmpty) {
      setState(() => _error = '请输入服务器地址');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ManagedSession.instance.configureServer(address);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) setState(() => _error = _mobileErrorText(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: _MobileSheetFrame(
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '连接服务器',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              const Text(
                '输入企业 WangDesk 服务器地址，自动加载服务器配置。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: _mMuted, height: 1.45),
              ),
              const SizedBox(height: 18),
              if (_error != null) ...[
                _MobileNotice(_error!),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: _controller,
                enabled: !_busy,
                autofocus: true,
                keyboardType: TextInputType.url,
                autocorrect: false,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
                decoration: const InputDecoration(
                  labelText: '服务器地址',
                  hintText: '例如 http://192.168.5.47:21114',
                  prefixIcon: Icon(Icons.link_rounded),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _busy ? null : _submit,
                child: Text(_busy ? '正在连接…' : '连接服务器'),
              ),
              TextButton(
                onPressed:
                    _busy ? null : () => Navigator.of(context).pop(false),
                child: const Text('取消'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<bool?> showManagedMobileChangeIdSheet(BuildContext context) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => Theme(
      data: _mobileTheme(),
      child: const _MobileChangeIdSheet(),
    ),
  );
}

class _MobileChangeIdSheet extends StatefulWidget {
  const _MobileChangeIdSheet();

  @override
  State<_MobileChangeIdSheet> createState() => _MobileChangeIdSheetState();
}

class _MobileChangeIdSheetState extends State<_MobileChangeIdSheet> {
  final _controller = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final newId = _controller.text.trim();
    if (newId.isEmpty) {
      setState(() => _error = '请输入新的设备 ID');
      return;
    }
    if (!RegExp(r'^[a-zA-Z]').hasMatch(newId)) {
      setState(() => _error = '设备 ID 需要以字母开头');
      return;
    }
    if (newId.length < 6 || newId.length > 16) {
      setState(() => _error = '设备 ID 长度需要为 6–16 位');
      return;
    }
    if (!RegExp(r'^[\w-]+$').hasMatch(newId)) {
      setState(() => _error = '设备 ID 只能包含字母、数字、下划线和短横线');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final currentId = (await bind.mainGetMyId()).trim();
      if (newId == currentId) {
        if (mounted) Navigator.of(context).pop(false);
        return;
      }
      await ManagedSession.instance.checkDeviceIdAvailable(newId);
      bind.mainChangeId(newId: newId);
      var status = await bind.mainGetAsyncStatus();
      while (status == ' ') {
        await Future.delayed(const Duration(milliseconds: 100));
        status = await bind.mainGetAsyncStatus();
      }
      if (status.isNotEmpty) {
        if (mounted) setState(() => _error = status);
        return;
      }
      await ManagedSession.instance.onLocalDeviceIdChanged();
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) setState(() => _error = _mobileErrorText(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final currentId = ManagedSession.instance.localDeviceId;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: _MobileSheetFrame(
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '修改本机 ID',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                currentId.isEmpty
                    ? '为这台设备设置一个新的 ID。'
                    : '当前 ID：${formatID(currentId)}',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13, color: _mMuted),
              ),
              const SizedBox(height: 18),
              if (_error != null) ...[
                _MobileNotice(_error!),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: _controller,
                enabled: !_busy,
                autofocus: true,
                autocorrect: false,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
                decoration: const InputDecoration(
                  labelText: '新的设备 ID',
                  prefixIcon: Icon(Icons.fingerprint_rounded),
                  helperText: '6–16 位，字母开头，可包含数字、下划线和短横线',
                ),
              ),
              const SizedBox(height: 14),
              FilledButton(
                onPressed: _busy ? null : _submit,
                child: Text(_busy ? '正在修改…' : '确认修改'),
              ),
              TextButton(
                onPressed:
                    _busy ? null : () => Navigator.of(context).pop(false),
                child: const Text('取消'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> showManagedMobileUpdateSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => Theme(
      data: _mobileTheme(),
      child: const _MobileUpdateSheet(),
    ),
  );
}

class _MobileUpdateSheet extends StatelessWidget {
  const _MobileUpdateSheet();

  Future<void> _download(BuildContext context, String url) async {
    if (url.isEmpty) {
      _mobileSnack(context, '暂无下载地址');
      return;
    }
    final ok = await launchUrlString(
      url,
      mode: LaunchMode.externalApplication,
    );
    if (!context.mounted) return;
    if (!ok) _mobileSnack(context, '无法打开下载链接');
  }

  @override
  Widget build(BuildContext context) {
    final session = ManagedSession.instance;
    final notes = session.releaseNotes.trim();
    final media = MediaQuery.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: media.size.height * 0.84),
      child: _MobileSheetFrame(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: 58,
              height: 58,
              decoration: const BoxDecoration(
                color: Color(0xFFEAF3FF),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.system_update_alt_rounded,
                color: _mBlue,
                size: 28,
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              '发现新版本',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'v${session.latestVersion}',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: _mBlue,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '当前版本 v${session.currentVersion}'
              '${session.updateBuildDate.isEmpty ? '' : ' · ${session.updateBuildDate}'}',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: _mMuted),
            ),
            const SizedBox(height: 20),
            Flexible(
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFFF7F9FD),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: const Color(0xFFE9EEF8)),
                ),
                child: SingleChildScrollView(
                  child: Text(
                    notes.isEmpty ? '暂无更新说明' : notes,
                    style: const TextStyle(
                      fontSize: 14,
                      color: _mInk,
                      height: 1.6,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: session.updateDownloadUrl.isEmpty
                  ? null
                  : () => _download(context, session.updateDownloadUrl),
              icon: const Icon(Icons.download_rounded),
              label: const Text('立即下载更新'),
            ),
            const SizedBox(height: 4),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('稍后再说'),
            ),
          ],
        ),
      ),
    );
  }
}
