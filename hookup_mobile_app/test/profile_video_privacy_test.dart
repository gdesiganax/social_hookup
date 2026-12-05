import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:testing/models/profile.dart';
import 'package:testing/screens/member_profile_screen.dart';
import 'package:testing/services/api_service.dart';
import 'package:testing/widgets/inline_video.dart';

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

const withdrawalNote = 'Withdrawals are available from Wallet in the menu or on the website.';

http.Response ok(Object body) => http.Response(
      jsonEncode(body),
      200,
      headers: <String, String>{'content-type': 'application/json'},
    );

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

Future<List<http.Request>> pumpProfile(WidgetTester tester, {required int viewerId, bool walletVisible = true}) async {
  tester.view.physicalSize = const Size(412, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final requests = <http.Request>[];
  final client = MockClient((http.Request r) async {
    requests.add(r);
    final q = r.url.queryParameters;
    if (r.url.pathSegments.last == 'profile_media' && q['action'] == 'public') {
      return ok(<String, Object?>{
        'ok': true,
        'data': <Object?>[
          <String, Object?>{'id': 31, 'user_id': 7, 'media_type': 'video', 'media_url': 'assets/uploads/profiles/clip.mp4', 'caption': 'My clip', 'visibility': 'public'},
          <String, Object?>{'id': 30, 'user_id': 7, 'media_type': 'image', 'media_url': 'assets/uploads/profiles/pic.png', 'caption': 'My photo', 'visibility': 'public'},
        ],
      });
    }
    if (r.url.pathSegments.last == 'wallet_accounts') {
      return ok(<String, Object?>{
        'ok': true,
        'data': walletVisible
            ? <String, Object?>{'visible': true, 'cash_balance': 5000, 'gift_balance': 200, 'pending_withdrawal': 0}
            : <String, Object?>{'visible': false},
      });
    }
    return ok(<String, Object?>{'ok': true, 'data': <Object?>[]});
  });
  await tester.pumpWidget(MaterialApp(
    home: MemberProfileScreen(
      profile: ada,
      token: 't',
      currentUserId: viewerId,
      apiService: ApiService(client: client, baseUri: Uri.parse('https://api.test/api/')),
    ),
  ));
  await settle(tester);
  return requests;
}

void main() {
  group('videos on profiles', () {
    testWidgets("another member's public video gets a real player", (WidgetTester tester) async {
      await pumpProfile(tester, viewerId: 1);
      final player = tester.widget<InlineVideo>(find.byType(InlineVideo));
      expect(player.url, 'https://api.test/assets/uploads/profiles/clip.mp4');
      expect(find.text('My clip'), findsOneWidget);
      expect(find.text('My photo'), findsOneWidget);
    });

    testWidgets('the owner viewing their own profile gets the same player', (WidgetTester tester) async {
      await pumpProfile(tester, viewerId: 7);
      expect(find.byType(InlineVideo), findsOneWidget);
    });

    testWidgets('tapping the video starts playback (fails cleanly without a video platform)',
        (WidgetTester tester) async {
      await pumpProfile(tester, viewerId: 1);
      await tester.tap(find.byKey(const Key('inline-video')));
      await settle(tester);
      expect(find.text('Could not play this video. Tap to try again.'), findsOneWidget);
    });
  });

  group('wallet withdrawal note', () {
    testWidgets('hidden from other members', (WidgetTester tester) async {
      await pumpProfile(tester, viewerId: 1);
      expect(find.text('NGN 5000'), findsOneWidget, reason: 'the rest of the wallet card is unchanged');
      expect(find.text(withdrawalNote), findsNothing);
    });

    testWidgets('hidden from other members when the wallet is private too', (WidgetTester tester) async {
      await pumpProfile(tester, viewerId: 1, walletVisible: false);
      expect(find.text('This member keeps their wallet balance private.'), findsOneWidget);
      expect(find.text(withdrawalNote), findsNothing);
    });

    testWidgets('shown to the profile owner', (WidgetTester tester) async {
      await pumpProfile(tester, viewerId: 7);
      expect(find.text(withdrawalNote), findsOneWidget);
    });
  });
}
