import 'package:material_ui/material_ui.dart';

import '../services/api_service.dart';
import '../services/notification_service.dart';
import '../widgets/profile_status.dart';
import '../services/server_time.dart';

/// In-app notification centre: everything that concerned the member, newest
/// first. Tapping an item marks it read and opens the related screen.
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({
    super.key,
    required this.token,
    this.onUnreadCountChanged,
    this.apiService,
  });

  final String token;
  final ValueChanged<int>? onUnreadCountChanged;

  /// Injected in tests; a default client is created otherwise.
  final ApiService? apiService;

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  static const int _pageSize = 30;

  late final ApiService _apiService = widget.apiService ?? ApiService();
  final List<Map<String, dynamic>> _items = <Map<String, dynamic>>[];
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    NotificationService.instance.activitySignal.addListener(_refresh);
    _refresh();
  }

  @override
  void dispose() {
    NotificationService.instance.activitySignal.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final page = await _apiService.notifications(widget.token, limit: _pageSize);
      if (!mounted) {
        return;
      }
      setState(() {
        _items
          ..clear()
          ..addAll(page.items);
        _hasMore = page.items.length == _pageSize;
        _loading = false;
        _error = null;
      });
      widget.onUnreadCountChanged?.call(page.unreadCount);
    } on ApiException catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = error.message;
        });
      }
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _items.isEmpty) {
      return;
    }
    setState(() => _loadingMore = true);
    try {
      final page = await _apiService.notifications(
        widget.token,
        limit: _pageSize,
        beforeId: _id(_items.last),
      );
      if (mounted) {
        setState(() {
          _items.addAll(page.items);
          _hasMore = page.items.length == _pageSize;
        });
      }
    } on ApiException catch (error) {
      _show(error.message);
    } finally {
      if (mounted) {
        setState(() => _loadingMore = false);
      }
    }
  }

  Future<void> _markAllRead() async {
    try {
      final unread = await _apiService.markNotificationsRead(token: widget.token);
      widget.onUnreadCountChanged?.call(unread);
      await _refresh();
    } on ApiException catch (error) {
      _show(error.message);
    }
  }

  Future<void> _open(Map<String, dynamic> item) async {
    final id = _id(item);
    if (item['is_read'] != true) {
      setState(() => item['is_read'] = true);
      try {
        final unread =
            await _apiService.markNotificationsRead(token: widget.token, ids: <int>[id]);
        widget.onUnreadCountChanged?.call(unread);
      } on ApiException {
        // Navigation still works; the item will show as unread next refresh.
      }
    }
    final data = item['data'];
    if (data is Map) {
      NotificationService.instance
          .openFromCentre(Map<String, dynamic>.from(data), id);
    }
  }

  Future<void> _openSettings() async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (_) => _NotificationSettingsSheet(
        apiService: _apiService,
        token: widget.token,
      ),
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

  static int _id(Map<String, dynamic> item) =>
      int.tryParse('${item['id']}') ?? 0;

  @override
  Widget build(BuildContext context) {
    final hasUnread = _items.any((Map<String, dynamic> i) => i['is_read'] != true);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: <Widget>[
          if (hasUnread)
            TextButton(
              onPressed: _markAllRead,
              child: const Text('Mark all read'),
            ),
          IconButton(
            tooltip: 'Notification settings',
            onPressed: _openSettings,
            icon: const Icon(Icons.tune),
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
    if (_error != null && _items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(_error!),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _refresh, child: const Text('Try again')),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _refresh,
      child: _items.isEmpty
          ? ListView(
              children: const <Widget>[
                SizedBox(height: 120),
                Icon(Icons.notifications_none, size: 56, color: Color(0xFFB9A5AE)),
                SizedBox(height: 12),
                Center(
                  child: Text(
                    'No notifications yet.',
                    style: TextStyle(color: Color(0xFF6B5961)),
                  ),
                ),
              ],
            )
          : ListView.separated(
              itemCount: _items.length + (_hasMore ? 1 : 0),
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (BuildContext context, int index) {
                if (index == _items.length) {
                  return Padding(
                    padding: const EdgeInsets.all(12),
                    child: Center(
                      child: _loadingMore
                          ? const CircularProgressIndicator()
                          : TextButton(
                              onPressed: _loadMore,
                              child: const Text('Load more'),
                            ),
                    ),
                  );
                }
                final item = _items[index];
                return _NotificationTile(
                  item: item,
                  avatarUrl: _apiService.resolveMediaUrl(
                    (item['actor_avatar_url'] ?? '').toString(),
                  ),
                  onTap: () => _open(item),
                );
              },
            ),
    );
  }
}

class _NotificationTile extends StatelessWidget {
  const _NotificationTile({
    required this.item,
    required this.avatarUrl,
    required this.onTap,
  });

  final Map<String, dynamic> item;
  final String avatarUrl;
  final VoidCallback onTap;

