import 'package:material_ui/material_ui.dart';

/// Gives screens inside the authenticated shell access to the shell's menu
/// (navigation drawer) and notification centre, even though each tab owns its
/// own Scaffold/AppBar.
class ShellScope extends InheritedWidget {
  const ShellScope({
    super.key,
    required this.openMenu,
    required super.child,
    this.openNotifications,
    this.unreadNotifications = 0,
    this.openConversation,
    this.openRecentVideos,
  });

  final VoidCallback openMenu;
  final VoidCallback? openNotifications;
  final int unreadNotifications;

  /// Shows the Messages tab with the given conversation open.
  final ValueChanged<int>? openConversation;

  /// Opens Recent Videos (public videos from the last 24 hours).
  final VoidCallback? openRecentVideos;

  static ShellScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<ShellScope>();
  }

  @override
  bool updateShouldNotify(ShellScope oldWidget) =>
      openMenu != oldWidget.openMenu ||
      openNotifications != oldWidget.openNotifications ||
      openConversation != oldWidget.openConversation ||
      openRecentVideos != oldWidget.openRecentVideos ||
      unreadNotifications != oldWidget.unreadNotifications;
}

/// Hamburger button that opens the shell menu.
///
/// Returns `null` outside the authenticated shell so it can be passed straight
/// to `AppBar.leading` without changing behaviour elsewhere.
Widget? shellMenuButton(BuildContext context) {
  final scope = ShellScope.maybeOf(context);
  if (scope == null) {
    return null;
  }
  return IconButton(
    tooltip: 'Menu',
    icon: const Icon(Icons.menu),
    onPressed: scope.openMenu,
  );
}

/// Recent Videos button and the bell with unread badge, for
/// `AppBar.actions`; empty outside the shell.
List<Widget> shellNotificationActions(BuildContext context) {
  final scope = ShellScope.maybeOf(context);
  final open = scope?.openNotifications;
  if (scope == null || open == null) {
    return const <Widget>[];
  }
  final count = scope.unreadNotifications;
  final recentVideos = scope.openRecentVideos;
  return <Widget>[
    if (recentVideos != null)
      IconButton(
        key: const Key('recent-videos-button'),
        tooltip: 'Recent Videos',
        onPressed: recentVideos,
        icon: const Icon(Icons.video_library_outlined),
      ),
    IconButton(
      tooltip: count > 0 ? 'Notifications ($count unread)' : 'Notifications',
      onPressed: open,
      icon: Badge(
        isLabelVisible: count > 0,
        label: Text(count > 99 ? '99+' : '$count'),
        backgroundColor: const Color(0xFFE91E63),
        child: Icon(count > 0 ? Icons.notifications : Icons.notifications_none),
      ),
    ),
  ];
}
