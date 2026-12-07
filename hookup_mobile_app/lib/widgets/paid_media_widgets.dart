import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/paid_media.dart';
import '../screens/wallet_screen.dart';
import '../services/api_service.dart';
import '../services/payment_launcher.dart';
import '../services/secure_screen.dart';
import '../services/server_time.dart';
import 'app_network_image.dart';
import 'inline_video.dart';

const Color _pink = Color(0xFFE91E63);
const Color _muted = Color(0xFF6B5961);
const Color _softPink = Color(0xFFFCE4EC);

/// A random key per purchase attempt, so a double tap or retry after a
/// dropped connection never charges twice (the server dedupes on it).
String newIdempotencyKey() {
  final random = Random.secure();
  return List<String>.generate(24, (_) => random.nextInt(16).toRadixString(16)).join();
}

// --- Content ownership warning --------------------------------------------

/// The warning shown before a member can sell uploads. Returns true only when
/// they ticked the acknowledgement and pressed "I agree".
Future<bool> showContentOwnershipWarning(BuildContext context, {double commissionPercent = 10, int accessDays = 30}) async {
  final accepted = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _OwnershipWarningDialog(commissionPercent: commissionPercent, accessDays: accessDays),
  );
  return accepted == true;
}

class _OwnershipWarningDialog extends StatefulWidget {
  const _OwnershipWarningDialog({required this.commissionPercent, required this.accessDays});

  final double commissionPercent;
  final int accessDays;

  @override
  State<_OwnershipWarningDialog> createState() => _OwnershipWarningDialogState();
}

class _OwnershipWarningDialogState extends State<_OwnershipWarningDialog> {
  bool _checked = false;

  @override
  Widget build(BuildContext context) {
    final fee = _percent(widget.commissionPercent);
    return AlertDialog(
      key: const Key('ownership-warning'),
      icon: const Icon(Icons.gpp_maybe_outlined, color: Color(0xFFB3261E), size: 36),
      title: const Text('Before you sell uploads'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFDECEA),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFF5C2C0)),
              ),
              child: const Text(
                'Uploads you sell must feature you, the uploader. Do not sell photos or videos of '
                'another person, or content you do not own, without their authorization.',
                style: TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF8C1D18)),
              ),
            ),
            const SizedBox(height: 12),
            const _WarningPoint(
              icon: Icons.block,
              text: 'Violations can lead to the upload being removed and your account being suspended.',
            ),
            const _WarningPoint(
              icon: Icons.flag_outlined,
              text: 'Members can report uploads. Reported uploads may be hidden while our team reviews them.',
            ),
            _WarningPoint(
              icon: Icons.percent,
              text: 'Hookup keeps a $fee% platform fee on each sale. Earnings are held for ${widget.accessDays} days, '
                  'then the rest goes to your available balance and can be withdrawn.',
            ),
            _WarningPoint(
              icon: Icons.schedule,
              text: 'Each purchase unlocks the upload for ${widget.accessDays} days. You can stop selling at any time. '
                  'If you delete an upload while buyers still have access, they are refunded in full and those earnings are cancelled.',
            ),
            const SizedBox(height: 4),
            CheckboxListTile(
              key: const Key('ownership-warning-check'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              activeColor: _pink,
              value: _checked,
              onChanged: (bool? value) => setState(() => _checked = value ?? false),
              title: const Text(
                'I confirm my paid uploads feature me and that I own or am authorized to sell them.',
                style: TextStyle(fontSize: 14),
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
        FilledButton(
          key: const Key('ownership-warning-accept'),
          onPressed: _checked ? () => Navigator.of(context).pop(true) : null,
          child: const Text('I agree'),
        ),
      ],
    );
  }
}

class _WarningPoint extends StatelessWidget {
  const _WarningPoint({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 18, color: _muted),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 13.5))),
        ],
      ),
    );
  }
}

String _percent(double value) =>
    value == value.truncateToDouble() ? value.toStringAsFixed(0) : value.toStringAsFixed(1);

// --- Price ---------------------------------------------------------------

/// Asks for a price, showing what the uploader receives after the fee.
/// Returns the price, or null when cancelled.
Future<double?> showSetPriceDialog(BuildContext context, {required SellerStatus status, double? currentPrice}) {
  return showDialog<double>(
    context: context,
    builder: (_) => _SetPriceDialog(status: status, currentPrice: currentPrice),
  );
}

