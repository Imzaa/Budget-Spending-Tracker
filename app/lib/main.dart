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
import 'screens/auto_capture_screen.dart';
import 'screens/devices_screen.dart';
import 'screens/goals_screen.dart';
import 'screens/home_screen.dart';
import 'screens/qr_scanner_screen.dart';
import 'screens/scan_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/statement_import_screen.dart';
import 'screens/transactions_screen.dart';
import 'services/emv_qr_parser.dart';
import 'services/notification_alert_service.dart';
import 'services/notification_capture_service.dart';
import 'services/share_receiver.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Supabase.initialize(
    url: kSupabaseUrl,
    publishableKey: kSupabaseAnonKey,
  );
  await NotificationAlertService.initialize();

  GoRouter.optionURLReflectsImperativeAPIs = true;
  runApp(const BudgetTrackingApp());
}

final _rootNavigatorKey = GlobalKey<NavigatorState>();

final goRouter = GoRouter(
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
              GoRoute(
                path: 'auto-capture',
                name: 'auto-capture',
                builder: (context, state) => const AutoCaptureScreen(),
              ),
              GoRoute(
                path: 'devices',
                name: 'devices',
                builder: (context, state) => const DevicesScreen(),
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

class _BudgetTrackingAppState extends State<BudgetTrackingApp>
    with WidgetsBindingObserver {
  PowerSyncDatabase? _db;
  BudgetRepository? _repo;
  StreamSubscription<AuthState>? _authSub;
  StreamSubscription<SyncStatus>? _syncStatusSub;
  final ShareReceiver _shareReceiver = ShareReceiver();
  StreamSubscription<String>? _shareSub;
  final ValueNotifier<String?> _syncErrorNotifier = ValueNotifier<String?>(null);

  bool _ready = false;
  bool _busy = false;
  String? _pendingSharedImagePath;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final auth = Supabase.instance.client.auth;
    _authSub = auth.onAuthStateChange.listen(_onAuthState);
    if (auth.currentSession != null) {
      _setSignedIn();
    }
    _shareReceiver.start();
    _shareSub = _shareReceiver.sharedImages.listen(_handleSharedImage);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _repo != null) {
      _runBackgroundMaintenance(_repo!);
    }
  }

  void _setSignedIn() {
    if (mounted && !_ready) setState(() => _ready = true);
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

  void _setSyncError(String? next) {
    if (_syncErrorNotifier.value != next) {
      _syncErrorNotifier.value = next;
    }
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
        _syncStatusSub = db.statusStream.listen((status) {
          if (!mounted) return;
          final error = status.uploadError ?? status.downloadError;
          _setSyncError(error == null ? null : _formatSyncError(error));
        });
        final repo = BudgetRepository(db: db);
        setState(() {
          _db = db;
          _repo = repo;
        });
        _setSyncError(null);

        unawaited(NotificationAlertService.requestPermissions());
        unawaited(_runBackgroundMaintenance(repo));
        _drainPendingShare();
      }

      await connectDatabase(db);
    } catch (e) {
      if (mounted) {
        _setSyncError('Sync unavailable: ${_formatSyncError(e)}');
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> _runBackgroundMaintenance(BudgetRepository repo) async {
    try {
      await repo.upsertCurrentDevice();
      await NotificationCaptureService.drainAndProcess(repo);
    } catch (e) {
      debugPrint('background maintenance skipped: $e');
    }
  }

  Future<void> _disconnect({bool signOut = true}) async {
    await _syncStatusSub?.cancel();
    _syncStatusSub = null;
    final db = _db;
    _db = null;
    _repo = null;
    if (signOut) _ready = false;
    _setSyncError(null);
    if (db != null) {
      await closeDatabase(db, clearLocalData: signOut);
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _authSub?.cancel();
    _syncStatusSub?.cancel();
    _shareSub?.cancel();
    _shareReceiver.dispose();
    _syncErrorNotifier.dispose();
    final db = _db;
    if (db != null) closeDatabase(db);
    super.dispose();
  }

  void _drainPendingShare() {
    final pending = _pendingSharedImagePath;
    if (pending == null || !_ready || _repo == null) return;
    _pendingSharedImagePath = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _handleSharedImage(pending);
    });
  }

  Future<void> _handleSharedImage(String path) async {
    if (!_ready || _repo == null) {
      _pendingSharedImagePath = path;
      return;
    }
    final repo = _repo!;
    final context = _rootNavigatorKey.currentContext;
    if (context == null) {
      _pendingSharedImagePath = path;
      return;
    }
    try {
      final bytes = await File(path).readAsBytes();
      final mimeType =
          path.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg';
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
      builder: (context, child) {
        if (!_ready) return const AuthScreen();
        return ValueListenableBuilder<String?>(
          valueListenable: _syncErrorNotifier,
          builder: (context, syncError, shellChild) {
            final scope = DatabaseScope(
              repository: _repo,
              syncError: syncError,
              child: shellChild ?? const SizedBox.shrink(),
            );
            // Keep Column tree structurally invariant so background sync ticks
            // never unmount screens, dialogs, or active TextField IME state.
            return Column(
              children: [
                if (syncError != null)
                  SafeArea(
                    bottom: false,
                    child: MaterialBanner(
                      content: Text(
                        syncError,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                      actions: [
                        TextButton(
                          onPressed: () {
                            _setSyncError(null);
                            _connect();
                          },
                          child: const Text('Retry'),
                        ),
                        TextButton(
                          onPressed: () => _setSyncError(null),
                          child: const Text('Dismiss'),
                        ),
                      ],
                    ),
                  ),
                Expanded(child: scope),
              ],
            );
          },
          child: child,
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
