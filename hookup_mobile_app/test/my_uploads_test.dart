import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:testing/models/user.dart';
import 'package:testing/screens/authenticated_shell_screen.dart';
import 'package:testing/screens/my_uploads_screen.dart';
import 'package:testing/widgets/inline_video.dart';
import 'package:testing/widgets/share_media_sheet.dart';
import 'package:testing/services/api_service.dart';

const User me = User(id: 2, email: 'alex@example.test', role: 'member', status: 'active');

http.Response ok(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: <String, String>{'content-type': 'application/json'},
    );

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

Map<String, Object?> upload(int id, {String type = 'image', String visibility = 'public', String caption = ''}) =>
    <String, Object?>{
      'id': id,
      'user_id': 2,
      'media_type': type,
      'media_url': 'assets/uploads/profiles/$id.${type == 'video' ? 'mp4' : 'png'}',
      'caption': caption,
      'visibility': visibility,
      'created_at': '2026-11-29T10:00:00Z',
    };

/// Fake profile_media endpoint with limit/offset paging over [rows].
class Backend {
  Backend(this.rows);

  final List<Map<String, Object?>> rows;
  final List<http.Request> requests = <http.Request>[];
  int? failWith;

  late final MockClient client = MockClient((http.Request r) async {
    requests.add(r);
    if (r.url.pathSegments.last != 'profile_media') {
      return ok(<String, Object?>{'ok': true, 'data': <Object?>[]});
    }
    if (failWith != null && r.method != 'GET') {
      return ok(<String, Object?>{'ok': false, 'error': 'You cannot modify this resource.'}, failWith!);
    }
    final q = r.url.queryParameters;
    final id = int.tryParse(q['id'] ?? '');
    if (r.method == 'GET') {
      final limit = int.parse(q['limit'] ?? '25');
      final offset = int.parse(q['offset'] ?? '0');
      return ok(<String, Object?>{'ok': true, 'data': rows.skip(offset).take(limit).toList()});
    }
    final index = rows.indexWhere((Map<String, Object?> row) => row['id'] == id);
    if (r.method == 'PATCH') {
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      rows[index] = <String, Object?>{...rows[index], ...body};
      return ok(<String, Object?>{'ok': true, 'data': rows[index]});
    }
    if (r.method == 'DELETE') {
      rows.removeAt(index);
      return ok(<String, Object?>{'ok': true, 'deleted': true});
    }
    return ok(<String, Object?>{'ok': false}, 405);
  });

  List<http.Request> where(String method) =>
      requests.where((http.Request r) => r.method == method && r.url.pathSegments.last == 'profile_media').toList();
}

Future<Backend> pumpUploads(WidgetTester tester, List<Map<String, Object?>> rows,
    {Size size = const Size(412, 2400), int pageSize = 20}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final backend = Backend(rows);
  await tester.pumpWidget(MaterialApp(
    home: MyUploadsScreen(
      token: 't',
      pageSize: pageSize,
      apiService: ApiService(client: backend.client, baseUri: Uri.parse('https://api.test/api/')),
    ),
  ));
  await settle(tester);
  return backend;
}

Future<void> openMenu(WidgetTester tester, int id, String action) async {
  await tester.tap(find.byKey(Key('upload-menu-$id')));
  await settle(tester);
  await tester.tap(find.text(action).last);
  await settle(tester);
}

