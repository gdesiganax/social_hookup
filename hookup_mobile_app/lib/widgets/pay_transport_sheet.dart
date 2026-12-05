import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/transport_payment.dart';
import '../screens/wallet_screen.dart' show newIdempotencyKey;
import '../services/api_service.dart';

/// Bottom sheet where a member pays transport for someone in a conversation.
/// Pops with the created [TransportPayment]: from the wallet it is already
/// paid and held (status "awaiting_arrival"); by card it is "initiated" with
/// a Paystack checkout URL.
class PayTransportSheet extends StatefulWidget {
  const PayTransportSheet({
    super.key,
    required this.apiService,
    required this.token,
    required this.conversationId,
    required this.currentUserId,
  });

  final ApiService apiService;
  final String token;
  final int conversationId;
  final int currentUserId;

  @override
  State<PayTransportSheet> createState() => _PayTransportSheetState();
}

class _PayTransportSheetState extends State<PayTransportSheet> {
  final _amountController = TextEditingController();
  late Future<List<Map<String, dynamic>>> _membersFuture;
  Timer? _debounce;
  int? _recipientId;
  TransportQuote? _quote;
  String? _quoteError;
  bool _quoting = false;
  bool _paying = false;

  /// 'wallet' or 'paystack'.
  String _method = 'wallet';
  double? _availableBalance;

  /// One key per sheet, reused when a failed request is retried.
  final String _idempotencyKey = newIdempotencyKey();

  @override
  void initState() {
    super.initState();
    _membersFuture = widget.apiService
        .conversationMembers(
          token: widget.token,
          conversationId: widget.conversationId,
        )
        .then((List<Map<String, dynamic>> members) {
      final others = members
          .where((Map<String, dynamic> m) =>
              _userId(m) != null && _userId(m) != widget.currentUserId)
          .toList(growable: false);
      if (others.isNotEmpty && mounted) {
        setState(() => _recipientId = _userId(others.first));
      }
      return others;
    });
    _loadBalance();
  }

  Future<void> _loadBalance() async {
    try {
      final overview = await widget.apiService.walletOverview(widget.token);
      final balance = double.tryParse('${overview['available_balance'] ?? ''}');
      if (mounted) {
        setState(() {
          _availableBalance = balance;
          if (balance == null) {
            _method = 'paystack';
          }
        });
      }
    } on ApiException {
      if (mounted) {
        setState(() => _method = 'paystack');
      }
    }
  }

  bool get _walletCoversFare {
    final quote = _quote;
    final balance = _availableBalance;
    return quote != null && balance != null && balance >= quote.amount;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _amountController.dispose();
    super.dispose();
  }

  static int? _userId(Map<String, dynamic> row) =>
      int.tryParse((row['user_id'] ?? '').toString());

