import 'package:powersync/powersync.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config.dart';

/// PowerSync backend connector authenticated against Supabase Auth.
///
/// fetchCredentials() supplies the short-lived Supabase access token as the
/// PowerSync auth token (the PowerSync instance must be configured to verify
/// Supabase JWTs). Local mutations are uploaded to Supabase PostgREST, with
/// RLS enforcing row ownership.
class SupabaseBackendConnector extends PowerSyncBackendConnector {
  SupabaseBackendConnector() : _client = Supabase.instance.client;

  final SupabaseClient _client;

  @override
  Future<PowerSyncCredentials?> fetchCredentials() async {
    final session = _client.auth.currentSession;
    if (session == null) {
      // Not signed in — the SDK will retry when auth state changes.
      return null;
    }
    return PowerSyncCredentials(
      endpoint: kPowerSyncUrl,
      token: session.accessToken,
      userId: session.user.id,
    );
  }

  @override
  void invalidateCredentials() {
    // Credentials are re-fetched from Supabase Auth on each connect; nothing
    // to evict locally.
  }

  static const _boolColumns = {'is_owner_registered', 'rollover_enabled'};

  Map<String, dynamic> _normalizeRow(Map<String, dynamic>? raw) {
    if (raw == null) return {};
    return raw.map((key, value) {
      if (_boolColumns.contains(key) && value is num) {
        return MapEntry(key, value != 0);
      }
      return MapEntry(key, value);
    });
  }

  @override
  Future<void> uploadData(PowerSyncDatabase database) async {
    final batch = await database.getCrudBatch();
    if (batch == null) return;

    final userId = _client.auth.currentSession?.user.id;
    for (final entry in batch.crud) {
      final table = _client.from(entry.table);
      switch (entry.op) {
        case UpdateType.put:
          final record = <String, dynamic>{
            ..._normalizeRow(entry.opData),
            'id': entry.id,
            if (entry.table != 'profiles') 'user_id': userId,
          };
          await table.upsert(record);
          break;
        case UpdateType.patch:
          await table.update(_normalizeRow(entry.opData)).eq('id', entry.id);
          break;
        case UpdateType.delete:
          await table.delete().eq('id', entry.id);
          break;
      }
    }
    await batch.complete();
  }
}
