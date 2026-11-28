import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'api_service.dart';

/// Screens a notification is allowed to open. Anything else in a payload is
/// ignored, so a malformed or unexpected payload can never break navigation.
enum NotificationTarget {
  home,
  dashboard,
  matches,
  messages,
  profile,
  post,
  transport,
  wallet,
  notifications,
}

/// Where a tapped notification should go, with the ids it refers to.
class NotificationRoute {
  const NotificationRoute(
    this.target, {
    this.notificationId,
    this.conversationId,
    this.postId,
    this.transportPaymentId,
  });

  final NotificationTarget target;
  final int? notificationId;
  final int? conversationId;
  final int? postId;
  final int? transportPaymentId;
}

int? _payloadInt(dynamic value) {
  if (value is int) {
    return value > 0 ? value : null;
  }
  final parsed = int.tryParse(value?.toString() ?? '');
  return parsed != null && parsed > 0 ? parsed : null;
}

/// Reads a push / notification-centre payload. Returns null for unknown
/// screens so malformed data never navigates anywhere.
NotificationRoute? notificationRouteFromPayload(Map<String, dynamic> data) {
  final target = notificationTargetFromPayload(data);
  if (target == null) {
    return null;
  }
  return NotificationRoute(
    target,
    notificationId: _payloadInt(data['notification_id']),
    conversationId: _payloadInt(data['conversation_id']),
    postId: _payloadInt(data['post_id']),
    transportPaymentId: _payloadInt(data['transport_payment_id']),
  );
}

NotificationTarget? notificationTargetFromPayload(Map<String, dynamic> data) {
  final screen = data['screen'];
  if (screen is! String) {
    return null;
  }
  for (final target in NotificationTarget.values) {
    if (target.name == screen.trim().toLowerCase()) {
      return target;
    }
  }
  return null;
}

/// Runs in a background isolate when a push arrives while the app is in the
/// background or terminated. Messages with a `notification` block are shown
/// by Android itself, so there is nothing else to do here.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {
    // Firebase not configured; Android still displays notification messages.
  }
}

/// Push (FCM) and local notification handling.
///
/// Firebase is optional at runtime: if the project has not been configured
/// with `google-services.json`, [initialize] logs the problem and every other
/// method becomes a no-op, so the rest of the app keeps working.
class NotificationService {
  NotificationService._();

  static final NotificationService instance = NotificationService._();

  static const String engagementChannelId = 'engagement';
  static const String _engagementChannelName = 'Community activity';
  static const String _engagementChannelDescription =
      'Lets you know when other members are online.';

  /// Messages, likes, comments, payments and account alerts (server sends
  /// these with channel_id "activity").
  static const String activityChannelId = 'activity';
  static const String _activityChannelName = 'Messages and account activity';
  static const String _activityChannelDescription =
      'New messages, interactions with your posts, payments and wallet updates.';

  final FlutterLocalNotificationsPlugin _local =
      FlutterLocalNotificationsPlugin();

  /// The screen a tapped notification asked to open. The authenticated shell
  /// consumes it (sets it back to null) once it has navigated.
  final ValueNotifier<NotificationRoute?> pendingTarget =
      ValueNotifier<NotificationRoute?>(null);

  /// Incremented whenever a push arrives while the app is open, so the
  /// notification badge and centre can refresh immediately.
  final ValueNotifier<int> activitySignal = ValueNotifier<int>(0);

  bool _initialized = false;
  bool _firebaseAvailable = false;
  StreamSubscription<String>? _tokenRefreshSubscription;
  String? _registeredToken;

  bool get isAvailable => _firebaseAvailable;

  Future<void> initialize() async {
    if (_initialized || kIsWeb) {
      return;
    }
    _initialized = true;

    try {
      await _initializeLocalNotifications();
    } catch (error, stack) {
      debugPrint('NotificationService: local notifications unavailable: '
          '$error\n$stack');
    }

    try {
      await Firebase.initializeApp();
      _firebaseAvailable = true;
    } catch (error) {
      debugPrint('NotificationService: Firebase is not configured, push '
          'notifications are disabled ($error). Add '
          'android/app/google-services.json to enable them.');
      return;
    }

    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
    FirebaseMessaging.onMessage.listen(_showForegroundMessage);
    FirebaseMessaging.onMessageOpenedApp.listen(
      (RemoteMessage message) => _handleOpenedData(message.data),
    );

    try {
      final initial = await FirebaseMessaging.instance.getInitialMessage();
      if (initial != null) {
        _handleOpenedData(initial.data);
      }
    } catch (error) {
      debugPrint('NotificationService: getInitialMessage failed: $error');
    }
  }

  Future<void> _initializeLocalNotifications() async {
    await _local.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
      onDidReceiveNotificationResponse: (NotificationResponse response) {
        _handleOpenedPayload(response.payload);
      },
    );

    final android = _local.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(
      const AndroidNotificationChannel(
        engagementChannelId,
        _engagementChannelName,
        description: _engagementChannelDescription,
      ),
    );
    await android?.createNotificationChannel(
      const AndroidNotificationChannel(
        activityChannelId,
        _activityChannelName,
        description: _activityChannelDescription,
        importance: Importance.high,
      ),
    );

