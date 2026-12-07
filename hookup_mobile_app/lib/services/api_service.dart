import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, defaultTargetPlatform, kIsWeb;
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../models/location_catalog.dart';
import '../models/paid_media.dart';
import '../models/profile.dart';
import '../models/transport_payment.dart';
import '../models/user.dart';

/// A page of the notification centre.
class NotificationPage {
  const NotificationPage({required this.items, required this.unreadCount});

  final List<Map<String, dynamic>> items;
  final int unreadCount;
}

/// Successful authentication payload returned by `users.php`.
class AuthResult {
  const AuthResult({
    required this.token,
    required this.user,
  });

  final String token;
  final User user;
}

/// User-facing API error that is safe to show in the UI.
class ApiException implements Exception {
  const ApiException(this.message, {this.statusCode});

  /// Shown when the device cannot reach the server at all.
  static const String noInternetMessage =
      'No internet connection. Please check your network and try again.';

  /// Shown when the connection is too slow to answer in time.
  static const String slowConnectionMessage =
      'The connection is taking too long. Please check your network and try again.';

  /// Shown when the reply cannot be used (e.g. a Wi-Fi sign-in page instead
  /// of the API, or a malformed response). Never includes technical details.
  static const String unexpectedResponseMessage =
      "We couldn't load this right now. Please try again.";

  /// Fallback for anything else.
  static const String genericMessage = 'Something went wrong. Please try again.';

  final String message;
  final int? statusCode;

  /// The message only: status codes and URLs are never shown to members.
  @override
  String toString() => message;
}

/// A message that is safe to show for any error: [ApiException] messages as
/// they are, a generic sentence for everything else (never raw exception
/// text, URLs or stack details).
String friendlyErrorMessage(Object? error) {
  if (error is ApiException && error.message.trim().isNotEmpty) {
    return error.message;
  }
  return ApiException.genericMessage;
}

/// Small REST client for the PHP API.
class ApiService {
  ApiService({
    http.Client? client,
    Uri? baseUri,
    this.timeout = const Duration(seconds: 8),
  })  : _client = client ?? http.Client(),
        baseUri = baseUri ?? Uri.parse(defaultBaseUrl);

  static const String androidBaseUrl = 'https://hookup.cobim.org/api/';
  static const String browserBaseUrl = 'http://127.0.0.1/Hookup/api/';

  static String get defaultBaseUrl {
    const configuredBaseUrl = String.fromEnvironment('API_BASE_URL');
    if (configuredBaseUrl.isNotEmpty) {
      return _withTrailingSlash(configuredBaseUrl);
    }

    if (kIsWeb) {
      return browserBaseUrl;
    }

    if (defaultTargetPlatform == TargetPlatform.android) {
      return androidBaseUrl;
    }

    return browserBaseUrl;
  }

  static const Set<String> allowedTableEndpoints = <String>{
    'users.php',
    'profiles.php',
    'profile_media.php',
    'user_verifications.php',
    'interests.php',
    'profile_interests.php',
    'matches.php',
    'conversations.php',
    'conversation_members.php',
    'messages.php',
    'posts.php',
    'post_reactions.php',
    'post_comments.php',
    'wallet_accounts.php',
    'gift_catalog.php',
    'gift_purchases.php',
    'wallet_transactions.php',
    'wallet_topups.php',
    'withdrawal_requests.php',
    'dates.php',
    'reports.php',
    'settings.php',
    'locations.php',
    'transport_payments.php',
    'app_config.php',
  };

  final http.Client _client;
  final Uri baseUri;
  final Duration timeout;

  Future<AuthResult> login({
    required String email,
    required String password,
  }) async {
    final body = <String, dynamic>{
      'action': 'login',
      'email': email.trim(),
      'password': password,
    };

    final json = await _postJson(
      'users.php',
      query: <String, String>{'action': 'login'},
      body: body,
    );

    return _authResultFromJson(json);
  }

  Future<AuthResult> register({
    required String email,
    required String password,
    required String displayName,
    required String username,
    required int age,
    required String city,
    required String bio,
    String gender = 'female',
    String lookingFor = 'everyone',
    String? avatarUrl,
  }) async {
    final body = <String, dynamic>{
      'action': 'register',
      'email': email.trim(),
      'password': password,
      'display_name': displayName.trim(),
      'username': username.trim(),
      'age': age,
      'city': city.trim(),
      'gender': gender,
      'looking_for': lookingFor,
      'bio': bio.trim(),
      if (avatarUrl != null && avatarUrl.trim().isNotEmpty)
        'avatar_url': avatarUrl.trim(),
    };

    final json = await _postJson(
      'users.php',
      query: <String, String>{'action': 'register'},
      body: body,
    );

    return _authResultFromJson(json);
  }

  Future<void> requestPasswordReset({
    required String email,
  }) async {
    await _postJson(
      'users.php',
      query: <String, String>{'action': 'forgot_password'},
      body: <String, dynamic>{
        'action': 'forgot_password',
        'email': email.trim(),
      },
    );
  }

  /// Fetches the current authenticated user using the bearer token issued by
  /// `users.php?action=login` or `users.php?action=register`.
  Future<User> me(String token) async {
    final json = await _getJson(
      'users.php',
      query: <String, String>{'action': 'me'},
      token: token,
    );

    final userJson = json['user'];
    if (userJson is! Map) {
      throw const ApiException(ApiException.unexpectedResponseMessage);
    }

    return User.fromJson(Map<String, dynamic>.from(userJson));
  }

  Future<List<Profile>> discoveryProfiles({
    String? gender,
    String? city,
  }) async {
    final rows = await fetchRawArray(
      'profiles.php',
      query: <String, String?>{
        'action': 'discovery',
        if (gender != null && gender != 'everyone') 'gender': gender,
        if (city != null && city.isNotEmpty) 'city': city,
      },
    );

    final profiles = rows.map(Profile.fromJson);
    return profiles.where((Profile profile) {
      final matchesGender = gender == null ||
          gender == 'everyone' ||
          profile.gender.toLowerCase() == gender.toLowerCase();
      final matchesCity = city == null ||
          city.isEmpty ||
          profile.city.toLowerCase().contains(city.toLowerCase());
      return matchesGender && matchesCity;
    }).toList(growable: false);
  }

