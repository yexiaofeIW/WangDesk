import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../models/platform_model.dart';
import 'managed_api.dart';

const kManagedDefaultServer = 'http://oodbqpoo.qicp.io:21114';

class ManagedSession extends ChangeNotifier {
  ManagedSession._();

  static final ManagedSession instance = ManagedSession._();

  static const _kServerUrl = 'managed_server_url';
  static const _kApiServer = 'managed_api_server';
  static const _kServerName = 'managed_server_name';
  static const _kIdServer = 'managed_id_server';
  static const _kRelayServer = 'managed_relay_server';
  static const _kPublicKey = 'managed_public_key';
  static const _kAccessToken = 'managed_access_token';
  static const _kUser = 'managed_user';

  bool _initialized = false;
  bool _configured = false;
  bool _loggedIn = false;
  bool _loadingDevices = false;
  String _serverUrl = '';
  String _apiServer = '';
  String _serverName = '';
  String _idServer = '';
  String _relayServer = '';
  String _publicKey = '';
  String _accessToken = '';
  String _localDeviceId = '';
  ManagedUser? _user;
  List<ManagedDevice> _devices = const [];
  String? _devicesError;
  String? _deviceBindingError;
  bool _dingTalkBound = false;
  String _dingTalkNick = '';
  String _currentVersion = '';
  String _latestVersion = '';
  String _releaseNotes = '';
  String _updateDownloadUrl = '';
  String _updateBuildDate = '';
  bool _updateAvailable = false;
  bool _updateChecked = false;
  bool _checkingUpdate = false;

  bool get initialized => _initialized;
  bool get configured => _configured;
  bool get loggedIn => _loggedIn;
  bool get loadingDevices => _loadingDevices;
  String get serverUrl => _serverUrl;
  String get apiServer => _apiServer;
  String get serverName => _serverName.isEmpty ? _serverUrl : _serverName;
  ManagedUser? get user => _user;
  List<ManagedDevice> get devices => _devices;
  String? get devicesError => _devicesError;
  String? get deviceBindingError => _deviceBindingError;
  bool get dingTalkBound => _dingTalkBound;
  String get dingTalkNick => _dingTalkNick;
  String get currentVersion => _currentVersion;
  String get localDeviceId => _localDeviceId;
  String get latestVersion => _latestVersion;
  String get releaseNotes => _releaseNotes;
  String get updateDownloadUrl => _updateDownloadUrl;
  String get updateBuildDate => _updateBuildDate;
  bool get updateAvailable => _updateAvailable;
  bool get updateChecked => _updateChecked;
  bool get checkingUpdate => _checkingUpdate;

  void restoreLocal() {
    if (_initialized) return;
    _initialized = true;
    final serverUrl = bind.mainGetLocalOption(key: _kServerUrl).trim();
    final idServer =
        bind.mainGetOptionSync(key: 'custom-rendezvous-server').trim();
    _idServer = bind.mainGetLocalOption(key: _kIdServer).trim();
    _relayServer = bind.mainGetLocalOption(key: _kRelayServer).trim();
    _publicKey = bind.mainGetLocalOption(key: _kPublicKey).trim();
    // The normal RustDesk settings can also edit the server fields. If they
    // no longer match the configuration fetched for this client, ask for the
    // server address again instead of using a half-updated configuration.
    _configured = serverUrl.isNotEmpty &&
        idServer.isNotEmpty &&
        idServer == _idServer &&
        bind.mainGetOptionSync(key: 'relay-server').trim() == _relayServer &&
        bind.mainGetOptionSync(key: 'key').trim() == _publicKey &&
        bind.mainGetOptionSync(key: 'api-server').trim() ==
            bind.mainGetLocalOption(key: _kApiServer).trim();
    if (!_configured) return;
    _serverUrl = serverUrl;
    _apiServer = bind.mainGetLocalOption(key: _kApiServer).trim();
    if (_apiServer.isEmpty) _apiServer = _serverUrl;
    _serverName = bind.mainGetLocalOption(key: _kServerName).trim();
    _accessToken = bind.mainGetLocalOption(key: _kAccessToken).trim();
    final userJson = bind.mainGetLocalOption(key: _kUser);
    if (userJson.isNotEmpty) {
      try {
        final decoded = jsonDecode(userJson);
        if (decoded is Map) {
          _user = ManagedUser.fromJson(Map<String, dynamic>.from(decoded));
        }
      } catch (_) {}
    }
    _loggedIn = _accessToken.isNotEmpty;
    unawaited(checkForUpdate());
    unawaited(refreshLocalDeviceId());
  }