    final launch = await _local.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp ?? false) {
      _handleOpenedPayload(launch?.notificationResponse?.payload);
    }
  }

  /// FCM does not display notifications while the app is in the foreground,
  /// so mirror them as local notifications.
  Future<void> _showForegroundMessage(RemoteMessage message) async {
    activitySignal.value++;
    final notification = message.notification;
    if (notification == null) {
      return;
    }
    final isActivity = message.data['channel'] == activityChannelId;
    // One id per server notification, so a re-delivered push replaces the
    // earlier one instead of showing twice.
    final id = int.tryParse('${message.data['notification_id'] ?? ''}') ??
        message.hashCode;
    try {
      await _local.show(
        id: id,
        title: notification.title,
        body: notification.body,
        notificationDetails: NotificationDetails(
          android: isActivity
              ? const AndroidNotificationDetails(
                  activityChannelId,
                  _activityChannelName,
                  channelDescription: _activityChannelDescription,
                  importance: Importance.high,
                  priority: Priority.high,
                  icon: '@mipmap/ic_launcher',
                )
              : const AndroidNotificationDetails(
                  engagementChannelId,
                  _engagementChannelName,
                  channelDescription: _engagementChannelDescription,
                  icon: '@mipmap/ic_launcher',
                ),
        ),
        payload: jsonEncode(message.data),
      );
    } catch (error) {
      debugPrint('NotificationService: could not show notification: $error');
    }
  }

  void _handleOpenedPayload(String? payload) {
    if (payload == null || payload.isEmpty) {
      return;
    }
    try {
      final decoded = jsonDecode(payload);
      if (decoded is Map) {
        _handleOpenedData(Map<String, dynamic>.from(decoded));
      }
    } on FormatException {
      debugPrint('NotificationService: ignoring malformed payload.');
    }
  }

  void _handleOpenedData(Map<String, dynamic> data) {
    final route = notificationRouteFromPayload(data);
    if (route != null) {
      pendingTarget.value = route;
    }
  }

  /// Opens a notification chosen in the in-app notification centre.
  void openFromCentre(Map<String, dynamic> data, int notificationId) {
    _handleOpenedData(<String, dynamic>{
      ...data,
      'notification_id': notificationId,
    });
  }

  /// Asks for notification permission (Android 13+ shows the system prompt)
  /// and registers this device's FCM token for the signed-in user.
  ///
  /// Never throws: a denied permission or a network failure only means this
  /// device will not receive push notifications.
  Future<void> registerForUser({
    required ApiService apiService,
    required String authToken,
  }) async {
    if (!_firebaseAvailable) {
      return;
    }

    try {
      final messaging = FirebaseMessaging.instance;
      final settings = await messaging.requestPermission();
      if (settings.authorizationStatus == AuthorizationStatus.denied) {
        debugPrint('NotificationService: notification permission denied.');
        return;
      }

      final token = await messaging.getToken();
      if (token != null && token.isNotEmpty) {
        await apiService.registerDevice(token: authToken, deviceToken: token);
        _registeredToken = token;
      }

      await _tokenRefreshSubscription?.cancel();
      _tokenRefreshSubscription =
          messaging.onTokenRefresh.listen((String refreshed) async {
        try {
          await apiService.registerDevice(
            token: authToken,
            deviceToken: refreshed,
          );
          _registeredToken = refreshed;
        } on ApiException catch (error) {
          debugPrint('NotificationService: token refresh not saved: $error');
        }
      });
    } on ApiException catch (error) {
      debugPrint('NotificationService: device registration failed: $error');
    } catch (error) {
      debugPrint('NotificationService: push setup failed: $error');
    }
  }

  /// Detaches this device from the account on the server, deletes the local
  /// FCM token and clears shown notifications. Best effort: logout must
  /// complete even when offline.
  Future<void> unregisterForLogout({
    required ApiService apiService,
    required String authToken,
  }) async {
    await _tokenRefreshSubscription?.cancel();
    _tokenRefreshSubscription = null;
    pendingTarget.value = null;

    String? deviceToken = _registeredToken;
    if (_firebaseAvailable && deviceToken == null) {
      try {
        deviceToken = await FirebaseMessaging.instance
            .getToken()
            .timeout(const Duration(seconds: 3));
      } catch (_) {
        deviceToken = null;
      }
    }

    try {
      await apiService.logout(token: authToken, deviceToken: deviceToken);
    } catch (error) {
      debugPrint('NotificationService: server logout failed: $error');
    }

    if (_firebaseAvailable) {
      try {
        // A new token is issued on the next login, so a leftover token can
        // never deliver this account's notifications to the next user.
        await FirebaseMessaging.instance
            .deleteToken()
            .timeout(const Duration(seconds: 5));
      } catch (error) {
        debugPrint('NotificationService: deleteToken failed: $error');
      }
    }
    _registeredToken = null;

    try {
      await _local.cancelAll();
    } catch (_) {
      // Nothing to clear.
    }
  }
}