  Future<List<Map<String, dynamic>>> feedPosts(
    String token, {
    int limit = 10,
    int offset = 0,
  }) {
    return fetchRawArray(
      'posts.php',
      query: <String, String?>{
        'action': 'feed',
        'limit': limit.toString(),
        'offset': offset.toString(),
      },
      token: token,
    );
  }

  Future<List<Map<String, dynamic>>> publicProfileMedia({
    required String token,
    required int userId,
  }) {
    return fetchRawArray(
      'profile_media.php',
      query: <String, String?>{
        'action': 'public',
        'user_id': userId.toString(),
      },
      token: token,
    );
  }

  Future<Map<String, dynamic>> walletSummary({
    required String token,
    required int userId,
  }) async {
    final json = await _getJson(
      'wallet_accounts.php',
      query: <String, String?>{
        'action': 'summary',
        'user_id': userId.toString(),
      },
      token: token,
    );
    final data = json['data'];
    if (data is Map<String, dynamic>) {
      return data;
    }
    if (data is Map) {
      return Map<String, dynamic>.from(data);
    }
    return const <String, dynamic>{};
  }

  Future<Map<String, dynamic>> myWallet(String token) async {
    final json = await _getJson(
      'wallet_accounts.php',
      query: const <String, String?>{'action': 'mine'},
      token: token,
    );
    final data = json['data'];
    if (data is Map<String, dynamic>) {
      return data;
    }
    if (data is Map) {
      return Map<String, dynamic>.from(data);
    }
    return const <String, dynamic>{};
  }

  /// [audience] null posts to the whole community; otherwise the post is only
  /// shown to members whose location matches.
  Future<Map<String, dynamic>> createPost({
    required String token,
    required String content,
    Uint8List? imageBytes,
    String? imageFilename,
    String? imageMimeType,
    LocationSelection? audience,
  }) {
    final audienceFields = _audienceFields(audience);
    if (imageBytes != null && imageBytes.isNotEmpty) {
      return _postMultipart(
        'posts.php',
        query: const <String, String?>{'action': 'create'},
        token: token,
        fields: <String, String>{
          'body': content.trim(),
          'content': content.trim(),
          'visibility': 'public',
          ...audienceFields,
        },
        fileField: 'post_media',
        fileBytes: imageBytes,
        filename: imageFilename ?? 'post-image.jpg',
        mimeType: imageMimeType ?? 'application/octet-stream',
      );
    }

    return _postJson(
      'posts.php',
      query: const <String, String?>{'action': 'create'},
      token: token,
      body: <String, dynamic>{
        'content': content.trim(),
        'body': content.trim(),
        'visibility': 'public',
        ...audienceFields,
      },
    );
  }

  Map<String, String> _audienceFields(LocationSelection? audience) {
    if (audience == null) {
      return const <String, String>{'audience': 'general'};
    }
    return <String, String>{
      'audience': 'location',
      'target_country_code': audience.countryCode,
      if (audience.region != null) 'target_region': audience.region!,
      if (audience.locality != null) 'target_locality': audience.locality!,
    };
  }

  Future<Map<String, dynamic>> changePostAudience({
    required String token,
    required int postId,
    LocationSelection? audience,
  }) async {
    final json = await _postJson(
      'posts.php',
      query: <String, String?>{'action': 'audience', 'id': postId.toString()},
      token: token,
      body: _audienceFields(audience),
    );
    return _dataObject(json);
  }

  /// Public settings from server environment variables (download link,
  /// transport commission, limits).
  Future<Map<String, dynamic>> appConfig() async {
    return _dataObject(await _getJson('app_config.php'));
  }

  Future<LocationCatalog> locationCatalog() async {
    final json = await _getJson('locations.php');
    return LocationCatalog.fromJson(_dataObject(json));
  }

  Future<LocationSelection?> myLocation(String token) async {
    final json = await _getJson(
      'locations.php',
      query: const <String, String?>{'action': 'mine'},
      token: token,
    );
    return LocationSelection.fromRow(_dataObject(json));
  }

  Future<LocationSelection?> saveMyLocation({
    required String token,
    required LocationSelection? location,
  }) async {
    final json = await _postJson(
      'locations.php',
      query: const <String, String?>{'action': 'mine'},
      token: token,
      body: <String, dynamic>{
        'country_code': location?.countryCode ?? '',
        'region': location?.region,
        'locality': location?.locality,
      },
    );
    return LocationSelection.fromRow(_dataObject(json));
  }

  Future<TransportQuote> transportQuote({
    required String token,
    required double amount,
  }) async {
    final json = await _getJson(
      'transport_payments.php',
      query: <String, String?>{'action': 'quote', 'amount': amount.toString()},
      token: token,
    );
    return TransportQuote.fromJson(_dataObject(json));
  }

  /// [fundingSource] 'wallet' takes the fare from the available balance and
  /// holds it at once (send an [idempotencyKey] so a retry cannot pay twice);
  /// 'paystack' returns a card checkout URL.
  Future<TransportPayment> initiateTransportPayment({
    required String token,
    required int recipientId,
    required double amount,
    int? conversationId,
    String fundingSource = 'paystack',
    String? idempotencyKey,
  }) async {
    final json = await _postJson(
      'transport_payments.php',
      query: const <String, String?>{'action': 'initiate'},
      token: token,
      body: <String, dynamic>{
        'recipient_id': recipientId,
        'amount': amount,
        if (conversationId != null) 'conversation_id': conversationId,
        if (fundingSource == 'wallet') 'funding_source': 'wallet',
        if (idempotencyKey != null) 'idempotency_key': idempotencyKey,
      },
    );
    return TransportPayment.fromJson(_dataObject(json));
  }

  Future<List<TransportPayment>> myTransportPayments(String token) async {
    final decoded = await _getDecoded(
      'transport_payments.php',
      query: const <String, String?>{'action': 'mine'},
      token: token,
    );
    final rows = _extractRows(decoded);
    if (rows is! List) {
      return const <TransportPayment>[];
    }
    return rows
        .whereType<Map>()
        .map((Map row) =>
            TransportPayment.fromJson(Map<String, dynamic>.from(row)))
        .toList(growable: false);
  }