  Future<void> refreshLocalDeviceId() async {
    try {
      final id = (await bind.mainGetMyId()).trim();
      if (id.isNotEmpty && id != _localDeviceId) {
        _localDeviceId = id;
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> onLocalDeviceIdChanged() async {
    await refreshLocalDeviceId();
    if (!_configured || !_loggedIn) return;
    await _bindCurrentDevice();
    await refreshDevices();
  }

  Future<void> configureServer(String rawAddress) async {
    final normalized = normalizeServerAddress(rawAddress);
    final config = await ManagedApiClient.bootstrap(normalized);
    await _applyServerConfig(config);

    _serverUrl = config.serverUrl;
    _apiServer = config.apiServer;
    _serverName = config.serverName.isEmpty
        ? Uri.parse(config.serverUrl).host
        : config.serverName;
    _idServer = config.idServer;
    _relayServer = config.relayServer;
    _publicKey = config.publicKey;
    await _writeServerPrefs();

    _configured = true;
    _loggedIn = false;
    _accessToken = '';
    _user = null;
    _devices = const [];
    _devicesError = null;
    _dingTalkBound = false;
    _dingTalkNick = '';
    _updateAvailable = false;
    _updateChecked = false;
    _latestVersion = '';
    _releaseNotes = '';
    _updateDownloadUrl = '';
    _updateBuildDate = '';
    await _clearStoredAuth();
    notifyListeners();
    unawaited(checkForUpdate());
    unawaited(refreshLocalDeviceId());
  }

  Future<void> login(String username, String password) async {
    if (!_configured) {
      throw ManagedApiException('Connect to server first');
    }
    final result = await ManagedApiClient.login(
      _apiServer,
      username.trim(),
      password,
    );
    _accessToken = result.accessToken;
    _user = result.user;
    _loggedIn = true;
    _devices = const [];
    _devicesError = null;
    _deviceBindingError = null;
    await _writeAuthPrefs();
    await _bindCurrentDevice();
    await _refreshDingTalkBindingQuietly();
    notifyListeners();
  }

  Future<void> register(
    String inviteCode,
    String username,
    String password,
    String displayName,
  ) async {
    if (!_configured) {
      throw ManagedApiException('Connect to server first');
    }
    final result = await ManagedApiClient.register(
      _apiServer,
      inviteCode.trim(),
      username.trim(),
      password,
      displayName.trim(),
    );
    _accessToken = result.accessToken;
    _user = result.user;
    _loggedIn = true;
    _devices = const [];
    _devicesError = null;
    _deviceBindingError = null;
    await _writeAuthPrefs();
    await _bindCurrentDevice();
    await _refreshDingTalkBindingQuietly();
    notifyListeners();
  }

  Future<ManagedDingTalkStart> startDingTalkLogin() {
    if (!_configured) {
      throw ManagedApiException('Connect to server first');
    }
    return ManagedApiClient.startDingTalk(_apiServer);
  }

  Future<ManagedDingTalkStart> startDingTalkBind() {
    if (!_configured || !_loggedIn) {
      throw ManagedApiException('Connect to server first');
    }
    return ManagedApiClient.startDingTalk(_apiServer,
        accessToken: _accessToken);
  }

  Future<ManagedDingTalkPoll> pollDingTalk(
    String state,
    String pollToken,
  ) {
    return ManagedApiClient.pollDingTalk(_apiServer, state, pollToken);
  }

  Future<void> completeDingTalkLogin(ManagedLoginResult result) async {
    if (!_configured) {
      throw ManagedApiException('Connect to server first');
    }
    _accessToken = result.accessToken;
    _user = result.user;
    _loggedIn = true;
    _devices = const [];
    _devicesError = null;
    _deviceBindingError = null;
    await _writeAuthPrefs();
    await _bindCurrentDevice();
    await _refreshDingTalkBindingQuietly();
    notifyListeners();
  }

  Future<void> refreshDingTalkBinding() async {
    if (!_loggedIn || _accessToken.isEmpty) return;
    final token = _accessToken;
    final binding = await ManagedApiClient.dingTalkBinding(_apiServer, token);
    if (!_loggedIn || _accessToken != token) return;
    _dingTalkBound = binding['bound'] == true;
    _dingTalkNick = '${binding['nick'] ?? ''}';
    notifyListeners();
  }

  Future<void> _refreshDingTalkBindingQuietly() async {
    try {
      await refreshDingTalkBinding();
    } catch (_) {}
  }

  Future<String?> checkForUpdate() async {
    if (!_configured) return null;
    final apiServer = _apiServer;
    _checkingUpdate = true;
    notifyListeners();
    try {
      final current = (await bind.mainGetVersion()).trim();
      if (!_configured || _apiServer != apiServer) return null;
      _currentVersion = current;
      final info = await ManagedApiClient.latestVersion(
        apiServer,
        platform:
            defaultTargetPlatform == TargetPlatform.android ? 'android' : null,
      );
      if (!_configured || _apiServer != apiServer) return null;
      _updateChecked = true;
      if (info == null) {
        _latestVersion = '';
        _releaseNotes = '';
        _updateDownloadUrl = '';
        _updateBuildDate = '';
        _updateAvailable = false;
        return null;
      }
      _latestVersion = info.version;
      _releaseNotes = info.releaseNotes;
      _updateBuildDate = info.buildDate;
      _updateDownloadUrl = info.downloadUrl.isEmpty
          ? '$apiServer/download/client'
          : info.downloadUrl;
      _updateAvailable = _isNewerVersion(info.version, current);
      return null;
    } catch (error) {
      return error is ManagedApiException
          ? error.displayText
          : error.toString();
    } finally {
      _checkingUpdate = false;
      notifyListeners();
    }
  }

  bool _isNewerVersion(String latest, String current) {
    List<int> parts(String value) => value
        .split('+')
        .first
        .split('-')
        .first
        .split('.')
        .map((part) => int.tryParse(part.trim()) ?? 0)
        .toList();
    final latestParts = parts(latest);
    final currentParts = parts(current);
    final length = latestParts.length > currentParts.length
        ? latestParts.length
        : currentParts.length;
    for (var i = 0; i < length; i++) {
      final left = i < latestParts.length ? latestParts[i] : 0;
      final right = i < currentParts.length ? currentParts[i] : 0;
      if (left != right) return left > right;
    }
    return false;
  }

  Future<void> setPassword(
    String newPassword, {
    String currentPassword = '',
  }) async {
    if (!_configured || !_loggedIn) {
      throw ManagedApiException('Connect to server first');
    }
    await ManagedApiClient.setPassword(
      _apiServer,
      _accessToken,
      newPassword,
      currentPassword: currentPassword,
    );
    if (_user != null) {
      _user = _user!.withPasswordSet();
    }
    notifyListeners();
  }

  Future<void> verifyInvite(String inviteCode) async {
    if (!_configured) {
      throw ManagedApiException('Connect to server first');
    }
    await ManagedApiClient.verifyInvite(_apiServer, inviteCode.trim());
  }

  Future<void> checkDeviceIdAvailable(String id) async {
    if (!_configured || !_loggedIn) {
      throw ManagedApiException('Connect to server first');
    }
    await ManagedApiClient.checkDeviceIdAvailable(
      _apiServer,
      _accessToken,
      id.trim(),
    );
  }

  Future<void> refreshDevices() async {
    if (!_loggedIn || _loadingDevices) return;
    _loadingDevices = true;
    _devicesError = null;
    notifyListeners();
    try {
      if (_deviceBindingError != null) {
        _deviceBindingError = null;
        await _bindCurrentDevice();
      }
      _devices = await ManagedApiClient.fetchDevices(_apiServer, _accessToken);
    } on ManagedApiException catch (error) {
      if (error.isUnauthorized) {
        await _clearSession(clearRememberedPasswords: true);
        return;
      }
      _devicesError = error.displayText;
    } catch (error) {
      _devicesError = error.toString();
    } finally {
      _loadingDevices = false;
      notifyListeners();
    }
  }

  Future<void> logout({bool clearServer = false}) async {
    final token = _accessToken;
    final apiServer = _apiServer;
    final devices = List<ManagedDevice>.from(_devices);
    await _clearSession(
      clearRememberedPasswords: true,
      devices: devices,
    );
    if (token.isNotEmpty && apiServer.isNotEmpty) {
      unawaited(_revokeSession(apiServer, token));
    }
    if (clearServer) {
      _configured = false;
      _serverUrl = '';
      _apiServer = '';
      _serverName = '';
      _idServer = '';
      _relayServer = '';
      _publicKey = '';
      _updateAvailable = false;
      _updateChecked = false;
      _latestVersion = '';
      _releaseNotes = '';
      _updateDownloadUrl = '';
      _updateBuildDate = '';
      _currentVersion = '';
      await _clearServerPrefs();
      await _clearStoredServer();
    }
    notifyListeners();
  }

  Future<void> _bindCurrentDevice() async {
    _deviceBindingError = null;
    try {
      final id = (await bind.mainGetMyId()).trim();
      if (id.isEmpty) {
        _deviceBindingError = 'Server response is invalid';
        return;
      }
      final uuid = (await bind.mainGetUuid()).trim();
      await ManagedApiClient.bindDevice(
        _apiServer,
        _accessToken,
        id,
        uuid: uuid,
      );
    } on ManagedApiException catch (error) {
      _deviceBindingError = error.displayText;
    } catch (error) {
      _deviceBindingError = error.toString();
    }
  }

  Future<void> _revokeSession(String apiServer, String token) async {
    try {
      await ManagedApiClient.logout(apiServer, token);
    } catch (_) {}
  }

  Future<void> _clearSession({
    required bool clearRememberedPasswords,
    List<ManagedDevice>? devices,
  }) async {
    _accessToken = '';
    _user = null;
    _loggedIn = false;
    _devices = const [];
    _devicesError = null;
    _deviceBindingError = null;
    _dingTalkBound = false;
    _dingTalkNick = '';
    await _clearStoredAuth();
    if (clearRememberedPasswords) {
      await _forgetPasswords(devices ?? const []);
    }
  }

  Future<void> _forgetPasswords(Iterable<ManagedDevice> devices) async {
    for (final device in devices) {
      try {
        if (await bind.mainPeerHasPassword(id: device.rustdeskId)) {
          await bind.mainForgetPassword(id: device.rustdeskId);
        }
      } catch (_) {}
    }
  }

  Future<void> _applyServerConfig(ManagedServerConfig config) async {
    // Set custom-rendezvous-server last. The Rust side waits for it before
    // registering with a rendezvous server, so the public key must already
    // be in place when it is written.
    await bind.mainSetOption(key: 'relay-server', value: config.relayServer);
    await bind.mainSetOption(key: 'api-server', value: config.apiServer);
    await bind.mainSetOption(key: 'key', value: config.publicKey);
    await bind.mainSetOption(
      key: 'custom-rendezvous-server',
      value: config.idServer,
    );
  }

  Future<void> _clearServerPrefs() async {
    await bind.mainSetOption(key: 'custom-rendezvous-server', value: '');
    await bind.mainSetOption(key: 'relay-server', value: '');
    await bind.mainSetOption(key: 'api-server', value: '');
    await bind.mainSetOption(key: 'key', value: '');
  }

  Future<void> _writeServerPrefs() async {
    await bind.mainSetLocalOption(key: _kServerUrl, value: _serverUrl);
    await bind.mainSetLocalOption(key: _kApiServer, value: _apiServer);
    await bind.mainSetLocalOption(key: _kServerName, value: _serverName);
    await bind.mainSetLocalOption(key: _kIdServer, value: _idServer);
    await bind.mainSetLocalOption(key: _kRelayServer, value: _relayServer);
    await bind.mainSetLocalOption(key: _kPublicKey, value: _publicKey);
  }

  Future<void> _clearStoredServer() async {
    await bind.mainSetLocalOption(key: _kServerUrl, value: '');
    await bind.mainSetLocalOption(key: _kApiServer, value: '');
    await bind.mainSetLocalOption(key: _kServerName, value: '');
    await bind.mainSetLocalOption(key: _kIdServer, value: '');
    await bind.mainSetLocalOption(key: _kRelayServer, value: '');
    await bind.mainSetLocalOption(key: _kPublicKey, value: '');
  }

  Future<void> _writeAuthPrefs() async {
    await bind.mainSetLocalOption(key: _kAccessToken, value: _accessToken);
    await bind.mainSetLocalOption(
      key: _kUser,
      value: _user == null ? '' : jsonEncode(_user!.toJson()),
    );
  }

  Future<void> _clearStoredAuth() async {
    await bind.mainSetLocalOption(key: _kAccessToken, value: '');
    await bind.mainSetLocalOption(key: _kUser, value: '');
  }
}
