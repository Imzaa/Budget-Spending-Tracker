import 'dart:async';
import 'dart:io';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:powersync/powersync.dart' hide Column;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth/auth_screen.dart';
import 'config.dart';
import 'data/budget_repository.dart';
import 'data/db_scope.dart';
import 'powersync/db.dart';
import 'screens/goals_screen.dart';
import 'screens/home_screen.dart';
import 'screens/qr_scanner_screen.dart';
import 'screens/scan_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/statement_import_screen.dart';
import 'screens/transactions_screen.dart';
import 'services/emv_qr_parser.dart';
import 'services/share_receiver.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Supabase.initialize(
    url: kSupabaseUrl,
    publishableKey: kSupabaseAnonKey,
  );

  GoRouter.optionURLReflectsImperativeAPIs = true;
  runApp(const BudgetTrackingApp());
}

final _rootNavigatorKey = GlobalKey<NavigatorState>();

final goRouter = GoRouter(
  // Key exposed to ShareReceiver events (no in-app context exists when
  // the app is launched from the system share sheet).
  navigatorKey: _rootNavigatorKey,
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
                    path: 'qr',
                    name: 'qr-scanner',
                    builder: (context, state) => const QrScannerScreen(),
                    routes: [
                      GoRoute(
                        path: 'result',
                        name: 'qr-result',
                        builder: (context, state) {
                          final data = state.extra as EmvQrData?;
                          return data == null
                              ? const QrScannerScreen()
                              : QrResultScreen(data: data);
                        },
                      ),
                    ],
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
            routes: [
              GoRoute(
                path: 'import',
                name: 'import',
                builder: (context, state) => const StatementImportScreen(),
              ),
            ],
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
  BudgetRepository? _repo;
  StreamSubscription<AuthState>? _authSub;
  StreamSubscription<SyncStatus>? _syncStatusSub;
  final ShareReceiver _shareReceiver = ShareReceiver();
  StreamSubscription<String>? _shareSub;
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
    // Share-sheet target: images shared from banking/e-wallet apps land
    // here and route into the extraction flow (Android/iOS only).
    _shareReceiver.start();
    _shareSub = _shareReceiver.sharedImages.listen(_handleSharedImage);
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

  String _formatSyncError(Object error) {
    final text = '$error';
    if (text.contains('PSYNC_S2105')) {
      return 'PowerSync auth error (PSYNC_S2105): Set JWT Audience (aud) to '
          '"authenticated" (or enable "Use Supabase Auth") in PowerSync Cloud → '
          'Client Auth. Local offline mode is still active.';
    }
    return text;
  }

  Future<void> _connect() async {
    if (_busy) return;
    _busy = true;
    try {
      var db = _db;
      if (db == null) {
        db = await openLocalDatabase();
        if (!mounted) {
          await closeDatabase(db);
          return;
        }
        _syncStatusSub?.cancel();
        _syncStatusSub = db.statusStream.listen(
          (status) {
            if (!mounted) return;
            final error = status.uploadError ?? status.downloadError;
            setState(
              () => _syncError = error == null ? null : _formatSyncError(error),
            );
          },
        );
        setState(() {
          _db = db;
          _repo = BudgetRepository(db: db!);
          _syncError = null;
        });
      }

      // Connect sync in the background; local DB & UI remain usable even if sync fails.
      await connectDatabase(db);
    } catch (e) {
      if (mounted) {
        setState(() => _syncError = 'Sync unavailable: ${_formatSyncError(e)}');
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> _disconnect({bool signOut = true}) async {
    await _syncStatusSub?.cancel();
    _syncStatusSub = null;
    final db = _db;
    _db = null;
    _repo = null;
    if (signOut) _ready = false;
    _syncError = null;
    if (db != null) {
      await closeDatabase(db, clearLocalData: signOut);
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _authSub?.cancel();
    _syncStatusSub?.cancel();
    _shareSub?.cancel();
    _shareReceiver.dispose();
    final db = _db;
    if (db != null) closeDatabase(db);
    super.dispose();
  }

  /// A receipt screenshot arrived via the system share sheet. Route it
  /// through extraction + review once the user is signed in and the
  /// local database is up.
  Future<void> _handleSharedImage(String path) async {
    if (!_ready || _repo == null) return;
    final repo = _repo!;
    final context = _rootNavigatorKey.currentContext;
    if (context == null) return;
    try {
      final bytes = await File(path).readAsBytes();
      final mimeType = path.toLowerCase().endsWith('.png')
          ? 'image/png'
          : 'image/jpeg';
      if (!context.mounted) return;
      await handleSharedReceipt(context, repo, bytes, mimeType);
    } catch (e) {
      debugPrint('shared image failed: $e');
    }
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
        final shell = DatabaseScope(
          repository: _repo,
          syncError: _syncError,
          child: child ?? const SizedBox.shrink(),
        );
        if (_syncError == null) return shell;
        return Column(
          children: [
            SafeArea(
              bottom: false,
              child: MaterialBanner(
                content: Text(
                  _syncError!,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
                actions: [
                  TextButton(
                    onPressed: () {
                      setState(() => _syncError = null);
                      _connect();
                    },
                    child: const Text('Retry'),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _syncError = null),
                    child: const Text('Dismiss'),
                  ),
                ],
              ),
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
