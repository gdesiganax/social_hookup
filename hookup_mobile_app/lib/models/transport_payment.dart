double _toDouble(dynamic value) {
  if (value is num) {
    return value.toDouble();
  }
  return double.tryParse(value?.toString() ?? '') ?? 0;
}

int _toInt(dynamic value) {
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

String? _toText(dynamic value) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? null : text;
}

/// Fare breakdown from `transport_payments.php?action=quote`.
class TransportQuote {
  const TransportQuote({
    required this.amount,
    required this.commissionPercent,
    required this.commissionAmount,
    required this.recipientAmount,
    required this.processingFee,
    required this.payableAmount,
  });

  final double amount;
  final double commissionPercent;
  final double commissionAmount;
  final double recipientAmount;
  final double processingFee;
  final double payableAmount;

  factory TransportQuote.fromJson(Map<String, dynamic> json) {
    return TransportQuote(
      amount: _toDouble(json['amount']),
      commissionPercent: _toDouble(json['commission_percent']),
      commissionAmount: _toDouble(json['commission_amount']),
      recipientAmount: _toDouble(json['recipient_amount']),
      processingFee: _toDouble(json['processing_fee']),
      payableAmount: _toDouble(json['payable_amount']),
    );
  }
}

/// A transport payment as seen by the signed-in member (payer or recipient).
class TransportPayment {
  const TransportPayment({
    required this.id,
    required this.role,
    required this.status,
    required this.statusLabel,
    required this.quote,
    required this.reference,
    this.counterpartyName,
    this.authorizationUrl,
    this.arrivalCode,
    this.codeAttemptsLeft,
    this.disputeReason,
    this.resolutionNote,
    this.createdAt,
  });

  final int id;

  /// 'payer' or 'recipient'.
  final String role;
  final String status;
  final String statusLabel;
  final TransportQuote quote;
  final String reference;
  final String? counterpartyName;

  /// Paystack checkout, only for the payer while unpaid.
  final String? authorizationUrl;

  /// Only for the payer while awaiting arrival.
  final String? arrivalCode;
  final int? codeAttemptsLeft;
  final String? disputeReason;
  final String? resolutionNote;
  final DateTime? createdAt;

  bool get isPayer => role == 'payer';
  bool get isAwaitingPayment => status == 'initiated';
  bool get isAwaitingArrival => status == 'awaiting_arrival';

  factory TransportPayment.fromJson(Map<String, dynamic> json) {
    return TransportPayment(
      id: _toInt(json['id']),
      role: (json['role'] ?? 'payer').toString(),
      status: (json['status'] ?? '').toString(),
      statusLabel: (json['status_label'] ?? json['status'] ?? '').toString(),
      quote: TransportQuote.fromJson(json),
      reference: (json['reference'] ?? '').toString(),
      counterpartyName: _toText(json['counterparty_name']),
      authorizationUrl: _toText(json['authorization_url']),
      arrivalCode: _toText(json['arrival_code']),
      codeAttemptsLeft: json['code_attempts_left'] == null
          ? null
          : _toInt(json['code_attempts_left']),
      disputeReason: _toText(json['dispute_reason']),
      resolutionNote: _toText(json['resolution_note']),
      createdAt: DateTime.tryParse((json['created_at'] ?? '').toString()),
    );
  }
}

String formatNaira(double amount) {
  final fixed = amount.toStringAsFixed(2);
  final parts = fixed.split('.');
  final whole = parts[0].replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (Match match) => ',',
  );
  return 'NGN $whole.${parts[1]}';
}
