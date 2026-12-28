import 'package:flutter_hbb/managed/managed_api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('normalizeServerAddress', () {
    test('defaults to HTTPS and keeps an explicit port', () {
      expect(
        normalizeServerAddress('rd.example.com:8443/'),
        'https://rd.example.com:8443',
      );
    });

    test('accepts an explicit HTTPS address', () {
      expect(
        normalizeServerAddress('https://rd.example.com'),
        'https://rd.example.com',
      );
    });

    test('accepts an explicit HTTP address', () {
      expect(
        normalizeServerAddress('http://rd.example.com'),
        'http://rd.example.com',
      );
    });

    test('rejects non-HTTP schemes', () {
      expect(
        () => normalizeServerAddress('ftp://rd.example.com'),
        throwsA(
          isA<ManagedApiException>().having(
            (error) => error.message,
            'message',
            'Server must use HTTP or HTTPS',
          ),
        ),
      );
    });

    test('rejects addresses with a path', () {
      expect(
        () => normalizeServerAddress('rd.example.com/rustdesk'),
        throwsA(isA<ManagedApiException>()),
      );
    });
  });

  test('accepts an HTTP API server URL from bootstrap', () {
    expect(
      () => validateApiServerUrl('http://rd.example.com'),
      returnsNormally,
    );
  });

  test('rejects a non-HTTP API server URL from bootstrap', () {
    expect(
      () => validateApiServerUrl('ftp://rd.example.com'),
      throwsA(isA<ManagedApiException>()),
    );
  });

  test('parses camelCase and snake_case device fields', () {
    final devices = ManagedApiClient.parseDeviceList({
      'items': [
        {
          'rustdeskId': '123 456 789',
          'name': 'Office PC',
          'alias': 'Office PC',
          'hostname': 'Office-Win',
          'username': 'alice',
          'platform': 'Windows',
          'online': true,
        },
        {
          'rustdesk_id': '987654321',
          'display_name': 'Lab Mac',
          'is_online': 0,
          'last_seen': '2026-12-25T14:00:00+08:00',
        },
      ],
    });

    expect(devices, hasLength(2));
    expect(devices[0].rustdeskId, '123 456 789');
    expect(devices[0].online, isTrue);
    expect(devices[0].alias, 'Office PC');
    expect(devices[0].hostname, 'Office-Win');
    expect(devices[0].username, 'alice');
    expect(devices[1].name, 'Lab Mac');
    expect(devices[1].online, isFalse);
    expect(devices[1].lastSeen, '2026-12-25T14:00:00+08:00');
  });

  test('leaves online unknown when the server omits it', () {
    final devices = ManagedApiClient.parseDeviceList([
      {'id': '123456789', 'name': 'PC'},
    ]);

    expect(devices.single.rustdeskId, '123456789');
    expect(devices.single.online, isNull);
  });

  test('rejects devices without a RustDesk ID', () {
    expect(
      () => ManagedApiClient.parseDeviceList([
        {'name': 'Broken device'},
      ]),
      throwsA(
        isA<ManagedApiException>().having(
          (error) => error.message,
          'message',
          'Server response is invalid',
        ),
      ),
    );
  });

  test('parses the administrator flag from a user', () {
    expect(
      ManagedUser.fromJson({
        'username': 'admin',
        'displayName': 'Administrator',
        'isAdmin': true,
      }).isAdmin,
      isTrue,
    );
    expect(
      ManagedUser.fromJson({'username': 'alice'}).isAdmin,
      isFalse,
    );
  });
}
