import 'dart:convert';

import '../utils/http_service.dart' as http;

class ManagedApiException implements Exception {
  ManagedApiException(this.message, {this.statusCode, this.detail});

  final String message;
  final int? statusCode;
  final String? detail;

  bool get isUnauthorized => statusCode == 401;

  String get displayText {
    final extra = detail?.trim() ?? '';
    return extra.isEmpty ? message : '$message\n$extra';
  }

  @override
  String toString() => displayText;
}

class ManagedServerConfig {
  ManagedServerConfig({
    required this.serverUrl,
    required this.serverName,
    required this.idServer,
    required this.relayServer,
    required this.apiServer,
    required this.publicKey,
  });

  final String serverUrl;
  final String serverName;
  final String idServer;
  final String relayServer;
  final String apiServer;
  final String publicKey;
}

class ManagedUser {
  ManagedUser({
    required this.id,
    required this.username,
    required this.displayName,
    this.isAdmin = false,
    this.hasPassword = true,
  });

  final String id;
  final String username;
  final String displayName;
  final bool isAdmin;
  final bool hasPassword;

  String get label =>
      displayName.trim().isEmpty ? username : displayName.trim();

  factory ManagedUser.fromJson(Map<String, dynamic> data) {
    final username = _readString(data, const ['username', 'userName', 'login']);
    final displayName = _readString(
      data,
      const ['displayName', 'display_name', 'nickname', 'name'],
      fallback: username,
    );
    return ManagedUser(
      id: _readString(data, const ['id', 'userId', 'user_id']),
      username: username,
      displayName: displayName,
      isAdmin: _readNullableBool(data, const ['isAdmin', 'is_admin']) ?? false,
      hasPassword:
          _readNullableBool(data, const ['hasPassword', 'has_password']) ??
              true,
    );
  }

  ManagedUser withPasswordSet() => ManagedUser(
        id: id,
        username: username,
        displayName: displayName,
        isAdmin: isAdmin,
        hasPassword: true,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'username': username,
        'displayName': displayName,
        'isAdmin': isAdmin,
        'hasPassword': hasPassword,
      };
}

class ManagedLoginResult {
  ManagedLoginResult({
    required this.accessToken,
    required this.refreshToken,
    required this.user,
  });

  final String accessToken;
  final String refreshToken;
  final ManagedUser user;
}

class ManagedDingTalkStart {
  ManagedDingTalkStart({
    required this.state,
    required this.pollToken,
    required this.authorizeUrl,
    required this.expiresIn,
  });

  final String state;
  final String pollToken;
  final String authorizeUrl;
  final int expiresIn;
}

class ManagedDingTalkPoll {
  ManagedDingTalkPoll({
    required this.status,
    this.login,
    this.bound = false,
    this.message,
  });

  final String status;
  final ManagedLoginResult? login;
  final bool bound;
  final String? message;
}

class ManagedVersionInfo {
  ManagedVersionInfo({
    required this.version,
    required this.buildDate,
    required this.releaseNotes,
    required this.downloadUrl,
    required this.sha256,
    required this.size,
  });

  final String version;
  final String buildDate;
  final String releaseNotes;
  final String downloadUrl;
  final String sha256;
  final int size;
}

class ManagedDevice {
  ManagedDevice({
    required this.id,
    required this.rustdeskId,
    required this.name,
    required this.platform,
    required this.online,
    required this.lastSeen,
    this.alias = '',
    this.hostname = '',
    this.username = '',
  });

  final String id;
  final String rustdeskId;
  final String name;
  final String platform;
  final bool? online;
  final String lastSeen;
  final String alias;
  final String hostname;
  final String username;

  factory ManagedDevice.fromJson(Map<String, dynamic> data) {
    final rustdeskId = _readString(
      data,
      const ['rustdeskId', 'rustdesk_id', 'peerId', 'peer_id'],
    );
    final id = _readString(data, const ['id', 'deviceId', 'device_id']);
    final peerId = rustdeskId.isNotEmpty ? rustdeskId : id;
    if (peerId.isEmpty) {
      throw ManagedApiException('Server response is invalid');
    }
    return ManagedDevice(
      id: id.isEmpty ? peerId : id,
      rustdeskId: peerId,
      name: _readString(
        data,
        const ['name', 'alias', 'displayName', 'display_name', 'hostname'],
        fallback: peerId,
      ),
      platform: _readString(data, const ['platform', 'os', 'system']),
      online:
          _readNullableBool(data, const ['online', 'isOnline', 'is_online']),
      lastSeen: _readString(
        data,
        const ['lastSeen', 'last_seen', 'lastOnline', 'last_online'],
      ),
      alias: _readString(data, const ['alias']),
      hostname: _readString(data, const ['hostname', 'hostName']),
      username: _readString(data, const ['username', 'userName']),
    );
  }
}

