import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:testing/models/transport_payment.dart';
import 'package:testing/models/user.dart';
import 'package:testing/screens/messages_screen.dart';
import 'package:testing/screens/transport_payments_screen.dart';
import 'package:testing/services/api_service.dart';
import 'package:testing/services/server_time.dart';
import 'package:testing/widgets/pay_transport_sheet.dart';

const User alex = User(id: 2, email: 'alex@example.test', role: 'member', status: 'active');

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

String endpoint(http.Request r) => r.url.pathSegments.last;

void main() {
  group('server time', () {
    test('ISO UTC from the API is the same moment, shown in local time', () {
      final parsed = parseServerTime('2026-11-28T19:22:08Z')!;
      expect(parsed.isUtc, isFalse, reason: 'converted to the phone zone');
      expect(parsed.toUtc(), DateTime.utc(2026, 11, 28, 19, 22, 8));
      expect(parsed.timeZoneOffset, DateTime.now().timeZoneOffset);
    });

    test('a database time without a zone is treated as UTC, not phone time', () {
      expect(parseServerTime('2026-11-28 19:22:08')!.toUtc(), DateTime.utc(2026, 11, 28, 19, 22, 8));
    });

    test('explicit offsets are respected (WAT = UTC+1)', () {
      expect(parseServerTime('2026-11-28T20:22:08+01:00')!.toUtc(), DateTime.utc(2026, 11, 28, 19, 22, 8));
      expect(parseServerTime('2026-11-28T14:22:08-05:00')!.toUtc(), DateTime.utc(2026, 11, 28, 19, 22, 8));
    });

    test('empty and invalid values are null', () {
      expect(parseServerTime(null), isNull);
      expect(parseServerTime(''), isNull);
      expect(parseServerTime('0000-00-00 00:00:00'), isNull);
      expect(parseServerTime('soon'), isNull);
    });

    test('formatting', () {
      final t = DateTime(2026, 11, 28, 20, 22);
      expect(formatClockTime(t), '8:22 PM');
      expect(formatClockTime(DateTime(2026, 11, 28, 0, 5)), '12:05 AM');
      expect(formatClockTime(DateTime(2026, 11, 28, 12, 0)), '12:00 PM');
      expect(formatDate(t), '28 Nov 2026');
      final now = DateTime(2026, 11, 28, 9);
      expect(formatDayLabel(DateTime(2026, 11, 28, 1), now: now), 'Today');
      expect(formatDayLabel(DateTime(2026, 11, 27, 23), now: now), 'Yesterday');
      expect(formatDayLabel(DateTime(2026, 11, 26, 23), now: now), '26 Nov 2026');
      expect(formatDayLabel(DateTime(2026, 2, 28), now: DateTime(2026, 3, 1)), 'Yesterday');
      expect(formatCountdown(const Duration(hours: 23, minutes: 59, seconds: 30)), '23h 59m');
      expect(formatCountdown(const Duration(minutes: 4, seconds: 10)), '4m 10s');
      expect(formatCountdown(const Duration(seconds: -5)), '0s');
    });
  });

  testWidgets('chat shows each message time in local time with day separators', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final nowUtc = DateTime.now().toUtc();
    final nowIso = '${nowUtc.toIso8601String().split('.').first}Z';
    const oldIso = '2026-11-20T09:05:00Z';
    final client = MockClient((http.Request r) async {
      final action = r.url.queryParameters['action'];
      if (endpoint(r) == 'conversations' && action == 'mine') {
        return ok(<String, Object?>{
          'ok': true,
          'data': <Object?>[
            <String, Object?>{'id': 5, 'title': 'Mia', 'last_message': 'see you', 'last_message_at': nowIso},
          ],
        });
      }
      if (endpoint(r) == 'messages' && action == 'conversation') {
        return ok(<String, Object?>{
          'ok': true,
          'data': <Object?>[
            <String, Object?>{'id': 1, 'sender_id': 3, 'body': 'older hello', 'created_at': oldIso},
            <String, Object?>{'id': 2, 'sender_id': 2, 'body': 'see you', 'created_at': nowIso},
          ],
        });
      }
      return ok(<String, Object?>{'ok': true, 'data': <Object?>[]});
    });
    final request = ValueNotifier<int?>(5);
    addTearDown(request.dispose);
    await http.runWithClient(() async {
      await tester.pumpWidget(MaterialApp(
        home: MessagesScreen(user: alex, token: 't', openConversationRequest: request),
      ));
      await settle(tester, 10);
    }, () => client);

    final oldLocal = DateTime.parse(oldIso).toLocal();
    final nowLocal = nowUtc.toLocal();
    expect(find.text(formatClockTime(oldLocal)), findsOneWidget);
    expect(find.text(formatClockTime(nowLocal)), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);
    expect(find.text(formatDate(oldLocal)), findsOneWidget);
    // Local time really differs from the UTC wall time by the zone offset.
    expect(oldLocal.hour, (9 + oldLocal.timeZoneOffset.inHours) % 24);
  });

  group('transport reversal', () {
    Map<String, Object?> row({
      required String role,
      String reversal = 'locked',
      int? seconds = 3600,
      bool canReverse = false,
      bool canAccept = false,
      String? acceptedAt,
      String label = 'Paid - awaiting arrival',
    }) =>
        <String, Object?>{
          'id': 9,
          'role': role,
          'amount': 5000,
          'commission_percent': 10,
          'commission_amount': 500,
          'recipient_amount': 4500,
          'processing_fee': 0,
          'payable_amount': 5000,
          'reference': 'transport_2_abc',
          'status': 'awaiting_arrival',
          'status_label': label,
          'counterparty_name': role == 'payer' ? 'Mia' : 'Alex',
          'funding_source': 'wallet',
          'paid_at': '2026-11-28T19:22:08Z',
          // Deliberately far in the past: the countdown must come from the
          // server's seconds value, not from comparing with the phone clock.
          'reversible_at': '2020-01-01T00:00:00Z',
          'accepted_at': acceptedAt,
          'reversal_status': reversal,
          'seconds_until_reversible': seconds,
          'can_reverse': canReverse,
          'can_accept': canAccept,
          if (role == 'payer') 'arrival_code': '123456',
        };

    Future<List<http.Request>> pumpScreen(WidgetTester tester, Map<String, Object?> payment,
        {Map<String, Object?>? afterAction}) async {
      tester.view.physicalSize = const Size(412, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final requests = <http.Request>[];
      var current = payment;
      final client = MockClient((http.Request r) async {
        requests.add(r);
        final action = r.url.queryParameters['action'];
        if (action == 'mine') {
          return ok(<String, Object?>{'ok': true, 'data': <Object?>[current]});
        }
        current = afterAction ?? current;
        return ok(<String, Object?>{'ok': true, 'data': current});
      });
      await tester.pumpWidget(MaterialApp(
        home: TransportPaymentsScreen(
          token: 't',
          apiService: ApiService(client: client, baseUri: Uri.parse('https://api.test/api/')),
        ),
      ));
      await settle(tester);
      return requests;
    }

    testWidgets('payer within 24h: countdown from server seconds, no reverse button', (WidgetTester tester) async {
      final requests = await pumpScreen(tester, row(role: 'payer', seconds: 7200));
      // settle() advanced 1.5 s: one tick of the countdown.
      expect(find.textContaining('1h 59m left'), findsOneWidget);
      expect(find.textContaining('Paid from your wallet'), findsOneWidget);
      expect(find.text(formatDateTime(DateTime.parse('2026-11-28T19:22:08Z').toLocal())), findsOneWidget);
      expect(find.byKey(const Key('reverse-9')), findsNothing);
      await tester.pump(const Duration(seconds: 61));
      expect(find.textContaining('1h 58m left'), findsOneWidget);
      expect(requests.where((http.Request r) => r.url.queryParameters['action'] == 'mine'), hasLength(1));
    });

    testWidgets('when the countdown ends the app asks the server again', (WidgetTester tester) async {
      final requests = await pumpScreen(tester, row(role: 'payer', seconds: 3));
      await tester.pump(const Duration(seconds: 4));
      await settle(tester);
      expect(requests.where((http.Request r) => r.url.queryParameters['action'] == 'mine').length, greaterThanOrEqualTo(2));
    });

    testWidgets('payer after 24h can reverse (with confirmation)', (WidgetTester tester) async {
      final requests = await pumpScreen(
        tester,
        row(role: 'payer', reversal: 'available', seconds: 0, canReverse: true),
        afterAction: <String, Object?>{...row(role: 'payer', reversal: 'closed', seconds: null), 'status': 'reversed', 'status_label': 'Reversed to payer'},
      );
      expect(find.textContaining("hasn't accepted within 24 hours"), findsOneWidget);
      await tester.tap(find.byKey(const Key('reverse-9')));
      await settle(tester);
      expect(find.text('Reverse payment?'), findsOneWidget);
      await tester.tap(find.text('Reverse'));
      await settle(tester);
      final reverse = requests.where((http.Request r) => r.url.queryParameters['action'] == 'reverse').toList();
      expect(reverse, hasLength(1));
      expect(jsonDecode(reverse.single.body)['id'], 9);
      expect(find.text('NGN 5,000.00 is back in your wallet.'), findsOneWidget);
    });

    testWidgets('keep payment sends nothing', (WidgetTester tester) async {
      final requests = await pumpScreen(tester, row(role: 'payer', reversal: 'available', seconds: 0, canReverse: true));
      await tester.tap(find.byKey(const Key('reverse-9')));
      await settle(tester);
      await tester.tap(find.text('Keep payment'));
      await settle(tester);
      expect(requests.where((http.Request r) => r.url.queryParameters['action'] == 'reverse'), isEmpty);
    });

    testWidgets('recipient can accept and sees the deadline', (WidgetTester tester) async {
      final requests = await pumpScreen(tester, row(role: 'recipient', seconds: 600, canAccept: true),
          afterAction: row(role: 'recipient', reversal: 'accepted', seconds: null, acceptedAt: '2026-11-28T19:30:00Z',
              label: 'Accepted - awaiting arrival'));
      expect(find.textContaining("If you don't accept in 9m 59s"), findsOneWidget);
      await tester.tap(find.byKey(const Key('accept-9')));
      await settle(tester);
      expect(requests.where((http.Request r) => r.url.queryParameters['action'] == 'accept'), hasLength(1));
      expect(find.text('Payment accepted. Ask for the arrival code when you arrive.'), findsOneWidget);
      expect(find.byKey(const Key('accept-9')), findsNothing);
      expect(find.text('Accepted - awaiting arrival'), findsOneWidget);
    });

    testWidgets('accepted payment shows it can no longer be reversed', (WidgetTester tester) async {
      await pumpScreen(tester, row(role: 'payer', reversal: 'accepted', seconds: null, acceptedAt: '2026-11-28T19:30:00Z'));
      expect(find.textContaining('accepted this payment, so it can no longer be reversed'), findsOneWidget);
      expect(find.byKey(const Key('reverse-9')), findsNothing);
      expect(find.text('Accepted'), findsOneWidget);
    });
  });

  group('pay transport sheet', () {
    Future<(List<http.Request>, TransportPayment?)> paySheet(WidgetTester tester,
        {required double balance, bool chooseCard = false, bool expectDisabled = false}) async {
      tester.view.physicalSize = const Size(412, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final requests = <http.Request>[];
      final client = MockClient((http.Request r) async {
        requests.add(r);
        final action = r.url.queryParameters['action'];
        if (endpoint(r) == 'conversation_members') {
          return ok(<String, Object?>{
            'ok': true,
            'data': <Object?>[
              <String, Object?>{'user_id': 2, 'display_name': 'Alex'},
              <String, Object?>{'user_id': 3, 'display_name': 'Mia'},
            ],
          });
        }
        if (endpoint(r) == 'wallet_accounts') {
          return ok(<String, Object?>{'ok': true, 'data': <String, Object?>{'available_balance': balance}});
        }
        if (action == 'quote') {
          return ok(<String, Object?>{
            'ok': true,
            'data': <String, Object?>{'amount': 5000, 'commission_percent': 10, 'commission_amount': 500,
              'recipient_amount': 4500, 'processing_fee': 150, 'payable_amount': 5150},
          });
        }
        final body = jsonDecode(r.body) as Map<String, dynamic>;
        final wallet = body['funding_source'] == 'wallet';
        return ok(<String, Object?>{
          'ok': true,
          'data': <String, Object?>{'id': 1, 'role': 'payer', 'amount': 5000, 'status': wallet ? 'awaiting_arrival' : 'initiated',
            'funding_source': wallet ? 'wallet' : 'paystack', 'reference': 'r', if (!wallet) 'authorization_url': 'https://pay.test/x'},
        }, 201);
      });
      TransportPayment? result;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (BuildContext context) => TextButton(
              onPressed: () async {
                result = await showModalBottomSheet<TransportPayment>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => PayTransportSheet(
                    apiService: ApiService(client: client, baseUri: Uri.parse('https://api.test/api/')),
                    token: 't',
                    conversationId: 7,
                    currentUserId: 2,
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
      await tester.enterText(find.byType(TextField), '5000');
      await tester.pump(const Duration(milliseconds: 500));
      await settle(tester);
      if (chooseCard) {
        await tester.tap(find.byKey(const Key('pay-by-card')));
        await settle(tester);
      }
      final button = find.byWidgetPredicate((Widget w) => w is ButtonStyleButton && w.onPressed != null &&
          find.descendant(of: find.byWidget(w), matching: find.textContaining('Pay NGN')).evaluate().isNotEmpty);
      if (expectDisabled) {
        expect(button, findsNothing);
        return (requests, result);
      }
      await tester.tap(button);
      await settle(tester);
      return (requests, result);
    }

    testWidgets('pays from the wallet by default with an idempotency key', (WidgetTester tester) async {
      final (requests, result) = await paySheet(tester, balance: 10000);
      final initiate = requests.where((http.Request r) => r.url.queryParameters['action'] == 'initiate').single;
      final body = jsonDecode(initiate.body) as Map<String, dynamic>;
      expect(body['funding_source'], 'wallet');
      expect(body['idempotency_key'], matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(body['recipient_id'], 3);
      expect(result?.paidFromWallet, isTrue);
      expect(result?.status, 'awaiting_arrival');
    });

    testWidgets('wallet payment is blocked when the balance is too low', (WidgetTester tester) async {
      final (requests, _) = await paySheet(tester, balance: 1000, expectDisabled: true);
      expect(find.textContaining('not enough for this fare'), findsOneWidget);
      expect(requests.where((http.Request r) => r.url.queryParameters['action'] == 'initiate'), isEmpty);
    });

    testWidgets('card payment still goes through Paystack', (WidgetTester tester) async {
      final (requests, result) = await paySheet(tester, balance: 1000, chooseCard: true);
      final body = jsonDecode(requests.where((http.Request r) => r.url.queryParameters['action'] == 'initiate').single.body)
          as Map<String, dynamic>;
      expect(body.containsKey('funding_source'), isFalse);
      expect(body.containsKey('idempotency_key'), isFalse);
      expect(result?.authorizationUrl, 'https://pay.test/x');
    });
  });
}