  /// [action] is one of verify, confirm_arrival, dispute, cancel, accept,
  /// reverse.
  Future<TransportPayment> transportPaymentAction({
    required String token,
    required String action,
    required int paymentId,
    Map<String, dynamic> extra = const <String, dynamic>{},
  }) async {
    final json = await _postJson(
      'transport_payments.php',
      query: <String, String?>{'action': action},
      token: token,
      body: <String, dynamic>{'id': paymentId, ...extra},
    );
    return TransportPayment.fromJson(_dataObject(json));
  }

  /// Notification centre page, newest first. Pass [beforeId] for older items.
  Future<NotificationPage> notifications(
    String token, {
    int limit = 30,
    int? beforeId,
  }) async {
    final json = await _getJson(
      'notifications.php',
      query: <String, String?>{
        'action': 'list',
        'limit': limit.toString(),
        if (beforeId != null) 'before_id': beforeId.toString(),
      },
      token: token,
    );
    final rows = json['data'];
    return NotificationPage(
      items: rows is List
          ? rows
              .whereType<Map>()
              .map((Map row) => Map<String, dynamic>.from(row))
              .toList(growable: false)
          : const <Map<String, dynamic>>[],
      unreadCount: int.tryParse('${json['unread_count'] ?? 0}') ?? 0,
    );
  }

  Future<int> unreadNotificationCount(String token) async {
    final json = await _getJson(
      'notifications.php',
      query: const <String, String?>{'action': 'unread_count'},
      token: token,
    );
    return int.tryParse('${json['unread_count'] ?? 0}') ?? 0;
  }

  /// Marks [ids] read, or everything when [ids] is empty. Returns the new
  /// unread count.
  Future<int> markNotificationsRead({
    required String token,
    List<int> ids = const <int>[],
  }) async {
    final json = await _postJson(
      'notifications.php',
      query: const <String, String?>{'action': 'read'},
      token: token,
      body: <String, dynamic>{if (ids.isNotEmpty) 'ids': ids},
    );
    return int.tryParse('${json['unread_count'] ?? 0}') ?? 0;
  }

  /// Push preferences: messages, social, transactions, engagement.
  Future<Map<String, bool>> notificationPreferences(String token) async {
    final json = await _getJson(
      'notifications.php',
      query: const <String, String?>{'action': 'preferences'},
      token: token,
    );
    return _boolMap(_dataObject(json));
  }

  Future<Map<String, bool>> setNotificationPreference({
    required String token,
    required String key,
    required bool enabled,
  }) async {
    final json = await _postJson(
      'notifications.php',
      query: const <String, String?>{'action': 'preferences'},
      token: token,
      body: <String, dynamic>{key: enabled},
    );
    return _boolMap(_dataObject(json));
  }

  Map<String, bool> _boolMap(Map<String, dynamic> data) => <String, bool>{
        for (final entry in data.entries) entry.key: entry.value == true,
      };

  /// One post (same shape as feed rows); 404 when the viewer may not see it.
  Future<Map<String, dynamic>> postDetail({
    required String token,
    required int postId,
  }) async {
    final json = await _getJson(
      'posts.php',
      query: <String, String?>{'action': 'show', 'id': postId.toString()},
      token: token,
    );
    return _dataObject(json);
  }

  /// Balances, unreleased funds, totals and history (same data as the website
  /// wallet page).
  Future<Map<String, dynamic>> walletOverview(String token) async {
    final json = await _getJson(
      'wallet_accounts.php',
      query: const <String, String?>{'action': 'overview'},
      token: token,
    );
    return _dataObject(json);
  }

  /// [idempotencyKey] must be the same for retries of one request, so a
  /// double tap or a retried network call never creates two withdrawals.
  Future<Map<String, dynamic>> requestWithdrawal({
    required String token,
    required double amount,
    required String payoutMethod,
    required String payoutDetails,
    required String idempotencyKey,
  }) {
    return _postJson(
      'withdrawal_requests.php',
      query: const <String, String?>{'action': 'request'},
      token: token,
      body: <String, dynamic>{
        'amount': amount,
        'payout_method': payoutMethod,
        'payout_details': payoutDetails,
        'idempotency_key': idempotencyKey,
      },
    );
  }

  Future<void> convertGifts({required String token, required double amount}) async {
    await _postJson(
      'wallet_accounts.php',
      query: const <String, String?>{'action': 'convert_gifts'},
      token: token,
      body: <String, dynamic>{'amount': amount},
    );
  }

  /// Asks the server to re-check a top-up with Paystack.
  Future<Map<String, dynamic>> verifyTopup({
    required String token,
    required String reference,
  }) async {
    final json = await _postJson(
      'wallet_topups.php',
      query: const <String, String?>{'action': 'verify'},
      token: token,
      body: <String, dynamic>{'reference': reference},
    );
    return _dataObject(json);
  }

  Future<bool> setWalletBalanceVisible({
    required String token,
    required bool visible,
  }) async {
    final json = await _postJson(
      'wallet_accounts.php',
      query: const <String, String?>{'action': 'privacy'},
      token: token,
      body: <String, dynamic>{'show_wallet_balance': visible},
    );
    return _dataObject(json)['show_wallet_balance'] == true;
  }

  Map<String, dynamic> _dataObject(Map<String, dynamic> json) {
    final data = json['data'];
    if (data is Map<String, dynamic>) {
      return data;
    }
    if (data is Map) {
      return Map<String, dynamic>.from(data);
    }
    return const <String, dynamic>{};
  }

  Future<List<Map<String, dynamic>>> postComments({
    required String token,
    required int postId,
  }) {
    return fetchRawArray(
      'post_comments.php',
      query: <String, String?>{
        'action': 'for_post',
        'post_id': postId.toString(),
      },
      token: token,
    );
  }

