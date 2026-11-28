import 'package:material_ui/material_ui.dart';

import 'screens/authenticated_shell_screen.dart';
import 'screens/guest_home_screen.dart';
import 'services/api_service.dart';
import 'services/notification_service.dart';
import 'services/session_store.dart';

/// Root navigator, used to drop every pushed route on logout so no
/// authenticated screen remains reachable with the back button.
final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Never blocks startup on failure: the app runs without push notifications
  // when Firebase is not configured.
  await NotificationService.instance.initialize();
  runApp(const HookupApp());
}

class HookupApp extends StatelessWidget {
  const HookupApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: rootNavigatorKey,
      debugShowCheckedModeBanner: false,
      title: 'Hookup',
      theme: ThemeData(
        primarySwatch: Colors.pink,
        inputDecorationTheme: const InputDecorationTheme(
          filled: true,
          fillColor: Color(0xFFF8F8FA),
        ),
      ),
      home: const _AuthGate(),
    );
  }
}

class _AuthGate extends StatefulWidget {
  const _AuthGate();

  @override
  State<_AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<_AuthGate> {
  final _apiService = ApiService();
  final _sessionStore = SessionStore();

  SavedSession? _session;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _restoreSession();
  }

  Future<void> _restoreSession() async {
    final session = await _sessionStore.read();
    if (session == null) {
      if (mounted) {
        setState(() => _loading = false);
      }
      return;
    }

    if (!mounted) {
      return;
    }
    setState(() {
      _session = session;
      _loading = false;
    });

    try {
      final user = await _apiService.me(session.token);
      if (!mounted) {
        return;
      }
      setState(() {
        _session = SavedSession(token: session.token, user: user);
        _loading = false;
      });
    } on ApiException {
      // Keep the saved session. Connectivity/API failures should not log out
      // the user; only the explicit Logout action clears this session.
    }
  }

  Future<void> _handleAuthenticated(AuthResult result) async {
    await _sessionStore.save(token: result.token, user: result.user);
    if (!mounted) {
      return;
    }
    setState(() {
      _session = SavedSession(token: result.token, user: result.user);
    });
  }

  Future<void> _logout() async {
    final session = _session;

    // Clear local credentials first so the session is gone even if the
    // network calls below fail or the app is killed mid-logout.
    await _sessionStore.clear();
    PaintingBinding.instance.imageCache.clear();

    // Close dialogs, sheets and pushed screens (e.g. a member profile) that
    // sit above the authenticated shell.
    rootNavigatorKey.currentState?.popUntil((Route<dynamic> route) {
      return route.isFirst;
    });

    if (mounted) {
      setState(() => _session = null);
    }

    if (session != null) {
      await NotificationService.instance.unregisterForLogout(
        apiService: _apiService,
        authToken: session.token,
      );
    }
  }

  void _handleRootBackPressed(bool didPop, Object? result) {
    if (didPop) {
      return;
    }
    final focusedNode = FocusManager.instance.primaryFocus;
    if (focusedNode != null && focusedNode.context != null) {
      focusedNode.unfocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: _handleRootBackPressed,
        child: const Scaffold(
          body: Center(child: CircularProgressIndicator()),
        ),
      );
    }

    final session = _session;
    if (session != null) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: _handleRootBackPressed,
        child: AuthenticatedShellScreen(
          user: session.user,
          token: session.token,
          onLogout: _logout,
        ),
      );
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: _handleRootBackPressed,
      child: GuestHomeScreen(onAuthenticated: _handleAuthenticated),
    );
  }
}
