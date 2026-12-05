import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:testing/models/user.dart';
import 'package:testing/screens/guest_home_screen.dart';
import 'package:testing/screens/matches_screen.dart';
import 'package:testing/screens/member_profile_screen.dart';
import 'package:testing/services/api_service.dart';
import 'package:testing/services/app_update_service.dart';
import 'package:testing/widgets/profile_status.dart';

const User me = User(id: 2, email: 'alex@example.test', role: 'member', status: 'active');

http.Response ok(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: <String, String>{'content-type': 'application/json'},
    );

ApiService api(MockClient client, {Duration timeout = const Duration(seconds: 8)}) =>
    ApiService(client: client, baseUri: Uri.parse('https://api.test/api/'), timeout: timeout);

Future<void> settle(WidgetTester tester, [int steps = 6]) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

Map<String, Object?> person(int id, {String? name, String city = 'Lagos', String? region}) =>
    <String, Object?>{
      'user_id': id,
      'display_name': name ?? 'Person $id',
      'username': 'p$id',
      'age': 25,
      'city': city,
      'location_region': region,
      'bio': 'Bio $id',
      'avatar_url': '',
    };

void main() {
  group('network errors', () {
    test('no connection shows a friendly message without the API address', () async {
      final service = api(MockClient((_) async => throw http.ClientException(
            'SocketException: Failed host lookup',
            Uri.parse('https://api.test/api/profiles'),
          )));
      await expectLater(
        service.appConfig(),
        throwsA(isA<ApiException>()
            .having((ApiException e) => e.message, 'message', ApiException.noInternetMessage)
            .having((ApiException e) => e.toString(), 'toString', isNot(contains('api.test')))),
      );
    });

    test('any other transport failure is also reported as no connection', () async {
      final service = api(MockClient((_) async => throw StateError('TLS handshake failed')));
      await expectLater(
        service.appConfig(),
        throwsA(isA<ApiException>()
            .having((ApiException e) => e.message, 'message', ApiException.noInternetMessage)),
      );
    });

    test('a timeout asks the member to check their network', () async {
      final service = api(
        MockClient((_) => Completer<http.Response>().future),
        timeout: const Duration(milliseconds: 10),
      );
      await expectLater(
        service.appConfig(),
        throwsA(isA<ApiException>()
            .having((ApiException e) => e.message, 'message', ApiException.slowConnectionMessage)),
      );
    });

    test('server errors never show status codes or raw responses', () async {
      final html = api(MockClient((_) async => http.Response('<b>Fatal error</b> in /var/www', 500)));
      await expectLater(
        html.appConfig(),
        throwsA(isA<ApiException>()
            .having((ApiException e) => e.toString(), 'toString', 'Request failed. Please try again.')),
      );

      // e.g. a Wi-Fi sign-in page returned instead of the API.
      final portal = api(MockClient((_) async => http.Response('<html>Sign in</html>', 200)));
      await expectLater(
        portal.appConfig(),
        throwsA(isA<ApiException>()
            .having((ApiException e) => e.message, 'message', ApiException.unexpectedResponseMessage)),
      );
    });

    test('friendlyErrorMessage hides non-API errors', () {
      expect(friendlyErrorMessage(const ApiException('Nope')), 'Nope');
      expect(friendlyErrorMessage(Exception('http://127.0.0.1/Hookup/api/ failed')),
          ApiException.genericMessage);
      expect(friendlyErrorMessage(null), ApiException.genericMessage);
    });
  });

  group('app updates', () {
    test('compareVersions compares numerically and ignores build numbers', () {
      expect(compareVersions('1.10.0', '1.9.2'), greaterThan(0));
      expect(compareVersions('1.2', '1.2.0'), 0);
      expect(compareVersions('1.0.0+7', '1.0.0'), 0);
      expect(compareVersions('v2.0.0', '1.9.9'), greaterThan(0));
      expect(compareVersions('1.0.0', '1.0.1'), lessThan(0));
    });

    AppUpdateService service(Map<String, Object?> config, {String? installed = '1.0.0'}) =>
        AppUpdateService(
          apiService: api(MockClient((_) async => ok(<String, Object?>{'ok': true, 'data': config}))),
          installedVersion: () async => installed,
        );

    test('announces a newer server version with the configured download link', () async {
      final info = await service(<String, Object?>{
        'app_download_url': 'https://hookup.example/Hookup.apk',
        'latest_app_version': '1.2.0',
      }).check();
      expect(info.updateAvailable, isTrue);
      expect(info.downloadUrl, 'https://hookup.example/Hookup.apk');
    });

    test('no update when current, unannounced, or the version is unknown', () async {
      expect((await service(<String, Object?>{'latest_app_version': '1.0.0'}).check()).updateAvailable, isFalse);
      expect((await service(<String, Object?>{'latest_app_version': ''}).check()).updateAvailable, isFalse);
      expect(
        (await service(<String, Object?>{'latest_app_version': '9.0.0'}, installed: null).check()).updateAvailable,
        isFalse,
      );
    });

    test('offline: no update announced and the built-in link is used', () async {
      final info = await AppUpdateService(
        apiService: api(MockClient((_) async => throw http.ClientException('offline'))),
        installedVersion: () async => '1.0.0',
      ).check();
      expect(info.updateAvailable, isFalse);
      expect(info.downloadUrl, isNotEmpty);
    });

    testWidgets('Home always offers Download update and shows the new version', (WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        home: GuestHomeScreen(
          updateService: service(<String, Object?>{
            'app_download_url': 'https://hookup.example/Hookup.apk',
            'latest_app_version': '1.3.0',
          }),
        ),
      ));
      await settle(tester);
      expect(find.byKey(const Key('download-update')), findsOneWidget);
      expect(find.byKey(const Key('update-banner')), findsOneWidget);
      expect(find.text('Version 1.3.0 is available'), findsOneWidget);
      expect(find.text('Download update'), findsOneWidget);

      await tester.tap(find.byTooltip('Dismiss'));
      await tester.pump();
      expect(find.byKey(const Key('update-banner')), findsNothing);
      expect(find.byKey(const Key('download-update')), findsOneWidget, reason: 'the app bar option stays');
    });

    testWidgets('Home shows no banner when the app is up to date', (WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        home: GuestHomeScreen(updateService: service(<String, Object?>{'latest_app_version': '1.0.0'})),
      ));
      await settle(tester);
      expect(find.byKey(const Key('download-update')), findsOneWidget);
      expect(find.byKey(const Key('update-banner')), findsNothing);
    });
  });

  group('matches', () {
    late List<http.Request> requests;

    /// People 1..6 (2 = me). 3 and 4 are already matched with me.
    MockClient backend() {
      requests = <http.Request>[];
      return MockClient((http.Request r) async {
        requests.add(r);
        final q = r.url.queryParameters;
        final file = r.url.pathSegments.last;
        if (file == 'profiles' && q['action'] == 'discovery') {
          final offset = int.parse(q['offset'] ?? '0');
          final rows = offset > 0
              ? <Object?>[]
              : <Object?>[
                  person(1, name: 'Ada Obi', city: 'Lagos'),
                  person(2),
                  person(3, name: 'Already Matched'),
                  person(4, name: 'Also Matched'),
                  person(5, name: 'Bola Ade', city: 'Ibadan', region: 'Oyo'),
                  person(6, name: 'Chidi Eze', city: 'Enugu'),
                ];
          return ok(<String, Object?>{'ok': true, 'data': rows});
        }
        if (file == 'matches' && q['action'] == 'mine') {
          final offset = int.parse(q['offset'] ?? '0');
          final rows = offset > 0
              ? <Object?>[]
              : <Object?>[person(3, name: 'Already Matched'), person(4, name: 'Also Matched', city: 'Abuja')];
          return ok(<String, Object?>{'ok': true, 'data': rows});
        }
        if (file == 'matches' && r.method == 'POST') {
          return ok(<String, Object?>{'ok': true, 'matched': true}, 201);
        }
        return ok(<String, Object?>{'ok': true, 'data': <Object?>[]});
      });
    }

    Future<void> pumpMatches(WidgetTester tester, MockClient client) async {
      tester.view.physicalSize = const Size(412, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: MatchesScreen(user: me, token: 't', apiService: api(client), peoplePageSize: 12),
      ));
      await settle(tester);
    }

    testWidgets('people to match with excludes existing matches', (WidgetTester tester) async {
      await pumpMatches(tester, backend());
      expect(find.text('Ada Obi, 25'), findsOneWidget);
      expect(find.text('Bola Ade, 25'), findsOneWidget);
      expect(find.text('Already Matched, 25'), findsNothing);
      expect(find.text('Also Matched, 25'), findsNothing);
      expect(find.text('Person 2, 25'), findsNothing, reason: 'yourself');
    });

    testWidgets('matching someone moves them out of people to match with', (WidgetTester tester) async {
      await pumpMatches(tester, backend());
      final adaTile = find.ancestor(of: find.text('Ada Obi, 25'), matching: find.byType(ListTile));
      await tester.tap(find.descendant(of: adaTile, matching: find.text('Match')));
      await settle(tester);
      expect(find.text('Ada Obi, 25'), findsNothing);
    });

    testWidgets('search filters by name or location', (WidgetTester tester) async {
      await pumpMatches(tester, backend());
      final search = find.byKey(const Key('matches-search'));

      await tester.enterText(search, 'chidi');
      await tester.pump();
      expect(find.text('Chidi Eze, 25'), findsOneWidget);
      expect(find.text('Ada Obi, 25'), findsNothing);

      // Location: city, and state/region from the location picker.
      await tester.enterText(search, 'oyo');
      await tester.pump();
      expect(find.text('Bola Ade, 25'), findsOneWidget);
      expect(find.text('Chidi Eze, 25'), findsNothing);

      await tester.enterText(search, 'ada lagos');
      await tester.pump();
      expect(find.text('Ada Obi, 25'), findsOneWidget);
      expect(find.text('Bola Ade, 25'), findsNothing, reason: 'every word must match');

      await tester.enterText(search, 'nobody here');
      await settle(tester);
      expect(find.text('No one matches "nobody here".'), findsOneWidget);

      await tester.tap(find.byKey(const Key('matches-search-clear')));
      await tester.pump();
      expect(find.text('Ada Obi, 25'), findsOneWidget);
      expect(find.text('Chidi Eze, 25'), findsOneWidget);

      // The same search applies to "Your matches".
      await tester.enterText(search, 'abuja');
      await tester.tap(find.byKey(const Key('tab-matches')));
      await settle(tester);
      expect(find.text('Also Matched'), findsOneWidget);
      expect(find.text('Already Matched'), findsNothing);
    });
  });

  group('profile photos', () {
    testWidgets('a tappable photo opens the full member profile', (WidgetTester tester) async {
      final client = MockClient((http.Request r) async {
        final q = r.url.queryParameters;
        if (r.url.pathSegments.last == 'profiles' && q['user_id'] == '7') {
          return ok(<String, Object?>{
            'ok': true,
            'data': <Object?>[person(7, name: 'Tola', city: 'Abeokuta')..['age'] = 31],
          });
        }
        return ok(<String, Object?>{'ok': true, 'data': <Object?>[]});
      });
      final service = api(client);

      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (BuildContext context) => Scaffold(
            body: Center(
              child: ProfileAvatar(
                key: const Key('photo'),
                imageUrl: '',
                isOnline: false,
                isVerified: false,
                onTap: () => openMemberProfile(
                  context,
                  token: 't',
                  userId: 7,
                  currentUserId: 2,
                  // A post row: name and photo only, no age or city.
                  fallback: const <String, dynamic>{'user_id': 7, 'display_name': 'Tola'},
                  apiService: service,
                ),
              ),
            ),
          ),
        ),
      ));

      await tester.tap(find.byKey(const Key('photo')));
      await settle(tester);
      expect(find.byType(MemberProfileScreen), findsOneWidget);
      expect(find.text('Tola, 31'), findsOneWidget);
      expect(find.text('@p7 - Abeokuta'), findsOneWidget);
    });

    testWidgets('a profile that cannot load shows a friendly message', (WidgetTester tester) async {
      final service = api(MockClient((_) async => throw http.ClientException('offline')));
      await tester.pumpWidget(MaterialApp(
        home: MemberProfileLoader(token: 't', userId: 7, apiService: service),
      ));
      await settle(tester);
      expect(find.text(ApiException.noInternetMessage), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
    });
  });
}