  Future<Map<String, dynamic>> createComment({
    required String token,
    required int postId,
    required String body,
  }) {
    return _postJson(
      'post_comments.php',
      token: token,
      body: <String, dynamic>{
        'post_id': postId,
        'body': body.trim(),
      },
    );
  }

  Future<Map<String, dynamic>> likePost({
    required String token,
    required int postId,
  }) {
    return _postJson(
      'post_reactions.php',
      query: <String, String?>{'post_id': postId.toString()},
      token: token,
      body: <String, dynamic>{'post_id': postId},
    );
  }

  Future<List<Map<String, dynamic>>> myMatches(String token) {
    return fetchRawArray(
      'matches.php',
      query: const <String, String?>{'action': 'mine'},
      token: token,
    );
  }

  Future<Map<String, dynamic>> matchUser({
    required String token,
    required int userId,
  }) {
    return _postJson(
      'matches.php',
      query: const <String, String?>{'action': 'match'},
      token: token,
      body: <String, dynamic>{
        'target_user_id': userId,
        'matched_user_id': userId,
        'user_id': userId,
      },
    );
  }

  Future<List<Map<String, dynamic>>> myConversations(String token) {
    return fetchRawArray(
      'conversations.php',
      query: const <String, String?>{'action': 'mine'},
      token: token,
    );
  }

  /// Returns the id of the one-to-one conversation with [userId], creating it
  /// if this is the first message between the two members.
  Future<int> startDirectConversation({
    required String token,
    required int userId,
  }) async {
    final json = await _postJson(
      'conversations.php',
      query: const <String, String?>{'action': 'direct'},
      token: token,
      body: <String, dynamic>{'user_id': userId},
    );
    final raw = json['conversation_id'];
    final id = raw is num ? raw.toInt() : int.tryParse(raw?.toString() ?? '');
    if (id == null || id <= 0) {
      throw const ApiException('Could not open the conversation.');
    }
    return id;
  }

  Future<List<Map<String, dynamic>>> conversationMembers({
    required String token,
    required int conversationId,
  }) {
    return fetchRawArray(
      'conversation_members.php',
      query: <String, String?>{'conversation_id': conversationId.toString()},
      token: token,
    );
  }

  Future<List<Map<String, dynamic>>> giftCatalog(String token) {
    return fetchRawArray(
      'gift_catalog.php',
      query: const <String, String?>{'active': '1'},
      token: token,
    );
  }

  Future<Map<String, dynamic>> sendGift({
    required String token,
    required int conversationId,
    required int giftId,
    required int recipientId,
  }) {
    return _postJson(
      'gift_purchases.php',
      query: const <String, String?>{'action': 'send'},
      token: token,
      body: <String, dynamic>{
        'conversation_id': conversationId,
        'gift_id': giftId,
        'recipient_id': recipientId,
      },
    );
  }

  Future<Map<String, dynamic>> fundWallet({
    required String token,
    required double amount,
  }) async {
    final json = await _postJson(
      'wallet_topups.php',
      query: const <String, String?>{'action': 'fund'},
      token: token,
      body: <String, dynamic>{'amount': amount},
    );
    final data = json['data'];
    if (data is Map<String, dynamic>) {
      return data;
    }
    if (data is Map) {
      return Map<String, dynamic>.from(data);
    }
    return json;
  }

  Future<List<Map<String, dynamic>>> conversationMessages({
    required String token,
    required int conversationId,
  }) {
    return fetchRawArray(
      'messages.php',
      query: <String, String?>{
        'action': 'conversation',
        'conversation_id': conversationId.toString(),
      },
      token: token,
    );
  }

  Future<Map<String, dynamic>> sendMessage({
    required String token,
    required int conversationId,
    required String message,
  }) {
    return _postJson(
      'messages.php',
      token: token,
      body: <String, dynamic>{
        'conversation_id': conversationId,
        'body': message.trim(),
        'message': message.trim(),
        'content': message.trim(),
      },
    );
  }

  Future<Map<String, dynamic>> updateProfile({
    required String token,
    required int userId,
    required Map<String, dynamic> values,
  }) {
    return _patchJson(
      'profiles.php',
      query: <String, String?>{'id': userId.toString()},
      token: token,
      body: values,
    );
  }

  /// Shares an image or video on the member's profile (the website's profile
  /// media upload). [visibility] is 'public' or 'private'.
  Future<Map<String, dynamic>> uploadProfileMedia({
    required String token,
    required Uint8List bytes,
    required String filename,
    required String mimeType,
    String caption = '',
    String visibility = 'public',
  }) async {
    final json = await _postMultipart(
      'profile_media.php',
      query: const <String, String?>{'action': 'upload'},
      token: token,
      fields: <String, String>{'caption': caption.trim(), 'visibility': visibility},
      fileField: 'media_file',
      fileBytes: bytes,
      filename: filename,
      mimeType: mimeType,
    );
    return _dataObject(json);
  }

  /// The signed-in member's own uploads (public and private), newest first.
  /// The generic profile_media endpoint only returns the caller's rows.
  Future<List<Map<String, dynamic>>> myProfileMedia({
    required String token,
    int limit = 20,
    int offset = 0,
  }) {
    return fetchRawArray(
      'profile_media.php',
      query: <String, String?>{'limit': limit.toString(), 'offset': offset.toString()},
      token: token,
    );
  }

  /// Changes the caption and/or visibility of one of your uploads.
  Future<Map<String, dynamic>> updateProfileMedia({
    required String token,
    required int id,
    required String caption,
    required String visibility,
  }) async {
    final json = await _patchJson(
      'profile_media.php',
      query: <String, String?>{'id': id.toString()},
      token: token,
      body: <String, dynamic>{'caption': caption.trim(), 'visibility': visibility},
    );
    return _dataObject(json);
  }

  /// Deletes one of your uploads (owner only, enforced by the server).
  /// Returns how many buyers of a paid upload were refunded because their
  /// access had not expired yet.
  Future<int> deleteProfileMedia({required String token, required int id}) async {
    final uri = _buildUri(
      _ensureEndpoint('profile_media.php'),
      _queryWithToken(<String, String?>{'id': id.toString()}, token),
    );
    final response = await _send(() => _client.delete(uri, headers: _headers(token)));
    final json = _asObject(_decodeJson(response));
    return int.tryParse('${json['refunded_purchases'] ?? 0}') ?? 0;
  }