class _SetPriceDialog extends StatefulWidget {
  const _SetPriceDialog({required this.status, this.currentPrice});

  final SellerStatus status;
  final double? currentPrice;

  @override
  State<_SetPriceDialog> createState() => _SetPriceDialogState();
}

class _SetPriceDialogState extends State<_SetPriceDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.currentPrice == null ? '' : widget.currentPrice!.toStringAsFixed(0),
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  double? get _price => double.tryParse(_controller.text.replaceAll(',', '').trim());

  void _submit() {
    final price = _price;
    final status = widget.status;
    if (price == null || price < status.minPrice || price > status.maxPrice) {
      setState(() => _error = 'Enter a price between ${formatNaira(status.minPrice)} and ${formatNaira(status.maxPrice)}.');
      return;
    }
    Navigator.of(context).pop(price);
  }

  @override
  Widget build(BuildContext context) {
    final price = _price;
    final status = widget.status;
    return AlertDialog(
      title: Text(widget.currentPrice == null ? 'Sell this upload' : 'Change price'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'Members pay once to view it for ${status.accessDays} days. It stays hidden from everyone else.',
            style: const TextStyle(color: _muted),
          ),
          const SizedBox(height: 14),
          TextField(
            key: const Key('set-price-field'),
            controller: _controller,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: <TextInputFormatter>[FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
            decoration: InputDecoration(
              labelText: 'Price (NGN)',
              prefixText: 'NGN ',
              border: const OutlineInputBorder(),
              errorText: _error,
              helperText: 'Between ${formatNaira(status.minPrice)} and ${formatNaira(status.maxPrice)}',
            ),
            onChanged: (_) => setState(() => _error = null),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 12),
          if (price != null && price > 0)
            Container(
              key: const Key('set-price-breakdown'),
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: _softPink, borderRadius: BorderRadius.circular(10)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('You receive ${formatNaira(status.sellerShare(price))} per sale',
                      style: const TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 2),
                  Text(
                    'Platform fee ${_percent(status.commissionPercent)}%: ${formatNaira(price - status.sellerShare(price))}. '
                    'Released to your balance ${status.accessDays} days after each sale.',
                    style: const TextStyle(fontSize: 12.5, color: _muted),
                  ),
                ],
              ),
            ),
        ],
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(key: const Key('set-price-save'), onPressed: _submit, child: const Text('Start selling')),
      ],
    );
  }
}

// --- Protected media --------------------------------------------------------

/// Shows a protected upload through a short-lived signed URL, asking the
/// server for one first (the server checks access every time).
class ProtectedMedia extends StatefulWidget {
  const ProtectedMedia({
    super.key,
    required this.apiService,
    required this.token,
    required this.mediaId,
    required this.isVideo,
    this.fit = BoxFit.cover,
    this.onAccess,
  });

  final ApiService apiService;
  final String token;
  final int mediaId;
  final bool isVideo;
  final BoxFit fit;
  final ValueChanged<MediaAccess>? onAccess;

  @override
  State<ProtectedMedia> createState() => _ProtectedMediaState();
}

class _ProtectedMediaState extends State<ProtectedMedia> {
  late Future<MediaAccess> _access = _load();

  Future<MediaAccess> _load() async {
    final access = await widget.apiService.mediaAccess(token: widget.token, id: widget.mediaId);
    widget.onAccess?.call(access);
    return access;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<MediaAccess>(
      future: _access,
      builder: (BuildContext context, AsyncSnapshot<MediaAccess> snapshot) {
        if (snapshot.hasError) {
          return AspectRatio(
            aspectRatio: 4 / 3,
            child: Container(
              color: const Color(0xFFF1E7EC),
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  const Icon(Icons.lock_outline, color: _muted, size: 32),
                  const SizedBox(height: 8),
                  Text(friendlyErrorMessage(snapshot.error),
                      textAlign: TextAlign.center, style: const TextStyle(color: _muted)),
                  TextButton(
                    onPressed: () => setState(() {
                      _access = _load();
                    }),
                    child: const Text('Try again'),
                  ),
                ],
              ),
            ),
          );
        }
        final access = snapshot.data;
        if (access == null) {
          return const AspectRatio(aspectRatio: 4 / 3, child: Center(child: CircularProgressIndicator()));
        }
        if (widget.isVideo) {
          return InlineVideo(key: ValueKey<String>(access.url), url: access.url);
        }
        return AspectRatio(aspectRatio: 4 / 3, child: AppNetworkImage(url: access.url, fit: widget.fit));
      },
    );
  }
}

