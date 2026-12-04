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
  bool _ready = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final auth = Supabase.instance.client.auth;
    _authSub = auth.onAuthStateChange.listen(_onAuthState);
    final session = auth.currentSession;
    if (session != null) {
      _connect(session);
    }
  }

  Future<void> _onAuthState(AuthState state) async {
    if (state.event == AuthChangeEvent.signedIn) {
      final session = Supabase.instance.client.auth.currentSession;
      if (session != null && _db == null) await _connect(session);
    } else if (state.event == AuthChangeEvent.signedOut) {
      await _disconnect();
      if (mounted) setState(() {});
    }
  }

  Future<void> _connect(Session session) async {
    if (_busy) return;
    _busy = true;
    try {
      final db = await openDatabase();
      if (!mounted) {
        await closeDatabase(db);
        return;
      }
      setState(() {
        _db = db;
        _ready = true;
      });
    } catch (e) {
      // Leave the user signed in but show the gate with the error.
      if (mounted) setState(() => _ready = false);
    } finally {
      _busy = false;
    }
  }

  Future<void> _disconnect() async {
    final db = _db;
    _db = null;
    _ready = false;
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
      // Auth gate: the shell (and sync) only mounts once PowerSync is up.
      builder: (context, child) {
        if (!_ready) {
          return AuthScreen(onAuthenticated: () {});
        }
        return child ?? const SizedBox.shrink();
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
