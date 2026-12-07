import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/transport_payment.dart' show formatNaira;
import '../services/api_service.dart';
import '../services/payment_launcher.dart';
import '../services/server_time.dart';

/// Wallet: balances, unreleased funds, totals and history from the same
/// backend records as the website wallet page, plus funding, withdrawals and
/// gift conversion. All amounts and rules are enforced by the server.
class WalletScreen extends StatefulWidget {
  const WalletScreen({super.key, required this.token, this.apiService});

  final String token;
  final ApiService? apiService;

  @override
  State<WalletScreen> createState() => _WalletScreenState();
}

/// Random key identifying one withdrawal attempt (reused for its retries).
String newIdempotencyKey() {
  final random = Random.secure();
  return List<String>.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

double _num(dynamic value) =>
    value is num ? value.toDouble() : double.tryParse('${value ?? ''}') ?? 0;

class _WalletScreenState extends State<WalletScreen> with WidgetsBindingObserver {
  late final ApiService _api = widget.apiService ?? ApiService();
  Map<String, dynamic>? _wallet;
  String? _error;
  bool _busy = false;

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

  /// Back from the Paystack page: re-check pending top-ups.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _verifyPendingTopups();
    }
  }

  Future<void> _load() async {
    try {
      final wallet = await _api.walletOverview(widget.token);
      if (mounted) {
        setState(() {
          _wallet = wallet;
          _error = null;
        });
      }
    } on ApiException catch (error) {
      if (mounted) {
        setState(() => _error = error.message);
      }
    }
  }

  Future<void> _verifyPendingTopups() async {
    final topups = (_wallet?['topups'] as List?) ?? const <dynamic>[];
    for (final topup in topups.whereType<Map>()) {
      if (topup['status'] == 'pending') {
        try {
          await _api.verifyTopup(
            token: widget.token,
            reference: '${topup['reference']}',
          );
        } on ApiException {
          // Shown as pending until the next check.
        }
      }
    }
    await _load();
  }

  void _show(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _fund() async {
    final amount = await _askAmount(
      title: 'Fund wallet',
      hint: 'Credited after Paystack confirms the payment.',
      confirm: 'Continue to Paystack',
    );
    if (amount == null) {
      return;
    }
    setState(() => _busy = true);
    try {
      final topup = await _api.fundWallet(token: widget.token, amount: amount);
      final url = '${topup['authorization_url'] ?? ''}';
      final opened = url.isNotEmpty && await openPaymentUrl(url);
      if (!opened && url.isNotEmpty) {
        await Clipboard.setData(ClipboardData(text: url));
        _show('Payment link copied. Open it in your browser to pay.');
      }
      await _load();
    } on ApiException catch (error) {
      _show(error.message);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _convert() async {
    final amount = await _askAmount(
      title: 'Convert gifts to cash',
      hint: 'Available gift balance: ${formatNaira(_num(_wallet?['gift_balance']))}',
      confirm: 'Convert',
    );
    if (amount == null) {
      return;
    }
    setState(() => _busy = true);
    try {
      await _api.convertGifts(token: widget.token, amount: amount);
      _show('${formatNaira(amount)} moved to your available balance.');
      await _load();
    } on ApiException catch (error) {
      _show(error.message);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _withdraw() async {
    final available = _num(_wallet?['available_balance']);
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _WithdrawSheet(
        api: _api,
        token: widget.token,
        available: available,
      ),
    );
    if (result != null) {
      _show(result);
      await _load();
    }
  }

  Future<double?> _askAmount({
    required String title,
    required String hint,
    required String confirm,
  }) async {
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: <TextInputFormatter>[
            FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
          ],
          decoration: InputDecoration(
            labelText: 'Amount (NGN)',
            helperText: hint,
            helperMaxLines: 2,
            border: const OutlineInputBorder(),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text.trim()),
            child: Text(confirm),
          ),
        ],
      ),
    );
    controller.dispose();
    final amount = double.tryParse(value ?? '');
    return amount == null || amount <= 0 ? null : amount;
  }

  @override
  Widget build(BuildContext context) {
    final wallet = _wallet;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Wallet'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Refresh',
            onPressed: _verifyPendingTopups,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: wallet == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(_error!),
                        const SizedBox(height: 12),
                        OutlinedButton(onPressed: _load, child: const Text('Try again')),
                      ],
                    ),
            )
          : RefreshIndicator(
              onRefresh: _verifyPendingTopups,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: <Widget>[
                  _BalanceGrid(wallet: wallet),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      FilledButton.icon(
                        onPressed: _busy ? null : _fund,
                        icon: const Icon(Icons.add),
                        label: const Text('Fund'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _busy || _num(wallet['available_balance']) <= 0
                            ? null
                            : _withdraw,
                        icon: const Icon(Icons.account_balance),
                        label: const Text('Withdraw'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _busy || _num(wallet['gift_balance']) <= 0
                            ? null
                            : _convert,
                        icon: const Icon(Icons.swap_horiz),
                        label: const Text('Convert gifts'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  _Section(
                    title: 'Transaction history',
                    empty: 'No transactions yet.',
                    rows: <Widget>[
                      for (final tx in ((wallet['transactions'] as List?) ?? const <dynamic>[])
                          .whereType<Map>())
                        _HistoryTile(
                          title: '${tx['description']}',
                          subtitle: _joinParts(<String?>[
                            _date(tx['created_at']),
                            '${tx['balance_type']}'.replaceAll('_', ' '),
                            tx['reference']?.toString(),
                          ]),
                          amount: _num(tx['amount']),
                          signed: true,
                        ),
                    ],
                  ),
                  _Section(
                    title: 'Withdrawals',
                    empty: 'No withdrawals yet.',
                    rows: <Widget>[
                      for (final w in ((wallet['withdrawals'] as List?) ?? const <dynamic>[])
                          .whereType<Map>())
                        _HistoryTile(
                          title: '${w['reference']} · ${w['payout_method']}',
                          subtitle: _date(w['requested_at']),
                          amount: _num(w['amount']),
                          status: '${w['status']}',
                        ),
                    ],
                  ),
                  _Section(
                    title: 'Top-ups',
                    empty: 'No top-ups yet.',
                    rows: <Widget>[
                      for (final t in ((wallet['topups'] as List?) ?? const <dynamic>[])
                          .whereType<Map>())
                        _HistoryTile(
                          title: '${t['reference']}',
                          subtitle:
                              '${_date(t['paid_at'] ?? t['created_at'])} · charged ${formatNaira(_num(t['payable_amount']))}',
                          amount: _num(t['amount']),
                          status: '${t['status']}',
                        ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }

  static String _date(dynamic value) {
    final date = parseServerTime(value);
    return date == null ? '' : formatDate(date);
  }

  static String _joinParts(List<String?> parts) => parts
      .where((String? part) => part != null && part.trim().isNotEmpty)
      .join(' · ');
}

class _BalanceGrid extends StatelessWidget {
  const _BalanceGrid({required this.wallet});

  final Map<String, dynamic> wallet;

  @override
  Widget build(BuildContext context) {
    final items = <(String, String, String)>[
      ('Available balance', 'available_balance', 'Can be withdrawn or spent'),
      ('Unreleased transport', 'unreleased_transport', 'Awaiting arrival or review'),
      ('Pending withdrawal', 'pending_withdrawal', 'Requested, awaiting payout'),
      ('Held for transport', 'held_transport', 'Fares you paid, held until arrival'),
      ('Gift balance', 'gift_balance', 'Convert to cash to withdraw'),
      ('Pending upload sales', 'pending_sales', 'You get ${formatNaira(_num(wallet['pending_sales_payout']))} after 30 days'),
      ('Total funded', 'total_funded', 'Successful top-ups'),
      ('Total withdrawn', 'total_withdrawn', 'Paid withdrawals'),
    ];
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      childAspectRatio: 1.7,
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
      children: <Widget>[
        for (final (label, key, hint) in items)
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Text(label, style: const TextStyle(fontSize: 12, color: Color(0xFF6B5961))),
                  const SizedBox(height: 2),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      formatNaira(_num(wallet[key])),
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: key == 'available_balance' ? const Color(0xFF18B857) : null,
                      ),
                    ),
                  ),
                  Text(hint,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, color: Color(0xFF8A7A81))),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.empty, required this.rows});

  final String title;
  final String empty;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Card(
        margin: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
              child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
            if (rows.isEmpty)
              Padding(
                padding: const EdgeInsets.all(14),
                child: Text(empty, style: const TextStyle(color: Color(0xFF6B5961))),
              )
            else
              ...rows,
          ],
        ),
      ),
    );
  }
}

