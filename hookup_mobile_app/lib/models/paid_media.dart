import '../services/server_time.dart';

/// Models for profile verification and paid private uploads. The server is
/// the authority for every rule; these only carry what the screens show.

double? _readDouble(dynamic value) {
  if (value == null) {
    return null;
  }
  if (value is num) {
    return value.toDouble();
  }
  return double.tryParse(value.toString());
}

int _readInt(dynamic value) {
  if (value is int) {
    return value;
  }
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

bool _readBool(dynamic value) => value == true || value == 1 || value == '1' || value == 'true';

String _readString(dynamic value) => value?.toString() ?? '';

/// The member's identity verification (website: profile.php modal).
class VerificationInfo {
  const VerificationInfo({
    required this.status,
    this.phoneNumber = '',
    this.addressLine = '',
    this.city = '',
    this.state = '',
    this.ninNumber = '',
    this.rejectionReason,
    this.submittedAt,
  });

  factory VerificationInfo.fromJson(Map<String, dynamic> json) {
    final reason = _readString(json['rejection_reason']).trim();
    return VerificationInfo(
      status: _readString(json['overall_status']).isEmpty ? 'pending' : _readString(json['overall_status']),
      phoneNumber: _readString(json['phone_number']),
      addressLine: _readString(json['address_line']),
      city: _readString(json['city']),
      state: _readString(json['state']),
      ninNumber: _readString(json['nin_number']),
      rejectionReason: reason.isEmpty ? null : reason,
      submittedAt: parseServerTime(json['submitted_at']),
    );
  }

  /// pending, verified or rejected.
  final String status;
  final String phoneNumber;
  final String addressLine;
  final String city;
  final String state;
  final String ninNumber;
  final String? rejectionReason;
  final DateTime? submittedAt;

  bool get isVerified => status == 'verified';
  bool get isPending => status == 'pending';
  bool get isRejected => status == 'rejected';
}

/// Whether the member can sell uploads, and the rules that apply.
class SellerStatus {
  const SellerStatus({
    required this.available,
    required this.verified,
    required this.acknowledged,
    required this.termsVersion,
    required this.commissionPercent,
    required this.accessDays,
    required this.minPrice,
    required this.maxPrice,
    this.verificationStatus,
  });

  factory SellerStatus.fromJson(Map<String, dynamic> json) {
    final status = _readString(json['verification_status']);
    return SellerStatus(
      available: _readBool(json['available']),
      verified: _readBool(json['verified']),
      acknowledged: _readBool(json['acknowledged']),
      termsVersion: _readString(json['terms_version']),
      commissionPercent: _readDouble(json['commission_percent']) ?? 10,
      accessDays: _readInt(json['access_days']) > 0 ? _readInt(json['access_days']) : 30,
      minPrice: _readDouble(json['min_price']) ?? 100,
      maxPrice: _readDouble(json['max_price']) ?? 500000,
      verificationStatus: status.isEmpty ? null : status,
    );
  }

  final bool available;
  final bool verified;
  final bool acknowledged;
  final String termsVersion;
  final double commissionPercent;
  final int accessDays;
  final double minPrice;
  final double maxPrice;
  final String? verificationStatus;

  SellerStatus copyWith({bool? acknowledged}) => SellerStatus(
        available: available,
        verified: verified,
        acknowledged: acknowledged ?? this.acknowledged,
        termsVersion: termsVersion,
        commissionPercent: commissionPercent,
        accessDays: accessDays,
        minPrice: minPrice,
        maxPrice: maxPrice,
        verificationStatus: verificationStatus,
      );

  /// What the uploader receives from a sale at [price].
  double sellerShare(double price) {
    final commission = (price * commissionPercent / 100 * 100).roundToDouble() / 100;
    return price - commission;
  }
}

/// A locked (or unlocked) upload on another member's profile. Never carries
/// a file URL: viewing goes through [MediaAccess].
class PaidMediaItem {
  const PaidMediaItem({
    required this.id,
    required this.userId,
    required this.mediaType,
    required this.caption,
    required this.price,
    required this.forSale,
    required this.hasAccess,
    required this.accessDays,
    this.accessExpiresAt,
  });

  factory PaidMediaItem.fromJson(Map<String, dynamic> json) => PaidMediaItem(
        id: _readInt(json['id']),
        userId: _readInt(json['user_id']),
        mediaType: _readString(json['media_type']),
        caption: _readString(json['caption']).trim(),
        price: _readDouble(json['price']),
        forSale: _readBool(json['for_sale']),
        hasAccess: _readBool(json['has_access']),
        accessDays: _readInt(json['access_days']) > 0 ? _readInt(json['access_days']) : 30,
        accessExpiresAt: parseServerTime(json['access_expires_at']),
      );

  final int id;
  final int userId;
  final String mediaType;
  final String caption;
  final double? price;
  final bool forSale;
  final bool hasAccess;
  final int accessDays;
  final DateTime? accessExpiresAt;

  bool get isVideo => mediaType == 'video';
}

class MediaPurchase {
  const MediaPurchase({
    required this.id,
    required this.reference,
    required this.price,
    required this.alreadyOwned,
    this.expiresAt,
  });

  factory MediaPurchase.fromJson(Map<String, dynamic> json) => MediaPurchase(
        id: _readInt(json['id']),
        reference: _readString(json['reference']),
        price: _readDouble(json['price']) ?? 0,
        alreadyOwned: _readBool(json['already_owned']),
        expiresAt: parseServerTime(json['expires_at']),
      );

  final int id;
  final String reference;
  final double price;
  final bool alreadyOwned;
  final DateTime? expiresAt;
}

/// A short-lived viewing URL signed for the signed-in member.
class MediaAccess {
  const MediaAccess({required this.url, this.expiresAt, this.accessUntil});

  factory MediaAccess.fromJson(Map<String, dynamic> json) => MediaAccess(
        url: _readString(json['url']),
        expiresAt: parseServerTime(json['expires_at']),
        accessUntil: parseServerTime(json['access_until']),
      );

  final String url;

  /// When this URL stops working (ask for a new one after that).
  final DateTime? expiresAt;

  /// When the member's paid access ends (null: no time limit, e.g. owner).
  final DateTime? accessUntil;
}

String formatNaira(double amount) {
  final whole = amount.truncateToDouble() == amount;
  final fixed = amount.toStringAsFixed(whole ? 0 : 2);
  final parts = fixed.split('.');
  final digits = parts.first;
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) {
      buffer.write(',');
    }
    buffer.write(digits[i]);
  }
  return 'NGN $buffer${parts.length > 1 ? '.${parts[1]}' : ''}';
}
