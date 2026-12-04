import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:powersync/powersync.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config.dart';

/// PowerSync backend connector authenticated against Supabase Auth.
///
/// fetchCredentials() supplies the short-lived Supabase access token as the
/// PowerSync auth token (the PowerSync instance must be configured with
/// `aud: authenticated` / "Use Supabase Auth"). Local mutations are uploaded
/// to Supabase PostgREST, with RLS enforcing row ownership.
class SupabaseBackendConnector extends PowerSyncBackendConnector {
  SupabaseBackendConnector() : _client = Supabase.instance.client;

  final SupabaseClient _client;

  @override
  Future<PowerSyncCredentials?> fetchCredentials() async {
    final initial = _client.auth.currentSession;
    if (initial == null) {
      return null;
    }
    var active = initial;
    if (active.isExpired) {
      try {
        final refreshed = await _client.auth.refreshSession();
        if (refreshed.session != null) {
          active = refreshed.session!;
        }
      } catch (e) {
        debugPrint('PowerSync token refresh failed: $e');
      }
    }
    return PowerSyncCredentials(
      endpoint: kPowerSyncUrl,
      token: active.accessToken,
      userId: active.user.id,
    );
  }

  @override
  void invalidateCredentials() {
    // Credentials are re-fetched from Supabase Auth on each connect.
  }

  static const _boolColumns = {
    'is_owner_registered',
    'rollover_enabled',
    'is_pending_review',
  };

  Map<String, dynamic> _normalizeRow(
    String tableName,
    Map<String, dynamic>? raw,
  ) {
    if (raw == null) return {};
    return raw.map((key, value) {
      if (_boolColumns.contains(key) && value is num) {
        return MapEntry(key, value != 0);
      }
      if (tableName == 'receipts' &&
          key == 'raw_extracted_json' &&
          value is String) {
        try {
          return MapEntry(key, jsonDecode(value));
        } catch (_) {
          return MapEntry(key, {'raw': value});
        }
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
            ..._normalizeRow(entry.table, entry.opData),
            'id': entry.id,
            if (entry.table != 'profiles') 'user_id': userId,
          };
          try {
            await table.upsert(record);
          } on PostgrestException catch (e) {
            // 23505 = unique constraint (e.g. duplicate dedup_hash from
            // email-webhook or another device). Skip so queue does not stall.
            if (entry.table == 'transactions' && e.code == '23505') {
              debugPrint('Skipped duplicate server transaction ${entry.id}');
            } else {
              rethrow;
            }
          }
          break;
        case UpdateType.patch:
          await table
              .update(_normalizeRow(entry.table, entry.opData))
              .eq('id', entry.id);
          break;
        case UpdateType.delete:
          await table.delete().eq('id', entry.id);
          break;
      }
    }
    await batch.complete();
  }
}
