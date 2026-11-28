import 'package:flutter_test/flutter_test.dart';
import 'package:testing/config/app_config.dart';
import 'package:testing/services/notification_service.dart';

void main() {
  group('notificationTargetFromPayload', () {
    test('maps known screens', () {
      expect(
        notificationTargetFromPayload(<String, dynamic>{'screen': 'home'}),
        NotificationTarget.home,
      );
      expect(
        notificationTargetFromPayload(
            <String, dynamic>{'screen': ' Messages '}),
        NotificationTarget.messages,
      );
    });

    test('ignores missing, unknown or malformed values', () {
      expect(notificationTargetFromPayload(<String, dynamic>{}), isNull);
      expect(
        notificationTargetFromPayload(<String, dynamic>{'screen': 'admin'}),
        isNull,
      );
      expect(
        notificationTargetFromPayload(<String, dynamic>{'screen': 42}),
        isNull,
      );
    });
  });

  test('invite message names the app and includes the download link', () {
    const url = 'https://example.com/download';
    final message = AppConfig.inviteMessage(url);
    expect(message, contains(AppConfig.appName));
    expect(message, contains(url));
  });

  test('download link prefers the server value over the website', () {
    // No --dart-define values are set in tests.
    expect(
      AppConfig.resolveDownloadUrl(serverUrl: ' https://srv.example/app '),
      'https://srv.example/app',
    );
    expect(AppConfig.resolveDownloadUrl(serverUrl: ''), AppConfig.websiteUrl);
    expect(AppConfig.resolveDownloadUrl(), AppConfig.websiteUrl);
  });
}