class _HistoryTile extends StatelessWidget {
  const _HistoryTile({
    required this.title,
    required this.subtitle,
    required this.amount,
    this.status,
    this.signed = false,
  });

  final String title;
  final String subtitle;
  final double amount;
  final String? status;
  final bool signed;

  @override
  Widget build(BuildContext context) {
    final color = !signed
        ? null
        : amount < 0
            ? const Color(0xFFD32F2F)
            : const Color(0xFF18B857);
    return ListTile(
      dense: true,
      title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(subtitle),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: <Widget>[
          Text(
            '${signed && amount >= 0 ? '+' : ''}${formatNaira(amount)}',
            style: TextStyle(fontWeight: FontWeight.w700, color: color),
          ),
          if (status != null)
            Text(status!, style: const TextStyle(fontSize: 11, color: Color(0xFF6B5961))),
        ],
      ),
    );
  }
}

class _WithdrawSheet extends StatefulWidget {
  const _WithdrawSheet({required this.api, required this.token, required this.available});

  final ApiService api;
  final String token;
  final double available;

  @override
  State<_WithdrawSheet> createState() => _WithdrawSheetState();
}

class _WithdrawSheetState extends State<_WithdrawSheet> {
  final _amount = TextEditingController();
  final _method = TextEditingController(text: 'Bank transfer');
  final _details = TextEditingController();

