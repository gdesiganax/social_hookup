import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:testing/models/user.dart';
import 'package:testing/screens/authenticated_shell_screen.dart';
import 'package:testing/screens/matches_screen.dart';
import 'package:testing/screens/member_profile_screen.dart';
import 'package:testing/screens/recent_videos_screen.dart';
import 'package:testing/widgets/feed_video.dart';
import 'package:testing/services/api_service.dart';
import 'package:testing/services/post_media_picker.dart';
import 'package:testing/widgets/share_media_sheet.dart';

const User me = User(id: 2, email: 'alex@example.test', role: 'member', status: 'active');
final Uint8List png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=');

http.Response ok(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: <String, String>{'content-type': 'application/json'},
    );

Future<void> settle(WidgetTester tester, [int steps = 6]) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

ApiService api(MockClient client) => ApiService(client: client, baseUri: Uri.parse('https://api.test/api/'));

Map<String, Object?> person(int id) => <String, Object?>{
      'user_id': id,
      'display_name': 'Person $id',
      'username': 'p$id',
      'age': 25,
      'city': 'Lagos',
      'bio': 'Bio $id',
      'avatar_url': '',
    };

Map<String, Object?> videoRow(int id, {int owner = 7, int secondsLeft = 86000}) => <String, Object?>{
      'id': id,
      'user_id': owner,
      'media_type': 'video',
      'media_url': 'assets/uploads/profiles/v$id.mp4',
      'caption': 'Clip $id',
      'created_at': '2026-11-29T08:00:00Z',
      'expires_at': '2026-11-30T08:00:00Z',
      'seconds_left': secondsLeft,
      'display_name': 'Owner $owner',
      'username': 'owner$owner',
      'avatar_url': '',
      'age': 27,
      'city': 'Lagos',
      'bio': '',
    };

