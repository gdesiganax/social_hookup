import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../config/app_config.dart';
import '../models/user.dart';
import '../services/api_service.dart';
import '../services/notification_service.dart';
import '../services/share_service.dart';
import '../widgets/share_media_sheet.dart';
import '../widgets/shell_menu.dart';
import 'dashboard_screen.dart';
import 'guest_home_screen.dart';
import 'matches_screen.dart';
import 'messages_screen.dart';
import 'my_uploads_screen.dart';
import 'notifications_screen.dart';
import 'profile_screen.dart';
import 'recent_videos_screen.dart';
import 'transport_payments_screen.dart';
import 'wallet_screen.dart';

class AuthenticatedShellScreen extends StatefulWidget {
  const AuthenticatedShellScreen({
    super.key,
    required this.user,
    required this.token,
    this.onLogout,
  });

  final User user;
  final String token;
  final Future<void> Function()? onLogout;

  @override
  State<AuthenticatedShellScreen> createState() =>
      _AuthenticatedShellScreenState();
}

class _AuthenticatedShellScreenState extends State<AuthenticatedShellScreen>
    with WidgetsBindingObserver {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _apiService = ApiService();

  Timer? _notificationTimer;
  String _lastPostSignature = '';
  String _lastConversationSignature = '';
  bool _hasNotificationBaseline = false;
  int _newPostCount = 0;
  int _newMessageCount = 0;
  int _selectedIndex = 1;
  bool _loggingOut = false;

  /// null while loading or when the server does not support preferences.
  bool? _engagementNotificationsEnabled;
  bool _savingNotificationPreference = false;

  /// Unread items in the notification centre (bell badge).
  int _unreadNotifications = 0;

  /// Asks the Messages tab to open a conversation (0 = just show the list).
  final ValueNotifier<int?> _openConversationRequest = ValueNotifier<int?>(null);

  /// Download link from the server's APP_DOWNLOAD_URL (loaded on demand).
  String? _serverDownloadUrl;
  bool _sharing = false;

  void _select(int index) {
    setState(() {
      _selectedIndex = index;
      if (index == 1) {
        _newPostCount = 0;
      }
      if (index == 3) {
        _newMessageCount = 0;
      }
    });
    if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
      Navigator.of(context).pop();
    }
  }

  @override
  void initState() {
    super.initState();
    _checkNotifications();
    _notificationTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _checkNotifications(showToast: true),
    );

    final notifications = NotificationService.instance;
    notifications.pendingTarget.addListener(_openPendingNotificationTarget);
    notifications.activitySignal.addListener(_refreshUnreadCount);
    _refreshUnreadCount();
    // A notification tapped while the app was closed is handled once the
    // first frame (and the Navigator) exists.
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _openPendingNotificationTarget();
    });
    notifications.registerForUser(
      apiService: _apiService,
      authToken: widget.token,
    );
    _loadNotificationPreference();
  }

  @override
  void dispose() {
    _notificationTimer?.cancel();
    NotificationService.instance.pendingTarget
        .removeListener(_openPendingNotificationTarget);
    NotificationService.instance.activitySignal
        .removeListener(_refreshUnreadCount);
    WidgetsBinding.instance.removeObserver(this);
    _openConversationRequest.dispose();
    super.dispose();
  }

  void _openMenu() {
    _scaffoldKey.currentState?.openDrawer();
  }

  void _closeMenu() {
    if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
      Navigator.of(context).pop();
    }
  }

  /// Notifications may have been read on the website meanwhile (shared
  /// read status), so refresh the badge when the app comes back.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshUnreadCount();
    }
  }

  Future<void> _refreshUnreadCount() async {
    try {
      final count = await _apiService.unreadNotificationCount(widget.token);
      if (mounted && count != _unreadNotifications) {
        setState(() => _unreadNotifications = count);
      }
    } on ApiException {
      // Best effort; older servers have no notification centre.
    }
  }

  void _setUnreadCount(int count) {
    if (mounted && count != _unreadNotifications) {
      setState(() => _unreadNotifications = count);
    }
  }

  void _openNotifications() {
    _closeMenu();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NotificationsScreen(
          token: widget.token,
          onUnreadCountChanged: _setUnreadCount,
        ),
      ),
    );
  }

  void _openPendingNotificationTarget() {
    final pending = NotificationService.instance.pendingTarget;
    final route = pending.value;
    if (route == null || !mounted || _loggingOut) {
      return;
    }
    pending.value = null;

    // A tapped phone notification counts as read.
    final notificationId = route.notificationId;
    if (notificationId != null) {
      _apiService
          .markNotificationsRead(token: widget.token, ids: <int>[notificationId])
          .then(_setUnreadCount, onError: (Object _) {});
    }

    // Return to the shell from any pushed screen, then go to the target.
    Navigator.of(context).popUntil((Route<dynamic> r) => r.isFirst);
    switch (route.target) {
      case NotificationTarget.home:
        _select(0);
      case NotificationTarget.dashboard:
        _select(1);
      case NotificationTarget.matches:
        _select(2);
      case NotificationTarget.profile:
        _select(4);
      case NotificationTarget.messages:
        _select(3);
        _openConversationRequest.value = route.conversationId ?? 0;
      case NotificationTarget.wallet:
        _openWallet();
      case NotificationTarget.post:
        final postId = route.postId;
        if (postId == null) {
          _select(1);
          return;
        }
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PostDetailScreen(
              postId: postId,
              user: widget.user,
              token: widget.token,
            ),
          ),
        );
      case NotificationTarget.transport:
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => TransportPaymentsScreen(token: widget.token),
          ),
        );
      case NotificationTarget.notifications:
        _openNotifications();
    }
  }

  Future<void> _loadNotificationPreference() async {
    try {
      final enabled =
          await _apiService.engagementNotificationsEnabled(widget.token);
      if (mounted) {
        setState(() => _engagementNotificationsEnabled = enabled);
      }
    } on ApiException catch (error) {
      debugPrint('Notification preference unavailable: $error');
    }
  }

  Future<void> _setNotificationPreference(bool enabled) async {
    final previous = _engagementNotificationsEnabled;
    if (_savingNotificationPreference || previous == null) {
      return;
    }
    setState(() {
      _engagementNotificationsEnabled = enabled;
      _savingNotificationPreference = true;
    });

    try {
      final saved = await _apiService.setEngagementNotificationsEnabled(
        token: widget.token,
        enabled: enabled,
      );
      if (!mounted) {
        return;
      }
      setState(() => _engagementNotificationsEnabled = saved);
      if (saved) {
        // Re-asks for the system permission if it was denied earlier.
        await NotificationService.instance.registerForUser(
          apiService: _apiService,
          authToken: widget.token,
        );
      }
    } on ApiException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() => _engagementNotificationsEnabled = previous);
      _showSnackBar(error.message);
    } finally {
      if (mounted) {
        setState(() => _savingNotificationPreference = false);
      }
    }
  }

  Future<void> _shareApp() async {
    _closeMenu();
    if (_sharing) {
      return;
    }
    setState(() => _sharing = true);
    try {
      if (AppConfig.appDownloadUrl.isEmpty && _serverDownloadUrl == null) {
        try {
          final config = await _apiService.appConfig();
          _serverDownloadUrl =
              (config['app_download_url'] ?? '').toString().trim();
        } on ApiException catch (error) {
          debugPrint('App config unavailable: $error');
        }
      }
      final downloadUrl =
          AppConfig.resolveDownloadUrl(serverUrl: _serverDownloadUrl);
      final openedShareSheet = await const ShareService().shareText(
        AppConfig.inviteMessage(downloadUrl),
        subject: 'Join me on ${AppConfig.appName}',
        chooserTitle: 'Invite friends',
      );
      if (!openedShareSheet) {
        _showSnackBar('Invitation copied to the clipboard.');
      }
    } catch (error) {
      debugPrint('Share failed: $error');
      _showSnackBar('Sharing is not available on this device.');
    } finally {
      if (mounted) {
        setState(() => _sharing = false);
      }
    }
  }

  /// Used by profile screens' Message button: back to the shell, then the
  /// Messages tab opens the conversation.
  void _openConversation(int conversationId) {
    if (!mounted || _loggingOut) {
      return;
    }
    Navigator.of(context).popUntil((Route<dynamic> r) => r.isFirst);
    _select(3);
    _openConversationRequest.value = conversationId;
  }

  /// Share a photo or video on your profile (same as the website's profile
  /// media upload).
  Future<void> _openShareMedia() async {
    _closeMenu();
    final row = await showShareMediaSheet(
      context: context,
      apiService: _apiService,
      token: widget.token,
    );
    if (row == null || !mounted) {
      return;
    }
    final isVideo = row['media_type'] == 'video';
    final isPublic = (row['visibility'] ?? 'public') == 'public';
    _showSnackBar(isVideo && isPublic
        ? 'Video shared. It is on your profile and in Recent Videos for 24 hours.'
        : '${isVideo ? 'Video' : 'Photo'} added to your profile.');
  }

  void _openRecentVideos() {
    _closeMenu();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RecentVideosScreen(
          token: widget.token,
          currentUserId: widget.user.id,
          onOpenConversation: _openConversation,
        ),
      ),
    );
  }

  void _openMyUploads() {
    _closeMenu();
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => MyUploadsScreen(token: widget.token)),
    );
  }

  void _openWallet() {
    _closeMenu();
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => WalletScreen(token: widget.token)),
    );
  }

  void _openTransportPayments() {
    _closeMenu();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TransportPaymentsScreen(token: widget.token),
      ),
    );
  }

  void _showSnackBar(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _logout() async {
    if (_loggingOut) {
      return;
    }
    _closeMenu();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: const Text('Log out?'),
          content: const Text('You will need to sign in again to continue.'),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Log out'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) {
      return;
    }

    setState(() => _loggingOut = true);
    _notificationTimer?.cancel();

    final onLogout = widget.onLogout;
    if (onLogout != null) {
      await onLogout();
      return;
    }

    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const GuestHomeScreen()),
      (Route<dynamic> route) => false,
    );
  }

  Future<void> _checkNotifications({bool showToast = false}) async {
    _refreshUnreadCount();
    try {
      final results = await Future.wait<List<Map<String, dynamic>>>([
        _apiService.feedPosts(widget.token, limit: 1),
        _apiService.myConversations(widget.token),
      ]);
      if (!mounted) {
        return;
      }

      final postSignature = _signatureForFirst(results[0]);
      final conversationSignature = _signatureForRows(results[1]);

      if (!_hasNotificationBaseline) {
        setState(() {
          _lastPostSignature = postSignature;
          _lastConversationSignature = conversationSignature;
          _hasNotificationBaseline = true;
        });
        return;
      }

      final hasNewPost =
          postSignature.isNotEmpty && postSignature != _lastPostSignature;
      final hasNewMessage = conversationSignature.isNotEmpty &&
          conversationSignature != _lastConversationSignature;

      if (!hasNewPost && !hasNewMessage) {
        return;
      }

      final notifyNewPost = hasNewPost && _selectedIndex != 1;
      final notifyNewMessage = hasNewMessage && _selectedIndex != 3;

      setState(() {
        _lastPostSignature = postSignature;
        _lastConversationSignature = conversationSignature;
        if (notifyNewPost) {
          _newPostCount += 1;
        }
        if (notifyNewMessage) {
          _newMessageCount += 1;
        }
      });

      if (showToast && (notifyNewPost || notifyNewMessage)) {
        final message = notifyNewPost && notifyNewMessage
            ? 'New dashboard post and message available.'
            : notifyNewPost
                ? 'New post in the dashboard.'
                : 'New message received.';
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(message)));
      }
    } on ApiException {
      // Notifications are best effort and should never force a logout.
    }
  }

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      GuestHomeScreen(
        isAuthenticated: true,
        onOpenDashboard: () => _select(1),
        onOpenMatches: () => _select(2),
        onOpenMessages: () => _select(3),
        onOpenProfile: () => _select(4),
        // Room on the right of Pass / Meet for the Invite button.
        actionBarEndInset: _inviteButtonInset,
      ),
      DashboardScreen(user: widget.user, token: widget.token),
      MatchesScreen(user: widget.user, token: widget.token),
      MessagesScreen(
        user: widget.user,
        token: widget.token,
        openConversationRequest: _openConversationRequest,
      ),
      ProfileScreen(user: widget.user, token: widget.token),
    ];

    return ShellScope(
      openMenu: _openMenu,
      openNotifications: _openNotifications,
      unreadNotifications: _unreadNotifications,
      openConversation: _openConversation,
      openRecentVideos: _openRecentVideos,
      child: Scaffold(
        key: _scaffoldKey,
        drawer: _AppDrawer(
          selectedIndex: _selectedIndex,
          user: widget.user,
          onSelect: _select,
          onShare: _shareApp,
          onOpenTransportPayments: _openTransportPayments,
          onOpenWallet: _openWallet,
          onOpenMyUploads: _openMyUploads,
          onOpenNotifications: _openNotifications,
          unreadNotifications: _unreadNotifications,
          onLogout: _logout,
          engagementNotificationsEnabled: _engagementNotificationsEnabled,
          savingNotificationPreference: _savingNotificationPreference,
          onNotificationPreferenceChanged: _setNotificationPreference,
        ),
        body: Stack(
          children: <Widget>[
            IndexedStack(
              index: _selectedIndex,
              children: pages,
            ),
            if (_loggingOut)
              const Positioned.fill(
                child: ColoredBox(
                  color: Color(0x88FFFFFF),
                  child: Center(child: CircularProgressIndicator()),
                ),
              ),
          ],
        ),
        // A small round button so it doesn't cover page controls. On Home it
        // lines up with the Pass / Meet bar, which leaves room for it.
        // Hidden on Messages, where it would cover the message composer
        // ("Invite friends" stays in the menu there).
        floatingActionButtonLocation: _selectedIndex == 0
            ? const _RaisedEndFloat(_homeActionBarLift)
            : FloatingActionButtonLocation.endFloat,
        floatingActionButton: _selectedIndex == 3 || _loggingOut
            ? null
            : FloatingActionButton.small(
                key: const Key('invite-fab'),
                heroTag: 'share-app',
                tooltip: 'Invite friends to ${AppConfig.appName}',
                onPressed: _sharing ? null : _shareApp,
                backgroundColor: const Color(0xFFE91E63),
                foregroundColor: Colors.white,
                child: _sharing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.share, size: 20),
              ),
        // "Share" sits in the middle of the bar but is an action, not a tab:
        // it opens the share sheet and the current tab stays selected.
        bottomNavigationBar: BottomNavigationBar(
          currentIndex: _navIndexForPage(_selectedIndex),
          type: BottomNavigationBarType.fixed,
          selectedItemColor: const Color(0xFFE91E63),
          onTap: (int navIndex) {
            if (navIndex == _shareNavIndex) {
              _openShareMedia();
            } else {
              _select(_pageForNavIndex(navIndex));
            }
          },
          items: <BottomNavigationBarItem>[
            const BottomNavigationBarItem(
              icon: Icon(Icons.home_outlined),
              activeIcon: Icon(Icons.home),
              label: 'Home',
            ),
            BottomNavigationBarItem(
              icon: _NavigationIcon(
                icon: Icons.dashboard_outlined,
                count: _newPostCount,
              ),
              activeIcon: _NavigationIcon(
                icon: Icons.dashboard,
                count: _newPostCount,
              ),
              label: 'Dashboard',
            ),
            const BottomNavigationBarItem(
              icon: Icon(Icons.add_photo_alternate_outlined, key: Key('nav-share-media')),
              label: 'Share',
              tooltip: 'Share a photo or video',
            ),
            const BottomNavigationBarItem(
              icon: Icon(Icons.favorite_border),
              activeIcon: Icon(Icons.favorite),
              label: 'Matches',
            ),
            BottomNavigationBarItem(
              icon: _NavigationIcon(
                icon: Icons.chat_bubble_outline,
                count: _newMessageCount,
              ),
              activeIcon: _NavigationIcon(
                icon: Icons.chat_bubble,
                count: _newMessageCount,
              ),
              label: 'Messages',
            ),
            const BottomNavigationBarItem(
              icon: Icon(Icons.person_outline),
              activeIcon: Icon(Icons.person),
              label: 'Profile',
            ),
          ],
        ),
      ),
    );
  }
}

