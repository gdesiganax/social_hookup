import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../models/profile.dart';
import '../services/api_service.dart';
import '../services/server_time.dart';
import '../widgets/feed_video.dart';
import '../widgets/profile_status.dart';
import 'member_profile_screen.dart';

/// Public videos members shared in the last 24 hours. Videos leave this feed
/// after 24 hours (the server stops returning them and the screen drops them
/// when their time runs out); the videos stay on the owners' profiles.
///
/// Shown full screen, one video per page: swipe up for the next one. The
/// video on screen plays by itself and pauses when swiped away.
class RecentVideosScreen extends StatefulWidget {
  const RecentVideosScreen({
    super.key,
    required this.token,
    required this.currentUserId,
    this.onOpenConversation,
    this.apiService,
    this.pageSize = 10,
  });

  final String token;
  final int currentUserId;

  /// Opens a chat in the Messages tab (from the shell).
  final ValueChanged<int>? onOpenConversation;
  final ApiService? apiService;
  final int pageSize;

  @override
  State<RecentVideosScreen> createState() => _RecentVideosScreenState();
}

class _RecentVideosScreenState extends State<RecentVideosScreen> {
  late final ApiService _api = widget.apiService ?? ApiService();
  final _pages = PageController();
  int _current = 0;

  /// True while another screen (a profile) is on top: nothing plays.
  bool _suspended = false;
  final List<Map<String, dynamic>> _videos = <Map<String, dynamic>>[];
  final Set<int> _ids = <int>{};
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _error;
  final Set<int> _messaging = <int>{};

  /// Seconds counted since each video arrived, keyed by id; expiry uses the
  /// server's seconds_left minus this, never the phone clock.
  final Map<int, int> _received = <int, int>{};
  int _ticks = 0;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _reload();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _pages.dispose();
    super.dispose();
  }

  static int _id(Map<String, dynamic> row) => int.tryParse('${row['id'] ?? ''}') ?? 0;

  int _secondsLeft(Map<String, dynamic> row) {
    final left = int.tryParse('${row['seconds_left'] ?? ''}') ?? 0;
    return left - (_ticks - (_received[_id(row)] ?? _ticks));
  }

  void _tick() {
    if (!mounted) {
      return;
    }
    _ticks += 1;
    final expired = _videos.where((Map<String, dynamic> v) => _secondsLeft(v) <= 0).toList();
    if (expired.isNotEmpty || _ticks % 60 == 0) {
      // Keep the video on screen in place when ones above it expire.
      final above = expired.where((Map<String, dynamic> v) => _videos.indexOf(v) < _current).length;
      setState(() {
        for (final video in expired) {
          _videos.remove(video);
        }
        _current = (_current - above).clamp(0, _videos.length);
      });
      if (above > 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _pages.hasClients) {
            _pages.jumpToPage(_current);
          }
        });
      }
      _maybeLoadMore();
    }
  }

  void _onPageChanged(int index) {
    setState(() => _current = index);
    _maybeLoadMore();
  }

  /// Fetch the next page when the member is within two videos of the end.
  void _maybeLoadMore() {
    if (_current >= _videos.length - 2) {
      _loadMore();
    }
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await _api.recentVideos(token: widget.token, limit: widget.pageSize);
      if (!mounted) {
        return;
      }
      setState(() {
        _videos.clear();
        _ids.clear();
        _add(page);
        _hasMore = page.length >= widget.pageSize;
        _loading = false;
        _current = 0;
      });
      if (_pages.hasClients) {
        _pages.jumpToPage(0);
      }
      _maybeLoadMore();
    } on ApiException catch (error) {
      if (mounted) {
        setState(() {
          _error = error.message;
          _loading = false;
        });
      }
    }
  }

  void _add(List<Map<String, dynamic>> page) {
    for (final row in page) {
      final id = _id(row);
      if (id > 0 && _ids.add(id)) {
        _received[id] = _ticks;
        _videos.add(row);
      }
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore || _videos.isEmpty) {
      return;
    }
    setState(() => _loadingMore = true);
    try {
      final oldest = _ids.reduce((int a, int b) => a < b ? a : b);
      final page = await _api.recentVideos(token: widget.token, limit: widget.pageSize, beforeId: oldest);
      if (mounted) {
        setState(() {
          _add(page);
          _hasMore = page.length >= widget.pageSize;
        });
      }
    } on ApiException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message)));
      }
    } finally {
      if (mounted) {
        setState(() => _loadingMore = false);
      }
    }
  }

  Future<void> _openProfile(Map<String, dynamic> row) async {
    setState(() => _suspended = true);
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => MemberProfileScreen(
        profile: Profile.fromJson(row),
        token: widget.token,
        currentUserId: widget.currentUserId,
        onOpenConversation: widget.onOpenConversation,
      ),
    ));
    if (mounted) {
      setState(() => _suspended = false);
    }
  }

  Future<void> _message(Map<String, dynamic> row) async {
    final ownerId = int.tryParse('${row['user_id'] ?? ''}') ?? 0;
    if (ownerId <= 0 || _messaging.contains(ownerId)) {
      return;
    }
    setState(() => _messaging.add(ownerId));
    try {
      final conversationId = await _api.startDirectConversation(token: widget.token, userId: ownerId);
      if (!mounted) {
        return;
      }
      final open = widget.onOpenConversation;
      if (open != null) {
        open(conversationId);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Chat with ${row['display_name'] ?? 'this member'} is ready in Messages.'),
        ));
      }
    } on ApiException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message)));
      }
    } finally {
      if (mounted) {
        setState(() => _messaging.remove(ownerId));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final immersive = !_loading && _error == null && _videos.isNotEmpty;
    return Scaffold(
      backgroundColor: immersive ? Colors.black : null,
      extendBodyBehindAppBar: immersive,
      appBar: AppBar(
        title: const Text('Recent Videos'),
        backgroundColor: immersive ? Colors.transparent : null,
        foregroundColor: immersive ? Colors.white : null,
        elevation: 0,
        scrolledUnderElevation: 0,
        actions: <Widget>[
          IconButton(tooltip: 'Refresh', onPressed: _reload, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: _body(),
    );
  }

  Widget _body() {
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
              OutlinedButton(onPressed: _reload, child: const Text('Try again')),
            ],
          ),
        ),
      );
    }
    if (_videos.isEmpty) {
      return RefreshIndicator(
        onRefresh: _reload,
        child: ListView(
          children: const <Widget>[
            SizedBox(height: 120),
            Icon(Icons.videocam_off_outlined, size: 48, color: Color(0xFF6B5961)),
            SizedBox(height: 12),
            Center(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 32),
                child: Text(
                  'No videos shared in the last 24 hours.\nShare one with the Share button at the bottom.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Color(0xFF6B5961)),
                ),
              ),
            ),
          ],
        ),
      );
    }
    return PageView.builder(
      key: const Key('recent-videos-pages'),
      controller: _pages,
      scrollDirection: Axis.vertical,
      onPageChanged: _onPageChanged,
      // One page per video, plus a last page for "loading" / "caught up".
      itemCount: _videos.length + 1,
      itemBuilder: (BuildContext context, int index) {
        if (index >= _videos.length) {
          return Center(
            child: _loadingMore || _hasMore
                ? const CircularProgressIndicator(key: Key('recent-videos-loading-more'), color: Colors.white)
                : const Text(
                    'You are all caught up.',
                    style: TextStyle(color: Colors.white70, fontSize: 16),
                  ),
          );
        }
        final video = _videos[index];
        final ownerId = int.tryParse('${video['user_id'] ?? ''}') ?? 0;
        return _VideoPage(
          key: ValueKey<int>(_id(video)),
          video: video,
          videoUrl: _api.resolveMediaUrl('${video['media_url'] ?? ''}'),
          avatarUrl: _api.resolveMediaUrl('${video['avatar_url'] ?? ''}'),
          active: index == _current && !_suspended,
          secondsLeft: _secondsLeft(video),
          isMine: ownerId == widget.currentUserId,
          messaging: _messaging.contains(ownerId),
          onOpenProfile: () => _openProfile(video),
          onMessage: () => _message(video),
        );
      },
    );
  }
}