  // --- Profile verification (same form and rules as the website) ---------

  /// The member's own verification, or null when never submitted.
  Future<VerificationInfo?> myVerification(String token) async {
    final json = await _getJson(
      'user_verifications.php',
      query: const <String, String?>{'action': 'mine'},
      token: token,
    );
    final data = json['data'];
    return data is Map ? VerificationInfo.fromJson(Map<String, dynamic>.from(data)) : null;
  }

  /// Submits (or resubmits) phone, address, 11-digit NIN and the NIN
  /// document for admin review.
  Future<VerificationInfo> submitVerification({
    required String token,
    required String phoneNumber,
    required String addressLine,
    required String city,
    required String state,
    required String ninNumber,
    required Uint8List documentBytes,
    required String documentName,
    required String documentMimeType,
  }) async {
    final json = await _postMultipart(
      'user_verifications.php',
      query: const <String, String?>{'action': 'submit'},
      token: token,
      fields: <String, String>{
        'phone_number': phoneNumber.trim(),
        'address_line': addressLine.trim(),
        'city': city.trim(),
        'state': state.trim(),
        'nin_number': ninNumber.trim(),
      },
      fileField: 'nin_document',
      fileBytes: documentBytes,
      filename: documentName,
      mimeType: documentMimeType,
    );
    return VerificationInfo.fromJson(_dataObject(json));
  }

  // --- Paid private uploads ---------------------------------------------

  /// Whether the member can sell: verification, warning accepted, fee.
  Future<SellerStatus> sellerStatus(String token) async {
    final json = await _getJson(
      'profile_media.php',
      query: const <String, String?>{'action': 'seller_status'},
      token: token,
    );
    return SellerStatus.fromJson(_dataObject(json));
  }

  /// Records that the member accepted the content ownership warning.
  Future<SellerStatus> acknowledgePaidMediaTerms({
    required String token,
    required String termsVersion,
  }) async {
    final json = await _postJson(
      'profile_media.php',
      query: const <String, String?>{'action': 'acknowledge_terms'},
      token: token,
      body: <String, dynamic>{'accept': true, 'terms_version': termsVersion},
    );
    return SellerStatus.fromJson(_dataObject(json));
  }

  /// Puts a price on one of your private uploads; null stops selling it.
  Future<Map<String, dynamic>> setMediaPrice({
    required String token,
    required int id,
    required double? price,
  }) async {
    final json = await _postJson(
      'profile_media.php',
      query: <String, String?>{'action': 'set_price', 'id': id.toString()},
      token: token,
      body: <String, dynamic>{'price': price},
    );
    return _dataObject(json);
  }

  /// [userId]'s uploads the member can unlock (or already unlocked).
  Future<List<PaidMediaItem>> mediaForSale({
    required String token,
    required int userId,
  }) async {
    final rows = await fetchRawArray(
      'profile_media.php',
      query: <String, String?>{'action': 'for_sale', 'user_id': userId.toString()},
      token: token,
    );
    return rows.map(PaidMediaItem.fromJson).toList(growable: false);
  }

  /// Buys 30 days of access from the wallet. [idempotencyKey] makes a
  /// repeated tap return the first purchase instead of charging twice.
  Future<MediaPurchase> purchaseMedia({
    required String token,
    required int id,
    required double expectedPrice,
    required String idempotencyKey,
  }) async {
    final json = await _postJson(
      'profile_media.php',
      query: <String, String?>{'action': 'purchase', 'id': id.toString()},
      token: token,
      body: <String, dynamic>{
        'expected_price': expectedPrice,
        'idempotency_key': idempotencyKey,
      },
    );
    return MediaPurchase.fromJson(_dataObject(json));
  }

  /// A short-lived URL, signed for this member, to view an upload they may
  /// see. The server checks access and expiry again on every request.
  Future<MediaAccess> mediaAccess({required String token, required int id}) async {
    final json = await _getJson(
      'profile_media.php',
      query: <String, String?>{'action': 'access', 'id': id.toString()},
      token: token,
    );
    final access = MediaAccess.fromJson(_dataObject(json));
    if (access.url.isEmpty) {
      throw const ApiException(ApiException.unexpectedResponseMessage);
    }
    return MediaAccess(
      url: resolveMediaUrl(access.url),
      expiresAt: access.expiresAt,
      accessUntil: access.accessUntil,
    );
  }

  /// A short-lived download link for an upload the member bought and can
  /// still access. The server refuses everyone else (owners included).
  Future<String> mediaDownloadUrl({required String token, required int id}) async {
    final json = await _getJson(
      'profile_media.php',
      query: <String, String?>{'action': 'download', 'id': id.toString()},
      token: token,
    );
    final url = '${_dataObject(json)['url'] ?? ''}';
    if (url.isEmpty) {
      throw const ApiException(ApiException.unexpectedResponseMessage);
    }
    return resolveMediaUrl(url);
  }

  /// Report reasons offered by the server.
  Future<List<Map<String, dynamic>>> mediaReportCategories(String token) {
    return fetchRawArray(
      'profile_media.php',
      query: const <String, String?>{'action': 'report_categories'},
      token: token,
    );
  }

  /// Reports an upload to the moderators. Returns true when it is now hidden
  /// pending review.
  Future<bool> reportMedia({
    required String token,
    required int id,
    required String category,
    String reason = '',
  }) async {
    final json = await _postJson(
      'profile_media.php',
      query: <String, String?>{'action': 'report', 'id': id.toString()},
      token: token,
      body: <String, dynamic>{'category': category, 'reason': reason.trim()},
    );
    return _dataObject(json)['under_review'] == true;
  }

  /// Public videos shared in the last 24 hours, newest first. Pass the
  /// smallest id seen as [beforeId] for the next page.
  Future<List<Map<String, dynamic>>> recentVideos({
    required String token,
    int limit = 10,
    int? beforeId,
  }) {
    return fetchRawArray(
      'profile_media.php',
      query: <String, String?>{
        'action': 'recent_videos',
        'limit': limit.toString(),
        if (beforeId != null) 'before_id': beforeId.toString(),
      },
      token: token,
    );
  }

