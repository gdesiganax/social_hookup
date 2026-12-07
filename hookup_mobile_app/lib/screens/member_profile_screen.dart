import 'package:material_ui/material_ui.dart';

import '../models/profile.dart';
import '../services/api_service.dart';
import '../widgets/profile_status.dart';
import '../widgets/app_network_image.dart';
import '../widgets/inline_video.dart';
import '../widgets/paid_media_widgets.dart';
import '../widgets/shell_menu.dart';

/// Opens member [userId]'s profile from a photo tapped elsewhere (a post,
/// comment or chat message). The screen opens straight away and loads the
/// full profile; [fallback] is the row that was tapped.
void openMemberProfile(
  BuildContext context, {
  required String token,
  required int userId,
  int? currentUserId,
  Map<String, dynamic> fallback = const <String, dynamic>{},
  ApiService? apiService,
}) {
  if (userId <= 0) {
    return;
  }
  final openConversation = ShellScope.maybeOf(context)?.openConversation;
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => MemberProfileLoader(
        token: token,
        userId: userId,
        currentUserId: currentUserId,
        fallback: fallback,
        apiService: apiService,
        onOpenConversation: openConversation,
      ),
    ),
  );
}

/// Loads a member's profile by id, then shows [MemberProfileScreen].
class MemberProfileLoader extends StatefulWidget {
  const MemberProfileLoader({
    super.key,
    required this.token,
    required this.userId,
    this.currentUserId,
    this.fallback = const <String, dynamic>{},
    this.apiService,
    this.onOpenConversation,
  });

  final String token;
  final int userId;
  final int? currentUserId;
  final Map<String, dynamic> fallback;
  final ApiService? apiService;
  final ValueChanged<int>? onOpenConversation;

  @override
  State<MemberProfileLoader> createState() => _MemberProfileLoaderState();
}

class _MemberProfileLoaderState extends State<MemberProfileLoader> {
  late final ApiService _apiService = widget.apiService ?? ApiService();
  late Future<Profile> _profileFuture = _load();

  Future<Profile> _load() => _apiService.memberProfile(
        token: widget.token,
        userId: widget.userId,
        fallback: widget.fallback,
      );

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Profile>(
      future: _profileFuture,
      builder: (BuildContext context, AsyncSnapshot<Profile> snapshot) {
        final profile = snapshot.data;
        if (profile != null) {
          return MemberProfileScreen(
            profile: profile,
            token: widget.token,
            currentUserId: widget.currentUserId,
            onOpenConversation: widget.onOpenConversation,
            apiService: _apiService,
          );
        }
        final name =
            _read(widget.fallback, <String>['display_name', 'username']);
        return Scaffold(
          appBar: AppBar(title: Text(name.isEmpty ? 'Profile' : name)),
          body: snapshot.hasError
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        _ProfileNotice(
                            message: friendlyErrorMessage(snapshot.error)),
                        ElevatedButton(
                          onPressed: () =>
                              setState(() => _profileFuture = _load()),
                          child: const Text('Try again'),
                        ),
                      ],
                    ),
                  ),
                )
              : const Center(child: CircularProgressIndicator()),
        );
      },
    );
  }
}

class MemberProfileScreen extends StatefulWidget {
  const MemberProfileScreen({
    super.key,
    required this.profile,
    required this.token,
    this.currentUserId,
    this.isMatch = false,
    this.onOpenConversation,
    this.apiService,
  });

  final Profile profile;
  final String token;

  /// The signed-in member; the Message button is hidden on their own profile.
  final int? currentUserId;

  /// True when opened from "Your matches".
  final bool isMatch;

  /// Opens the chat with the given conversation id (the shell's Messages
  /// tab). When null, the conversation is still created and the member is
  /// told to find it in Messages.
  final ValueChanged<int>? onOpenConversation;

  final ApiService? apiService;

  @override
  State<MemberProfileScreen> createState() => _MemberProfileScreenState();
}