String normalizeServerAddress(String input) {
  var value = input.trim();
  if (value.isEmpty) {
    throw ManagedApiException('Server address is required');
  }
  if (RegExp(r'\s').hasMatch(value)) {
    throw ManagedApiException('Invalid server address');
  }
  if (!value.contains('://')) {
    value = 'https://$value';
  }
  final uri = Uri.tryParse(value);
  if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty) {
    throw ManagedApiException('Invalid server address');
  }
  if (uri.scheme != 'http' && uri.scheme != 'https') {
    throw ManagedApiException('Server must use HTTP or HTTPS');
  }
  if ((uri.path.isNotEmpty && uri.path != '/') ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw ManagedApiException('Invalid server address');
  }
  return Uri(
    scheme: uri.scheme,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
  ).toString();
}

void validateApiServerUrl(String apiServer) {
  final uri = Uri.tryParse(apiServer);
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw ManagedApiException('Server response is invalid');
  }
}

class ManagedApiClient {
  static Future<ManagedServerConfig> bootstrap(String serverUrl) async {
    final response = await _request(
      () => http.get(_uri(serverUrl, '/api/client/bootstrap')),
    );
    _ensureSuccess(response);
    final data = _decodeObject(response);
    final idServer = _readString(
      data,
      const ['idServer', 'id_server'],
    );
    final publicKey = _readString(
      data,
      const [
        'serverPublicKey',
        'server_public_key',
        'publicKey',
        'public_key',
        'key'
      ],
    );
    if (idServer.isEmpty || publicKey.isEmpty) {
      throw ManagedApiException('Server response is invalid');
    }
    final apiServer = _readString(
      data,
      const ['apiServer', 'api_server'],
      fallback: serverUrl,
    );
    validateApiServerUrl(apiServer);
    return ManagedServerConfig(
      serverUrl: serverUrl,
      serverName: _readString(data, const ['serverName', 'server_name']),
      idServer: idServer,
      relayServer: _readString(
        data,
        const ['relayServer', 'relay_server'],
        fallback: idServer,
      ),
      apiServer: _trimTrailingSlash(apiServer),
      publicKey: publicKey,
    );
  }

  static Future<ManagedLoginResult> login(
    String apiServer,
    String username,
    String password,
  ) async {
    final response = await _request(
      () => http.post(
        _uri(apiServer, '/api/client/login'),
        headers: _jsonHeaders,
        body: jsonEncode({'username': username, 'password': password}),
      ),
    );
    _ensureSuccess(response);
    return _loginResult(response);
  }

  static Future<ManagedLoginResult> register(
    String apiServer,
    String inviteCode,
    String username,
    String password,
    String displayName,
  ) async {
    final response = await _request(
      () => http.post(
        _uri(apiServer, '/api/client/register'),
        headers: _jsonHeaders,
        body: jsonEncode({
          'inviteCode': inviteCode,
          'username': username,
          'password': password,
          'displayName': displayName,
        }),
      ),
    );
    _ensureSuccess(response);
    return _loginResult(response);
  }

  static Future<ManagedDingTalkStart> startDingTalk(
    String apiServer, {
    String? accessToken,
  }) async {
    final path = accessToken == null
        ? '/api/client/dingtalk/login/start'
        : '/api/client/dingtalk/bind/start';
    final response = await _request(
      () => http.post(
        _uri(apiServer, path),
        headers: accessToken == null ? _jsonHeaders : _authHeaders(accessToken),
      ),
    );
    _ensureSuccess(response);
    final data = _decodeObject(response);
    final state = _readString(data, const ['state']);
    final pollToken = _readString(data, const ['pollToken', 'poll_token']);
    final authorizeUrl =
        _readString(data, const ['authorizeUrl', 'authorize_url']);
    final expiresIn = data['expiresIn'] is int
        ? data['expiresIn'] as int
        : int.tryParse('${data['expiresIn'] ?? ''}') ?? 300;
    if (state.isEmpty || pollToken.isEmpty || authorizeUrl.isEmpty) {
      throw ManagedApiException('Server response is invalid');
    }
    return ManagedDingTalkStart(
      state: state,
      pollToken: pollToken,
      authorizeUrl: authorizeUrl,
      expiresIn: expiresIn,
    );
  }