void main() {
  testWidgets('lists all my images and videos, public and private, like the website', (WidgetTester tester) async {
    final backend = await pumpUploads(tester, <Map<String, Object?>>[
      upload(3, type: 'video', caption: 'Beach clip'),
      upload(2, visibility: 'private', caption: 'Just for me'),
      upload(1),
    ]);
    final get = backend.where('GET').single;
    expect(get.url.queryParameters['token'], 't');
    expect(get.url.queryParameters.containsKey('user_id'), isFalse, reason: 'server scopes to the caller');
    expect(find.text('Beach clip'), findsOneWidget);
    expect(find.text('Just for me'), findsOneWidget);
    expect(find.text('Image'), findsOneWidget, reason: 'no caption: type shown, as on the website');
    expect(find.byType(InlineVideo), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('upload-visibility-2')), matching: find.text('Private')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('upload-visibility-3')), matching: find.text('Public')), findsOneWidget);
    expect(find.text('3 uploads'), findsOneWidget);
  });

  testWidgets('edit changes caption and visibility', (WidgetTester tester) async {
    final backend = await pumpUploads(tester, <Map<String, Object?>>[upload(5, caption: 'Old caption')]);
    await openMenu(tester, 5, 'Edit');
    expect(find.text('Edit upload'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('edit-upload-caption')), '  New caption  ');
    await tester.tap(find.byKey(const Key('edit-upload-visibility')));
    await settle(tester);
    await tester.tap(find.text('Private').last);
    await settle(tester);
    await tester.tap(find.byKey(const Key('save-upload')));
    await settle(tester);

    final patch = backend.where('PATCH').single;
    expect(patch.url.queryParameters['id'], '5');
    expect(jsonDecode(patch.body), <String, dynamic>{'caption': 'New caption', 'visibility': 'private'});
    expect(find.text('New caption'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('upload-visibility-5')), matching: find.text('Private')), findsOneWidget);
    expect(find.text('Upload updated.'), findsOneWidget);
  });

  testWidgets('uploads from the same second show newest first', (WidgetTester tester) async {
    await pumpUploads(tester, <Map<String, Object?>>[
      upload(10, caption: 'Older'),
      upload(11, caption: 'Newer'),
    ]);
    expect(tester.getTopLeft(find.text('Newer')).dy, lessThan(tester.getTopLeft(find.text('Older')).dy));
  });

  testWidgets('cancelling edit sends nothing', (WidgetTester tester) async {
    final backend = await pumpUploads(tester, <Map<String, Object?>>[upload(5, caption: 'Keep')]);
    await openMenu(tester, 5, 'Edit');
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(backend.where('PATCH'), isEmpty);
    expect(find.text('Keep'), findsOneWidget);
  });

  testWidgets('delete asks first, then removes the upload', (WidgetTester tester) async {
    final backend = await pumpUploads(tester, <Map<String, Object?>>[
      upload(7, type: 'video', caption: 'Delete me'),
      upload(6, caption: 'Stay'),
    ]);
    await openMenu(tester, 7, 'Delete');
    expect(find.text('Delete this video?'), findsOneWidget);
    expect(find.textContaining('Recent Videos'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(backend.where('DELETE'), isEmpty);

    await openMenu(tester, 7, 'Delete');
    await tester.tap(find.byKey(const Key('confirm-delete-upload')));
    await settle(tester);
    final del = backend.where('DELETE').single;
    expect(del.url.queryParameters['id'], '7');
    expect(find.text('Delete me'), findsNothing);
    expect(find.text('Stay'), findsOneWidget);
    expect(find.text('Video deleted.'), findsOneWidget);
  });

  testWidgets('server refusal is shown and nothing changes', (WidgetTester tester) async {
    final backend = await pumpUploads(tester, <Map<String, Object?>>[upload(8, caption: 'Mine')]);
    backend.failWith = 403;
    await openMenu(tester, 8, 'Delete');
    await tester.tap(find.byKey(const Key('confirm-delete-upload')));
    await settle(tester);
    expect(find.text('You cannot modify this resource.'), findsOneWidget);
    expect(find.text('Mine'), findsOneWidget);
  });

  testWidgets('loads more as you scroll, without duplicates', (WidgetTester tester) async {
    final rows = <Map<String, Object?>>[for (var id = 30; id > 23; id--) upload(id, caption: 'Item $id')];
    final backend = await pumpUploads(tester, rows, size: const Size(412, 700), pageSize: 3);
    final seen = <String>{};
    void record() => seen.addAll(find.textContaining('Item ').evaluate().map((Element e) => (e.widget as Text).data!));
    record();
    for (var i = 0; i < 10; i++) {
      await tester.drag(find.byType(ListView), const Offset(0, -900));
      await settle(tester);
      record();
    }
    final offsets = backend.where('GET').map((http.Request r) => r.url.queryParameters['offset']).toList();
    expect(offsets, <String>['0', '3', '6']);
    expect(seen, <String>{for (var id = 30; id > 23; id--) 'Item $id'});
  });

  testWidgets('empty state offers sharing', (WidgetTester tester) async {
    await pumpUploads(tester, <Map<String, Object?>>[], size: const Size(412, 900));
    expect(find.text('You have not uploaded any photos or videos yet.'), findsOneWidget);
    await tester.tap(find.text('Share a photo or video'));
    await settle(tester);
    expect(find.byType(ShareMediaSheet), findsOneWidget);
  });

  testWidgets('View My Uploads in the side menu opens the screen', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final backend = Backend(<Map<String, Object?>>[upload(1, caption: 'From menu')]);
    await http.runWithClient(() async {
      await tester.pumpWidget(const MaterialApp(home: AuthenticatedShellScreen(user: me, token: 't')));
      await settle(tester);
      await tester.tap(find.byTooltip('Menu').first);
      await settle(tester);
      await tester.tap(find.byKey(const Key('drawer-my-uploads')));
      await settle(tester);
      expect(find.byType(MyUploadsScreen), findsOneWidget);
      expect(find.text('From menu'), findsOneWidget);
      // Recent Videos is still one tap away beside the bell.
      await tester.pageBack();
      await settle(tester);
      expect(find.byKey(const Key('recent-videos-button')), findsOneWidget);
    }, () => backend.client);
  });
}