class _MemberProfileScreenState extends State<MemberProfileScreen> {
  late final ApiService _apiService = widget.apiService ?? ApiService();
  late Future<List<Map<String, dynamic>>> _mediaFuture;
  late Future<Map<String, dynamic>> _walletFuture;
  bool _openingChat = false;

  bool get _canMessage =>
      widget.profile.userId > 0 &&
      widget.profile.userId != widget.currentUserId;

  /// Finds the existing one-to-one chat (or starts one) and opens it.
  Future<void> _message() async {
    if (_openingChat) {
      return;
    }
    setState(() => _openingChat = true);
    try {
      final conversationId = await _apiService.startDirectConversation(
        token: widget.token,
        userId: widget.profile.userId,
      );
      if (!mounted) {
        return;
      }
      final open = widget.onOpenConversation;
      if (open != null) {
        open(conversationId);
        return;
      }
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(
            'Chat with ${widget.profile.displayName} is ready in Messages.',
          ),
        ));
    } on ApiException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(error.message)));
      }
    } finally {
      if (mounted) {
        setState(() => _openingChat = false);
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _mediaFuture = _apiService.publicProfileMedia(
      token: widget.token,
      userId: widget.profile.userId,
    );
    _walletFuture = _apiService.walletSummary(
      token: widget.token,
      userId: widget.profile.userId,
    );
  }

  @override
  Widget build(BuildContext context) {
    final profile = widget.profile;
    final avatarUrl = _apiService.resolveMediaUrl(profile.avatarUrl);

    return Scaffold(
      appBar: AppBar(title: Text(profile.displayName)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Center(
            child: ProfileAvatar(
              imageUrl: avatarUrl,
              isOnline: profile.isOnline,
              isVerified: profile.hasSubmittedVerification,
              radius: 54,
            ),
          ),
          const SizedBox(height: 12),
          Center(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Flexible(
                  child: Text(
                    '${profile.displayName}, ${profile.age}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                  ),
                ),
                if (profile.isVerified) ...<Widget>[
                  const SizedBox(width: 8),
                  const Icon(Icons.verified, color: Color(0xFF1DA1F2)),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          Center(child: ProfileStatusBadges(profile: profile)),
          const SizedBox(height: 4),
          Center(
            child: Text(
              '@${profile.username} - ${profile.city}',
              style: const TextStyle(color: Color(0xFF6B5961)),
            ),
          ),
          if (_canMessage) ...<Widget>[
            const SizedBox(height: 16),
            SizedBox(
              height: 50,
              child: ElevatedButton.icon(
                key: const Key('member-profile-message'),
                onPressed: _openingChat ? null : _message,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFE91E63),
                  foregroundColor: Colors.white,
                ),
                icon: _openingChat
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.chat_bubble_outline),
                label: Text(
                  widget.isMatch
                      ? 'Message your match'
                      : 'Message ${profile.displayName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
          const SizedBox(height: 18),
          Text(profile.bio),
          const SizedBox(height: 22),
          FutureBuilder<Map<String, dynamic>>(
            future: _walletFuture,
            builder: (BuildContext context,
                AsyncSnapshot<Map<String, dynamic>> snapshot) {
              final wallet = snapshot.data ?? const <String, dynamic>{};
              return _WalletSummary(
                loading: snapshot.connectionState == ConnectionState.waiting,
                wallet: wallet,
                isOwner: widget.profile.userId > 0 &&
                    widget.profile.userId == widget.currentUserId,
              );
            },
          ),
          // Locked private uploads this member sells (hidden when none).
          if (_canMessage)
            ExclusiveUploadsSection(
              apiService: _apiService,
              token: widget.token,
              sellerId: profile.userId,
              sellerName: profile.displayName,
              viewerId: widget.currentUserId,
            ),
          const SizedBox(height: 22),
          Text(
            'Public media',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 10),
          FutureBuilder<List<Map<String, dynamic>>>(
            future: _mediaFuture,
            builder: (BuildContext context,
                AsyncSnapshot<List<Map<String, dynamic>>> snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(child: CircularProgressIndicator()),
                );
              }

              if (snapshot.hasError) {
                return _ProfileNotice(
                    message: friendlyErrorMessage(snapshot.error));
              }

              final media = snapshot.data ?? const <Map<String, dynamic>>[];
              if (media.isEmpty) {
                return const _ProfileNotice(
                  message: 'No public photos or videos yet.',
                );
              }

              return Column(
                children: <Widget>[
                  for (final item in media)
                    _ProfileMediaTile(
                      item: item,
                      resolveMediaUrl: _apiService.resolveMediaUrl,
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _WalletSummary extends StatelessWidget {
  const _WalletSummary({
    required this.loading,
    required this.wallet,
    required this.isOwner,
  });

  final bool loading;
  final Map<String, dynamic> wallet;

  /// Only the profile owner is told how to withdraw.
  final bool isOwner;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Icon(Icons.account_balance_wallet_outlined,
                    color: Color(0xFFE91E63)),
                const SizedBox(width: 8),
                Text(
                  'Wallet',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (loading)
              const LinearProgressIndicator()
            else if (wallet['visible'] == false || wallet.isEmpty)
              const Row(
                children: <Widget>[
                  Icon(Icons.lock_outline, size: 18, color: Color(0xFF6B5961)),
                  SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'This member keeps their wallet balance private.',
                      style: TextStyle(color: Color(0xFF6B5961)),
                    ),
                  ),
                ],
              )
            else
              Row(
                children: <Widget>[
                  Expanded(
                    child: _WalletMetric(
                      label: 'Cash',
                      value: _money(wallet['cash_balance']),
                    ),
                  ),
                  Expanded(
                    child: _WalletMetric(
                      label: 'Gifts',
                      value: _money(wallet['gift_balance']),
                    ),
                  ),
                  Expanded(
                    child: _WalletMetric(
                      label: 'Pending',
                      value: _money(wallet['pending_withdrawal']),
                    ),
                  ),
                ],
              ),
            if (isOwner) ...<Widget>[
              const SizedBox(height: 10),
              const Text(
                'Withdrawals are available from Wallet in the menu or on the website.',
                key: Key('wallet-withdrawal-note'),
                style: TextStyle(color: Color(0xFF6B5961)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _WalletMetric extends StatelessWidget {
  const _WalletMetric({
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: Color(0xFF6B5961)),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ],
    );
  }
}

class _ProfileMediaTile extends StatelessWidget {
  const _ProfileMediaTile({
    required this.item,
    required this.resolveMediaUrl,
  });

  final Map<String, dynamic> item;
  final String Function(String rawUrl) resolveMediaUrl;

  @override
  Widget build(BuildContext context) {
    final mediaType = _read(item, <String>['media_type']);
    final mediaUrl = resolveMediaUrl(_read(item, <String>['media_url']));
    final caption = _read(item, <String>['caption']);

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // Videos used to show only a play icon with no player behind it.
          if (mediaType == 'video')
            InlineVideo(url: mediaUrl)
          else
            AspectRatio(
              aspectRatio: 4 / 3,
              child: AppNetworkImage(url: mediaUrl),
            ),
          if (caption.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                caption,
                maxLines: mediaType == 'video' ? 2 : 3,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
      ),
    );
  }
}

class _ProfileNotice extends StatelessWidget {
  const _ProfileNotice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 22),
      child: Center(
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Color(0xFF6B5961)),
        ),
      ),
    );
  }
}

String _read(Map<String, dynamic> row, List<String> keys) {
  for (final key in keys) {
    final value = row[key];
    if (value != null && value.toString().trim().isNotEmpty) {
      return value.toString();
    }
  }
  return '';
}

String _money(dynamic value) {
  final amount = double.tryParse(value?.toString() ?? '') ?? 0;
  return 'NGN ${amount.toStringAsFixed(0)}';
}
