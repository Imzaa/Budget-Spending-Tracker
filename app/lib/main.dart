import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:powersync/powersync.dart' hide Column;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth/auth_screen.dart';
import 'components/safe_to_spend_card.dart';
import 'config.dart';
import 'data/app_data.dart';
import 'powersync/db.dart';
import 'screens/accounts_screen.dart';
import 'screens/goals_screen.dart';
import 'screens/review_screen.dart';
import 'screens/scan_screen.dart';
import 'screens/transaction_entry_screen.dart';
import 'screens/transactions_screen.dart';
import 'services/extraction_service.dart';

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
                routes: [
                  GoRoute(
                    path: 'review',
                    name: 'review',
                    builder: (context, state) {
                      final data = AppDataScope.of(context);
                      final result =
                          state.extra as ExtractionResult?;
                      if (data == null || result == null) {
                        return const _SyncUnavailable();
                      }
                      return ReviewScreen(data: data, result: result);
                    },
                  ),
                ],
              ),
            ],
          ),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(
            path: '/transactions',
            name: 'transactions',
            builder: (context, state) => const TransactionsScreenPlaceholder(),
          ),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(
            path: '/goals',
            name: 'goals',
            builder: (context, state) => const GoalsScreenPlaceholder(),
          ),
        ]),
        StatefulShellBranch(routes: [
          GoRoute(
            path: '/settings',
            name: 'settings',
            builder: (context, state) => const SettingsScreen(),
            routes: [
              GoRoute(
                path: 'accounts',
                name: 'accounts',
                builder: (context, state) => const AccountsScreenPlaceholder(),
              ),
              GoRoute(
                path: 'add-transaction',
                name: 'add-transaction',
                builder: (context, state) =>
                    const TransactionEntryScreenPlaceholder(),
              ),
            ],
          ),
        ]),
      ],
    ),
  ],
);

// The real screens need AppData, which exists only after PowerSync opens.
// These wrappers resolve AppData from the inherited _AppDataScope in
// BudgetTrackingApp; if sync failed they show a retry hint.
class TransactionsScreenPlaceholder extends StatelessWidget {
  const TransactionsScreenPlaceholder({super.key});

  @override
  Widget build(BuildContext context) {
    final data = AppDataScope.of(context);
    return data == null
        ? const _SyncUnavailable()
        : TransactionsScreen(data: data);
  }
}

class AccountsScreenPlaceholder extends StatelessWidget {
  const AccountsScreenPlaceholder({super.key});

  @override
  Widget build(BuildContext context) {
    final data = AppDataScope.of(context);
    return data == null
        ? const _SyncUnavailable()
        : AccountsScreen(data: data);
  }
}

class TransactionEntryScreenPlaceholder extends StatelessWidget {
  const TransactionEntryScreenPlaceholder({super.key});

  @override
  Widget build(BuildContext context) {
    final data = AppDataScope.of(context);
    return data == null
        ? const _SyncUnavailable()
        : TransactionEntryScreen(data: data);
  }
}

class GoalsScreenPlaceholder extends StatelessWidget {
  const GoalsScreenPlaceholder({super.key});

  @override
  Widget build(BuildContext context) {
    final data = AppDataScope.of(context);
    return data == null
        ? const _SyncUnavailable()
        : GoalsScreen(data: data);
  }
}

class _SyncUnavailable extends StatelessWidget {
  const _SyncUnavailable();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Local database unavailable.\n'
            'Check the sync banner above and retry.',
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }
}

/// InheritedWidget exposing AppData below MaterialApp.
class AppDataScope extends InheritedWidget {
  const AppDataScope._({required this.data, required super.child});

  final AppData? data;

  static AppData? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppDataScope>()?.data;

  @override
  bool updateShouldNotify(AppDataScope old) => old.data != data;
}

class BudgetTrackingApp extends StatefulWidget {
  const BudgetTrackingApp({super.key});

  @override
  State<BudgetTrackingApp> createState() => _BudgetTrackingAppState();
}

class _BudgetTrackingAppState extends State<BudgetTrackingApp> {
  PowerSyncDatabase? _db;
  AppData? _appData;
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
        _appData = AppData(db);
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
    _appData = null;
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
        Widget content = child ?? const SizedBox.shrink();
        if (!_ready) {
          content = const AuthScreen();
        }
        if (_syncError != null) {
          content = Column(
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
              Expanded(child: content),
            ],
          );
        }
        return AppDataScope._(data: _appData, child: content);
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
        onPressed: () => context.pushNamed('add-transaction'),
        child: const Icon(Icons.add),
      ),
    );
  }
}

// --- Screens wired to AppData via AppDataScope ---

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final data = AppDataScope.of(context);
    if (data == null) {
      return const Scaffold(
        body: Center(child: Text('Local database unavailable — retry sync.')),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Budget Tracking')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SafeToSpendCard(data: data),
          const SizedBox(height: 8),
          StreamBuilder<double>(
            stream: data.accounts.watchAccounts().map((accounts) =>
                accounts.fold<double>(0, (sum, a) => sum + a.currentBalance)),
            builder: (context, snapshot) {
              final total = snapshot.data ?? 0;
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Total across accounts',
                          style: Theme.of(context).textTheme.labelMedium),
                      Text('RM ${total.toStringAsFixed(2)}',
                          style: Theme.of(context).textTheme.headlineMedium),
                    ],
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.document_scanner),
              title: const Text('Scan a receipt'),
              subtitle: const Text(
                  'Camera or screenshot — AI extracts the details'),
              onTap: () => context.pushNamed('scan'),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.account_balance),
              title: const Text('Accounts'),
              subtitle: const Text('Manage your banks, e-wallets, cash'),
              onTap: () => context.pushNamed('accounts'),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.receipt_long),
              title: const Text('Recent transactions'),
              onTap: () => context.goNamed('transactions'),
            ),
          ),
        ],
      ),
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
      body: ListView(
        children: [
          ListTile(
            leading: const Icon(Icons.account_balance),
            title: const Text('Accounts'),
            subtitle: const Text('Banks, e-wallets, cards, cash'),
            onTap: () => context.pushNamed('accounts'),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(user?.email ?? 'Signed in'),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: FilledButton.icon(
              onPressed: () =>
                  Supabase.instance.client.auth.signOut(),
              icon: const Icon(Icons.logout),
              label: const Text('Sign out'),
            ),
          ),
        ],
      ),
    );
  }
}
