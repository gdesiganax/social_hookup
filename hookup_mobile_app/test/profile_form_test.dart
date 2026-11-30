import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:testing/models/location_catalog.dart';
import 'package:testing/models/user.dart';
import 'package:testing/screens/profile_screen.dart';
import 'package:testing/services/api_service.dart';
import 'package:testing/services/post_media_picker.dart';

const User me = User(id: 2, email: 'alex@example.test', role: 'member', status: 'active');

final Map<String, Object?> catalogJson = <String, Object?>{
  'countries': <Object?>[
    <String, Object?>{
      'code': 'NG',
      'name': 'Nigeria',
      'region_label': 'State',
      'locality_label': 'Local government area',
      'regions': <Object?>[
        <String, Object?>{'name': 'Abia', 'localities': <String>['Aba North']},
        <String, Object?>{'name': 'Lagos', 'localities': <String>['Ikeja', 'Surulere']},
      ],
    },
  ],
};

Map<String, Object?> profileJson() => <String, Object?>{
      'user_id': 2,
      'display_name': 'Alex Rivera',
      'username': 'alexriv',
      'age': 30,
      'city': 'Lagos',
      'gender': 'male',
      'looking_for': 'female',
      'profile_visibility': 'matches',
      'bio': 'Adventure seeker',
      'avatar_url': 'https://example.test/me.jpg',
    };

http.Response ok(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: <String, String>{'content-type': 'application/json'},
    );

class Backend {
  final List<http.Request> requests = <http.Request>[];
  bool usernameTaken = false;
  int? profileSaveStatus;

  late final MockClient client = MockClient((http.Request r) async {
    requests.add(r);
    final file = r.url.pathSegments.last;
    final q = r.url.queryParameters;
    if (file == 'profiles' && q['action'] == 'me') {
      return ok(<String, Object?>{'ok': true, 'data': profileJson()});
    }
    if (file == 'profiles' && r.method == 'GET' && q.containsKey('username')) {
      return ok(<String, Object?>{
        'ok': true,
        'data': <Object?>[
          if (usernameTaken) <String, Object?>{'user_id': 9, 'username': q['username']},
          if (q['username'] == 'alexriv') <String, Object?>{'user_id': 2, 'username': 'alexriv'},
        ],
      });
    }
    if (file == 'profiles' && r.method == 'PATCH') {
      if (profileSaveStatus != null) {
        return ok(<String, Object?>{'ok': false, 'error': 'Server error.'}, profileSaveStatus!);
      }
      return ok(<String, Object?>{'ok': true, 'data': profileJson()});
    }
    if (file == 'profiles' && q['action'] == 'avatar') {
      return ok(<String, Object?>{'ok': true, 'data': profileJson()});
    }
    if (file == 'locations' && q['action'] == 'mine') {
      if (r.method == 'POST') {
        return ok(<String, Object?>{'ok': true, 'data': jsonDecode(r.body)});
      }
      return ok(<String, Object?>{'ok': true, 'data': <String, Object?>{'country_code': 'NG', 'region': 'Abia', 'locality': null}});
    }
    if (file == 'locations') {
      return ok(<String, Object?>{'ok': true, 'data': catalogJson});
    }
    if (file == 'interests') {
      return ok(<String, Object?>{
        'ok': true,
        'data': <Object?>[
          <String, Object?>{'id': 1, 'name': 'Music'},
          <String, Object?>{'id': 2, 'name': 'Travel'},
          <String, Object?>{'id': 3, 'name': 'Food'},
        ],
      });
    }
    if (file == 'profile_interests' && r.method == 'GET') {
      return ok(<String, Object?>{'ok': true, 'data': <String>['Food', 'Music']});
    }
    if (file == 'profile_interests') {
      return ok(<String, Object?>{'ok': true}, r.method == 'POST' ? 201 : 200);
    }
    if (file == 'wallet_accounts') {
      return ok(<String, Object?>{'ok': true, 'data': <String, Object?>{'show_wallet_balance': false}});
    }
    return ok(<String, Object?>{'ok': true, 'data': <Object?>[]});
  });