/// Position of the Share action in the bottom bar (between Dashboard and
/// Matches). Pages keep their indexes: 0 Home, 1 Dashboard, 2 Matches,
/// 3 Messages, 4 Profile.
const int _shareNavIndex = 2;

int _navIndexForPage(int page) => page >= _shareNavIndex ? page + 1 : page;

int _pageForNavIndex(int navIndex) => navIndex > _shareNavIndex ? navIndex - 1 : navIndex;

// Invite button geometry on Home. The small button is a 40 circle in a 48 tap
// area, placed with the standard 16 margin. The Pass / Meet bar (24 side
// padding, 22 bottom padding, 50-high Meet button) ends 12 before the circle,
// and the button is raised 7 so its centre lines up with Meet's.
const double _inviteButtonInset = 48;
const double _homeActionBarLift = 7;

/// [FloatingActionButtonLocation.endFloat], moved up by [lift].
class _RaisedEndFloat extends FloatingActionButtonLocation {
  const _RaisedEndFloat(this.lift);

  final double lift;

  @override
  Offset getOffset(ScaffoldPrelayoutGeometry scaffoldGeometry) {
    final offset =
        FloatingActionButtonLocation.endFloat.getOffset(scaffoldGeometry);
    return Offset(offset.dx, offset.dy - lift);
  }
}

