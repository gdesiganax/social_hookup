import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:testing/screens/wallet_screen.dart';
import 'package:testing/services/api_service.dart';

Map<String, Object?> overview({double available = 4300}) => <String, Object?>{
      'available_balance': available,
      'gift_balance': 800,
      'pending_withdrawal': 300,
      'unreleased_transport': 1800,
      'unreleased_transport_count': 1,
      'total_funded': 1000,
      'total_withdrawn': 1000,
      'transactions': <Map<String, Object?>>[
        <String, Object?>{
          'id': 1,
          'type': 'wallet_funding',
          'amount': 1000,
          'balance_type': 'cash',
          'description': 'Wallet funded via Paystack',
          'reference': 'wallet_8_abc',
          'created_at': '2026-11-28 10:00:00',
        },
        <String, Object?>{
          'id': 2,
          'type': 'withdrawal_request',
          'amount': -1000,
          'balance_type': 'pending_withdrawal',
          'description': 'Withdrawal paid by admin',
          'reference': 'WR-1',
          'created_at': '2026-11-28 11:00:00',
        },
      ],
      'withdrawals': <Map<String, Object?>>[
        <String, Object?>{
          'id': 1,
          'reference': 'WR-1',
          'amount': 1000,
          'payout_method': 'Bank transfer',
          'status': 'paid',
          'requested_at': '2026-11-28 10:30:00',
        },
      ],
      'topups': <Map<String, Object?>>[
        <String, Object?>{
          'id': 1,
          'reference': 'wallet_8_abc',
          'amount': 1000,
          'payable_amount': 1030,
          'status': 'success',
          'paid_at': '2026-11-28 10:00:00',
        },
      ],
    };

void main() {
  test('idempotency keys are random 32-char hex', () {
    final a = newIdempotencyKey();
    final b = newIdempotencyKey();
    expect(a, matches(RegExp(r'^[0-9a-f]{32}$')));
    expect(a, isNot(b));
  });

  testWidgets('shows server balances, history and references', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final client = MockClient((http.Request request) async => http.Response(
          jsonEncode(<String, Object?>{'ok': true, 'data': overview()}),
          200,
          headers: <String, String>{'content-type': 'application/json'},
        ));
    await tester.pumpWidget(MaterialApp(
      home: WalletScreen(
        token: 't',
        apiService: ApiService(client: client, baseUri: Uri.parse('https://api.test/api/')),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('NGN 4,300.00'), findsOneWidget); // available
    expect(find.text('NGN 1,800.00'), findsOneWidget); // unreleased transport
    expect(find.text('NGN 300.00'), findsOneWidget); // pending withdrawal
    expect(find.text('Unreleased transport'), findsOneWidget);
    expect(find.text('Total funded'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('WR-1 · Bank transfer'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('wallet_8_abc'), findsWidgets);
    expect(find.text('WR-1 · Bank transfer'), findsOneWidget);
    expect(find.text('paid'), findsOneWidget);
    expect(find.text('-NGN 1,000.00'), findsNothing);
  });

  testWidgets('withdrawal retry reuses the same idempotency key', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final withdrawalBodies = <Map<String, dynamic>>[];
    var failFirst = true;
    final client = MockClient((http.Request request) async {
      if (request.url.path.contains('withdrawal_requests')) {
        withdrawalBodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        if (failFirst) {
          failFirst = false;
          return http.Response(jsonEncode(<String, Object>{'ok': false, 'error': 'Network hiccup'}), 500);
        }
        return http.Response(
          jsonEncode(<String, Object>{'ok': true, 'id': 7, 'reference': 'WR-7', 'duplicate': false}),
          201,
          headers: <String, String>{'content-type': 'application/json'},
        );
      }
      return http.Response(
        jsonEncode(<String, Object?>{'ok': true, 'data': overview()}),
        200,
        headers: <String, String>{'content-type': 'application/json'},
      );
    });
    await tester.pumpWidget(MaterialApp(
      home: WalletScreen(
        token: 't',
        apiService: ApiService(client: client, baseUri: Uri.parse('https://api.test/api/')),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Withdraw'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Amount (NGN)'), '500');
    await tester.enterText(find.widgetWithText(TextField, 'Payout details'), 'GTB 0123');
    await tester.tap(find.text('Submit request'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Network hiccup'), findsOneWidget);

    await tester.tap(find.text('Submit request'));
    await tester.pumpAndSettle();

    expect(withdrawalBodies, hasLength(2));
    expect(withdrawalBodies[0]['idempotency_key'], withdrawalBodies[1]['idempotency_key']);
    expect(withdrawalBodies[1]['amount'], 500.0);
    expect(find.text('Withdrawal WR-7 submitted for review.'), findsOneWidget);
  });
}
