import 'package:powersync/powersync.dart';

import 'backend_connector.dart';
import 'schema.dart';

/// Opens the local PowerSync database (SQLite file in app documents),
/// attaches the Supabase auth connector, and starts syncing.
Future<PowerSyncDatabase> openDatabase() async {
  final connector = SupabaseBackendConnector();

  final db = PowerSyncDatabase(
    schema: schema,
    path: 'budget-tracking.db',
  );
  await db.initialize();

  await db.connect(connector: connector);
  return db;
}

/// Tearing down cleanly on app exit (call from App.dispose in Phase 1
/// if lifecycle management is needed).
Future<void> closeDatabase(PowerSyncDatabase db) async {
  await db.disconnect();
  await db.close();
}
