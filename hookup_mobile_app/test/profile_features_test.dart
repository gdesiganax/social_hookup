import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:testing/models/profile.dart';
import 'package:testing/models/user.dart';
import 'package:testing/screens/authenticated_shell_screen.dart';
import 'package:testing/screens/member_profile_screen.dart';
import 'package:testing/screens/profile_screen.dart';
import 'package:testing/services/api_service.dart';
import 'package:testing/services/post_media_picker.dart';

const User me = User(id: 1, email: 'me@example.test', role: 'member', status: 'active');

/// 1x1 PNG, so the preview really decodes.
final Uint8List pngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

Map<String, Object?> profileRow(int userId, String name) => <String, Object?>{
      'user_id': userId,
      'display_name': name,
      'username': name.toLowerCase().replaceAll(' ', '_'),
      'age': 27,
      'city': 'Lagos',
      'gender': 'female',
      'bio': 'Hello from $name',
      'avatar_url': '',
    };

http.Response jsonResponse(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: <String, String>{'content-type': 'application/json'},
    );

/// Fake backend for the whole shell. Records every request.
class FakeBackend {
  final List<http.Request> requests = <http.Request>[];

  late final MockClient client = MockClient((http.Request request) async {
    requests.add(request);
    final file = request.url.pathSegments.last;
    final action = request.url.queryParameters['action'];
    if (file == 'profiles' && action == 'discovery') {
      return jsonResponse(<String, Object?>{
        'ok': true,
        'data': <Object?>[for (var i = 0; i < 8; i++) profileRow(100 + i, 'Person $i')],
      });
    }
    if (file == 'profiles' && action == 'me') {
      return jsonResponse(<String, Object?>{'ok': true, 'data': profileRow(1, 'Me')});
    }
    if (file == 'matches' && action == 'mine') {
      return jsonResponse(<String, Object?>{
        'ok': true,
        'data': <Object?>[profileRow(7, 'Ada')..['status'] = 'matched'],
      });
    }
    if (file == 'conversations' && action == 'direct') {
      return jsonResponse(<String, Object?>{'ok': true, 'conversation_id': 42}, 201);
    }
    return jsonResponse(<String, Object?>{'ok': true, 'data': <Object?>[]});
  });
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Finder navItem(String label) => find.descendant(
      of: find.byType(BottomNavigationBar),
      matching: find.text(label),
    );

Finder buttonWithText(String text) => find.ancestor(
      of: find.text(text),
      matching: find.byWidgetPredicate((Widget w) => w is ButtonStyleButton),
    );

void main() {
  group('Invite button', () {
    for (final size in <Size>[const Size(360, 640), const Size(412, 915)]) {
      testWidgets('does not overlap Home or tab controls at ${size.width.toInt()}x${size.height.toInt()}',
          (WidgetTester tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final backend = FakeBackend();

        await http.runWithClient(() async {
          await tester.pumpWidget(const MaterialApp(
            home: AuthenticatedShellScreen(user: me, token: 't'),
          ));
          await settle(tester);

          // Home: the button sits at the end of the Pass / Meet bar.
          await tester.tap(navItem('Home'));
          await settle(tester);
          final fab = tester.getRect(find.byKey(const Key('invite-fab')));
          final meet = tester.getRect(buttonWithText('Meet'));
          final pass = tester.getRect(find.byTooltip('Pass'));
          final nav = tester.getRect(find.byType(BottomNavigationBar));
          expect(fab.width, 48, reason: 'small button: 40 circle + tap padding');
          expect(fab.overlaps(meet), isFalse, reason: 'fab $fab vs Meet $meet');
          expect(fab.overlaps(pass), isFalse);
          expect(fab.left - meet.right, greaterThanOrEqualTo(8));
          expect((fab.center.dy - meet.center.dy).abs(), lessThan(2));
          expect(fab.bottom, lessThanOrEqualTo(nav.top));
          expect(fab.right, lessThanOrEqualTo(size.width));

          // Matches: scrolled to the end, the last card clears the button.
          await tester.tap(navItem('Matches'));
          await settle(tester);
          await tester.drag(find.byType(ListView).hitTestable().first, const Offset(0, -5000));
          await settle(tester);
          final fabOnMatches = tester.getRect(find.byKey(const Key('invite-fab')));
          final lastCard = tester.getRect(find.byType(Card).hitTestable().last);
          expect(lastCard.overlaps(fabOnMatches), isFalse);

          // Profile: Save profile clears the button at the end of the form.
          await tester.tap(navItem('Profile'));
          await settle(tester);
          // The form is long and built lazily: drag until the real end.
          for (var i = 0; i < 3; i++) {
            await tester.drag(find.byType(ListView).hitTestable().first, const Offset(0, -5000));
            await settle(tester);
          }
          final save = tester.getRect(buttonWithText('Save profile'));
          final fabOnProfile = tester.getRect(find.byKey(const Key('invite-fab')));
          expect(save.overlaps(fabOnProfile), isFalse);

          // Still hidden on Messages (composer).
          await tester.tap(navItem('Messages'));
          await settle(tester);
          expect(find.byKey(const Key('invite-fab')), findsNothing);
        }, () => backend.client);
      });
    }
  });

  group('Message button', () {
    const ada = Profile(
      userId: 7,
      displayName: 'Ada',
      username: 'ada',
      age: 27,
      city: 'Lagos',
      gender: 'female',
      lookingFor: 'everyone',
      bio: 'Hi',
      avatarUrl: '',
      isFeatured: false,
    );

    testWidgets('opens the existing or new conversation with that member', (WidgetTester tester) async {
      final bodies = <Map<String, dynamic>>[];
      int? opened;
      final client = MockClient((http.Request request) async {
        if (request.url.path.endsWith('/conversations')) {
          expect(request.url.queryParameters['action'], 'direct');
          bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
          return jsonResponse(<String, Object?>{'ok': true, 'conversation_id': 42}, 201);
        }
        return jsonResponse(<String, Object?>{'ok': true, 'data': <Object?>[]});
      });
      await tester.pumpWidget(MaterialApp(
        home: MemberProfileScreen(
          profile: ada,
          token: 't',
          currentUserId: 1,
          isMatch: true,
          onOpenConversation: (int id) => opened = id,
          apiService: ApiService(client: client, baseUri: Uri.parse('https://api.test/api/')),
        ),
      ));
      await settle(tester);

      expect(find.text('Message your match'), findsOneWidget);
      await tester.tap(find.text('Message your match'));
      await settle(tester);
      expect(bodies.single['user_id'], 7);
      expect(opened, 42);
    });

    testWidgets('shows the server error and stays on the profile', (WidgetTester tester) async {
      final client = MockClient((http.Request request) async {
        if (request.url.path.endsWith('/conversations')) {
          return jsonResponse(<String, Object?>{'ok': false, 'error': 'You cannot message this member.'}, 403);
        }
        return jsonResponse(<String, Object?>{'ok': true, 'data': <Object?>[]});
      });
      var opened = false;
      await tester.pumpWidget(MaterialApp(
        home: MemberProfileScreen(
          profile: ada,
          token: 't',
          currentUserId: 1,
          onOpenConversation: (_) => opened = true,
          apiService: ApiService(client: client, baseUri: Uri.parse('https://api.test/api/')),
        ),
      ));
      await settle(tester);
      await tester.tap(find.text('Message Ada'));
      await settle(tester);
      expect(find.text('You cannot message this member.'), findsOneWidget);
      expect(opened, isFalse);
      // Enabled again for a retry.
      final button = tester.widget<ButtonStyleButton>(buttonWithText('Message Ada'));
      expect(button.onPressed, isNotNull);
    });

    testWidgets('is hidden on your own profile', (WidgetTester tester) async {
      final client = MockClient((_) async => jsonResponse(<String, Object?>{'ok': true, 'data': <Object?>[]}));
      await tester.pumpWidget(MaterialApp(
        home: MemberProfileScreen(
          profile: ada,
          token: 't',
          currentUserId: 7,
          apiService: ApiService(client: client, baseUri: Uri.parse('https://api.test/api/')),
        ),
      ));
      await settle(tester);
      expect(find.byKey(const Key('member-profile-message')), findsNothing);
    });

    testWidgets('from Matches, lands in that chat on the Messages tab', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final backend = FakeBackend();

      await http.runWithClient(() async {
        await tester.pumpWidget(const MaterialApp(
          home: AuthenticatedShellScreen(user: me, token: 't'),
        ));
        await settle(tester);
        await tester.tap(navItem('Matches'));
        await settle(tester);
        // Matches are on their own tab (each tab pages separately).
        await tester.tap(find.byKey(const Key('tab-matches')));
        await settle(tester);
        expect(find.text('Ada'), findsOneWidget);
        await tester.tap(find.text('Ada'));
        await settle(tester);

        expect(find.byType(MemberProfileScreen), findsOneWidget);
        await tester.tap(find.text('Message your match'));
        await settle(tester);

        expect(find.byType(MemberProfileScreen), findsNothing);
        final nav = tester.widget<BottomNavigationBar>(find.byType(BottomNavigationBar));
        // Messages is the 5th bar item (Share sits in the middle).
        expect(nav.currentIndex, 4);
        final direct = backend.requests.where((http.Request r) =>
            r.url.path.endsWith('/conversations') && r.url.queryParameters['action'] == 'direct');
        expect(jsonDecode(direct.single.body)['user_id'], 7);
        expect(
          backend.requests.any((http.Request r) =>
              r.url.path.endsWith('/messages') &&
              r.url.queryParameters['action'] == 'conversation' &&
              r.url.queryParameters['conversation_id'] == '42'),
          isTrue,
          reason: 'conversation 42 opened',
        );
      }, () => backend.client);
    });
  });

