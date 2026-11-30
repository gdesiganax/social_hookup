import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:testing/screens/notifications_screen.dart';
import 'package:testing/services/api_service.dart';
import 'package:testing/services/notification_service.dart';
import 'package:testing/widgets/shell_menu.dart';

void main() {
  group('notificationRouteFromPayload', () {
    test('reads FCM string ids for each target', () {
      final message = notificationRouteFromPayload(<String, dynamic>{
        'screen': 'messages',
        'conversation_id': '12',
        'notification_id': '99',
      })!;
      expect(message.target, NotificationTarget.messages);
      expect(message.conversationId, 12);
      expect(message.notificationId, 99);

      final post = notificationRouteFromPayload(
          <String, dynamic>{'screen': 'post', 'post_id': 7})!;
      expect(post.target, NotificationTarget.post);
      expect(post.postId, 7);

      final transport = notificationRouteFromPayload(<String, dynamic>{
        'screen': 'transport',
        'transport_payment_id': '3',
      })!;
      expect(transport.target, NotificationTarget.transport);
      expect(transport.transportPaymentId, 3);

      expect(
        notificationRouteFromPayload(<String, dynamic>{'screen': 'wallet'})!.target,
        NotificationTarget.wallet,
      );
    });

    test('ignores unknown screens and bad ids', () {
      expect(notificationRouteFromPayload(<String, dynamic>{'screen': 'admin'}), isNull);
      final route = notificationRouteFromPayload(
          <String, dynamic>{'screen': 'messages', 'conversation_id': 'abc'})!;
      expect(route.conversationId, isNull);
    });
  });

  test('relativeTime', () {
    final now = DateTime(2026, 11, 28, 12);
    expect(relativeTime(now.subtract(const Duration(seconds: 20)), now: now), 'just now');
    expect(relativeTime(now.subtract(const Duration(minutes: 5)), now: now), '5 min ago');
    expect(relativeTime(now.subtract(const Duration(hours: 3)), now: now), '3 h ago');
    expect(relativeTime(now.subtract(const Duration(days: 1)), now: now), 'yesterday');
    expect(relativeTime(DateTime(2026, 11, 2), now: now), '2 Nov');
    expect(relativeTime(null), '');
  });

  testWidgets('bell shows unread badge and opens the centre', (WidgetTester tester) async {
    var opened = 0;
    await tester.pumpWidget(MaterialApp(
      home: ShellScope(
        openMenu: () {},
        openNotifications: () => opened++,
        unreadNotifications: 4,
        child: Builder(
          builder: (BuildContext context) => Scaffold(
            appBar: AppBar(actions: shellNotificationActions(context)),
          ),
        ),
      ),
    ));
    expect(find.text('4'), findsOneWidget);
    await tester.tap(find.byTooltip('Notifications (4 unread)'));
    expect(opened, 1);
  });

  testWidgets('bell is absent outside the authenticated shell', (WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (BuildContext context) => Scaffold(
          appBar: AppBar(actions: shellNotificationActions(context)),
        ),
      ),
    ));
    expect(find.byIcon(Icons.notifications_none), findsNothing);
  });

  testWidgets('centre lists notifications, marks read on tap and routes',
      (WidgetTester tester) async {
    final requests = <http.Request>[];
    var unread = 2;
    final client = MockClient((http.Request request) async {
      requests.add(request);
      final action = request.url.queryParameters['action'];
      Map<String, Object?> body;
      if (action == 'read') {
        final ids = (jsonDecode(request.body)['ids'] as List?) ?? <Object?>[];
        unread = ids.isEmpty ? 0 : unread - ids.length;
        body = <String, Object?>{'ok': true, 'unread_count': unread};
      } else {
        body = <String, Object?>{
          'ok': true,
          'unread_count': unread,
          'data': <Map<String, Object?>>[
            <String, Object?>{
              'id': 11,
              'type': 'message',
              'category': 'messages',
              'title': 'Alex Rivera',
              'body': 'Dinner on Friday?',
              'data': <String, Object?>{'screen': 'messages', 'conversation_id': 5},
              'is_read': false,
              'actor_id': 2,
              'actor_avatar_url': null,
              // The API sends UTC with "Z".
              'created_at': DateTime.now()
                  .toUtc()
                  .subtract(const Duration(minutes: 3))
                  .toIso8601String(),
            },
            <String, Object?>{
              'id': 10,
              'type': 'transport_paid',
              'category': 'transactions',
              'title': 'Alex paid for your transport',
              'body': 'NGN 4,500.00 reaches your wallet after arrival.',
              'data': <String, Object?>{'screen': 'transport', 'transport_payment_id': 3},
              'is_read': false,
              'actor_id': null,
              'created_at': '2026-11-01 10:00:00',
            },
          ],
        };
      }
      return http.Response(jsonEncode(body), 200,
          headers: <String, String>{'content-type': 'application/json'});
    });
    final api = ApiService(client: client, baseUri: Uri.parse('https://api.test/api/'));
    final counts = <int>[];

    await tester.pumpWidget(MaterialApp(
      home: NotificationsScreen(
        token: 't',
        apiService: api,
        onUnreadCountChanged: counts.add,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Alex Rivera'), findsOneWidget);
    expect(find.text('Dinner on Friday?'), findsOneWidget);
    expect(find.text('3 min ago'), findsOneWidget);
    expect(find.text('Alex paid for your transport'), findsOneWidget);
    expect(counts.last, 2);

    NotificationService.instance.pendingTarget.value = null;
    await tester.tap(find.text('Dinner on Friday?'));
    await tester.pumpAndSettle();

    final read = requests.lastWhere(
        (http.Request r) => r.url.queryParameters['action'] == 'read');
    expect(jsonDecode(read.body), <String, dynamic>{'ids': <int>[11]});
    expect(counts.last, 1);
    final route = NotificationService.instance.pendingTarget.value!;
    expect(route.target, NotificationTarget.messages);
    expect(route.conversationId, 5);
    expect(route.notificationId, 11);

    await tester.tap(find.text('Mark all read'));
    await tester.pumpAndSettle();
    final all = requests.lastWhere(
        (http.Request r) => r.url.queryParameters['action'] == 'read');
    expect(jsonDecode(all.body), <String, dynamic>{});
    expect(counts.last, 0);
    NotificationService.instance.pendingTarget.value = null;
  });

  test('wallet privacy and post detail requests', () async {
    final requests = <http.Request>[];
    final client = MockClient((http.Request request) async {
      requests.add(request);
      final action = request.url.queryParameters['action'];
      final data = action == 'privacy'
          ? <String, Object>{'show_wallet_balance': true}
          : <String, Object>{'id': 9, 'body': 'Hi'};
      return http.Response(jsonEncode(<String, Object>{'ok': true, 'data': data}), 200,
          headers: <String, String>{'content-type': 'application/json'});
    });
    final api = ApiService(client: client, baseUri: Uri.parse('https://api.test/api/'));

    expect(await api.setWalletBalanceVisible(token: 't', visible: true), isTrue);
    expect(requests.last.url.queryParameters['action'], 'privacy');
    expect(jsonDecode(requests.last.body), <String, dynamic>{'show_wallet_balance': true});

    final post = await api.postDetail(token: 't', postId: 9);
    expect(requests.last.url.queryParameters, containsPair('id', '9'));
    expect(post['body'], 'Hi');
  });
}