  List<http.Request> where(String file, String method) => requests
      .where((http.Request r) => r.url.pathSegments.last == file && r.method == method)
      .toList();
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

Future<Backend> pumpForm(
  WidgetTester tester, {
  Future<PickedPostImage?> Function()? pickImage,
  LocationSelection? pickedLocation,
}) async {
  tester.view.physicalSize = const Size(412, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final backend = Backend();
  await http.runWithClient(() async {
    await tester.pumpWidget(MaterialApp(
      home: ProfileScreen(
        user: me,
        token: 't',
        apiService: ApiService(client: backend.client, baseUri: Uri.parse('https://api.test/api/')),
        pickImage: pickImage,
        pickLocation: (_, __, ___) async => pickedLocation,
      ),
    ));
    await settle(tester);
  }, () => backend.client);
  return backend;
}

String fieldText(WidgetTester tester, String key) =>
    tester.widget<TextFormField>(find.byKey(Key(key))).controller!.text;

Future<void> choose(WidgetTester tester, String dropdownKey, String option) async {
  await tester.tap(find.byKey(Key(dropdownKey)));
  await settle(tester);
  await tester.tap(find.text(option).last);
  await settle(tester);
}

void main() {
  testWidgets('loads every field the website form has', (WidgetTester tester) async {
    await pumpForm(tester);

    expect(fieldText(tester, 'profile-display-name'), 'Alex Rivera');
    expect(fieldText(tester, 'profile-username'), 'alexriv');
    expect(fieldText(tester, 'profile-age'), '30');
    expect(fieldText(tester, 'profile-city'), 'Lagos');
    expect(fieldText(tester, 'profile-avatar-url'), 'https://example.test/me.jpg');
    expect(fieldText(tester, 'profile-bio'), 'Adventure seeker');
    expect(find.text('I am'), findsOneWidget);
    expect(find.text('Male'), findsOneWidget);
    expect(find.text('I want to meet'), findsOneWidget);
    expect(find.text('Women'), findsOneWidget);
    expect(find.text('Who can view my personal page?'), findsOneWidget);
    expect(find.text('Matched users only'), findsOneWidget);
    expect(find.text('My location'), findsOneWidget);
    expect(find.text('Abia, Nigeria'), findsOneWidget);
    expect(find.text('Show my wallet balance on my profile'), findsOneWidget);
    expect(find.text('Interests'), findsOneWidget);
    expect(tester.widget<FilterChip>(find.byKey(const Key('interest-1'))).selected, isTrue);
    expect(tester.widget<FilterChip>(find.byKey(const Key('interest-2'))).selected, isFalse);
    expect(tester.widget<FilterChip>(find.byKey(const Key('interest-3'))).selected, isTrue);
    expect(find.text('Change photo'), findsOneWidget);
  });

  testWidgets('dropdowns offer the same options as the website', (WidgetTester tester) async {
    await pumpForm(tester);
    await tester.tap(find.byKey(const Key('profile-gender')));
    await settle(tester);
    for (final label in <String>['Female', 'Male', 'Non-binary']) {
      expect(find.text(label), findsWidgets);
    }
    await tester.tap(find.text('Male').last);
    await settle(tester);
    await tester.tap(find.byKey(const Key('profile-looking-for')));
    await settle(tester);
    for (final label in <String>['Women', 'Men', 'Everyone']) {
      expect(find.text(label), findsWidgets);
    }
    await tester.tap(find.text('Women').last);
    await settle(tester);
    await tester.tap(find.byKey(const Key('profile-visibility')));
    await settle(tester);
    for (final label in <String>['Everyone', 'Matched users only', 'Only me']) {
      expect(find.text(label), findsWidgets);
    }
  });

  testWidgets('saves every field through the existing APIs', (WidgetTester tester) async {
    final backend = await pumpForm(
      tester,
      pickedLocation: const LocationSelection(countryCode: 'NG', region: 'Lagos', locality: 'Ikeja'),
    );

    await tester.enterText(find.byKey(const Key('profile-display-name')), 'Alex R.');
    await tester.enterText(find.byKey(const Key('profile-username')), 'alex_r');
    await tester.enterText(find.byKey(const Key('profile-age')), '31');
    await tester.enterText(find.byKey(const Key('profile-city')), 'Ikeja');
    await choose(tester, 'profile-gender', 'Non-binary');
    await choose(tester, 'profile-looking-for', 'Everyone');
    await choose(tester, 'profile-visibility', 'Only me');
    await tester.tap(find.byKey(const Key('profile-location')));
    await settle(tester);
    expect(find.text('Ikeja, Lagos'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('profile-avatar-url')), 'https://cdn.example.test/new.png');
    await tester.enterText(find.byKey(const Key('profile-bio')), 'Coffee and long walks');
    await tester.tap(find.byKey(const Key('interest-2'))); // add Travel
    await tester.tap(find.byKey(const Key('interest-3'))); // remove Food
    await settle(tester);

    await tester.tap(find.text('Save profile'));
    await settle(tester);

    final check = backend.requests.firstWhere((http.Request r) => r.url.queryParameters['username'] == 'alex_r');
    expect(check.method, 'GET');
    final patch = backend.where('profiles', 'PATCH').single;
    expect(patch.url.queryParameters['id'], '2');
    expect(jsonDecode(patch.body), <String, dynamic>{
      'display_name': 'Alex R.',
      'username': 'alex_r',
      'age': 31,
      'city': 'Ikeja',
      'gender': 'non_binary',
      'looking_for': 'everyone',
      'profile_visibility': 'private',
      'bio': 'Coffee and long walks',
      'avatar_url': 'https://cdn.example.test/new.png',
    });
    expect(jsonDecode(backend.where('locations', 'POST').single.body),
        <String, dynamic>{'country_code': 'NG', 'region': 'Lagos', 'locality': 'Ikeja'});
    expect(jsonDecode(backend.where('profile_interests', 'POST').single.body), <String, dynamic>{'interest_id': 2});
    expect(backend.where('profile_interests', 'DELETE').single.url.queryParameters['interest_id'], '3');
    expect(find.text('Profile updated.'), findsOneWidget);
  });

  testWidgets('unchanged location and interests are not re-sent', (WidgetTester tester) async {
    final backend = await pumpForm(tester);
    await tester.tap(find.text('Save profile'));
    await settle(tester);
    expect(backend.where('profiles', 'PATCH'), hasLength(1));
    expect(backend.where('locations', 'POST'), isEmpty);
    expect(backend.where('profile_interests', 'POST'), isEmpty);
    expect(backend.where('profile_interests', 'DELETE'), isEmpty);
    expect(find.text('Profile updated.'), findsOneWidget);
  });

  testWidgets('validates like the website and sends nothing when invalid', (WidgetTester tester) async {
    final backend = await pumpForm(tester);
    await tester.enterText(find.byKey(const Key('profile-display-name')), '  ');
    await tester.enterText(find.byKey(const Key('profile-username')), 'alex-r!');
    await tester.enterText(find.byKey(const Key('profile-age')), '17');
    await tester.enterText(find.byKey(const Key('profile-city')), '');
    await tester.enterText(find.byKey(const Key('profile-avatar-url')), 'not a url');
    await tester.enterText(find.byKey(const Key('profile-bio')), '');
    await tester.tap(find.text('Save profile'));
    await settle(tester);

    expect(find.text('Enter your display name.'), findsOneWidget);
    expect(find.text('Use letters, numbers and underscores only.'), findsOneWidget);
    expect(find.text('Age must be between 18 and 120.'), findsOneWidget);
    expect(find.text('Enter your city.'), findsOneWidget);
    expect(find.text('Avatar must be a valid URL.'), findsOneWidget);
    expect(find.text('Tell people a little about you.'), findsOneWidget);
    expect(find.text('Please complete your profile with valid details.'), findsOneWidget);
    expect(backend.where('profiles', 'PATCH'), isEmpty);

    await tester.enterText(find.byKey(const Key('profile-age')), '121');
    await tester.tap(find.text('Save profile'));
    await settle(tester);
    expect(find.text('Age must be between 18 and 120.'), findsOneWidget);
  });

  testWidgets('a username used by someone else is rejected before saving', (WidgetTester tester) async {
    final backend = await pumpForm(tester);
    backend.usernameTaken = true;
    await tester.enterText(find.byKey(const Key('profile-username')), 'miachen');
    await tester.tap(find.text('Save profile'));
    await settle(tester);
    expect(find.text('That username is already taken.'), findsOneWidget);
    expect(backend.where('profiles', 'PATCH'), isEmpty);
  });

  testWidgets('keeping your own username is allowed', (WidgetTester tester) async {
    final backend = await pumpForm(tester);
    await tester.tap(find.text('Save profile'));
    await settle(tester);
    expect(backend.where('profiles', 'PATCH'), hasLength(1));
  });

  testWidgets('server failure shows a friendly message', (WidgetTester tester) async {
    final backend = await pumpForm(tester);
    backend.profileSaveStatus = 500;
    await tester.tap(find.text('Save profile'));
    await settle(tester);
    expect(find.text('Your profile could not be saved. Check your details and try again.'), findsOneWidget);
  });

  testWidgets('an uploaded photo replaces the avatar URL, as on the website', (WidgetTester tester) async {
    final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=');
    final backend = await pumpForm(tester,
        pickImage: () async => PickedPostImage(name: 'me.png', bytes: png, mimeType: 'image/png'));
    await http.runWithClient(() async {
      await tester.tap(find.text('Change photo'));
      await settle(tester);
      await tester.tap(find.text('Save profile'));
      await settle(tester);
    }, () => backend.client);
    final upload = backend.requests.indexWhere((http.Request r) => r.url.queryParameters['action'] == 'avatar');
    final patch = backend.requests.indexWhere((http.Request r) => r.method == 'PATCH');
    expect(upload, greaterThanOrEqualTo(0));
    expect(patch, greaterThan(upload));
    expect((jsonDecode(backend.requests[patch].body) as Map<String, dynamic>).containsKey('avatar_url'), isFalse);
  });
}
