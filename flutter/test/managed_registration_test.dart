import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_hbb/managed/managed_api.dart';
import 'package:flutter_test/flutter_test.dart';

class _CapturedRequest {
  _CapturedRequest(this.path, this.headers, this.body);

  final String path;
  final Map<String, String> headers;
  final Map<String, dynamic> body;
}

void main() {
  late HttpServer server;
  late StreamSubscription<HttpRequest> subscription;
  final requests = <_CapturedRequest>[];
  var responseStatus = 200;
  var responseBody = <String, dynamic>{};

  setUp(() async {
    requests.clear();
    responseStatus = 200;
    responseBody = {};
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    subscription = server.listen((request) async {
      final raw = await utf8.decoder.bind(request).join();
      requests.add(
        _CapturedRequest(
          request.uri.path,
          request.headers.value('authorization') == null
              ? {}
              : {'authorization': request.headers.value('authorization')!},
          raw.isEmpty ? {} : Map<String, dynamic>.from(jsonDecode(raw)),
        ),
      );
      request.response.statusCode = responseStatus;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(responseBody));
      await request.response.close();
    });
  });

  tearDown(() async {
    await subscription.cancel();
    await server.close(force: true);
  });

  test('registers with an invitation and parses the login response', () async {
    responseBody = {
      'accessToken': 'new-token',
      'user': {
        'username': 'alice',
        'displayName': 'Alice',
      },
    };

    final result = await ManagedApiClient.register(
      'http://127.0.0.1:${server.port}',
      'ABCD234567',
      'alice',
      'secret123',
      'Alice',
    );

    expect(result.accessToken, 'new-token');
    expect(result.user.username, 'alice');
    expect(requests.single.path, '/api/client/register');
    expect(requests.single.headers['authorization'], isNull);
    expect(requests.single.body['inviteCode'], 'ABCD234567');
    expect(requests.single.body['username'], 'alice');
    expect(requests.single.body['password'], 'secret123');
    expect(requests.single.body['displayName'], 'Alice');
  });

  test('bootstrap accepts an HTTP API server address', () async {
    responseBody = {
      'serverName': 'Test Server',
      'idServer': 'id.example.test',
      'relayServer': 'relay.example.test',
      'apiServer': 'http://127.0.0.1:${server.port}',
      'publicKey': 'test-key',
    };

    final config = await ManagedApiClient.bootstrap(
      'http://127.0.0.1:${server.port}',
    );

    expect(config.apiServer, 'http://127.0.0.1:${server.port}');
    expect(requests.single.path, '/api/client/bootstrap');
  });

  test('verifies an invitation before registration', () async {
    responseBody = {'valid': true};

    await ManagedApiClient.verifyInvite(
      'http://127.0.0.1:${server.port}',
      'ABCD234567',
    );

    expect(requests.single.path, '/api/client/invite/verify');
    expect(requests.single.headers['authorization'], isNull);
    expect(requests.single.body['inviteCode'], 'ABCD234567');
  });

  test('exposes an invalid invitation from pre-check', () async {
    responseStatus = 400;
    responseBody = {'message': '邀请码已过期'};

    await expectLater(
      ManagedApiClient.verifyInvite(
        'http://127.0.0.1:${server.port}',
        'EXPIRED123',
      ),
      throwsA(
        isA<ManagedApiException>()
            .having((error) => error.statusCode, 'statusCode', 400)
            .having((error) => error.message, 'message', '邀请码已过期'),
      ),
    );
  });

  test('checks a new device ID with the access token', () async {
    responseBody = {'available': true};

    await ManagedApiClient.checkDeviceIdAvailable(
      'http://127.0.0.1:${server.port}',
      'admin-token',
      'NEWID1234',
    );

    expect(requests.single.path, '/api/client/devices/check-id');
    expect(requests.single.headers['authorization'], 'Bearer admin-token');
    expect(requests.single.body['id'], 'NEWID1234');
  });

  test('exposes a duplicate device ID conflict', () async {
    responseStatus = 409;
    responseBody = {'message': '设备 ID 已存在'};

    await expectLater(
      ManagedApiClient.checkDeviceIdAvailable(
        'http://127.0.0.1:${server.port}',
        'admin-token',
        'EXISTING123',
      ),
      throwsA(
        isA<ManagedApiException>()
            .having((error) => error.statusCode, 'statusCode', 409)
            .having((error) => error.message, 'message', '设备 ID 已存在'),
      ),
    );
  });

  test('binds the current device with the access token', () async {
    responseBody = {'ok': true, 'id': '123456789', 'owner': 'alice'};

    await ManagedApiClient.bindDevice(
      'http://127.0.0.1:${server.port}',
      'alice-token',
      '123456789',
      uuid: 'uuid-alice',
    );

    expect(requests.single.path, '/api/client/devices/bind');
    expect(requests.single.headers['authorization'], 'Bearer alice-token');
    expect(requests.single.body['id'], '123456789');
    expect(requests.single.body['uuid'], 'uuid-alice');
  });

  test('exposes a conflict from device binding', () async {
    responseStatus = 409;
    responseBody = {'message': '该设备已绑定到其他账号，请联系管理员'};

    await expectLater(
      ManagedApiClient.bindDevice(
        'http://127.0.0.1:${server.port}',
        'alice-token',
        '123456789',
      ),
      throwsA(
        isA<ManagedApiException>()
            .having((error) => error.statusCode, 'statusCode', 409)
            .having((error) => error.message, 'message', '该设备已绑定到其他账号，请联系管理员'),
      ),
    );
  });
}