void setView(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  group('matches paging', () {
    late List<http.Request> requests;
    Completer<void>? gate;

    MockClient backend({int people = 8, int matches = 7}) {
      requests = <http.Request>[];
      return MockClient((http.Request r) async {
        requests.add(r);
        final q = r.url.queryParameters;
        final file = r.url.pathSegments.last;
        final limit = int.parse(q['limit'] ?? '12');
        final offset = int.parse(q['offset'] ?? '0');
        if (gate != null && offset > 0) {
          await gate!.future;
        }
        if (file == 'profiles' && q['action'] == 'discovery') {
          // Ids 1..people (1 = someone else, 2 = me, filtered out). Page 2
          // repeats the last id of page 1 to prove duplicates are dropped.
          final ids = <int>[for (var i = offset; i < offset + limit && i < people; i++) i + 1];
          if (offset > 0 && offset <= people) {
            ids.insert(0, offset);
          }
          return ok(<String, Object?>{'ok': true, 'data': ids.take(limit).map(person).toList()});
        }
        if (file == 'matches' && q['action'] == 'mine') {
          final rows = <Object?>[
            for (var i = offset; i < offset + limit && i < matches; i++) person(100 + i),
          ];
          return ok(<String, Object?>{'ok': true, 'data': rows});
        }
        if (file == 'profiles' && q['action'] == 'me') {
          return ok(<String, Object?>{'ok': true, 'data': person(2)..['city'] = 'Lagos'});
        }
        return ok(<String, Object?>{'ok': true, 'data': <Object?>[]});
      });
    }

    List<int> offsets(String file) => requests
        .where((http.Request r) => r.url.pathSegments.last == file && r.url.queryParameters.containsKey('offset'))
        .map((http.Request r) => int.parse(r.url.queryParameters['offset']!))
        .toList();

    testWidgets('loads a page, then more as you scroll, without duplicates', (WidgetTester tester) async {
      setView(tester, const Size(412, 500));
      gate = null;
      final client = backend();
      await tester.pumpWidget(MaterialApp(
        home: MatchesScreen(user: me, token: 't', apiService: api(client), peoplePageSize: 3, matchesPageSize: 3),
      ));
      await settle(tester);
      expect(offsets('profiles').first, 0);
      expect(find.text('Person 1, 25'), findsOneWidget);
      expect(find.text('Person 2, 25'), findsNothing, reason: 'yourself is filtered out');

      // Rows are built lazily, so record every name seen while scrolling and
      // check none is ever on screen twice.
      final seen = <String>{};
      void record() {
        final names = find.textContaining('Person ').evaluate().map((Element e) => (e.widget as Text).data!).toList();
        expect(names.toSet().length, names.length, reason: 'no duplicate rows: $names');
        seen.addAll(names);
      }
      record();
      for (var i = 0; i < 6; i++) {
        await tester.drag(find.byType(ListView).first, const Offset(0, -600));
        await settle(tester);
        record();
      }
      // The mock repeats one id per page, so page 3 is full and one more
      // (empty) page is asked for before paging stops.
      expect(offsets('profiles'), <int>[0, 3, 6, 9]);
      expect(seen, <String>{for (final id in <int>[1, 3, 4, 5, 6, 7, 8]) 'Person $id, 25'});
      // The last page was short: no further requests.
      await tester.drag(find.byType(ListView).first, const Offset(0, -600));
      await settle(tester);
      expect(offsets('profiles'), <int>[0, 3, 6, 9]);
      // Every page used the same seed.
      final seeds = requests
          .where((http.Request r) => r.url.queryParameters['action'] == 'discovery')
          .map((http.Request r) => r.url.queryParameters['seed'])
          .toSet();
      expect(seeds, hasLength(1));
    });

    testWidgets('shows a loading indicator while the next page loads', (WidgetTester tester) async {
      setView(tester, const Size(412, 500));
      gate = Completer<void>();
      final client = backend(people: 20);
      await tester.pumpWidget(MaterialApp(
        home: MatchesScreen(user: me, token: 't', apiService: api(client), peoplePageSize: 6, matchesPageSize: 3),
      ));
      await settle(tester);
      await tester.drag(find.byType(ListView).first, const Offset(0, -800));
      await settle(tester, 2);
      expect(find.byKey(const Key('matches-loading-more')), findsOneWidget);
      // A second scroll while loading does not start another request.
      await tester.drag(find.byType(ListView).first, const Offset(0, -200));
      await settle(tester, 2);
      expect(offsets('profiles').where((int o) => o == 6), hasLength(1));
      gate!.complete();
      gate = null;
      await settle(tester);
      expect(find.byKey(const Key('matches-loading-more')), findsNothing);
    });

    testWidgets('your matches tab pages through every match', (WidgetTester tester) async {
      setView(tester, const Size(412, 500));
      gate = null;
      final client = backend();
      await tester.pumpWidget(MaterialApp(
        home: MatchesScreen(user: me, token: 't', apiService: api(client), peoplePageSize: 3, matchesPageSize: 3),
      ));
      await settle(tester);
      await tester.tap(find.byKey(const Key('tab-matches')));
      await settle(tester);
      final seen = <String>{};
      void record() => seen.addAll(find.textContaining('Person 1').evaluate().map((Element e) => (e.widget as Text).data!));
      record();
      for (var i = 0; i < 6; i++) {
        await tester.drag(find.byType(ListView).hitTestable().first, const Offset(0, -600));
        await settle(tester);
        record();
      }
      expect(offsets('matches'), <int>[0, 3, 6]);
      // Paged requests only: the un-paged one just collects matched ids.
      final cityParams = requests
          .where((http.Request r) =>
              r.url.pathSegments.last == 'matches' && r.url.queryParameters.containsKey('offset'))
          .map((http.Request r) => r.url.queryParameters['city'])
          .toSet();
      expect(cityParams, <String?>{'Lagos'});
      expect(seen, <String>{for (var i = 0; i < 7; i++) 'Person ${100 + i}'});
    });
  });

  group('recent videos', () {
    late List<http.Request> requests;
    int? opened;

    MockClient backend(List<Map<String, Object?>> all) {
      requests = <http.Request>[];
      return MockClient((http.Request r) async {
        requests.add(r);
        final q = r.url.queryParameters;
        if (q['action'] == 'recent_videos') {
          final limit = int.parse(q['limit'] ?? '10');
          final before = int.tryParse(q['before_id'] ?? '');
          final rows = all.where((Map<String, Object?> v) => before == null || (v['id']! as int) < before).take(limit).toList();
          return ok(<String, Object?>{'ok': true, 'data': rows});
        }
        if (r.url.pathSegments.last == 'conversations') {
          return ok(<String, Object?>{'ok': true, 'conversation_id': 42}, 201);
        }
        return ok(<String, Object?>{'ok': true, 'data': <Object?>[]});
      });
    }

    Future<void> pumpFeed(WidgetTester tester, List<Map<String, Object?>> all, {int pageSize = 10}) async {
      opened = null;
      final client = backend(all);
      await tester.pumpWidget(MaterialApp(
        home: RecentVideosScreen(
          token: 't',
          currentUserId: 2,
          apiService: api(client),
          pageSize: pageSize,
          onOpenConversation: (int id) => opened = id,
        ),
      ));
      await settle(tester);
    }

    testWidgets('shows the video, owner photo, name and profile link', (WidgetTester tester) async {
      setView(tester, const Size(412, 1200));
      await pumpFeed(tester, <Map<String, Object?>>[videoRow(9)]);
      expect(find.text('Owner 7'), findsOneWidget);
      expect(find.textContaining('@owner7'), findsOneWidget);
      expect(find.text('Clip 9'), findsOneWidget);
      expect(find.text('24h left'), findsOneWidget);
      expect(find.byKey(const Key('feed-video')), findsOneWidget);
      await tester.tap(find.byKey(const Key('video-profile-9')));
      await settle(tester);
      expect(find.byType(MemberProfileScreen), findsOneWidget);
    });

    testWidgets('message opens a chat with the owner', (WidgetTester tester) async {
      setView(tester, const Size(412, 1200));
      await pumpFeed(tester, <Map<String, Object?>>[videoRow(9)]);
      await tester.tap(find.byKey(const Key('video-message-9')));
      await settle(tester);
      final direct = requests.singleWhere((http.Request r) => r.url.pathSegments.last == 'conversations');
      expect(jsonDecode(direct.body)['user_id'], 7);
      expect(opened, 42);
    });

    testWidgets('no message button on your own video', (WidgetTester tester) async {
      setView(tester, const Size(412, 1200));
      await pumpFeed(tester, <Map<String, Object?>>[videoRow(9, owner: 2)]);
      expect(find.byKey(const Key('video-message-9')), findsNothing);
      expect(find.byKey(const Key('video-profile-9')), findsOneWidget);
    });

    testWidgets('loads older videos with before_id as you swipe, no duplicates', (WidgetTester tester) async {
      setView(tester, const Size(412, 700));
      await pumpFeed(tester, <Map<String, Object?>>[for (var id = 20; id > 12; id--) videoRow(id)], pageSize: 3);
      final seen = <String>[];
      void record() => seen.addAll(find.textContaining('Clip ').evaluate().map((Element e) => (e.widget as Text).data!));
      record();
      for (var i = 0; i < 10; i++) {
        await tester.drag(find.byKey(const Key('recent-videos-pages')), const Offset(0, -400));
        await settle(tester);
        record();
      }
      final befores = requests
          .where((http.Request r) => r.url.queryParameters['action'] == 'recent_videos')
          .map((http.Request r) => r.url.queryParameters['before_id'])
          .toList();
      expect(befores, <String?>[null, '18', '15']);
      // One swipe = exactly the next video, in order, none skipped or repeated.
      expect(seen.toSet().toList(), <String>[for (var id = 20; id > 12; id--) 'Clip $id']);
      expect(find.text('You are all caught up.'), findsOneWidget);
    });

    testWidgets('a video leaves the feed when its 24 hours are up', (WidgetTester tester) async {
      setView(tester, const Size(412, 1400));
      // The video on screen expires: the next one takes its place.
      await pumpFeed(tester, <Map<String, Object?>>[videoRow(8, secondsLeft: 3), videoRow(9)]);
      expect(find.text('Clip 8'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await settle(tester);
      expect(find.text('Clip 8'), findsNothing);
      expect(find.text('Clip 9'), findsOneWidget);
    });

    testWidgets('full screen, one video per page; only the video on screen plays', (WidgetTester tester) async {
      setView(tester, const Size(412, 800));
      await pumpFeed(tester, <Map<String, Object?>>[videoRow(9), videoRow(8), videoRow(7)]);
      final page = tester.getSize(find.byKey(const Key('recent-videos-pages')));
      expect(page, const Size(412, 800), reason: 'feed fills the screen, behind the app bar');
      expect(tester.getSize(find.byKey(const Key('feed-video'))), const Size(412, 800));
      expect(tester.widgetList<FeedVideo>(find.byType(FeedVideo)).single.active, isTrue);
      expect(tester.widget<PageView>(find.byType(PageView)).scrollDirection, Axis.vertical);

      // A quick swipe up, like a thumb flick.
      await tester.fling(find.byKey(const Key('recent-videos-pages')), const Offset(0, -300), 1500);
      await settle(tester);
      expect(find.text('Clip 8'), findsOneWidget);
      expect(find.text('Clip 9'), findsNothing);
      expect(tester.widgetList<FeedVideo>(find.byType(FeedVideo)).single.url, 'https://api.test/assets/uploads/profiles/v8.mp4');

      // Swipe back down to the previous video.
      await tester.fling(find.byKey(const Key('recent-videos-pages')), const Offset(0, 300), 1500);
      await settle(tester);
      expect(find.text('Clip 9'), findsOneWidget);
    });

    testWidgets('the video pauses while a profile is open and resumes after', (WidgetTester tester) async {
      setView(tester, const Size(412, 1200));
      await pumpFeed(tester, <Map<String, Object?>>[videoRow(9)]);
      await tester.tap(find.byKey(const Key('video-profile-9')));
      await settle(tester);
      final offstage = tester.widget<FeedVideo>(find.byType(FeedVideo, skipOffstage: false));
      expect(offstage.active, isFalse);
      await tester.pageBack();
      await settle(tester);
      expect(tester.widget<FeedVideo>(find.byType(FeedVideo)).active, isTrue);
    });

    testWidgets('empty feed explains how to share', (WidgetTester tester) async {
      await pumpFeed(tester, <Map<String, Object?>>[]);
      expect(find.textContaining('No videos shared in the last 24 hours'), findsOneWidget);
    });

    testWidgets('a video that cannot play shows a retry message', (WidgetTester tester) async {
      setView(tester, const Size(412, 1200));
      await pumpFeed(tester, <Map<String, Object?>>[videoRow(9)]);
      // It starts by itself; no video platform in widget tests, so it fails cleanly.
      expect(find.text('Could not play this video. Tap to try again.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('feed-video')));
      await settle(tester);
      expect(find.text('Could not play this video. Tap to try again.'), findsOneWidget);
    });
  });

  group('share photo or video', () {
    Future<(List<http.Request>, Map<String, dynamic>?)> share(
      WidgetTester tester, {
      Future<PickedPostImage?> Function()? pickImage,
      Future<PickedPostImage?> Function()? pickVideo,
      bool video = false,
      bool private = false,
      int status = 201,
    }) async {
      setView(tester, const Size(412, 1200));
      final requests = <http.Request>[];
      final client = MockClient((http.Request r) async {
        requests.add(r);
        if (status != 201) {
          return ok(<String, Object?>{'ok': false, 'error': 'Videos must be 50MB or smaller.'}, status);
        }
        return ok(<String, Object?>{
          'ok': true,
          'data': <String, Object?>{'id': 5, 'media_type': video ? 'video' : 'image', 'visibility': private ? 'private' : 'public'},
        }, 201);
      });
      Map<String, dynamic>? result;
      await http.runWithClient(() async {
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => TextButton(
                onPressed: () async {
                  result = await showModalBottomSheet<Map<String, dynamic>>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => ShareMediaSheet(
                      apiService: api(client),
                      token: 't',
                      pickImage: pickImage,
                      pickVideo: pickVideo,
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ));
        await tester.tap(find.text('open'));
        await settle(tester);
        await tester.tap(find.byKey(Key(video ? 'share-pick-video' : 'share-pick-photo')));
        await settle(tester);
        await tester.enterText(find.byKey(const Key('share-caption')), 'Hello there');
        if (private) {
          await tester.tap(find.byKey(const Key('share-visibility')));
          await settle(tester);
          await tester.tap(find.text('Private').last);
          await settle(tester);
        }
        final upload = find.byKey(const Key('share-upload'));
        if (tester.widget<FilledButton>(upload).onPressed != null) {
          await tester.tap(upload);
          await settle(tester);
        }
      }, () => client);
      return (requests, result);
    }

    testWidgets('photo: preview, then multipart upload with caption', (WidgetTester tester) async {
      final (requests, result) = await share(tester,
          pickImage: () async => PickedPostImage(name: 'me.png', bytes: png, mimeType: 'image/png'));
      final upload = requests.single;
      expect(upload.url.queryParameters['action'], 'upload');
      expect(upload.url.queryParameters['token'], 't');
      final body = latin1.decode(upload.bodyBytes);
      expect(body, contains('name="media_file"; filename="me.png"'));
      expect(body, contains('name="caption"\r\n\r\nHello there'));
      expect(body, contains('name="visibility"\r\n\r\npublic'));
      expect(result?['media_type'], 'image');
    });

    testWidgets('private video upload', (WidgetTester tester) async {
      final mp4 = Uint8List.fromList(<int>[0, 0, 0, 0x20, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6f, 0x6d, ...List<int>.filled(64, 0)]);
      final (requests, result) = await share(tester,
          video: true,
          private: true,
          pickVideo: () async => PickedPostImage(name: 'clip.mp4', bytes: mp4, mimeType: 'video/mp4'));
      final body = latin1.decode(requests.single.bodyBytes);
      expect(body, contains('filename="clip.mp4"'));
      expect(body, contains('content-type: video/mp4'));
      expect(body, contains('name="visibility"\r\n\r\nprivate'));
      expect(result?['media_type'], 'video');
    });

    testWidgets('a video over 50MB is refused before uploading', (WidgetTester tester) async {
      final (requests, result) = await share(tester,
          video: true,
          pickVideo: () async =>
              PickedPostImage(name: 'big.mp4', bytes: Uint8List(50 * 1024 * 1024 + 1), mimeType: 'video/mp4'));
      expect(find.text('Videos must be 50MB or smaller.'), findsOneWidget);
      expect(requests, isEmpty);
      expect(result, isNull);
    });

    testWidgets('server errors are shown and the sheet stays open', (WidgetTester tester) async {
      final (_, result) = await share(tester,
          status: 422, pickImage: () async => PickedPostImage(name: 'me.png', bytes: png, mimeType: 'image/png'));
      expect(find.text('Videos must be 50MB or smaller.'), findsOneWidget);
      expect(result, isNull);
      expect(find.byType(ShareMediaSheet), findsOneWidget);
    });
  });

  Future<void> pumpShell(WidgetTester tester) async {
    setView(tester, const Size(412, 915));
    await tester.pumpWidget(const MaterialApp(home: AuthenticatedShellScreen(user: me, token: 't')));
    await settle(tester);
  }

  MockClient shellBackend() => MockClient((http.Request r) async {
        if (r.url.queryParameters['action'] == 'recent_videos') {
          return ok(<String, Object?>{'ok': true, 'data': <Object?>[videoRow(3)]});
        }
        return ok(<String, Object?>{'ok': true, 'data': <Object?>[]});
      });

  int navIndex(WidgetTester tester) => tester.widget<BottomNavigationBar>(find.byType(BottomNavigationBar)).currentIndex;

  Finder navLabel(String label) =>
      find.descendant(of: find.byType(BottomNavigationBar), matching: find.text(label));

  testWidgets('Recent Videos icon sits beside the bell and opens the feed', (WidgetTester tester) async {
    await http.runWithClient(() async {
      await pumpShell(tester);
      expect(find.byKey(const Key('share-media-button')), findsNothing, reason: 'share moved to the bottom bar');
      final videos = find.byKey(const Key('recent-videos-button'));
      expect(videos, findsOneWidget);
      final bell = find.byTooltip('Notifications');
      expect(tester.getRect(videos).right, lessThanOrEqualTo(tester.getRect(bell).left + 1));
      expect((tester.getRect(videos).center.dy - tester.getRect(bell).center.dy).abs(), lessThan(1));
      await tester.tap(videos);
      await settle(tester);
      expect(find.byType(RecentVideosScreen), findsOneWidget);
      expect(find.text('Clip 3'), findsOneWidget);
      // Back to the app, same tab as before.
      await tester.pageBack();
      await settle(tester);
      expect(find.byType(RecentVideosScreen), findsNothing);
      expect(navIndex(tester), 1);
    }, () => shellBackend());
  });

  testWidgets('Recent Videos icon is on every tab that has the bell', (WidgetTester tester) async {
    await http.runWithClient(() async {
      await pumpShell(tester);
      for (final tab in <String>['Home', 'Dashboard', 'Matches', 'Profile']) {
        await tester.tap(navLabel(tab));
        await settle(tester);
        expect(find.byKey(const Key('recent-videos-button')).hitTestable(), findsOneWidget, reason: tab);
      }
    }, () => shellBackend());
  });

  testWidgets('Share in the bottom bar opens the share sheet and keeps the tab', (WidgetTester tester) async {
    await http.runWithClient(() async {
      await pumpShell(tester);
      expect(navLabel('Share'), findsOneWidget);
      await tester.tap(navLabel('Matches'));
      await settle(tester);
      expect(navIndex(tester), 3);
      await tester.tap(navLabel('Share'));
      await settle(tester);
      expect(find.byType(ShareMediaSheet), findsOneWidget);
      expect(navIndex(tester), 3, reason: 'Share is an action, not a tab');
      await tester.tapAt(const Offset(200, 40));
      await settle(tester);
      expect(find.byType(ShareMediaSheet), findsNothing);
      expect(find.byType(MatchesScreen), findsOneWidget);
    }, () => shellBackend());
  });

  testWidgets('every tab still opens its own page', (WidgetTester tester) async {
    await http.runWithClient(() async {
      await pumpShell(tester);
      final expected = <String, int>{'Home': 0, 'Dashboard': 1, 'Matches': 3, 'Messages': 4, 'Profile': 5};
      for (final entry in expected.entries) {
        await tester.tap(navLabel(entry.key));
        await settle(tester);
        expect(navIndex(tester), entry.value, reason: entry.key);
      }
      // Pages behind the tabs: Profile visible now, Matches when chosen.
      expect(find.widgetWithText(AppBar, 'Profile').hitTestable(), findsOneWidget);
      await tester.tap(navLabel('Matches'));
      await settle(tester);
      expect(find.byKey(const Key('tab-people')), findsOneWidget);
    }, () => shellBackend());
  });

  testWidgets('menu shows View My Uploads instead of Recent Videos', (WidgetTester tester) async {
    await http.runWithClient(() async {
      await pumpShell(tester);
      await tester.tap(find.byTooltip('Menu').first);
      await settle(tester);
      expect(find.byKey(const Key('drawer-recent-videos')), findsNothing);
      expect(find.descendant(of: find.byType(Drawer), matching: find.text('Recent Videos')), findsNothing);
      expect(find.byKey(const Key('drawer-my-uploads')), findsOneWidget);
      expect(find.text('View My Uploads'), findsOneWidget);
    }, () => shellBackend());
  });
}
