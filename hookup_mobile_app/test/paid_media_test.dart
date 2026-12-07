import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:testing/models/paid_media.dart';
import 'package:testing/models/profile.dart';
import 'package:testing/models/user.dart';
import 'package:testing/screens/member_profile_screen.dart';
import 'package:testing/screens/my_uploads_screen.dart';
import 'package:testing/screens/profile_screen.dart';
import 'package:testing/screens/wallet_screen.dart';
import 'package:testing/widgets/paid_media_widgets.dart';
import 'package:testing/services/api_service.dart';
import 'package:testing/services/post_media_picker.dart';

const User me = User(id: 2, email: 'alex@example.test', role: 'member', status: 'active');

http.Response ok(Object? body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: <String, String>{'content-type': 'application/json'},
    );

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

void tallView(WidgetTester tester) {
  tester.view.physicalSize = const Size(412, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

ApiService api(MockClient client) => ApiService(client: client, baseUri: Uri.parse('https://api.test/api/'));

Map<String, Object?> sellerStatus({bool verified = true, bool acknowledged = false, String? status}) => <String, Object?>{
      'available': true,
      'verification_status': status ?? (verified ? 'verified' : null),
      'verified': verified,
      'acknowledged': acknowledged,
      'terms_version': '2026-12-07',
      'commission_percent': 10,
      'access_days': 30,
      'min_price': 100,
      'max_price': 500000,
      'currency': 'NGN',
    };

Map<String, Object?> privateUpload(int id, {Object? price, bool protected = false}) => <String, Object?>{
      'id': id,
      'user_id': 2,
      'media_type': 'image',
      'media_url': protected ? 'api/profile_media?action=stream&id=$id' : 'assets/uploads/profiles/$id.png',
      'caption': 'Private $id',
      'visibility': 'private',
      'price': price,
      'is_protected': protected,
      'moderation_status': 'active',
      'created_at': '2026-12-01T10:00:00Z',
    };

String? action(http.Request r) => r.url.queryParameters['action'];

void main() {
  group('models', () {
    test('formats naira and splits the 10% platform fee', () {
      expect(formatNaira(1500), 'NGN 1,500');
      expect(formatNaira(1234567.5), 'NGN 1,234,567.50');
      final status = SellerStatus.fromJson(sellerStatus());
      expect(status.sellerShare(500), 450);
      expect(status.sellerShare(999), closeTo(899.1, 0.001));
    });

    test('reads a verification without ever needing the document path', () {
      final v = VerificationInfo.fromJson(<String, dynamic>{
        'overall_status': 'rejected',
        'rejection_reason': 'Blurry document',
        'nin_number': '12345678901',
      });
      expect(v.isRejected, isTrue);
      expect(v.rejectionReason, 'Blurry document');
    });
  });

  group('profile verification', () {
    testWidgets('shows the tips card and submits the website verification form', (WidgetTester tester) async {
      tallView(tester);
      final requests = <http.Request>[];
      final client = MockClient((http.Request r) async {
        requests.add(r);
        if (r.url.path.endsWith('/user_verifications') && action(r) == 'mine') {
          return ok(<String, Object?>{'ok': true, 'data': null});
        }
        if (r.url.path.endsWith('/user_verifications') && action(r) == 'submit') {
          return ok(<String, Object?>{
            'ok': true,
            'data': <String, Object?>{'overall_status': 'pending', 'submitted_at': '2026-12-07T10:00:00Z'},
          }, 201);
        }
        if (r.url.path.endsWith('/profile_media') && action(r) == 'seller_status') {
          return ok(<String, Object?>{'ok': true, 'data': sellerStatus(verified: false)});
        }
        if (r.url.path.endsWith('/profiles') && action(r) == 'me') {
          return ok(<String, Object?>{
            'ok': true,
            'data': <String, Object?>{
              'user_id': 2, 'display_name': 'Alex', 'username': 'alex', 'age': 30, 'city': 'Ikeja',
              'gender': 'male', 'looking_for': 'everyone', 'bio': 'Hello there', 'avatar_url': '',
              'is_featured': 0, 'profile_visibility': 'public',
            },
          });
        }
        return ok(<String, Object?>{'ok': true, 'data': <Object?>[]});
      });
      await tester.pumpWidget(MaterialApp(
        home: ProfileScreen(
          user: me,
          token: 't',
          apiService: api(client),
          pickImage: () async => PickedPostImage(
            name: 'nin.png',
            bytes: base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=='),
            mimeType: 'image/png',
          ),
        ),
      ));
      await settle(tester);

      expect(find.byKey(const Key('profile-tips-card')), findsOneWidget);
      expect(find.text('Earn from private uploads'), findsOneWidget);
      expect(find.text('Receive gifts'), findsOneWidget);
      expect(find.text('Share short videos'), findsOneWidget);
      expect(find.text('Get verified'), findsOneWidget);

      await tester.tap(find.byKey(const Key('open-verification')));
      await settle(tester);
      // Client-side checks mirror the website before anything is sent.
      await tester.tap(find.byKey(const Key('verify-submit')));
      await settle(tester);
      expect(find.text('Your NIN has 11 digits.'), findsOneWidget);
      expect(find.text('Add a clear photo of your NIN slip or card.'), findsOneWidget);
      expect(requests.where((http.Request r) => action(r) == 'submit'), isEmpty);

      await tester.enterText(find.byKey(const Key('verify-phone')), '+2348012345678');
      await tester.enterText(find.byKey(const Key('verify-nin')), '12345678901');
      await tester.enterText(find.byKey(const Key('verify-address')), '1 Allen Avenue');
      await tester.enterText(find.byKey(const Key('verify-city')), 'Ikeja');
      await tester.enterText(find.byKey(const Key('verify-state')), 'Lagos');
      await tester.tap(find.byKey(const Key('verify-document')));
      await settle(tester);
      // Multipart uploads go through the zone's client, as in the other tests.
      await http.runWithClient(() async {
        await tester.tap(find.byKey(const Key('verify-submit')));
        await settle(tester);
      }, () => client);

      final submit = requests.singleWhere((http.Request r) => action(r) == 'submit');
      expect(submit.method, 'POST');
      final body = latin1.decode(submit.bodyBytes);
      expect(body, contains('name="nin_number"'));
      expect(body, contains('12345678901'));
      expect(body, contains('name="nin_document"; filename="nin.png"'));
      expect(find.text('Verification under review'), findsOneWidget);
      expect(find.byKey(const Key('open-verification')), findsNothing);
    });
  });

  group('selling private uploads', () {
    Future<List<http.Request>> pumpUploads(WidgetTester tester, Map<String, Object?> status, List<Map<String, Object?>> rows) async {
      tallView(tester);
      final requests = <http.Request>[];
      final client = MockClient((http.Request r) async {
        requests.add(r);
        switch (action(r)) {
          case 'seller_status':
            return ok(<String, Object?>{'ok': true, 'data': status});
          case 'acknowledge_terms':
            return ok(<String, Object?>{'ok': true, 'data': <String, Object?>{...status, 'acknowledged': true}});
          case 'set_price':
            final price = (jsonDecode(r.body) as Map<String, dynamic>)['price'];
            final id = int.parse(r.url.queryParameters['id']!);
            return ok(<String, Object?>{'ok': true, 'data': privateUpload(id, price: price?.toString(), protected: true)});
          case 'access':
            return ok(<String, Object?>{'ok': true, 'data': <String, Object?>{'url': 'https://api.test/api/profile_media?action=stream&id=1&sig=x'}});
        }
        return ok(<String, Object?>{'ok': true, 'data': rows});
      });
      await tester.pumpWidget(MaterialApp(home: MyUploadsScreen(token: 't', apiService: api(client))));
      await settle(tester);
      return requests;
    }

    Future<void> openSell(WidgetTester tester, int id) async {
      await tester.tap(find.byKey(Key('upload-menu-$id')));
      await settle(tester);
      await tester.tap(find.byKey(Key('upload-sell-$id')));
      await settle(tester);
    }

    testWidgets('unverified members are asked to verify and nothing is priced', (WidgetTester tester) async {
      final requests = await pumpUploads(tester, sellerStatus(verified: false), <Map<String, Object?>>[privateUpload(1)]);
      await openSell(tester, 1);
      expect(find.byKey(const Key('sell-needs-verification')), findsOneWidget);
      expect(requests.where((http.Request r) => action(r) == 'set_price'), isEmpty);
    });

    testWidgets('public uploads cannot be sold', (WidgetTester tester) async {
      await pumpUploads(tester, sellerStatus(), <Map<String, Object?>>[
        <String, Object?>{...privateUpload(1), 'visibility': 'public'},
      ]);
      await tester.tap(find.byKey(const Key('upload-menu-1')));
      await settle(tester);
      expect(find.byKey(const Key('upload-sell-1')), findsNothing);
    });

    testWidgets('the ownership warning must be acknowledged before setting a price', (WidgetTester tester) async {
      final requests = await pumpUploads(tester, sellerStatus(), <Map<String, Object?>>[privateUpload(1)]);
      await openSell(tester, 1);

      expect(find.byKey(const Key('ownership-warning')), findsOneWidget);
      expect(find.textContaining('must feature you'), findsOneWidget);
      expect(find.textContaining('account being suspended'), findsOneWidget);
      final accept = tester.widget<FilledButton>(find.byKey(const Key('ownership-warning-accept')));
      expect(accept.onPressed, isNull, reason: 'cannot agree without ticking the confirmation');

      await tester.tap(find.byKey(const Key('ownership-warning-check')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('ownership-warning-accept')));
      await settle(tester);
      expect(requests.where((http.Request r) => action(r) == 'acknowledge_terms'), hasLength(1));

      await tester.enterText(find.byKey(const Key('set-price-field')), '2000');
      await settle(tester);
      expect(find.text('You receive NGN 1,800 per sale'), findsOneWidget);
      await tester.tap(find.byKey(const Key('set-price-save')));
      await settle(tester);

      final setPrice = requests.singleWhere((http.Request r) => action(r) == 'set_price');
      expect(jsonDecode(setPrice.body), <String, dynamic>{'price': 2000.0});
      expect(find.text('For sale - NGN 2,000'), findsOneWidget);
    });

    testWidgets('declining the warning does not price anything', (WidgetTester tester) async {
      final requests = await pumpUploads(tester, sellerStatus(), <Map<String, Object?>>[privateUpload(1)]);
      await openSell(tester, 1);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(requests.where((http.Request r) => action(r) == 'acknowledge_terms' || action(r) == 'set_price'), isEmpty);
    });

    testWidgets('stop selling clears the price; protected files load through a signed URL', (WidgetTester tester) async {
      final requests = await pumpUploads(
        tester,
        sellerStatus(acknowledged: true),
        <Map<String, Object?>>[privateUpload(1, price: '500.00', protected: true)],
      );
      expect(requests.where((http.Request r) => action(r) == 'access'), hasLength(1));
      expect(find.text('For sale - NGN 500'), findsOneWidget);

      await tester.tap(find.byKey(const Key('upload-menu-1')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('upload-stop-selling-1')));
      await settle(tester);
      final setPrice = requests.singleWhere((http.Request r) => action(r) == 'set_price');
      expect(jsonDecode(setPrice.body), <String, dynamic>{'price': null});
      expect(find.textContaining('For sale'), findsNothing);
    });
  });

  group('buying access', () {
    const seller = Profile(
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
      verificationStatus: 'verified',
    );

    Map<String, Object?> listed({bool access = false}) => <String, Object?>{
          'id': 11,
          'user_id': 7,
          'media_type': 'video',
          'caption': 'Behind the scenes',
          'price': 1500,
          'for_sale': true,
          'has_access': access,
          'access_expires_at': access ? '2027-01-06T10:00:00Z' : null,
          'access_days': 30,
        };

    Future<List<http.Request>> pumpMember(WidgetTester tester, http.Response Function(http.Request r) purchase) async {
      tallView(tester);
      final requests = <http.Request>[];
      var bought = false;
      final client = MockClient((http.Request r) async {
        requests.add(r);
        if (action(r) == 'for_sale') {
          return ok(<String, Object?>{'ok': true, 'data': <Object?>[listed(access: bought)]});
        }
        if (action(r) == 'purchase') {
          final response = purchase(r);
          bought = response.statusCode < 300;
          return response;
        }
        return ok(<String, Object?>{'ok': true, 'data': <Object?>[]});
      });
      await tester.pumpWidget(MaterialApp(
        home: MemberProfileScreen(profile: seller, token: 't', currentUserId: 1, apiService: api(client)),
      ));
      await settle(tester);
      return requests;
    }

    testWidgets('shows locked uploads without any file URL and buys access from the wallet', (WidgetTester tester) async {
      final requests = await pumpMember(
        tester,
        (_) => ok(<String, Object?>{
          'ok': true,
          'data': <String, Object?>{
            'id': 1,
            'reference': 'MEDIA-1',
            'price': 1500,
            'expires_at': '2027-01-06T10:00:00Z',
            'already_owned': false,
          },
        }, 201),
      );
      expect(find.byKey(const Key('exclusive-uploads')), findsOneWidget);
      expect(find.text('Behind the scenes'), findsOneWidget);

      await tester.tap(find.byKey(const Key('unlock-media-11')));
      await settle(tester);
      expect(find.textContaining('30 days'), findsWidgets);
      expect(find.textContaining('Sharing, recording or reposting it is not allowed'), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirm-unlock')));
      await settle(tester);

      final purchase = requests.singleWhere((http.Request r) => action(r) == 'purchase');
      final body = jsonDecode(purchase.body) as Map<String, dynamic>;
      expect(body['expected_price'], 1500.0);
      expect((body['idempotency_key'] as String).length, 24);
      // Opens the protected viewer, which asks the server for a signed URL.
      expect(find.byKey(const Key('paid-viewer-access')), findsOneWidget);
      expect(requests.where((http.Request r) => action(r) == 'access'), isNotEmpty);
    });

    testWidgets('low balance offers a wallet top-up and grants nothing', (WidgetTester tester) async {
      await pumpMember(
        tester,
        (_) => ok(<String, Object?>{
          'ok': false,
          'error': 'Insufficient wallet balance. Top up your wallet with at least NGN 1,500.00 more to unlock this upload.',
        }, 422),
      );
      await tester.tap(find.byKey(const Key('unlock-media-11')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('confirm-unlock')));
      await settle(tester);
      expect(find.textContaining('Insufficient wallet balance'), findsOneWidget);
      expect(find.widgetWithText(SnackBarAction, 'Top up'), findsOneWidget);
      expect(find.byKey(const Key('paid-viewer-access')), findsNothing);
      expect(find.byKey(const Key('unlock-media-11')), findsOneWidget);
    });

    testWidgets('members can report an upload', (WidgetTester tester) async {
      final requests = await pumpMember(tester, (_) => ok(<String, Object?>{'ok': false}, 500));
      await tester.tap(find.byTooltip('More'));
      await settle(tester);
      await tester.tap(find.text('Report'));
      await settle(tester);
      await tester.tap(find.byKey(const Key('report-not_the_uploader')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('report-submit')));
      await settle(tester);
      final report = requests.singleWhere((http.Request r) => action(r) == 'report');
      expect(report.url.queryParameters['id'], '11');
      expect((jsonDecode(report.body) as Map<String, dynamic>)['category'], 'not_the_uploader');
    });

    testWidgets('is not shown on your own profile', (WidgetTester tester) async {
      tallView(tester);
      final client = MockClient((http.Request r) async =>
          ok(<String, Object?>{'ok': true, 'data': action(r) == 'for_sale' ? <Object?>[listed()] : <Object?>[]}));
      await tester.pumpWidget(MaterialApp(
        home: MemberProfileScreen(profile: seller, token: 't', currentUserId: 7, apiService: api(client)),
      ));
      await settle(tester);
      expect(find.byKey(const Key('exclusive-uploads')), findsNothing);
    });
  });

  group('refunds, held earnings and downloads', () {
    const item = PaidMediaItem(
      id: 11,
      userId: 7,
      mediaType: 'video',
      caption: 'Behind the scenes',
      price: 1500,
      forSale: true,
      hasAccess: true,
      accessDays: 30,
    );

    Future<(List<http.Request>, List<String>)> pumpViewer(WidgetTester tester, http.Response download) async {
      tallView(tester);
      final requests = <http.Request>[];
      final opened = <String>[];
      final client = MockClient((http.Request r) async {
        requests.add(r);
        if (action(r) == 'download') {
          return download;
        }
        return ok(<String, Object?>{
          'ok': true,
          'data': <String, Object?>{
            'url': 'https://api.test/api/profile_media?action=stream&id=11&sig=v',
            'access_until': '2027-01-06T10:00:00Z',
          },
        });
      });
      await tester.pumpWidget(MaterialApp(
        home: PaidMediaViewerScreen(
          apiService: api(client),
          token: 't',
          item: item,
          watermark: 'Hookup member #1',
          openDownload: (String url) async {
            opened.add(url);
            return true;
          },
        ),
      ));
      await settle(tester);
      return (requests, opened);
    }

    testWidgets('buyers download through a short-lived link from the server', (WidgetTester tester) async {
      final (requests, opened) = await pumpViewer(
        tester,
        ok(<String, Object?>{
          'ok': true,
          'data': <String, Object?>{'url': 'https://api.test/api/profile_media?action=stream&id=11&dl=1&sig=d'},
        }),
      );
      expect(find.textContaining('view and download it until'), findsOneWidget);
      await tester.tap(find.byKey(const Key('paid-viewer-download')));
      await settle(tester);
      expect(requests.where((http.Request r) => action(r) == 'download'), hasLength(1));
      expect(opened, <String>['https://api.test/api/profile_media?action=stream&id=11&dl=1&sig=d']);
      expect(find.textContaining('Download started'), findsOneWidget);
    });

    testWidgets('a refused download (e.g. expired access) opens nothing', (WidgetTester tester) async {
      final (_, opened) = await pumpViewer(
        tester,
        ok(<String, Object?>{
          'ok': false,
          'error': 'Only members who unlocked this upload can download it, while their access lasts.',
        }, 422),
      );
      await tester.tap(find.byKey(const Key('paid-viewer-download')));
      await settle(tester);
      expect(opened, isEmpty);
      expect(find.textContaining('Only members who unlocked this upload'), findsOneWidget);
    });

    testWidgets('deleting a paid upload warns about refunds and reports them', (WidgetTester tester) async {
      tallView(tester);
      final rows = <Map<String, Object?>>[privateUpload(1, price: '500.00', protected: true)];
      final client = MockClient((http.Request r) async {
        if (r.method == 'DELETE') {
          return ok(<String, Object?>{'ok': true, 'deleted': true, 'refunded_purchases': 2});
        }
        if (action(r) == 'access') {
          return ok(<String, Object?>{'ok': true, 'data': <String, Object?>{'url': 'https://api.test/x.png'}});
        }
        return ok(<String, Object?>{'ok': true, 'data': rows});
      });
      await tester.pumpWidget(MaterialApp(home: MyUploadsScreen(token: 't', apiService: api(client))));
      await settle(tester);
      await tester.tap(find.byKey(const Key('upload-menu-1')));
      await settle(tester);
      await tester.tap(find.text('Delete').last);
      await settle(tester);
      expect(find.textContaining('will be refunded in full'), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirm-delete-upload')));
      await settle(tester);
      expect(find.text('Photo deleted. 2 buyers were refunded.'), findsOneWidget);
    });

    testWidgets('the wallet shows earnings held until release', (WidgetTester tester) async {
      tallView(tester);
      final client = MockClient((http.Request r) async {
        if (r.url.path.endsWith('/wallet_accounts')) {
          return ok(<String, Object?>{
            'ok': true,
            'data': <String, Object?>{
              'available_balance': 900,
              'gift_balance': 0,
              'pending_withdrawal': 0,
              'pending_sales': 1500,
              'pending_sales_payout': 1350,
              'pending_sales_count': 1,
              'transactions': <Object?>[],
              'withdrawals': <Object?>[],
              'topups': <Object?>[],
            },
          });
        }
        return ok(<String, Object?>{'ok': true, 'data': <Object?>[]});
      });
      await tester.pumpWidget(MaterialApp(home: WalletScreen(token: 't', apiService: api(client))));
      await settle(tester);
      expect(find.text('Pending upload sales'), findsOneWidget);
      expect(find.text('NGN 1,500.00'), findsOneWidget);
      expect(find.text('You get NGN 1,350.00 after 30 days'), findsOneWidget);
    });
  });
}