  static Future<ManagedDingTalkPoll> pollDingTalk(
    String apiServer,
    String state,
    String pollToken,
  ) async {
    final query = Uri(queryParameters: {
      'state': state,
      'pollToken': pollToken,
    }).query;
    final response = await _request(
      () => http.get(
        _uri(apiServer, '/api/client/dingtalk/poll?$query'),
        headers: _jsonHeaders,
      ),
    );
    _ensureSuccess(response);
    final data = _decodeObject(response);
    final status = _readString(data, const ['status']);
    if (status == 'success' && data.containsKey('accessToken')) {
      return ManagedDingTalkPoll(status: status, login: _loginResult(response));
    }
    return ManagedDingTalkPoll(
      status: status,
      bound: data['bound'] == true,
      message: _readString(data, const ['message']),
    );
  }

  static Future<Map<String, dynamic>> dingTalkBinding(
    String apiServer,
    String accessToken,
  ) async {
    final response = await _request(
      () => http.get(
        _uri(apiServer, '/api/client/dingtalk/binding'),
        headers: _authHeaders(accessToken),
      ),
    );
    _ensureSuccess(response);
    return _decodeObject(response);
  }

  static Future<ManagedVersionInfo?> latestVersion(
    String apiServer, {
    String? platform,
  }) async {
    final path = platform == null
        ? '/api/client/latest-version'
        : '/api/client/latest-version?platform=${Uri.encodeQueryComponent(platform)}';
    final response = await _request(
      () => http.get(
        _uri(apiServer, path),
        headers: _jsonHeaders,
      ),
    );
    if (response.statusCode == 404) return null;
    _ensureSuccess(response);
    final data = _decodeObject(response);
    final version = _readString(data, const ['version']);
    if (version.isEmpty) return null;
    return ManagedVersionInfo(
      version: version,
      buildDate: _readString(data, const ['buildDate', 'build_date']),
      releaseNotes: _readString(data, const ['releaseNotes', 'release_notes']),
      downloadUrl: _readString(data, const ['downloadUrl', 'download_url']),
      sha256: _readString(data, const ['sha256']),
      size: data['size'] is int
          ? data['size'] as int
          : int.tryParse('${data['size'] ?? ''}') ?? 0,
    );
  }

  static Future<void> setPassword(
    String apiServer,
    String accessToken,
    String newPassword, {
    String currentPassword = '',
  }) async {
    final payload = <String, dynamic>{'newPassword': newPassword};
    if (currentPassword.isNotEmpty) {
      payload['currentPassword'] = currentPassword;
    }
    final response = await _request(
      () => http.post(
        _uri(apiServer, '/api/client/account/password'),
        headers: _authHeaders(accessToken),
        body: jsonEncode(payload),
      ),
    );
    _ensureSuccess(response);
  }

  static ManagedLoginResult _loginResult(http.Response response) {
    final data = _decodeObject(response);
    final accessToken = _readString(
      data,
      const ['accessToken', 'access_token', 'token'],
    );
    if (accessToken.isEmpty) {
      throw ManagedApiException('Server response is invalid');
    }
    final userJson = data['user'];
    if (userJson is! Map) {
      throw ManagedApiException('Server response is invalid');
    }
    final user = ManagedUser.fromJson(Map<String, dynamic>.from(userJson));
    if (user.username.isEmpty) {
      throw ManagedApiException('Server response is invalid');
    }
    return ManagedLoginResult(
      accessToken: accessToken,
      refreshToken: _readString(
        data,
        const ['refreshToken', 'refresh_token'],
      ),
      user: user,
    );
  }

  static Future<void> bindDevice(
    String apiServer,
    String accessToken,
    String id, {
    String uuid = '',
  }) async {
    final response = await _request(
      () => http.post(
        _uri(apiServer, '/api/client/devices/bind'),
        headers: _authHeaders(accessToken),
        body: jsonEncode({'id': id, 'uuid': uuid}),
      ),
    );
    _ensureSuccess(response);
  }