  void _onAmountChanged(String value) {
    _debounce?.cancel();
    final amount = double.tryParse(value.trim());
    if (amount == null || amount <= 0) {
      setState(() {
        _quote = null;
        _quoteError = null;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 400), () => _fetchQuote(amount));
  }

  Future<void> _fetchQuote(double amount) async {
    setState(() => _quoting = true);
    try {
      final quote = await widget.apiService.transportQuote(
        token: widget.token,
        amount: amount,
      );
      if (mounted && double.tryParse(_amountController.text.trim()) == amount) {
        setState(() {
          _quote = quote;
          _quoteError = null;
        });
      }
    } on ApiException catch (error) {
      if (mounted) {
        setState(() {
          _quote = null;
          _quoteError = error.message;
        });
      }
    } finally {
      if (mounted) {
        setState(() => _quoting = false);
      }
    }
  }

  Future<void> _pay() async {
    final quote = _quote;
    final recipientId = _recipientId;
    if (quote == null || recipientId == null || _paying) {
      return;
    }
    setState(() => _paying = true);
    try {
      final payment = await widget.apiService.initiateTransportPayment(
        token: widget.token,
        recipientId: recipientId,
        amount: quote.amount,
        conversationId: widget.conversationId,
        fundingSource: _method,
        idempotencyKey: _method == 'wallet' ? _idempotencyKey : null,
      );
      if (mounted) {
        Navigator.of(context).pop(payment);
      }
    } on ApiException catch (error) {
      if (mounted) {
        setState(() => _paying = false);
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final quote = _quote;
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: FutureBuilder<List<Map<String, dynamic>>>(
        future: _membersFuture,
        builder: (BuildContext context,
            AsyncSnapshot<List<Map<String, dynamic>>> snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const SizedBox(
              height: 200,
              child: Center(child: CircularProgressIndicator()),
            );
          }
          final members = snapshot.data ?? const <Map<String, dynamic>>[];
          if (snapshot.hasError || members.isEmpty) {
            return SizedBox(
              height: 160,
              child: Center(
                child: Text(snapshot.hasError
                    ? friendlyErrorMessage(snapshot.error)
                    : 'There is no one else in this conversation.'),
              ),
            );
          }

          return SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    const Icon(Icons.local_taxi, color: Color(0xFFE91E63)),
                    const SizedBox(width: 8),
                    Text(
                      'Pay transport',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'Cover their ride to meet you. The money is held safely and '
                  'only reaches them after they arrive and enter your arrival code. '
                  'If they haven\'t accepted it 24 hours after you pay, you can '
                  'reverse it back to your wallet.',
                  style: TextStyle(color: Color(0xFF6B5961)),
                ),
                const SizedBox(height: 16),
                if (members.length > 1) ...<Widget>[
                  DropdownButtonFormField<int>(
                    initialValue: _recipientId,
                    decoration: const InputDecoration(
                      labelText: 'Pay for',
                      border: OutlineInputBorder(),
                    ),
                    items: <DropdownMenuItem<int>>[
                      for (final member in members)
                        DropdownMenuItem<int>(
                          value: _userId(member),
                          child: Text(
                              (member['display_name'] ?? 'Member').toString()),
                        ),
                    ],
                    onChanged: _paying
                        ? null
                        : (int? value) => setState(() => _recipientId = value),
                  ),
                  const SizedBox(height: 12),
                ] else
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      'Paying for ${(members.first['display_name'] ?? 'this member')}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                TextField(
                  controller: _amountController,
                  enabled: !_paying,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: <TextInputFormatter>[
                    FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
                  ],
                  decoration: InputDecoration(
                    labelText: 'Transport fare (NGN)',
                    border: const OutlineInputBorder(),
                    errorText: _quoteError,
                    suffixIcon: _quoting
                        ? const Padding(
                            padding: EdgeInsets.all(12),
                            child: SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        : null,
                  ),
                  onChanged: _onAmountChanged,
                ),
                const SizedBox(height: 12),
                RadioGroup<String>(
                  groupValue: _method,
                  onChanged: (String? value) {
                    if (!_paying && value != null) {
                      setState(() => _method = value);
                    }
                  },
                  child: Column(
                    children: <Widget>[
                      RadioListTile<String>(
                        key: const Key('pay-from-wallet'),
                        value: 'wallet',
                        enabled: _availableBalance != null,
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Pay from wallet'),
                        subtitle: Text(_availableBalance == null
                            ? 'Wallet balance unavailable'
                            : 'Available: ${formatNaira(_availableBalance!)} - no card fee'),
                      ),
                      const RadioListTile<String>(
                        key: Key('pay-by-card'),
                        value: 'paystack',
                        contentPadding: EdgeInsets.zero,
                        title: Text('Pay by card (Paystack)'),
                        subtitle: Text('A card processing fee applies'),
                      ),
                    ],
                  ),
                ),
                if (quote != null && _method == 'wallet' && !_walletCoversFare)
                  const Text(
                    'Your available balance is not enough for this fare. '
                    'Fund your wallet or pay by card.',
                    style: TextStyle(color: Color(0xFFD32F2F), fontSize: 12),
                  ),
                if (quote != null) ...<Widget>[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF7FA),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFF3D6E2)),
                    ),
                    child: Column(
                      children: <Widget>[
                        _line('Transport fare', formatNaira(quote.amount)),
                        _line(
                          'Platform commission (${_percent(quote.commissionPercent)})',
                          '- ${formatNaira(quote.commissionAmount)}',
                        ),
                        _line('They receive', formatNaira(quote.recipientAmount),
                            bold: true),
                        const Divider(),
                        if (_method == 'wallet')
                          _line('From your wallet', formatNaira(quote.amount),
                              bold: true)
                        else ...<Widget>[
                          _line('Card processing fee',
                              formatNaira(quote.processingFee)),
                          _line('You pay', formatNaira(quote.payableAmount),
                              bold: true),
                        ],
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: quote == null ||
                          _paying ||
                          _recipientId == null ||
                          (_method == 'wallet' && !_walletCoversFare)
                      ? null
                      : _pay,
                  icon: _paying
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.lock_outline),
                  label: Text(quote == null
                      ? 'Enter an amount'
                      : _method == 'wallet'
                          ? 'Pay ${formatNaira(quote.amount)} from wallet'
                          : 'Pay ${formatNaira(quote.payableAmount)} with Paystack'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  static Widget _line(String label, String value, {bool bold = false}) {
    final style = TextStyle(
      fontWeight: bold ? FontWeight.w800 : FontWeight.w400,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: <Widget>[
          Expanded(child: Text(label, style: style)),
          Text(value, style: style),
        ],
      ),
    );
  }

  static String _percent(double value) {
    final text = value.toStringAsFixed(2);
    return '${text.replaceFirst(RegExp(r'\.?0+$'), '')}%';
  }
}