class _AppDrawer extends StatelessWidget {
  const _AppDrawer({
    required this.selectedIndex,
    required this.user,
    required this.onSelect,
    required this.onShare,
    required this.onOpenTransportPayments,
    required this.onOpenWallet,
    required this.onOpenMyUploads,
    required this.onOpenNotifications,
    required this.unreadNotifications,
    required this.onLogout,
    required this.engagementNotificationsEnabled,
    required this.savingNotificationPreference,
    required this.onNotificationPreferenceChanged,
  });

  final int selectedIndex;
  final User user;
  final ValueChanged<int> onSelect;
  final VoidCallback onShare;
  final VoidCallback onOpenTransportPayments;
  final VoidCallback onOpenWallet;
  final VoidCallback onOpenMyUploads;
  final VoidCallback onOpenNotifications;
  final int unreadNotifications;
  final VoidCallback onLogout;
  final bool? engagementNotificationsEnabled;
  final bool savingNotificationPreference;
  final ValueChanged<bool> onNotificationPreferenceChanged;

  @override
  Widget build(BuildContext context) {
    return Drawer(
      child: SafeArea(
        child: Column(
          children: <Widget>[
            ListTile(
              leading: const CircleAvatar(
                backgroundColor: Color(0xFFE91E63),
                child: Icon(Icons.person, color: Colors.white),
              ),
              title: Text(user.email),
              subtitle: Text(user.role),
            ),
            const Divider(height: 1),
            _DrawerItem(
              icon: Icons.home_outlined,
              label: 'Home',
              selected: selectedIndex == 0,
              onTap: () => onSelect(0),
            ),
            _DrawerItem(
              icon: Icons.dashboard_outlined,
              label: 'Dashboard',
              selected: selectedIndex == 1,
              onTap: () => onSelect(1),
            ),
            _DrawerItem(
              icon: Icons.favorite_border,
              label: 'Matches',
              selected: selectedIndex == 2,
              onTap: () => onSelect(2),
            ),
            _DrawerItem(
              icon: Icons.chat_bubble_outline,
              label: 'Messages',
              selected: selectedIndex == 3,
              onTap: () => onSelect(3),
            ),
            _DrawerItem(
              icon: Icons.person_outline,
              label: 'Profile',
              selected: selectedIndex == 4,
              onTap: () => onSelect(4),
            ),
            const Divider(height: 1),
            ListTile(
              leading: Badge(
                isLabelVisible: unreadNotifications > 0,
                label: Text(unreadNotifications > 99 ? '99+' : '$unreadNotifications'),
                backgroundColor: const Color(0xFFE91E63),
                child: const Icon(Icons.notifications_outlined),
              ),
              title: const Text('Notifications'),
              onTap: onOpenNotifications,
            ),
            ListTile(
              key: const Key('drawer-my-uploads'),
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('View My Uploads'),
              onTap: onOpenMyUploads,
            ),
            ListTile(
              leading: const Icon(Icons.account_balance_wallet_outlined),
              title: const Text('Wallet'),
              onTap: onOpenWallet,
            ),
            ListTile(
              leading: const Icon(Icons.local_taxi_outlined),
              title: const Text('Transport payments'),
              onTap: onOpenTransportPayments,
            ),
            ListTile(
              leading: const Icon(Icons.share_outlined),
              title: const Text('Invite friends'),
              onTap: onShare,
            ),
            SwitchListTile(
              secondary: const Icon(Icons.notifications_outlined),
              activeThumbColor: const Color(0xFFE91E63),
              title: const Text('Activity notifications'),
              subtitle: Text(
                engagementNotificationsEnabled == null
                    ? 'Unavailable right now'
                    : 'Tell me when people are online',
              ),
              value: engagementNotificationsEnabled ?? false,
              onChanged: engagementNotificationsEnabled == null ||
                      savingNotificationPreference
                  ? null
                  : onNotificationPreferenceChanged,
            ),
            const Spacer(),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.logout),
              title: const Text('Logout'),
              onTap: onLogout,
            ),
          ],
        ),
      ),
    );
  }
}