  static IconData _icon(String category, String type) {
    if (type.startsWith('transport')) {
      return Icons.local_taxi;
    }
    switch (category) {
      case 'messages':
        return Icons.chat_bubble;
      case 'social':
        return type == 'match' ? Icons.favorite : Icons.thumb_up;
      case 'transactions':
        return Icons.account_balance_wallet;
      default:
        return Icons.verified_user;
    }
  }

  @override
  Widget build(BuildContext context) {
    final unread = item['is_read'] != true;
    final hasActor = item['actor_id'] != null && avatarUrl.isNotEmpty;
    final category = (item['category'] ?? '').toString();
    final type = (item['type'] ?? '').toString();

    return Material(
      color: unread ? const Color(0xFFFFF4F8) : Colors.white,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              hasActor
                  ? ProfileAvatar(
                      imageUrl: avatarUrl,
                      isOnline: false,
                      isVerified: false,
                      radius: 20,
                    )
                  : CircleAvatar(
                      radius: 20,
                      backgroundColor: const Color(0xFFFCE4EC),
                      child: Icon(_icon(category, type),
                          color: const Color(0xFFE91E63), size: 20),
                    ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      (item['title'] ?? '').toString(),
                      style: TextStyle(
                        fontWeight: unread ? FontWeight.w800 : FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      (item['body'] ?? '').toString(),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Color(0xFF4A3A42)),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      relativeTime(parseServerTime(item['created_at'])),
                      style: const TextStyle(fontSize: 12, color: Color(0xFF8A7A81)),
                    ),
                  ],
                ),
              ),
              if (unread)
                const Padding(
                  padding: EdgeInsets.only(left: 8, top: 6),
                  child: CircleAvatar(radius: 4, backgroundColor: Color(0xFFE91E63)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "just now", "5 min ago", "3 h ago", "yesterday", "12 Nov".
String relativeTime(DateTime? time, {DateTime? now}) {
  if (time == null) {
    return '';
  }
  final current = now ?? DateTime.now();
  final diff = current.difference(time);
  if (diff.inSeconds < 60) {
    return 'just now';
  }
  if (diff.inMinutes < 60) {
    return '${diff.inMinutes} min ago';
  }
  if (diff.inHours < 24) {
    return '${diff.inHours} h ago';
  }
  if (diff.inDays == 1) {
    return 'yesterday';
  }
  if (diff.inDays < 7) {
    return '${diff.inDays} days ago';
  }
  const months = <String>[
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${time.day} ${months[time.month - 1]}'
      '${time.year == current.year ? '' : ' ${time.year}'}';
}

class _NotificationSettingsSheet extends StatefulWidget {
  const _NotificationSettingsSheet({
    required this.apiService,
    required this.token,
  });

  final ApiService apiService;
  final String token;

  @override
  State<_NotificationSettingsSheet> createState() =>
      _NotificationSettingsSheetState();
}

class _NotificationSettingsSheetState extends State<_NotificationSettingsSheet> {
  static const List<(String, String, String)> _options = <(String, String, String)>[
    ('messages', 'Messages', 'New chat messages'),
    ('social', 'Likes, comments and matches', 'Interactions with your posts and profile'),
    ('transactions', 'Payments and wallet', 'Transport payments, gifts, top-ups and withdrawals'),
    ('engagement', 'People online', 'When members you might like are online'),
  ];

  Map<String, bool>? _prefs;
  String? _error;
  String? _saving;

  @override
  void initState() {
    super.initState();
    widget.apiService.notificationPreferences(widget.token).then(
      (Map<String, bool> prefs) {
        if (mounted) {
          setState(() => _prefs = prefs);
        }
      },
      onError: (Object error) {
        if (mounted) {
          setState(() => _error = friendlyErrorMessage(error));
        }
      },
    );
  }

  Future<void> _toggle(String key, bool value) async {
    setState(() {
      _saving = key;
      _prefs = <String, bool>{...?_prefs, key: value};
    });
    try {
      final saved = await widget.apiService.setNotificationPreference(
        token: widget.token,
        key: key,
        enabled: value,
      );
      if (mounted) {
        setState(() => _prefs = saved);
      }
      if (value) {
        await NotificationService.instance.registerForUser(
          apiService: widget.apiService,
          authToken: widget.token,
        );
      }
    } on ApiException catch (error) {
      if (mounted) {
        setState(() {
          _prefs = <String, bool>{...?_prefs, key: !value};
          _error = error.message;
        });
      }
    } finally {
      if (mounted) {
        setState(() => _saving = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = _prefs;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Text(
                'Phone notifications',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                'Everything still appears in this notification centre. '
                'Account security alerts are always sent.',
                style: TextStyle(color: Color(0xFF6B5961)),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(_error!, style: const TextStyle(color: Colors.red)),
              ),
            if (prefs == null && _error == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              ),
            if (prefs != null)
              for (final (key, title, subtitle) in _options)
                SwitchListTile(
                  activeThumbColor: const Color(0xFFE91E63),
                  title: Text(title),
                  subtitle: Text(subtitle),
                  value: prefs[key] ?? true,
                  onChanged: _saving == null ? (bool v) => _toggle(key, v) : null,
                ),
          ],
        ),
      ),
    );
  }
}
