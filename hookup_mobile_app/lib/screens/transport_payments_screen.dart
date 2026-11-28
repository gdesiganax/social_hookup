import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/transport_payment.dart';
import '../services/api_service.dart';
import '../services/payment_launcher.dart';

/// Transport payments the member made or received, with the actions each
/// side can take (complete payment, show arrival code, confirm arrival,
/// dispute).
class TransportPaymentsScreen extends StatefulWidget {
  const TransportPaymentsScreen({super.key, required this.token});

  final String token;

  @override
  State<TransportPaymentsScreen> createState() =>
      _TransportPaymentsScreenState();
}

class _TransportPaymentsScreenState extends State<TransportPaymentsScreen>
    with WidgetsBindingObserver {
  final _apiService = ApiService();
  List<TransportPayment> _payments = const <TransportPayment>[];
  String? _error;
  bool _loading = true;
  final Set<int> _busy = <int>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Returning from the Paystack page: check unpaid payments again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshPending();
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = _payments.isEmpty;
      _error = null;
    });
    try {
      final payments = await _apiService.myTransportPayments(widget.token);
      if (mounted) {
        setState(() {
          _payments = payments;
          _loading = false;
        });
      }
    } on ApiException catch (error) {
      if (mounted) {
        setState(() {
          _error = error.message;
          _loading = false;
        });
      }
    }
  }

  Future<void> _refreshPending() async {
    final pending = _payments
        .where((TransportPayment p) => p.isPayer && p.isAwaitingPayment)
        .toList();
    for (final payment in pending) {
      try {
        await _apiService.transportPaymentAction(
          token: widget.token,
          action: 'verify',
          paymentId: payment.id,
        );
      } on ApiException {
        // Shown on the next manual refresh.
      }
    }
    await _load();
  }

  Future<void> _run(
    TransportPayment payment,
    String action, {
    Map<String, dynamic> extra = const <String, dynamic>{},
    String? success,
  }) async {
    setState(() => _busy.add(payment.id));
    try {
      final updated = await _apiService.transportPaymentAction(
        token: widget.token,
        action: action,
        paymentId: payment.id,
        extra: extra,
      );
      if (!mounted) {
        return;
      }
      if (success != null) {
        _show(success);
      } else if (action == 'verify') {
        _show(updated.isAwaitingPayment
            ? 'Payment not received yet. Complete it on the Paystack page.'
            : 'Payment received. Share your arrival code when you meet.');
      }
      await _load();
    } on ApiException catch (error) {
      _show(error.message);
      await _load();
    } finally {
      if (mounted) {
        setState(() => _busy.remove(payment.id));
      }
    }
  }

  Future<void> _completePayment(TransportPayment payment) async {
    final url = payment.authorizationUrl;
    if (url == null) {
      return;
    }
    final opened = await openPaymentUrl(url);
    if (!opened) {
      await Clipboard.setData(ClipboardData(text: url));
      _show('Payment link copied. Open it in your browser to pay.');
    }
  }

  Future<void> _confirmArrival(TransportPayment payment) async {
    final controller = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('Confirm arrival'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Ask ${payment.counterpartyName ?? 'the payer'} for their 6-digit '
              'arrival code when you meet. ${formatNaira(payment.quote.recipientAmount)} '
              'will then be added to your wallet.',
            ),
            const SizedBox(height: 16),
            TextField(
              controller: controller,
              autofocus: true,
              keyboardType: TextInputType.number,
              maxLength: 6,
              inputFormatters: <TextInputFormatter>[
                FilteringTextInputFormatter.digitsOnly,
              ],
              decoration: const InputDecoration(
                labelText: 'Arrival code',
                border: OutlineInputBorder(),
              ),
            ),
            if (payment.codeAttemptsLeft != null)
              Text(
                '${payment.codeAttemptsLeft} attempts left',
                style: const TextStyle(fontSize: 12, color: Color(0xFF6B5961)),
              ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text.trim()),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (code == null || code.isEmpty) {
      return;
    }
    await _run(
      payment,
      'confirm_arrival',
      extra: <String, dynamic>{'code': code},
      success: '${formatNaira(payment.quote.recipientAmount)} added to your wallet.',
    );
  }

  Future<void> _dispute(TransportPayment payment) async {
    final controller = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('Report a problem'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Text(
              'The money stays on hold while our team reviews it. They will '
              'either release it to the recipient or refund the payer.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              maxLines: 3,
              maxLength: 255,
              decoration: const InputDecoration(
                labelText: 'What went wrong?',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text.trim()),
            child: const Text('Send to support'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (reason == null || reason.isEmpty) {
      return;
    }
    await _run(
      payment,
      'dispute',
      extra: <String, dynamic>{'reason': reason},
      success: 'Sent to support. The money stays on hold until it is resolved.',
    );
  }

  void _show(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Transport payments'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Refresh',
            onPressed: _refreshPending,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final error = _error;
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(error, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              OutlinedButton(onPressed: _load, child: const Text('Try again')),
            ],
          ),
        ),
      );
    }
    if (_payments.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text(
            'No transport payments yet.\n\nOpen a conversation and tap the '
            'car icon to pay for someone\'s ride to meet you.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Color(0xFF6B5961)),
          ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _refreshPending,
      child: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: _payments.length,
        itemBuilder: (BuildContext context, int index) {
          final payment = _payments[index];
          return _TransportPaymentCard(
            payment: payment,
            busy: _busy.contains(payment.id),
            onCompletePayment: () => _completePayment(payment),
            onCheckPayment: () => _run(payment, 'verify'),
            onCancel: () => _run(payment, 'cancel', success: 'Payment cancelled.'),
            onConfirmArrival: () => _confirmArrival(payment),
            onDispute: () => _dispute(payment),
          );
        },
      ),
    );
  }
}