  /// One key per sheet: retries of this request reuse it.
  final String _idempotencyKey = newIdempotencyKey();
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _method.dispose();
    _details.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final amount = double.tryParse(_amount.text.trim());
    if (amount == null || amount <= 0) {
      setState(() => _error = 'Enter a valid amount.');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final result = await widget.api.requestWithdrawal(
        token: widget.token,
        amount: amount,
        payoutMethod: _method.text.trim(),
        payoutDetails: _details.text.trim(),
        idempotencyKey: _idempotencyKey,
      );
      if (mounted) {
        Navigator.of(context).pop(
          'Withdrawal ${result['reference'] ?? ''} submitted for review.',
        );
      }
    } on ApiException catch (error) {
      if (mounted) {
        setState(() {
          _error = error.message;
          _submitting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(context).viewInsets.bottom + 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text('Request withdrawal', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text('Available: ${formatNaira(widget.available)}',
              style: const TextStyle(color: Color(0xFF6B5961))),
          const SizedBox(height: 12),
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: <TextInputFormatter>[
              FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
            ],
            decoration: const InputDecoration(labelText: 'Amount (NGN)', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _method,
            maxLength: 80,
            decoration: const InputDecoration(labelText: 'Payout method', border: OutlineInputBorder()),
          ),
          TextField(
            controller: _details,
            maxLength: 255,
            decoration: const InputDecoration(
              labelText: 'Payout details',
              hintText: 'Bank, account number, account name',
              border: OutlineInputBorder(),
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(_error!, style: const TextStyle(color: Color(0xFFD32F2F))),
            ),
          FilledButton(
            onPressed: _submitting ? null : _submit,
            child: _submitting
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Submit request'),
          ),
        ],
      ),
    );
  }
}
