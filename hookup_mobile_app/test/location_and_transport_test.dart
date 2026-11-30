import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:testing/models/location_catalog.dart';
import 'package:testing/models/transport_payment.dart';
import 'package:testing/services/api_service.dart';
import 'package:testing/widgets/location_picker.dart';
import 'package:testing/widgets/pay_transport_sheet.dart';

final Map<String, dynamic> catalogJson = <String, dynamic>{
  'version': 1,
  'countries': <Map<String, dynamic>>[
    <String, dynamic>{
      'code': 'NG',
      'name': 'Nigeria',
      'region_label': 'State',
      'locality_label': 'Local government area',
      'regions': <Map<String, dynamic>>[
        <String, dynamic>{
          'name': 'Abia',
          'localities': <String>['Aba North', 'Aba South'],
        },
        <String, dynamic>{
          'name': 'Lagos',
          'localities': <String>['Ikeja', 'Surulere'],
        },
      ],
    },
  ],
};

/// Records requests and answers from a route table.
class FakeBackend {
  final List<http.Request> requests = <http.Request>[];

  MockClient client(Map<String, Object> Function(http.Request) handler) {
    return MockClient((http.Request request) async {
      requests.add(request);
      return http.Response(
        jsonEncode(handler(request)),
        200,
        headers: <String, String>{'content-type': 'application/json'},
      );
    });
  }
}

ApiService apiWith(MockClient client) =>
    ApiService(client: client, baseUri: Uri.parse('https://api.test/api/'));