  group('Profile photo', () {
    Future<(List<http.Request>, MockClient)> pumpProfile(
      WidgetTester tester, {
      required int uploadStatus,
      required Future<PickedPostImage?> Function() pick,
    }) async {
      tester.view.physicalSize = const Size(412, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final requests = <http.Request>[];
      final client = MockClient((http.Request request) async {
        requests.add(request);
        final action = request.url.queryParameters['action'];
        if (request.url.path.endsWith('/profiles') && action == 'avatar') {
          if (uploadStatus != 200) {
            return jsonResponse(<String, Object?>{'ok': false, 'error': 'Upload a JPG, PNG, WEBP, or GIF image.'}, uploadStatus);
          }
          return jsonResponse(<String, Object?>{
            'ok': true,
            'data': profileRow(1, 'Me')..['avatar_url'] = 'assets/uploads/avatars/new.png',
          });
        }
        if (request.url.path.endsWith('/profiles') && action == 'me') {
          return jsonResponse(<String, Object?>{'ok': true, 'data': profileRow(1, 'Me')});
        }
        // Username availability check before saving: nobody else uses it.
        if (request.url.path.endsWith('/profiles') && request.url.queryParameters.containsKey('username')) {
          return jsonResponse(<String, Object?>{'ok': true, 'data': <Object?>[]});
        }
        return jsonResponse(<String, Object?>{'ok': true, 'data': <String, Object?>{}});
      });
      await http.runWithClient(() async {
        await tester.pumpWidget(MaterialApp(
          home: ProfileScreen(
            user: me,
            token: 't',
            apiService: ApiService(client: client, baseUri: Uri.parse('https://api.test/api/')),
            pickImage: pick,
          ),
        ));
        await settle(tester);
      }, () => client);
      return (requests, client);
    }

    Future<PickedPostImage?> pickPng() async =>
        PickedPostImage(name: 'me.png', bytes: pngBytes, mimeType: 'image/png');

    testWidgets('previews the chosen photo and uploads it on Save', (WidgetTester tester) async {
      final (requests, client) = await pumpProfile(tester, uploadStatus: 200, pick: pickPng);
      await http.runWithClient(() async {
        await tester.tap(find.text('Change photo'));
        await settle(tester);
        expect(find.byKey(const Key('profile-photo-preview')), findsOneWidget);
        expect(find.text('Tap Save profile to use this photo.'), findsOneWidget);

        await tester.tap(find.text('Save profile'));
        await settle(tester);
      }, () => client);

      final upload = requests.singleWhere((http.Request r) => r.url.queryParameters['action'] == 'avatar');
      expect(upload.method, 'POST');
      expect(upload.url.queryParameters['token'], 't');
      final body = latin1.decode(upload.bodyBytes);
      expect(body, contains('name="avatar_file"; filename="me.png"'));
      expect(body, contains('content-type: image/png'));
      // Profile fields saved after the photo.
      final uploadIndex = requests.indexOf(upload);
      expect(requests.indexWhere((http.Request r) => r.method == 'PATCH'), greaterThan(uploadIndex));
      expect(find.text('Profile updated.'), findsOneWidget);
      expect(find.byKey(const Key('profile-photo-preview')), findsNothing);
    });

    testWidgets('keeps the preview and does not save when the upload fails', (WidgetTester tester) async {
      final (requests, client) = await pumpProfile(tester, uploadStatus: 422, pick: pickPng);
      await http.runWithClient(() async {
        await tester.tap(find.text('Change photo'));
        await settle(tester);
        await tester.tap(find.text('Save profile'));
        await settle(tester);
      }, () => client);

      expect(find.text('Photo not uploaded: Upload a JPG, PNG, WEBP, or GIF image.'), findsOneWidget);
      expect(find.byKey(const Key('profile-photo-preview')), findsOneWidget);
      expect(requests.where((http.Request r) => r.method == 'PATCH'), isEmpty);
      final save = tester.widget<ButtonStyleButton>(buttonWithText('Save profile'));
      expect(save.onPressed, isNotNull);
    });

    testWidgets('cancel discards the chosen photo; picker errors are shown', (WidgetTester tester) async {
      var fail = false;
      await pumpProfile(tester, uploadStatus: 200, pick: () async {
        if (fail) {
          throw 'boom';
        }
        return pickPng();
      });
      await tester.tap(find.text('Change photo'));
      await settle(tester);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(find.byKey(const Key('profile-photo-preview')), findsNothing);

      fail = true;
      await tester.tap(find.text('Change photo'));
      await settle(tester);
      expect(find.text('Could not open that photo. Try another one.'), findsOneWidget);
    });
  });
}