class _VideoPage extends StatelessWidget {
  const _VideoPage({
    super.key,
    required this.video,
    required this.videoUrl,
    required this.avatarUrl,
    required this.active,
    required this.secondsLeft,
    required this.isMine,
    required this.messaging,
    required this.onOpenProfile,
    required this.onMessage,
  });

  final Map<String, dynamic> video;
  final String videoUrl;
  final String avatarUrl;
  final bool active;
  final int secondsLeft;
  final bool isMine;
  final bool messaging;
  final VoidCallback onOpenProfile;
  final VoidCallback onMessage;

  static const _shadow = <Shadow>[Shadow(blurRadius: 6, color: Colors.black54)];

  @override
  Widget build(BuildContext context) {
    final name = '${video['display_name'] ?? 'Member'}';
    final username = '${video['username'] ?? ''}';
    final postedAt = parseServerTime(video['created_at']);
    final caption = '${video['caption'] ?? ''}'.trim();
    final hoursLeft = (secondsLeft / 3600).ceil();
    final bottom = MediaQuery.paddingOf(context).bottom;

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        FeedVideo(url: videoUrl, active: active),
        // Shades the bottom so the white text stays readable on any video.
        const Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: 300,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[Colors.transparent, Color(0xCC000000)],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: 14,
          right: 14,
          bottom: bottom + 18,
          child: DefaultTextStyle.merge(
            style: const TextStyle(color: Colors.white, shadows: _shadow),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: InkWell(
                        key: Key('video-owner-${video['id']}'),
                        onTap: onOpenProfile,
                        child: Row(
                          children: <Widget>[
                            ProfileAvatar(
                              imageUrl: avatarUrl,
                              isOnline: false,
                              isVerified: '${video['verification_status'] ?? ''}'.isNotEmpty,
                              radius: 22,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                                  ),
                                  Text(
                                    <String>[
                                      if (username.isNotEmpty) '@$username',
                                      if (postedAt != null) formatDateTime(postedAt),
                                    ].join(' - '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12, color: Colors.white70),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Tooltip(
                      message: 'Leaves Recent Videos in about $hoursLeft h',
                      child: Text('${hoursLeft}h left', style: const TextStyle(fontSize: 12, color: Colors.white70)),
                    ),
                  ],
                ),
                if (caption.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 10),
                  Text(caption, maxLines: 3, overflow: TextOverflow.ellipsis),
                ],
                const SizedBox(height: 8),
                // Wraps instead of overflowing on narrow screens / large text.
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    OutlinedButton.icon(
                      key: Key('video-profile-${video['id']}'),
                      onPressed: onOpenProfile,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white70),
                      ),
                      icon: const Icon(Icons.person_outline),
                      label: const Text('View profile'),
                    ),
                    if (!isMine)
                      FilledButton.icon(
                        key: Key('video-message-${video['id']}'),
                        onPressed: messaging ? null : onMessage,
                        icon: messaging
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.chat_bubble_outline, size: 18),
                        label: const Text('Message'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