void main() {
  group('LocationCatalog', () {
    final catalog = LocationCatalog.fromJson(catalogJson);

    test('parses countries, regions and localities', () {
      expect(catalog.countries.single.regionLabel, 'State');
      expect(catalog.country('NG')!.region('Lagos')!.localities,
          <String>['Ikeja', 'Surulere']);
      expect(catalog.country('GH'), isNull);
    });

    test('labels each targeting level', () {
      expect(catalog.label(const LocationSelection(countryCode: 'NG')),
          'Nigeria');
      expect(
        catalog.label(const LocationSelection(countryCode: 'NG', region: 'Lagos')),
        'Lagos, Nigeria',
      );
      expect(
        catalog.label(const LocationSelection(
            countryCode: 'NG', region: 'Lagos', locality: 'Ikeja')),
        'Ikeja, Lagos',
      );
    });

    test('reads post target columns and ignores blanks', () {
      final selection = LocationSelection.fromRow(
        <String, dynamic>{
          'target_country_code': 'NG',
          'target_region': 'Lagos',
          'target_locality': '',
        },
        countryKey: 'target_country_code',
        regionKey: 'target_region',
        localityKey: 'target_locality',
      );
      expect(selection,
          const LocationSelection(countryCode: 'NG', region: 'Lagos'));
      expect(LocationSelection.fromRow(<String, dynamic>{'country_code': null}),
          isNull);
    });
  });

  group('TransportPayment', () {
    test('parses PHP string numbers and payer-only fields', () {
      final payment = TransportPayment.fromJson(<String, dynamic>{
        'id': '7',
        'role': 'payer',
        'status': 'awaiting_arrival',
        'status_label': 'Paid - awaiting arrival',
        'amount': '5000.00',
        'commission_percent': '10.00',
        'commission_amount': '500.00',
        'recipient_amount': '4500.00',
        'processing_fee': '150.00',
        'payable_amount': '5150.00',
        'reference': 'transport_2_abc',
        'arrival_code': '042137',
        'counterparty_name': 'Mia',
      });
      expect(payment.id, 7);
      expect(payment.isPayer, isTrue);
      expect(payment.isAwaitingArrival, isTrue);
      expect(payment.quote.recipientAmount, 4500);
      expect(payment.arrivalCode, '042137');
    });

    test('formats naira with thousands separators', () {
      expect(formatNaira(1234567.5), 'NGN 1,234,567.50');
      expect(formatNaira(500), 'NGN 500.00');
    });
  });

  group('ApiService requests', () {
    test('general post sends audience=general', () async {
      final backend = FakeBackend();
      final api = apiWith(backend.client(
          (_) => <String, Object>{'ok': true, 'data': <String, Object>{}}));
      await api.createPost(token: 't', content: 'Hello everyone');
      final request = backend.requests.single;
      expect(request.url.queryParameters['action'], 'create');
      expect(jsonDecode(request.body)['audience'], 'general');
    });

    test('location post sends target fields, omitting empty levels', () async {
      final backend = FakeBackend();
      final api = apiWith(backend.client(
          (_) => <String, Object>{'ok': true, 'data': <String, Object>{}}));
      await api.createPost(
        token: 't',
        content: 'Lagos meetup',
        audience: const LocationSelection(countryCode: 'NG', region: 'Lagos'),
      );
      final body = jsonDecode(backend.requests.single.body) as Map;
      expect(body['audience'], 'location');
      expect(body['target_country_code'], 'NG');
      expect(body['target_region'], 'Lagos');
      expect(body.containsKey('target_locality'), isFalse);
    });

    test('transport actions post the payment id and extras', () async {
      final backend = FakeBackend();
      final api = apiWith(backend.client((_) => <String, Object>{
            'ok': true,
            'data': <String, Object>{'id': 3, 'status': 'released'},
          }));
      final payment = await api.transportPaymentAction(
        token: 't',
        action: 'confirm_arrival',
        paymentId: 3,
        extra: <String, dynamic>{'code': '123456'},
      );
      final request = backend.requests.single;
      expect(request.url.path, startsWith('/api/transport_payments'));
      expect(request.url.queryParameters['action'], 'confirm_arrival');
      expect(jsonDecode(request.body), <String, dynamic>{'id': 3, 'code': '123456'});
      expect(request.headers['Authorization'], 'Bearer t');
      expect(payment.status, 'released');
    });
  });

  testWidgets('location picker returns state and LGA', (WidgetTester tester) async {
    LocationSelection? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (BuildContext context) => TextButton(
          onPressed: () async {
            result = await showLocationPicker(
              context: context,
              catalog: LocationCatalog.fromJson(catalogJson),
              title: 'Who should see this post?',
            );
          },
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // Country-wide is allowed for audiences.
    expect(find.text('All of Nigeria'), findsWidgets);
    await tester.tap(find.text('All of Nigeria').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lagos').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('All of Lagos').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ikeja').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(result, const LocationSelection(
        countryCode: 'NG', region: 'Lagos', locality: 'Ikeja'));
  });

  testWidgets('own location requires a state', (WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (BuildContext context) => TextButton(
          onPressed: () => showLocationPicker(
            context: context,
            catalog: LocationCatalog.fromJson(catalogJson),
            title: 'Your location',
            requireRegion: true,
          ),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final save = tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'));
    expect(save.onPressed, isNull);
  });

  testWidgets('pay transport sheet shows the breakdown and initiates payment',
      (WidgetTester tester) async {
    final backend = FakeBackend();
    final api = apiWith(backend.client((http.Request request) {
      final path = request.url.path;
      final action = request.url.queryParameters['action'];
      if (path.contains('conversation_members')) {
        return <String, Object>{
          'ok': true,
          'data': <Map<String, Object>>[
            <String, Object>{'user_id': 2, 'display_name': 'Me'},
            <String, Object>{'user_id': 3, 'display_name': 'Mia'},
          ],
        };
      }
      if (action == 'quote') {
        return <String, Object>{
          'ok': true,
          'data': <String, Object>{
            'amount': 5000,
            'commission_percent': 10,
            'commission_amount': 500,
            'recipient_amount': 4500,
            'processing_fee': 150,
            'payable_amount': 5150,
          },
        };
      }
      return <String, Object>{
        'ok': true,
        'data': <String, Object>{
          'id': 9,
          'role': 'payer',
          'status': 'initiated',
          'amount': 5000,
          'authorization_url': 'https://checkout.paystack.com/x',
        },
      };
    }));

    TransportPayment? created;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (BuildContext context) => TextButton(
          onPressed: () async {
            created = await showModalBottomSheet<TransportPayment>(
              context: context,
              isScrollControlled: true,
              builder: (_) => PayTransportSheet(
                apiService: api,
                token: 't',
                conversationId: 1,
                currentUserId: 2,
              ),
            );
          },
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Paying for Mia'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '5000');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    expect(find.text('Platform commission (10%)'), findsOneWidget);
    expect(find.text('NGN 4,500.00'), findsOneWidget);
    expect(find.text('Pay NGN 5,150.00 with Paystack'), findsOneWidget);

    // The sheet now also offers "Pay from wallet"; scroll to the button.
    await tester.ensureVisible(find.text('Pay NGN 5,150.00 with Paystack'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pay NGN 5,150.00 with Paystack'));
    await tester.pumpAndSettle();

    final initiate = backend.requests.last;
    expect(initiate.url.queryParameters['action'], 'initiate');
    expect(jsonDecode(initiate.body), <String, dynamic>{
      'recipient_id': 3,
      'amount': 5000.0,
      'conversation_id': 1,
    });
    expect(created?.authorizationUrl, 'https://checkout.paystack.com/x');
  });
}