/// Full-screen viewer for a purchased upload: screenshots blocked on
/// Android, viewer id watermarked over the content, and the remaining access
/// time shown.
class PaidMediaViewerScreen extends StatefulWidget {
  const PaidMediaViewerScreen({
    super.key,
    required this.apiService,
    required this.token,
    required this.item,
    required this.watermark,
    this.openDownload,
  });

  final ApiService apiService;
  final String token;
  final PaidMediaItem item;
  final String watermark;

  /// Opens the download link; defaults to the device browser. Replaceable in tests.
  final Future<bool> Function(String url)? openDownload;

  @override
  State<PaidMediaViewerScreen> createState() => _PaidMediaViewerScreenState();
}

class _PaidMediaViewerScreenState extends State<PaidMediaViewerScreen> {
  DateTime? _accessUntil;
  bool _downloading = false;

  /// Asks the server for a short-lived download link (buyers with unexpired
  /// access only) and hands it to the browser, which saves the file.
  Future<void> _download() async {
    if (_downloading) {
      return;
    }
    setState(() => _downloading = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final url = await widget.apiService.mediaDownloadUrl(token: widget.token, id: widget.item.id);
      final opened = await (widget.openDownload ?? openExternalUrl)(url);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(opened
              ? 'Download started. Find it in your Downloads folder.'
              : 'Downloads are not available on this device.'),
        ));
    } on ApiException catch (error) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(error.message)));
    } finally {
      if (mounted) {
        setState(() => _downloading = false);
      }
    }
  }

  @override
  void initState() {
    super.initState();
    SecureScreen.enable();
  }

  @override
  void dispose() {
    SecureScreen.disable();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final until = _accessUntil ?? item.accessExpiresAt;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(item.caption.isEmpty ? (item.isVideo ? 'Private video' : 'Private photo') : item.caption,
            maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: <Widget>[
          IconButton(
            key: const Key('paid-viewer-download'),
            tooltip: 'Download',
            onPressed: _downloading ? null : _download,
            icon: _downloading
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.download),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          Expanded(
            child: Center(
              child: Stack(
                children: <Widget>[
                  ProtectedMedia(
                    apiService: widget.apiService,
                    token: widget.token,
                    mediaId: item.id,
                    isVideo: item.isVideo,
                    fit: BoxFit.contain,
                    onAccess: (MediaAccess access) {
                      if (mounted && access.accessUntil != null) {
                        setState(() => _accessUntil = access.accessUntil);
                      }
                    },
                  ),
                  Positioned.fill(child: IgnorePointer(child: _Watermark(text: widget.watermark))),
                ],
              ),
            ),
          ),
          Container(
            width: double.infinity,
            color: const Color(0xFF1C1B1F),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            child: Text(
              '${until != null ? 'Your access ends ${formatDateTime(until)}. ' : ''}'
              'You can view and download it until then. For your personal use only: sharing or reposting it is not allowed.',
              key: const Key('paid-viewer-access'),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
  }
}

class _Watermark extends StatelessWidget {
  const _Watermark({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: Center(
        child: Transform.rotate(
          angle: -0.5,
          child: Text(
            '$text   $text\n$text   $text',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.22),
              fontSize: 15,
              fontWeight: FontWeight.w700,
              height: 3,
            ),
          ),
        ),
      ),
    );
  }
}

// --- Reporting ------------------------------------------------------------

const Map<String, String> _defaultReportCategories = <String, String>{
  'not_the_uploader': 'Does not feature the uploader',
  'unauthorized_content': "Someone else's content used without permission",
  'illegal_or_harmful': 'Illegal, harmful or non-consensual content',
  'underage': 'May involve a minor',
  'other': 'Other',
};

/// Lets a member report an upload to the moderators.
Future<void> showReportMediaDialog(
  BuildContext context, {
  required ApiService apiService,
  required String token,
  required int mediaId,
}) async {
  final result = await showDialog<(String, String)>(
    context: context,
    builder: (_) => const _ReportDialog(),
  );
  if (result == null || !context.mounted) {
    return;
  }
  final messenger = ScaffoldMessenger.of(context);
  try {
    final hidden = await apiService.reportMedia(token: token, id: mediaId, category: result.$1, reason: result.$2);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(hidden
            ? 'Thanks. This upload is hidden while our team reviews it.'
            : 'Thanks for your report. Our team will review it.'),
      ));
  } on ApiException catch (error) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(error.message)));
  }
}