  static Future<void> verifyInvite(
    String apiServer,
    String inviteCode,
  ) async {
    final response = await _request(
      () => http.post(
        _uri(apiServer, '/api/client/invite/verify'),
        headers: _jsonHeaders,
        body: jsonEncode({'inviteCode': inviteCode}),
      ),
    );
    _ensureSuccess(response);
  }

  static Future<void> checkDeviceIdAvailable(
    String apiServer,
    String accessToken,
    String id,
  ) async {
    final response = await _request(
      () => http.post(
        _uri(apiServer, '/api/client/devices/check-id'),
        headers: _authHeaders(accessToken),
        body: jsonEncode({'id': id}),
      ),
    );
    _ensureSuccess(response);
  }

  static Future<List<ManagedDevice>> fetchDevices(
    String apiServer,
    String accessToken,
  ) async {
    final response = await _request(
      () => http.get(
        _uri(apiServer, '/api/client/devices'),
        headers: _authHeaders(accessToken),
      ),
    );
    _ensureSuccess(response);
    try {
      return parseDeviceList(jsonDecode(utf8.decode(response.bodyBytes)));
    } on ManagedApiException {
      rethrow;
    } catch (_) {
      throw ManagedApiException('Server response is invalid');
    }
  }

  static Future<void> logout(String apiServer, String accessToken) async {
    await _request(
      () => http.post(
        _uri(apiServer, '/api/client/logout'),
        headers: _authHeaders(accessToken),
      ),
    );
  }

  static List<ManagedDevice> parseDeviceList(dynamic decoded) {
    dynamic items = decoded;
    if (items is Map) {
      items = items['items'] ?? items['devices'] ?? items['data'];
    }
    if (items is! List) {
      throw ManagedApiException('Server response is invalid');
    }
    final result = <ManagedDevice>[];
    for (final item in items) {
      if (item is! Map) {
        throw ManagedApiException('Server response is invalid');
      }
      result.add(ManagedDevice.fromJson(Map<String, dynamic>.from(item)));
    }
    return result;
  }

  static const _jsonHeaders = {
    'Content-Type': 'application/json',
    'Accept': 'application/json',
  };

  static Map<String, String> _authHeaders(String token) => {
        ..._jsonHeaders,
        'Authorization': 'Bearer $token',
      };

  static Uri _uri(String base, String path) =>
      Uri.parse('${_trimTrailingSlash(base)}$path');

  static String _trimTrailingSlash(String value) {
    var result = value.trim();
    while (result.endsWith('/')) {
      result = result.substring(0, result.length - 1);
    }
    return result;
  }

  static Future<http.Response> _request(
    Future<http.Response> Function() request,
  ) async {
    try {
      return await request();
    } on ManagedApiException {
      rethrow;
    } catch (error) {
      throw ManagedApiException(
        'Unable to reach the server',
        detail: error.toString(),
      );
    }
  }

  static void _ensureSuccess(http.Response response) {
    final code = response.statusCode;
    if (code >= 200 && code < 300) {
      return;
    }
    throw ManagedApiException(
      _responseMessage(response),
      statusCode: code,
    );
  }

  static Map<String, dynamic> _decodeObject(http.Response response) {
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}
    throw ManagedApiException('Server response is invalid');
  }

  static String _responseMessage(http.Response response) {
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map) {
        final message = _readString(
          Map<String, dynamic>.from(decoded),
          const ['message', 'error', 'msg'],
        );
        if (message.isNotEmpty) {
          return message;
        }
      }
    } catch (_) {}
    return 'Request failed: HTTP ${response.statusCode}';
  }
}

String _readString(
  Map<String, dynamic> data,
  List<String> keys, {
  String fallback = '',
}) {
  for (final key in keys) {
    final value = data[key];
    if (value is String && value.trim().isNotEmpty) {
      return value.trim();
    }
    if (value is num) {
      return value.toString();
    }
  }
  return fallback;
}

bool? _readNullableBool(Map<String, dynamic> data, List<String> keys) {
  for (final key in keys) {
    final value = data[key];
    if (value is bool) {
      return value;
    }
    if (value is num) {
      return value != 0;
    }
    if (value is String) {
      final normalized = value.trim().toLowerCase();
      if (['true', '1', 'yes', 'y', 'online'].contains(normalized)) {
        return true;
      }
      if (['false', '0', 'no', 'n', 'offline'].contains(normalized)) {
        return false;
      }
    }
  }
  return null;
}
