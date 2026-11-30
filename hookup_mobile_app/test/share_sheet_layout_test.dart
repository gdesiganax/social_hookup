import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:testing/services/api_service.dart';
import 'package:testing/services/post_media_picker.dart';
import 'package:testing/widgets/share_media_sheet.dart';

final Uint8List png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=');

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

/// Opens the sheet exactly as the app does (showShareMediaSheet).
late MockClient lastClient;

Future<List<http.Request>> openSheet(
  WidgetTester tester, {
  required Size size,
  double keyboard = 0,
  double systemBar = 0,
  bool pickPhoto = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
  tester.view.padding = FakeViewPadding(top: 24, bottom: systemBar);
  tester.view.viewPadding = FakeViewPadding(top: 24, bottom: systemBar);
  addTearDown(tester.view.reset);
  final requests = <http.Request>[];
  final client = MockClient((http.Request r) async {
    requests.add(r);
    return http.Response(
      jsonEncode(<String, Object?>{'ok': true, 'data': <String, Object?>{'id': 1, 'media_type': 'image', 'visibility': 'public'}}),
      201,
      headers: <String, String>{'content-type': 'application/json'},
    );
  });
  lastClient = client;
  await http.runWithClient(() async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (BuildContext context) => TextButton(
            onPressed: () => showShareMediaSheet(
              context: context,
              apiService: ApiService(client: client, baseUri: Uri.parse('https://api.test/api/')),
              token: 't',
              pickImage: () async => PickedPostImage(name: 'me.png', bytes: png, mimeType: 'image/png'),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await settle(tester);
    if (pickPhoto) {
      await tester.tap(find.byKey(const Key('share-pick-photo')));
      await settle(tester);
    }
  }, () => client);
  return requests;
}

void expectButtonVisible(WidgetTester tester, Size size, {double keyboard = 0, double systemBar = 0}) {
  final button = find.byKey(const Key('share-upload'));
  expect(button.hitTestable(), findsOneWidget, reason: 'button can be tapped');
  final rect = tester.getRect(button);
  expect(rect.top, greaterThanOrEqualTo(0));
  expect(rect.bottom, lessThanOrEqualTo(size.height - keyboard - systemBar + 0.5),
      reason: 'button $rect must sit above the keyboard ($keyboard) and system bar ($systemBar)');
}

void main() {
  // Small, typical and large phones, a tablet, and a phone in landscape.
  const sizes = <Size>[Size(320, 480), Size(360, 640), Size(412, 915), Size(800, 1280), Size(740, 360)];

  for (final size in sizes) {
    testWidgets('submit button visible with a photo chosen at ${size.width.toInt()}x${size.height.toInt()}',
        (WidgetTester tester) async {
      await openSheet(tester, size: size, systemBar: 48);
      expectButtonVisible(tester, size, systemBar: 48);
      expect(tester.takeException(), isNull, reason: 'no layout overflow');
    });
  }

  testWidgets('submit button stays above the keyboard while typing a caption', (WidgetTester tester) async {
    const size = Size(360, 640);
    await openSheet(tester, size: size, keyboard: 280);
    expectButtonVisible(tester, size, keyboard: 280);
    expect(tester.takeException(), isNull);
  });

  testWidgets('long forms scroll while the button stays put', (WidgetTester tester) async {
    const size = Size(320, 480);
    await openSheet(tester, size: size, keyboard: 200);
    final before = tester.getRect(find.byKey(const Key('share-upload')));
    await tester.drag(find.byKey(const Key('share-form-scroll')), const Offset(0, -400));
    await settle(tester);
    expect(tester.getRect(find.byKey(const Key('share-upload'))), before, reason: 'button pinned');
    expect(find.byKey(const Key('share-visibility')).hitTestable(), findsOneWidget, reason: 'scrolled to the end');
  });

  testWidgets('the whole flow still works on a small screen', (WidgetTester tester) async {
    const size = Size(320, 480);
    final requests = await openSheet(tester, size: size, systemBar: 48);
    // Uploads use package:http's zone client (multipart).
    await http.runWithClient(() async {
      await tester.tap(find.byKey(const Key('share-upload')));
      await settle(tester);
    }, () => lastClient);
    expect(requests, hasLength(1));
    expect(requests.single.url.queryParameters['action'], 'upload');
    expect(find.byType(ShareMediaSheet), findsNothing, reason: 'sheet closes after sharing');
  });

  testWidgets('before choosing a file the button is visible but disabled', (WidgetTester tester) async {
    const size = Size(360, 640);
    await openSheet(tester, size: size, pickPhoto: false);
    expectButtonVisible(tester, size);
    expect(tester.widget<FilledButton>(find.byKey(const Key('share-upload'))).onPressed, isNull);
    expect(find.text('Choose a photo or video'), findsOneWidget);
  });
}