class _ReportDialog extends StatefulWidget {
  const _ReportDialog();

  @override
  State<_ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends State<_ReportDialog> {
  String? _category;
  final TextEditingController _details = TextEditingController();

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Report upload'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text('Why are you reporting it?', style: TextStyle(color: _muted)),
            const SizedBox(height: 4),
            RadioGroup<String>(
              groupValue: _category,
              onChanged: (String? value) => setState(() => _category = value),
              child: Column(
                children: <Widget>[
                  for (final entry in _defaultReportCategories.entries)
                    RadioListTile<String>(
                      key: Key('report-${entry.key}'),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      value: entry.key,
                      activeColor: _pink,
                      title: Text(entry.value),
                    ),
                ],
              ),
            ),
            TextField(
              controller: _details,
              maxLength: 200,
              maxLines: 2,
              decoration: const InputDecoration(labelText: 'Details (optional)', border: OutlineInputBorder()),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(
          key: const Key('report-submit'),
          onPressed: _category == null ? null : () => Navigator.of(context).pop((_category!, _details.text.trim())),
          child: const Text('Report'),
        ),
      ],
    );
  }
}

// --- Buyer side: exclusive uploads on a member's profile ------------------

/// Locked private uploads a member sells, with unlock (wallet payment),
/// view (while access lasts) and report.
class ExclusiveUploadsSection extends StatefulWidget {
  const ExclusiveUploadsSection({
    super.key,
    required this.apiService,
    required this.token,
    required this.sellerId,
    required this.sellerName,
    this.viewerId,
  });

  final ApiService apiService;
  final String token;
  final int sellerId;
  final String sellerName;
  final int? viewerId;

  @override
  State<ExclusiveUploadsSection> createState() => _ExclusiveUploadsSectionState();
}

class _ExclusiveUploadsSectionState extends State<ExclusiveUploadsSection> {
  late Future<List<PaidMediaItem>> _items = _load();
  final Set<int> _buying = <int>{};

  Future<List<PaidMediaItem>> _load() => widget.apiService.mediaForSale(token: widget.token, userId: widget.sellerId);

  void _reload() {
    setState(() {
      _items = _load();
    });
  }