class _NavigationIcon extends StatelessWidget {
  const _NavigationIcon({
    required this.icon,
    required this.count,
  });

  final IconData icon;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        Icon(icon),
        if (count > 0)
          Positioned(
            top: -6,
            right: -10,
            child: Container(
              constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                color: Color(0xFFE91E63),
                shape: BoxShape.circle,
              ),
              child: Text(
                count > 9 ? '9+' : count.toString(),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

String _signatureForFirst(List<Map<String, dynamic>> rows) {
  if (rows.isEmpty) {
    return '';
  }
  return _signatureForRow(rows.first);
}

String _signatureForRows(List<Map<String, dynamic>> rows) {
  return rows.map(_signatureForRow).join('|');
}

String _signatureForRow(Map<String, dynamic> row) {
  final id = _read(row, <String>['id', 'post_id', 'conversation_id']);
  final updatedAt = _read(row, <String>['updated_at', 'created_at']);
  final body = _read(row, <String>['last_message', 'body', 'content']);
  return '$id:$updatedAt:$body';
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

class _DrawerItem extends StatelessWidget {
  const _DrawerItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      selected: selected,
      selectedColor: const Color(0xFFE91E63),
      leading: Icon(icon),
      title: Text(label),
      onTap: onTap,
    );
  }
}
