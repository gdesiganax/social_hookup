import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/paid_media.dart';
import '../models/profile.dart';
import '../services/api_service.dart';
import '../services/post_media_picker.dart';
import '../services/server_time.dart';

const Color _pink = Color(0xFFE91E63);
const Color _muted = Color(0xFF6B5961);

/// Verification status card on the profile page, with the button that opens
/// the verification form (the website's "Nigeria NIN verification" modal).
class VerificationSection extends StatelessWidget {
  const VerificationSection({
    super.key,
    required this.verification,
    required this.loading,
    required this.onVerify,
  });

  final VerificationInfo? verification;
  final bool loading;
  final VoidCallback onVerify;

  @override
  Widget build(BuildContext context) {
    final v = verification;
    final (Color color, IconData icon, String title, String body) = switch (v?.status) {
      'verified' => (
          const Color(0xFF18794E),
          Icons.verified,
          'Verified profile',
          'Your phone, address and NIN were approved. You can sell eligible private uploads.',
        ),
      'pending' => (
          const Color(0xFFB26A00),
          Icons.hourglass_top,
          'Verification under review',
          'An admin is reviewing your details${v?.submittedAt != null ? ' (submitted ${formatDate(v!.submittedAt!)})' : ''}. '
              'You will get a notification when it is done.',
        ),
      'rejected' => (
          const Color(0xFFB3261E),
          Icons.error_outline,
          'Verification not approved',
          '${v?.rejectionReason ?? 'Your details could not be approved.'} Please check them and submit again.',
        ),
      _ => (
          _muted,
          Icons.shield_outlined,
          'Get verified',
          'Verify your identity to earn the verified badge, build trust and sell private uploads.',
        ),
    };
    final canSubmit = v == null || v.isRejected;
    return Card(
      key: const Key('verification-section'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(icon, color: color),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(title,
                      key: const Key('verification-status-title'),
                      style: TextStyle(fontWeight: FontWeight.w800, color: color, fontSize: 16)),
                ),
                if (v != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      v.status[0].toUpperCase() + v.status.substring(1),
                      style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 12),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(body, style: const TextStyle(color: _muted)),
            if (loading) ...<Widget>[
              const SizedBox(height: 10),
              const LinearProgressIndicator(),
            ] else if (canSubmit) ...<Widget>[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  key: const Key('open-verification'),
                  style: FilledButton.styleFrom(backgroundColor: _pink),
                  onPressed: onVerify,
                  icon: const Icon(Icons.shield_outlined),
                  label: Text(v == null ? 'Verify my profile' : 'Update and resubmit'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Opens the verification form. Returns the submitted verification, or null
/// when closed.
Future<VerificationInfo?> showVerificationSheet({
  required BuildContext context,
  required ApiService apiService,
  required String token,
  VerificationInfo? previous,
  String defaultCity = '',
  Future<PickedPostImage?> Function()? pickDocument,
}) {
  return showModalBottomSheet<VerificationInfo>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (_) => VerificationSheet(
      apiService: apiService,
      token: token,
      previous: previous,
      defaultCity: defaultCity,
      pickDocument: pickDocument,
    ),
  );
}

/// Same fields and checks as the website: phone, 11-digit NIN, address,
/// city, state and a photo of the NIN document. The server validates again.
class VerificationSheet extends StatefulWidget {
  const VerificationSheet({
    super.key,
    required this.apiService,
    required this.token,
    this.previous,
    this.defaultCity = '',
    this.pickDocument,
  });

  final ApiService apiService;
  final String token;
  final VerificationInfo? previous;
  final String defaultCity;
  final Future<PickedPostImage?> Function()? pickDocument;

  @override
  State<VerificationSheet> createState() => _VerificationSheetState();
}

class _VerificationSheetState extends State<VerificationSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _phone = TextEditingController(text: widget.previous?.phoneNumber ?? '');
  late final TextEditingController _nin = TextEditingController(text: widget.previous?.ninNumber ?? '');
  late final TextEditingController _address = TextEditingController(text: widget.previous?.addressLine ?? '');
  late final TextEditingController _city =
      TextEditingController(text: widget.previous?.city ?? widget.defaultCity);
  late final TextEditingController _state = TextEditingController(text: widget.previous?.state ?? '');
  PickedPostImage? _document;
  String? _documentError;
  String? _error;
  bool _submitting = false;

  @override
  void dispose() {
    for (final controller in <TextEditingController>[_phone, _nin, _address, _city, _state]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _pickDocument() async {
    try {
      final picked = await (widget.pickDocument ?? pickPostImage)();
      if (picked != null && mounted) {
        setState(() {
          _document = picked;
          _documentError = null;
        });
      }
    } catch (error) {
      debugPrint('Document picker failed: $error');
      if (mounted) {
        setState(() => _documentError = 'Could not open that image. Try another one.');
      }
    }
  }

  Future<void> _submit() async {
    final formOk = _formKey.currentState?.validate() ?? false;
    final document = _document;
    if (document == null) {
      setState(() => _documentError = 'Add a clear photo of your NIN slip or card.');
    }
    if (!formOk || document == null) {
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final result = await widget.apiService.submitVerification(
        token: widget.token,
        phoneNumber: _phone.text,
        addressLine: _address.text,
        city: _city.text,
        state: _state.text,
        ninNumber: _nin.text,
        documentBytes: document.bytes,
        documentName: document.name,
        documentMimeType: document.mimeType,
      );
      if (mounted) {
        Navigator.of(context).pop(result);
      }
    } on ApiException catch (error) {
      if (mounted) {
        setState(() => _error = error.message);
      }
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  static InputDecoration _decoration(String label, {String? hint}) =>
      InputDecoration(labelText: label, hintText: hint, border: const OutlineInputBorder());

  static String? _required(String? value, String label) =>
      (value ?? '').trim().isEmpty ? 'Enter your $label.' : null;

  @override
  Widget build(BuildContext context) {
    final document = _document;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(color: const Color(0xFFDDD0D6), borderRadius: BorderRadius.circular(2)),
                ),
              ),
              const SizedBox(height: 14),
              const Text('ACCOUNT VERIFICATION',
                  style: TextStyle(fontSize: 11.5, letterSpacing: 1.1, color: _pink, fontWeight: FontWeight.w800)),
              const SizedBox(height: 2),
              Text('Nigeria NIN verification',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              const Text(
                'An admin checks your phone, address and NIN document. Your document is stored privately '
                'and is only seen by the review team.',
                style: TextStyle(color: _muted),
              ),
              const SizedBox(height: 16),
              TextFormField(
                key: const Key('verify-phone'),
                controller: _phone,
                keyboardType: TextInputType.phone,
                maxLength: 40,
                inputFormatters: <TextInputFormatter>[FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]'))],
                decoration: _decoration('Phone number', hint: '+234...'),
                validator: (String? v) =>
                    (v ?? '').replaceAll(RegExp(r'[^0-9+]'), '').length < 8 ? 'Enter a valid phone number.' : null,
              ),
              const SizedBox(height: 4),
              TextFormField(
                key: const Key('verify-nin'),
                controller: _nin,
                keyboardType: TextInputType.number,
                maxLength: 11,
                inputFormatters: <TextInputFormatter>[FilteringTextInputFormatter.digitsOnly],
                decoration: _decoration('NIN', hint: '11 digits'),
                validator: (String? v) => (v ?? '').trim().length != 11 ? 'Your NIN has 11 digits.' : null,
              ),
              const SizedBox(height: 4),
              TextFormField(
                key: const Key('verify-address'),
                controller: _address,
                maxLength: 255,
                decoration: _decoration('Home address'),
                validator: (String? v) => _required(v, 'address'),
              ),
              const SizedBox(height: 4),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: TextFormField(
                      key: const Key('verify-city'),
                      controller: _city,
                      maxLength: 120,
                      decoration: _decoration('City'),
                      validator: (String? v) => _required(v, 'city'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextFormField(
                      key: const Key('verify-state'),
                      controller: _state,
                      maxLength: 120,
                      decoration: _decoration('State'),
                      validator: (String? v) => _required(v, 'state'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              OutlinedButton.icon(
                key: const Key('verify-document'),
                onPressed: _submitting ? null : _pickDocument,
                style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
                icon: Icon(document == null ? Icons.badge_outlined : Icons.check_circle, color: document == null ? null : const Color(0xFF18794E)),
                label: Text(document == null ? 'Add photo of NIN document' : 'Document added - tap to change'),
              ),
              if (document != null) ...<Widget>[
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.memory(document.bytes, height: 120, fit: BoxFit.cover),
                ),
              ],
              if (_documentError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(_documentError!, style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12.5)),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(_error!, key: const Key('verify-error'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ),
              const SizedBox(height: 18),
              SizedBox(
                height: 50,
                child: FilledButton.icon(
                  key: const Key('verify-submit'),
                  style: FilledButton.styleFrom(backgroundColor: _pink),
                  onPressed: _submitting ? null : _submit,
                  icon: _submitting
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.send),
                  label: const Text('Submit for review'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Encourages members to get more from their profile: complete it, sell
/// eligible private uploads, receive gifts and share short videos.
class ProfileTipsCard extends StatelessWidget {
  const ProfileTipsCard({
    super.key,
    required this.profile,
    required this.verified,
    this.keepPercent = 90,
    this.onOpenUploads,
    this.onOpenRecentVideos,
  });

  final Profile? profile;
  final bool verified;

  /// Share of each sale the uploader keeps (100 minus the platform fee).
  final int keepPercent;
  final VoidCallback? onOpenUploads;
  final VoidCallback? onOpenRecentVideos;

  @override
  Widget build(BuildContext context) {
    final p = profile;
    final checks = <bool>[
      (p?.avatarUrl ?? '').trim().isNotEmpty,
      (p?.bio ?? '').trim().length >= 20,
      (p?.city ?? '').trim().isNotEmpty,
      verified,
    ];
    final done = checks.where((bool c) => c).length;
    final progress = done / checks.length;
    return Card(
      key: const Key('profile-tips-card'),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            decoration: const BoxDecoration(
              gradient: LinearGradient(colors: <Color>[Color(0xFFE91E63), Color(0xFFAD1457)]),
            ),
            child: Row(
              children: <Widget>[
                const Icon(Icons.auto_awesome, color: Colors.white),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text('Get more from your profile',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16)),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          key: const Key('profile-completion'),
                          value: progress,
                          minHeight: 6,
                          backgroundColor: Colors.white24,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text('Profile ${(progress * 100).round()}% complete',
                          style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          _Tip(
            icon: Icons.account_circle_outlined,
            done: checks[0] && checks[1],
            title: 'Complete your profile',
            body: 'Add a clear photo of your face and a short bio. Complete profiles get far more matches.',
          ),
          _Tip(
            icon: Icons.sell_outlined,
            done: false,
            title: 'Earn from private uploads',
            body: verified
                ? 'Set a price on private photos or videos of yourself in My Uploads. You keep $keepPercent% of every sale.'
                : 'Get verified, then set a price on private photos or videos of yourself. You keep $keepPercent% of every sale.',
            actionLabel: onOpenUploads == null ? null : 'My Uploads',
            onAction: onOpenUploads,
          ),
          const _Tip(
            icon: Icons.card_giftcard,
            done: false,
            title: 'Receive gifts',
            body: 'Members can send you gifts in chat. Gifts land in your wallet and can be converted to cash.',
          ),
          _Tip(
            icon: Icons.videocam_outlined,
            done: false,
            title: 'Share short videos',
            body: 'Public videos appear in Recent Videos for 24 hours. Post often to get noticed.',
            actionLabel: onOpenRecentVideos == null ? null : 'Recent Videos',
            onAction: onOpenRecentVideos,
            last: true,
          ),
        ],
      ),
    );
  }
}

class _Tip extends StatelessWidget {
  const _Tip({
    required this.icon,
    required this.done,
    required this.title,
    required this.body,
    this.actionLabel,
    this.onAction,
    this.last = false,
  });

  final IconData icon;
  final bool done;
  final String title;
  final String body;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool last;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      decoration: BoxDecoration(
        border: last ? null : const Border(bottom: BorderSide(color: Color(0xFFF1E7EC))),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(done ? Icons.check_circle : icon, color: done ? const Color(0xFF18794E) : _pink, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(body, style: const TextStyle(color: _muted, fontSize: 13)),
              ],
            ),
          ),
          if (actionLabel != null && onAction != null)
            TextButton(onPressed: onAction, child: Text(actionLabel!)),
        ],
      ),
    );
  }
}