  /// One page of discovery profiles. Keep [seed] the same while paging so the
  /// shuffled order does not change between pages.
  Future<List<Profile>> discoveryProfilesPage({
    required int limit,
    required int offset,
    required int seed,
    String? city,
  }) async {
    final rows = await fetchRawArray(
      'profiles.php',
      query: <String, String?>{
        'action': 'discovery',
        'limit': limit.toString(),
        'offset': offset.toString(),
        'seed': seed.toString(),
        if (city != null && city.isNotEmpty) 'city': city,
      },
    );
    return rows.map(Profile.fromJson).toList(growable: false);
  }

  /// One page of the member's matches (same-city matches first when [city]
  /// is given).
  Future<List<Map<String, dynamic>>> myMatchesPage(
    String token, {
    required int limit,
    required int offset,
    String? city,
  }) {
    return fetchRawArray(
      'matches.php',
      query: <String, String?>{
        'action': 'mine',
        'limit': limit.toString(),
        'offset': offset.toString(),
        if (city != null && city.isNotEmpty) 'city': city,
      },
      token: token,
    );
  }

  /// User ids of everyone the member is already matched with (every match,
  /// not one page), used to keep them out of "People to match with".
  Future<Set<int>> matchedUserIds(String token) async {
    final rows = await fetchRawArray(
      'matches.php',
      query: const <String, String?>{'action': 'mine'},
      token: token,
    );
    return <int>{
      for (final row in rows)
        if (int.tryParse('${row['user_id'] ?? ''}') case final int id) id,
    };
  }

  /// The full public profile of member [userId] (`profiles.php?user_id=`).
  ///
  /// [fallback] is the row the member was tapped from (a post, comment or
  /// message). Its presence and verification fields are kept, and it is
  /// used on its own if the profile row has no extra details.
  Future<Profile> memberProfile({
    required String token,
    required int userId,
    Map<String, dynamic> fallback = const <String, dynamic>{},
  }) async {
    final rows = await fetchRawArray(
      'profiles.php',
      query: <String, String?>{'user_id': userId.toString(), 'limit': '1'},
      token: token,
    );
    final merged = <String, dynamic>{...fallback};
    if (rows.isNotEmpty) {
      rows.first.forEach((String key, dynamic value) {
        if (value != null && '$value'.isNotEmpty) {
          merged[key] = value;
        }
      });
    } else if (fallback.isEmpty) {
      throw const ApiException('This profile is no longer available.', statusCode: 404);
    }
    merged['user_id'] = userId;
    return Profile.fromJson(merged);
  }

  /// True when another member already uses [username] (the website rejects
  /// duplicates; the generic profile update would fail on the unique key).
  Future<bool> usernameTaken({
    required String token,
    required String username,
    required int exceptUserId,
  }) async {
    final rows = await fetchRawArray(
      'profiles.php',
      query: <String, String?>{'username': username, 'limit': '5'},
      token: token,
    );
    return rows.any((Map<String, dynamic> row) =>
        int.tryParse('${row['user_id'] ?? ''}') != exceptUserId);
  }

  /// All interests members can pick (`interests.php`), as {id, name}.
  Future<List<Map<String, dynamic>>> interestCatalog() {
    return fetchRawArray('interests.php', query: const <String, String?>{'limit': '100'});
  }

  /// Names of the signed-in member's interests.
  Future<List<String>> myInterestNames(String token) async {
    final decoded = await _getDecoded('profile_interests.php', token: token);
    final rows = _extractRows(decoded);
    if (rows is! List) {
      return const <String>[];
    }
    return rows.map((dynamic name) => name.toString()).toList(growable: false);
  }

  Future<void> addInterest({required String token, required int interestId}) async {
    await _postJson(
      'profile_interests.php',
      token: token,
      body: <String, dynamic>{'interest_id': interestId},
    );
  }

  Future<void> removeInterest({required String token, required int interestId}) async {
    final uri = _buildUri(
      _ensureEndpoint('profile_interests.php'),
      _queryWithToken(<String, String?>{'interest_id': interestId.toString()}, token),
    );
    final response = await _send(() => _client.delete(uri, headers: _headers(token)));
    _asObject(_decodeJson(response));
  }

  String _ensureEndpoint(String endpointFile) {
    _ensureAllowedEndpoint(endpointFile);
    return endpointFile;
  }

  /// Uploads a new profile photo for the signed-in member and returns the
  /// updated profile. The server checks the image type and size.
  Future<Profile> uploadAvatar({
    required String token,
    required Uint8List bytes,
    required String filename,
    required String mimeType,
  }) async {
    final json = await _postMultipart(
      'profiles.php',
      query: const <String, String?>{'action': 'avatar'},
      token: token,
      fields: const <String, String>{},
      fileField: 'avatar_file',
      fileBytes: bytes,
      filename: filename,
      mimeType: mimeType,
    );
    final data = json['data'];
    if (data is Map) {
      return Profile.fromJson(Map<String, dynamic>.from(data));
    }
    throw const ApiException(ApiException.unexpectedResponseMessage);
  }

  Future<Profile?> myProfile(String token) async {
    final json = await _getJson(
      'profiles.php',
      query: const <String, String?>{'action': 'me'},
      token: token,
    );

    final profileJson = json['data'];
    if (profileJson == null) {
      return null;
    }
    if (profileJson is Map<String, dynamic>) {
      return Profile.fromJson(profileJson);
    }
    if (profileJson is Map) {
      return Profile.fromJson(Map<String, dynamic>.from(profileJson));
    }

    throw const ApiException(ApiException.unexpectedResponseMessage);
  }

  /// Registers this device's FCM token for the signed-in user.
  Future<void> registerDevice({
    required String token,
    required String deviceToken,
    String platform = 'android',
  }) async {
    await _postJson(
      'users.php',
      query: const <String, String?>{'action': 'register_device'},
      token: token,
      body: <String, dynamic>{'token': deviceToken, 'platform': platform},
    );
  }

