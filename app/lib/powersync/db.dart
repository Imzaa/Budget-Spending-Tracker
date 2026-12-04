import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path_provider/path_provider.dart';
import 'package:powersync/powersync.dart';

import 'backend_connector.dart';
import 'schema.dart';

Future<String> _resolveDatabasePath() async {
  if (kIsWeb) return 'budget-tracking.db';
  final dir = await getApplicationDocumentsDirectory();
  return '${dir.path}/budget-tracking.db';
}

/// Opens and initializes the local PowerSync SQLite database in the platform's
/// writable app documents directory (preventing SqliteException code 14 on Android/iOS).
Future<PowerSyncDatabase> openLocalDatabase() async {
  final path = await _resolveDatabasePath();
  final db = PowerSyncDatabase(
    schema: schema,
    path: path,
  );
  await db.initialize();
  return db;
}

/// Starts syncing an already-initialized local PowerSync database with PowerSync Cloud.
Future<void> connectDatabase(PowerSyncDatabase db) async {
  final connector = SupabaseBackendConnector();
  await db.connect(connector: connector);
}

/// Tears down the database cleanly. Pass [clearLocalData] = true on sign-out
/// so switching accounts on the same device never shows another user's cached rows.
Future<void> closeDatabase(
  PowerSyncDatabase db, {
  bool clearLocalData = false,
}) async {
  if (clearLocalData) {
    await db.disconnectAndClear();
  } else {
    await db.disconnect();
  }
  await db.close();
}