  void _show(String message, {SnackBarAction? action}) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message), action: action));
  }

  void _open(PaidMediaItem item) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => PaidMediaViewerScreen(
        apiService: widget.apiService,
        token: widget.token,
        item: item,
        watermark: 'Hookup member #${widget.viewerId ?? ''}',
      ),
    ));
  }

  Future<void> _unlock(PaidMediaItem item) async {
    final price = item.price;
    if (price == null || _buying.contains(item.id)) {
      return;
    }
    final kind = item.isVideo ? 'video' : 'photo';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text('Unlock this $kind?'),
        content: Text(
          '${formatNaira(price)} will be paid from your wallet balance. You can view and download it for '
          '${item.accessDays} days; after that you need to unlock it again. If it is removed before then, '
          'you are refunded in full.\n\n'
          'It is for your personal use only. Sharing, recording or reposting it is not allowed.',
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          FilledButton(
            key: const Key('confirm-unlock'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text('Pay ${formatNaira(price)}'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() => _buying.add(item.id));
    try {
      final purchase = await widget.apiService.purchaseMedia(
        token: widget.token,
        id: item.id,
        expectedPrice: price,
        idempotencyKey: newIdempotencyKey(),
      );
      if (!mounted) {
        return;
      }
      final until = purchase.expiresAt;
      _show(purchase.alreadyOwned
          ? 'You already have access${until != null ? ' until ${formatDate(until)}' : ''}.'
          : 'Unlocked${until != null ? ' until ${formatDate(until)}' : ''}. Reference ${purchase.reference}.');
      _reload();
      _open(PaidMediaItem(
        id: item.id,
        userId: item.userId,
        mediaType: item.mediaType,
        caption: item.caption,
        price: item.price,
        forSale: item.forSale,
        hasAccess: true,
        accessDays: item.accessDays,
        accessExpiresAt: until,
      ));
    } on ApiException catch (error) {
      final lowBalance = error.message.toLowerCase().contains('insufficient wallet balance');
      _show(
        error.message,
        action: lowBalance
            ? SnackBarAction(
                label: 'Top up',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => WalletScreen(token: widget.token, apiService: widget.apiService)),
                ),
              )
            : null,
      );
      if (error.message.toLowerCase().contains('price')) {
        _reload();
      }
    } finally {
      if (mounted) {
        setState(() => _buying.remove(item.id));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<PaidMediaItem>>(
      future: _items,
      builder: (BuildContext context, AsyncSnapshot<List<PaidMediaItem>> snapshot) {
        final items = snapshot.data ?? const <PaidMediaItem>[];
        // Nothing to sell: the section stays out of the way.
        if (snapshot.hasError || items.isEmpty) {
          return const SizedBox.shrink();
        }
        return Column(
          key: const Key('exclusive-uploads'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const SizedBox(height: 22),
            Row(
              children: <Widget>[
                const Icon(Icons.lock_outline, color: _pink),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Exclusive uploads', style: Theme.of(context).textTheme.titleLarge),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Private photos and videos ${widget.sellerName} shares with members who unlock them. '
              'Access lasts ${items.first.accessDays} days.',
              style: const TextStyle(color: _muted),
            ),
            const SizedBox(height: 10),
            for (final item in items)
              _LockedMediaCard(
                key: ValueKey<int>(item.id),
                item: item,
                busy: _buying.contains(item.id),
                onUnlock: () => _unlock(item),
                onView: () => _open(item),
                onReport: () => showReportMediaDialog(
                  context,
                  apiService: widget.apiService,
                  token: widget.token,
                  mediaId: item.id,
                ).then((_) => _reload()),
              ),
          ],
        );
      },
    );
  }
}

class _LockedMediaCard extends StatelessWidget {
  const _LockedMediaCard({
    super.key,
    required this.item,
    required this.busy,
    required this.onUnlock,
    required this.onView,
    required this.onReport,
  });

  final PaidMediaItem item;
  final bool busy;
  final VoidCallback onUnlock;
  final VoidCallback onView;
  final VoidCallback onReport;

  @override
  Widget build(BuildContext context) {
    final until = item.accessExpiresAt;
    final price = item.price;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: busy ? null : (item.hasAccess ? onView : onUnlock),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: <Widget>[
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(colors: <Color>[Color(0xFFF8BBD0), Color(0xFFE1BEE7)]),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  item.hasAccess
                      ? (item.isVideo ? Icons.play_circle_outline : Icons.image_outlined)
                      : Icons.lock_outline,
                  color: Colors.white,
                  size: 30,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      item.caption.isEmpty ? (item.isVideo ? 'Private video' : 'Private photo') : item.caption,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      item.hasAccess
                          ? 'Unlocked${until != null ? ' until ${formatDate(until)}' : ''}'
                          : '${item.isVideo ? 'Video' : 'Photo'} - ${item.accessDays}-day access',
                      key: Key('locked-media-status-${item.id}'),
                      style: TextStyle(fontSize: 12.5, color: item.hasAccess ? const Color(0xFF18794E) : _muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (busy)
                const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
              else if (item.hasAccess)
                OutlinedButton(key: Key('view-media-${item.id}'), onPressed: onView, child: const Text('View'))
              else if (price != null)
                FilledButton(
                  key: Key('unlock-media-${item.id}'),
                  style: FilledButton.styleFrom(backgroundColor: _pink),
                  onPressed: onUnlock,
                  child: Text(formatNaira(price)),
                ),
              PopupMenuButton<String>(
                tooltip: 'More',
                onSelected: (_) => onReport(),
                itemBuilder: (_) => const <PopupMenuEntry<String>>[
                  PopupMenuItem<String>(
                    value: 'report',
                    child: ListTile(leading: Icon(Icons.flag_outlined), title: Text('Report')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