  /// Server-side part of logout: detaches this device's push token from the
  /// account so the signed-out device stops receiving its notifications.
  Future<void> logout({
    required String token,
    String? deviceToken,
  }) async {
    await _postJson(
      'users.php',
      query: const <String, String?>{'action': 'logout'},
      token: token,
      body: <String, dynamic>{
        if (deviceToken != null && deviceToken.isNotEmpty)
          'device_token': deviceToken,
      },
    );
  }

  Future<bool> engagementNotificationsEnabled(String token) async {
    final json = await _getJson(
      'users.php',
      query: const <String, String?>{'action': 'notification_preferences'},
      token: token,
    );
    return _readEngagementPreference(json);
  }

  Future<bool> setEngagementNotificationsEnabled({
    required String token,
    required bool enabled,
  }) async {
    final json = await _postJson(
      'users.php',
      query: const <String, String?>{'action': 'notification_preferences'},
      token: token,
      body: <String, dynamic>{'engagement_notifications_enabled': enabled},
    );
    return _readEngagementPreference(json);
  }

  bool _readEngagementPreference(Map<String, dynamic> json) {
    final data = json['data'];
    if (data is Map) {
      final value = data['engagement_notifications_enabled'];
      return value == true || value == 1 || value == '1';
    }
    throw const ApiException(ApiException.unexpectedResponseMessage);
  }

  /// Root of the website that serves the API, e.g. `https://host/` for
  /// `https://host/api/` or `http://127.0.0.1/Hookup/` for
  /// `http://127.0.0.1/Hookup/api/`. Uploaded files live under it.
  Uri get siteBaseUri => baseUri.resolve('../');

  static const Set<String> _localHosts = <String>{
    'localhost',
    '127.0.0.1',
    '10.0.2.2',
    '::1',
  };

  /// Builds a loadable URL for an image reference returned by the API.
  ///
  /// Handles relative upload paths (`assets/uploads/...`), absolute URLs that
  /// were stored with a development host (`http://localhost/Hookup/...`), and
  /// leaves external URLs untouched. Returns an empty string for values that
  /// cannot be loaded so callers show their fallback instead of throwing.
  String resolveMediaUrl(String rawUrl) {
    final value = rawUrl.trim();
    if (value.isEmpty) {
      return '';
    }

    final parsed = Uri.tryParse(value);
    if (parsed == null) {
      return '';
    }

    if (!parsed.hasScheme) {
      final relative = _uploadRelativePath(value) ??
          (value.startsWith('/') ? value.substring(1) : value);
      return siteBaseUri.resolve(relative).toString();
    }

    if (parsed.scheme != 'http' && parsed.scheme != 'https') {
      return '';
    }

    if (!_localHosts.contains(parsed.host) || parsed.host == baseUri.host) {
      return value;
    }

    // A development host was stored in the database. Rebase our own uploads
    // onto the site that serves the API. Keeping the original path would keep
    // the local folder prefix (e.g. `/Hookup/`) that production does not have.
    final uploadPath = _uploadRelativePath(parsed.path);
    if (uploadPath != null) {
      return siteBaseUri
          .resolve(uploadPath)
          .replace(query: parsed.hasQuery ? parsed.query : null)
          .toString();
    }

    return parsed
        .replace(
          scheme: baseUri.scheme,
          host: baseUri.host,
          port: baseUri.hasPort ? baseUri.port : null,
        )
        .toString();
  }

  static String? _uploadRelativePath(String path) {
    const marker = 'assets/uploads/';
    final index = path.indexOf(marker);
    if (index < 0) {
      return null;
    }
    final relative = path.substring(index);
    final queryIndex = relative.indexOf('?');
    return queryIndex < 0 ? relative : relative.substring(0, queryIndex);
  }

  /// Fetches raw rows from any known table endpoint without requiring a model.
  ///
  /// This accepts both bare JSON arrays and common wrapped response shapes such
  /// as `{ "data": [...] }`, `{ "items": [...] }`, or `{ "records": [...] }`.
  Future<List<Map<String, dynamic>>> fetchRawArray(
    String endpointFile, {
    Map<String, String?> query = const <String, String?>{},
    String? token,
  }) async {
    _ensureAllowedEndpoint(endpointFile);

    final decoded = await _getDecoded(endpointFile, query: query, token: token);
    final dynamic rows = _extractRows(decoded);

    if (rows is! List) {
      throw const ApiException(ApiException.unexpectedResponseMessage);
    }

    return rows.map<Map<String, dynamic>>((dynamic item) {
      if (item is Map<String, dynamic>) {
        return item;
      }
      if (item is Map) {
        return Map<String, dynamic>.from(item);
      }
      throw const ApiException(ApiException.unexpectedResponseMessage);
    }).toList(growable: false);
  }

  Future<Map<String, dynamic>> _getJson(
    String endpointFile, {
    Map<String, String?> query = const <String, String?>{},
    String? token,
  }) async {
    final decoded = await _getDecoded(endpointFile, query: query, token: token);
    return _asObject(decoded);
  }

  Future<dynamic> _getDecoded(
    String endpointFile, {
    Map<String, String?> query = const <String, String?>{},
    String? token,
  }) async {
    final uri = _buildUri(endpointFile, _queryWithToken(query, token));
    final response = await _send(
      () => _client.get(
        uri,
        headers: _headers(token),
      ),
    );
    return _decodeJson(response);
  }

  Future<Map<String, dynamic>> _postJson(
    String endpointFile, {
    required Map<String, dynamic> body,
    Map<String, String?> query = const <String, String?>{},
    String? token,
  }) async {
    final uri = _buildUri(endpointFile, _queryWithToken(query, token));

    final response = await _send(
      () => _client.post(
        uri,
        headers: _postHeaders(token),
        body: jsonEncode(body),
      ),
    );
    return _asObject(_decodeJson(response));
  }