class _TransportPaymentCard extends StatelessWidget {
  const _TransportPaymentCard({
    required this.payment,
    required this.busy,
    required this.onCompletePayment,
    required this.onCheckPayment,
    required this.onCancel,
    required this.onConfirmArrival,
    required this.onDispute,
  });

  final TransportPayment payment;
  final bool busy;
  final VoidCallback onCompletePayment;
  final VoidCallback onCheckPayment;
  final VoidCallback onCancel;
  final VoidCallback onConfirmArrival;
  final VoidCallback onDispute;

  Color get _statusColor {
    switch (payment.status) {
      case 'released':
        return const Color(0xFF18B857);
      case 'awaiting_arrival':
        return const Color(0xFF1E88E5);
      case 'disputed':
        return const Color(0xFFD32F2F);
      case 'initiated':
        return const Color(0xFFF59E0B);
      default:
        return const Color(0xFF6B5961);
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = payment.counterpartyName ?? 'Member';
    final quote = payment.quote;
    final code = payment.arrivalCode;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  payment.isPayer ? Icons.north_east : Icons.south_west,
                  color: const Color(0xFFE91E63),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    payment.isPayer ? 'You paid for $name' : '$name paid for you',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: _statusColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    payment.statusLabel,
                    style: TextStyle(
                      color: _statusColor,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            _AmountRow('Transport fare', formatNaira(quote.amount)),
            _AmountRow(
              'Platform commission (${_percent(quote.commissionPercent)})',
              '- ${formatNaira(quote.commissionAmount)}',
            ),
            _AmountRow(
              payment.isPayer ? 'Recipient receives' : 'You receive',
              formatNaira(quote.recipientAmount),
              bold: true,
            ),
            if (payment.isPayer)
              _AmountRow(
                'You were charged (incl. ${formatNaira(quote.processingFee)} processing)',
                formatNaira(quote.payableAmount),
              ),
            if (code != null) ...<Widget>[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF1F6),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  children: <Widget>[
                    const Text('Arrival code', style: TextStyle(fontSize: 12)),
                    SelectableText(
                      code,
                      style: const TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 6,
                      ),
                    ),
                    Text(
                      'Give this code to $name only when they arrive. '
                      'Sharing it releases the money to them.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF6B5961),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (!payment.isPayer && payment.isAwaitingArrival)
              const Padding(
                padding: EdgeInsets.only(top: 10),
                child: Text(
                  'The money is held safely. It reaches your wallet once you '
                  'enter the arrival code the payer gives you when you meet.',
                  style: TextStyle(fontSize: 12, color: Color(0xFF6B5961)),
                ),
              ),
            if (payment.disputeReason != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Issue: ${payment.disputeReason}',
                  style: const TextStyle(fontSize: 12, color: Color(0xFFD32F2F)),
                ),
              ),
            if (payment.resolutionNote != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Support: ${payment.resolutionNote}',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            const SizedBox(height: 8),
            if (busy)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(8),
                  child: CircularProgressIndicator(),
                ),
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 4,
                alignment: WrapAlignment.end,
                children: _actions(),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _actions() {
    if (payment.isPayer && payment.isAwaitingPayment) {
      return <Widget>[
        TextButton(onPressed: onCancel, child: const Text('Cancel')),
        OutlinedButton(
          onPressed: onCheckPayment,
          child: const Text("I've paid"),
        ),
        FilledButton(
          onPressed: onCompletePayment,
          child: const Text('Pay now'),
        ),
      ];
    }
    if (payment.isAwaitingArrival) {
      return <Widget>[
        TextButton(onPressed: onDispute, child: const Text('Report a problem')),
        if (!payment.isPayer)
          FilledButton(
            onPressed: onConfirmArrival,
            child: const Text('Confirm arrival'),
          ),
      ];
    }
    return const <Widget>[];
  }

  static String _percent(double value) {
    final text = value.toStringAsFixed(2);
    return '${text.replaceFirst(RegExp(r'\.?0+$'), '')}%';
  }
}

class _AmountRow extends StatelessWidget {
  const _AmountRow(this.label, this.value, {this.bold = false});

  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontWeight: bold ? FontWeight.w800 : FontWeight.w400,
      fontSize: 13,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: <Widget>[
          Expanded(child: Text(label, style: style)),
          Text(value, style: style),
        ],
      ),
    );
  }
}
