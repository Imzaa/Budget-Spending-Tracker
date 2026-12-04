import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:powersync/powersync.dart' hide Column;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth/auth_screen.dart';
import 'config.dart';
import 'powersync/db.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Supabase.initialize(
    url: kSupabaseUrl,
    publishableKey: kSupabaseAnonKey,
  );

  GoRouter.optionURLReflectsImperativeAPIs = true;
  runApp(const BudgetTrackingApp());
}

final goRouter = GoRouter(
  routes: [
    StatefulShellRoute.indexedStack(
      builder: (context, state, shell) => AppShell(shell: shell),
      branches: [
        StatefulShellBranch(routes: [
          GoRoute(
            path: '/',
            name: 'home',
            builder: (context, state) => const HomeScreen(),
            routes: [
              GoRoute(
                path: 'scan',
                name: 'scan',
                builder: (context, state) => const ScanScreen(),
              ),
            ],
          ),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(
            path: '/transactions',
            name: 'transactions',
            builder: (context, state) => const TransactionsScreen(),
          ),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(
            path: '/goals',
            name: 'goals',
            builder: (context, state) => const GoalsScreen(),
          ),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(
            path: '/settings',
            name: 'settings',
            builder: (context, state) => const SettingsScreen(),
          ),
        ]),
      ],
    ),
  ],
);

class BudgetTrackingApp extends StatefulWidget {
  const BudgetTrackingApp({super.key});

  @override
  State<BudgetTrackingApp> createState() => _BudgetTrackingAppState();
}

class _BudgetTrackingAppState extends State<BudgetTrackingApp> {
  PowerSyncDatabase? _db;
  StreamSubscription<AuthState>? _authSub;
  StreamSubscription<SyncStatus>? _syncStatusSub;
  bool _ready = false;
  bool _busy = false;
  String? _syncError;

  @override
  void initState() {
    super.initState();
    final auth = Supabase.instance.client.auth;
    _authSub = auth.onAuthStateChange.listen(_onAuthState);
    final session = auth.currentSession;
    if (session != null) {
      _setSignedIn();
    }
  }

  void _setSignedIn() {
    // The app is usable the moment a session exists — offline-first.
    // PowerSync connects in the background below.
    if (mounted) setState(() => _ready = true);
    _connect();
  }

  Future<void> _onAuthState(AuthState state) async {
    if ((state.event == AuthChangeEvent.signedIn ||
            state.event == AuthChangeEvent.initialSession) &&
        state.session != null) {
      _setSignedIn();
    } else if (state.event == AuthChangeEvent.signedOut) {
      await _disconnect();
    }
  }

  Future<void> _connect() async {
    if (_busy || _db != null) return;
    _busy = true;
    try {
      final db = await openDatabase();
      _syncStatusSub?.cancel();
      _syncStatusSub = db.statusStream.listen(
        (status) {
          if (!mounted) return;
          final error = status.uploadError ?? status.downloadError;
          setState(() => _syncError = error == null ? null : '$error');
        },
      );
      if (!mounted) {
        await closeDatabase(db);
        return;
      }
      setState(() {
        _db = db;
        _syncError = null;
      });
    } catch (e) {
      // Sync failed to start (auth rejected, network, etc.) — the app still
      // works locally; show the reason as a banner.
      if (mounted) setState(() => _syncError = 'Sync unavailable: $e');
    } finally {
      _busy = false;
    }
  }

  Future<void> _disconnect({bool signOut = true}) async {
    await _syncStatusSub?.cancel();
    _syncStatusSub = null;
    final db = _db;
    _db = null;
    if (signOut) _ready = false;
    _syncError = null;
    if (db != null) await closeDatabase(db);
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _authSub?.cancel();
    final db = _db;
    if (db != null) closeDatabase(db);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Budget Tracking',
      theme: ThemeData(colorSchemeSeed: Colors.green, useMaterial3: true),
      routerConfig: goRouter,
      // Auth gate: opens the moment a Supabase session exists. PowerSync
      // connects in the background; failures show as a banner, not a block.
      builder: (context, child) {
        if (!_ready) return const AuthScreen();
        final shell = child ?? const SizedBox.shrink();
        if (_syncError == null) return shell;
        return Column(
          children: [
            MaterialBanner(
              content: Text(
                _syncError!,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    _disconnect(signOut: false).then((_) => _connect());
                  },
                  child: const Text('Retry'),
                ),
                TextButton(
                  onPressed: () => setState(() => _syncError = null),
                  child: const Text('Dismiss'),
                ),
              ],
            ),
            Expanded(child: shell),
          ],
        );
      },
    );
  }
}

class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.shell});

  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: shell,
      bottomNavigationBar: NavigationBar(
        selectedIndex: shell.currentIndex,
        onDestinationSelected: (i) =>
            shell.goBranch(i, initialLocation: i == shell.currentIndex),
        destinations: const [
          NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home),
              label: 'Home'),
          NavigationDestination(
              icon: Icon(Icons.receipt_long_outlined),
              selectedIcon: Icon(Icons.receipt_long),
              label: 'Transactions'),
          NavigationDestination(
              icon: Icon(Icons.flag_outlined),
              selectedIcon: Icon(Icons.flag),
              label: 'Goals'),
          NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              selectedIcon: Icon(Icons.settings),
              label: 'Settings'),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => context.pushNamed('scan'),
        child: const Icon(Icons.document_scanner),
      ),
    );
  }
}

// --- Placeholder screens (Phase 1 fills these in) ---

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(child: Text('Home — Safe-to-Spend dashboard (Phase 1)')),
    );
  }
}

class ScanScreen extends StatelessWidget {
  const ScanScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(child: Text('Scan — camera + Gemini extraction (Phase 1)')),
    );
  }
}

class TransactionsScreen extends StatelessWidget {
  const TransactionsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(child: Text('Transactions (Phase 1)')),
    );
  }
}

class GoalsScreen extends StatelessWidget {
  const GoalsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(child: Text('Goals (Phase 1)')),
    );
  }
}

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final user = Supabase.instance.client.auth.currentUser;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(user?.email ?? 'Signed in'),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () =>
                  Supabase.instance.client.auth.signOut(),
              icon: const Icon(Icons.logout),
              label: const Text('Sign out'),
            ),
          ],
        ),
      ),
    );
  }
}