  Future<Map<String, dynamic>> _postMultipart(
    String endpointFile, {
    required Map<String, String> fields,
    required String fileField,
    required Uint8List fileBytes,
    required String filename,
    required String mimeType,
    Map<String, String?> query = const <String, String?>{},
    String? token,
  }) async {
    final uri = _buildUri(endpointFile, _queryWithToken(query, token));
    final request = http.MultipartRequest('POST', uri)
      ..headers.addAll(_headers(token))
      ..fields.addAll(fields)
      ..files.add(
        http.MultipartFile.fromBytes(
          fileField,
          fileBytes,
          filename: filename,
          contentType: _mediaTypeFromMimeType(mimeType),
        ),
      );

    final streamedResponse = await _sendStreamed(() => request.send());
    final http.Response response;
    try {
      response = await http.Response.fromStream(streamedResponse).timeout(timeout);
    } catch (error) {
      // The connection dropped while the reply was being read.
      throw _connectionFailure(error);
    }
    return _asObject(_decodeJson(response));
  }

  Future<Map<String, dynamic>> _patchJson(
    String endpointFile, {
    required Map<String, dynamic> body,
    Map<String, String?> query = const <String, String?>{},
    String? token,
  }) async {
    final uri = _buildUri(endpointFile, _queryWithToken(query, token));

    final response = await _send(
      () => _client.patch(
        uri,
        headers: _postHeaders(token),
        body: jsonEncode(body),
      ),
    );
    return _asObject(_decodeJson(response));
  }

  Future<http.Response> _send(Future<http.Response> Function() request) async {
    try {
      final response = await request().timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ApiException(
          _errorMessageFromResponse(response),
          statusCode: response.statusCode,
        );
      }
      return response;
    } on ApiException {
      rethrow;
    } catch (error) {
      throw _connectionFailure(error);
    }
  }

  Future<http.StreamedResponse> _sendStreamed(
    Future<http.StreamedResponse> Function() request,
  ) async {
    try {
      final response = await request().timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final decoded = await http.Response.fromStream(response);
        throw ApiException(
          _errorMessageFromResponse(decoded),
          statusCode: response.statusCode,
        );
      }
      return response;
    } on ApiException {
      rethrow;
    } catch (error) {
      throw _connectionFailure(error);
    }
  }

  /// Turns a failure to get any reply (no network, DNS failure, refused
  /// connection, TLS error, timeout) into a friendly message. The technical
  /// details go to the debug log only, never to the screen.
  ApiException _connectionFailure(Object error) {
    debugPrint('API request failed: $error');
    if (error is TimeoutException) {
      return const ApiException(ApiException.slowConnectionMessage);
    }
    return const ApiException(ApiException.noInternetMessage);
  }

  Uri _buildUri(String endpointFile, Map<String, String?> query) {
    final cleanQuery = <String, String>{};
    query.forEach((String key, String? value) {
      if (value != null && value.isNotEmpty) {
        cleanQuery[key] = value;
      }
    });

    return baseUri
        .resolve(_canonicalEndpoint(endpointFile))
        .replace(queryParameters: cleanQuery);
  }

  Map<String, String> _headers(String? token) {
    return <String, String>{
      'Accept': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
  }

  Map<String, String> _postHeaders(String? token) {
    return <String, String>{
      ..._headers(token),
      'Content-Type': 'application/json',
    };
  }

  Map<String, String?> _queryWithToken(
    Map<String, String?> query,
    String? token,
  ) {
    if (token == null || token.isEmpty) {
      return query;
    }

    return <String, String?>{
      ...query,
      'token': token,
    };
  }

  dynamic _decodeJson(http.Response response) {
    try {
      return jsonDecode(response.body);
    } on FormatException {
      throw const ApiException(ApiException.unexpectedResponseMessage);
    }
  }

  Map<String, dynamic> _asObject(dynamic decoded) {
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    if (decoded is Map) {
      return Map<String, dynamic>.from(decoded);
    }

    throw const ApiException(ApiException.unexpectedResponseMessage);
  }

  String _errorMessageFromResponse(http.Response response) {
    try {
      final dynamic decoded = jsonDecode(response.body);
      if (decoded is Map) {
        final dynamic message = decoded['message'] ?? decoded['error'];
        if (message is String && message.trim().isNotEmpty) {
          return message;
        }
      }
    } on FormatException {
      // Fall through to the generic status message below.
    }

    return 'Request failed. Please try again.';
  }

  AuthResult _authResultFromJson(Map<String, dynamic> json) {
    final token = json['token'];
    final userJson = json['user'];

    if (token is! String || token.isEmpty || userJson is! Map) {
      throw const ApiException(ApiException.unexpectedResponseMessage);
    }

    return AuthResult(
      token: token,
      user: User.fromJson(Map<String, dynamic>.from(userJson)),
    );
  }

  dynamic _extractRows(dynamic json) {
    if (json is List) {
      return json;
    }
    if (json is! Map) {
      return json;
    }
    if (json['data'] is List) {
      return json['data'];
    }
    if (json['rows'] is List) {
      return json['rows'];
    }
    if (json['items'] is List) {
      return json['items'];
    }
    if (json['results'] is List) {
      return json['results'];
    }
    if (json['records'] is List) {
      return json['records'];
    }
    return json;
  }

  void _ensureAllowedEndpoint(String endpointFile) {
    if (!allowedTableEndpoints.contains(endpointFile)) {
      debugPrint('Unsupported API endpoint: $endpointFile');
      throw const ApiException(ApiException.genericMessage);
    }
  }

  static String _withTrailingSlash(String value) {
    return value.endsWith('/') ? value : '$value/';
  }

  String _canonicalEndpoint(String endpointFile) {
    // The Apache API redirects `users.php` to `users`. Calling the canonical
    // URL directly preserves POST methods and avoids auth routes falling
    // through to protected resource handlers after a redirect.
    if (endpointFile.endsWith('.php')) {
      return endpointFile.substring(0, endpointFile.length - 4);
    }

    return endpointFile;
  }

}

MediaType _mediaTypeFromMimeType(String mimeType) {
  final parts = mimeType.split('/');
  if (parts.length != 2 || parts.first.isEmpty || parts.last.isEmpty) {
    return MediaType('application', 'octet-stream');
  }
  return MediaType(parts.first, parts.last);
}
