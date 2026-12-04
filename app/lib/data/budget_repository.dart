import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:powersync/powersync.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'models.dart';

/// Offline-first repository backed by PowerSync SQLite + Supabase Edge Functions.
class BudgetRepository {
  BudgetRepository({required this.db, SupabaseClient? supabase})
      : _supabase = supabase ?? Supabase.instance.client;

  final PowerSyncDatabase db;
  final SupabaseClient _supabase;
  final Uuid _uuid = const Uuid();

  String get _userId => _supabase.auth.currentUser?.id ?? '';

  /// Deterministic dedup hash (Dedup Engine v1):
  /// Combines normalized amount (2dp), 5-minute timestamp bucket, and optional reference ID.
  static String computeDedupHash({
    required double amountMyr,
    required DateTime occurredAt,
    String? referenceId,
  }) {
    final cleanRef = referenceId?.trim().toUpperCase() ?? '';
    final normalizedAmount = amountMyr.toStringAsFixed(2);
    final bucket = occurredAt.toUtc().millisecondsSinceEpoch ~/ (5 * 60 * 1000);
    final payload = cleanRef.isNotEmpty
        ? 'ref:$cleanRef|amt:$normalizedAmount'
        : 'bucket:$bucket|amt:$normalizedAmount';
    return sha256.convert(utf8.encode(payload)).toString();
  }

  // ==================== Accounts ====================

  Stream<List<AccountModel>> watchAccounts() {
    return db
        .watch(
          'SELECT * FROM accounts WHERE deleted_at IS NULL ORDER BY name ASC',
        )
        .map((rows) => rows.map(AccountModel.fromRow).toList());
  }

  Future<List<AccountModel>> getAccounts() async {
    final rows = await db.getAll(
      'SELECT * FROM accounts WHERE deleted_at IS NULL ORDER BY name ASC',
    );
    return rows.map(AccountModel.fromRow).toList();
  }

  Future<String> upsertAccount({
    String? id,
    required String name,
    String? institution,
    required String accountType,
    required double currentBalance,
    String? last4OrAlias,
    required bool isOwnerRegistered,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final accountId = id ?? _uuid.v4();
    if (id == null) {
      await db.execute(
        '''
        INSERT INTO accounts (
          id, user_id, name, institution, account_type, current_balance,
          last4_or_alias, is_owner_registered, created_at, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ''',
        [
          accountId,
          _userId,
          name.trim(),
          institution?.trim().isEmpty == true ? null : institution?.trim(),
          accountType,
          currentBalance,
          last4OrAlias?.trim().isEmpty == true ? null : last4OrAlias?.trim(),
          isOwnerRegistered ? 1 : 0,
          now,
          now,
        ],
      );
    } else {
      await db.execute(
        '''
        UPDATE accounts
        SET name = ?, institution = ?, account_type = ?, current_balance = ?,
            last4_or_alias = ?, is_owner_registered = ?, updated_at = ?
        WHERE id = ?
        ''',
        [
          name.trim(),
          institution?.trim().isEmpty == true ? null : institution?.trim(),
          accountType,
          currentBalance,
          last4OrAlias?.trim().isEmpty == true ? null : last4OrAlias?.trim(),
          isOwnerRegistered ? 1 : 0,
          now,
          accountId,
        ],
      );
    }
    return accountId;
  }

  Future<void> softDeleteAccount(String id) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await db.execute(
      'UPDATE accounts SET deleted_at = ?, updated_at = ? WHERE id = ?',
      [now, now, id],
    );
  }

  /// F4 helper: matches a merchant/institution string against registered owner accounts.
  AccountModel? matchOwnerAccount(List<AccountModel> accounts, String? text) {
    if (text == null || text.trim().isEmpty) return null;
    final needle = text.toLowerCase();
    for (final acc in accounts.where((a) => a.isOwnerRegistered)) {
      final candidates = [
        acc.name,
        if (acc.institution != null) acc.institution!,
        if (acc.last4OrAlias != null) acc.last4OrAlias!,
      ];
      for (final c in candidates) {
        final clean = c.trim().toLowerCase();
        if (clean.length >= 3 && (needle.contains(clean) || clean.contains(needle))) {
          return acc;
        }
      }
    }
    return null;
  }

  // ==================== Transactions ====================

  Stream<List<TransactionModel>> watchTransactions({int limit = 200}) {
    return db
        .watch(
          'SELECT * FROM transactions WHERE deleted_at IS NULL '
          'ORDER BY occurred_at DESC LIMIT ?',
          parameters: [limit],
        )
        .map((rows) => rows.map(TransactionModel.fromRow).toList());
  }

  Future<bool> hasDuplicateTransaction(String dedupHash) async {
    final rows = await db.getAll(
      'SELECT id FROM transactions WHERE dedup_hash = ? AND deleted_at IS NULL LIMIT 1',
      [dedupHash],
    );
    return rows.isNotEmpty;
  }

  /// Inserts a transaction with double-entry balance updates (F4),
  /// linked savings goal auto-increment (F3/F4), and optional receipt record.
  Future<String> addTransaction({
    required String type,
    required double amountMyr,
    String? sourceAccountId,
    String? destinationAccountId,
    String? merchantOrCounterparty,
    String? category,
    String sourceChannel = 'MANUAL',
    String? referenceId,
    required DateTime occurredAt,
    ExtractedReceipt? receipt,
    bool skipDedupHash = false,
    String? dedupHashOverride,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final txId = _uuid.v4();
    // Priority: explicit override (statement imports) > computed > none.
    final String? dedupHash = dedupHashOverride ??
        (skipDedupHash
            ? null
            : computeDedupHash(
                amountMyr: amountMyr,
                occurredAt: occurredAt,
                referenceId: referenceId,
              ));

    await db.writeTransaction((tx) async {
      await tx.execute(
        '''
        INSERT INTO transactions (
          id, user_id, type, amount_myr, source_account_id, destination_account_id,
          merchant_or_counterparty, category, source_channel, reference_id,
          dedup_hash, occurred_at, created_at, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ''',
        [
          txId,
          _userId,
          type,
          amountMyr,
          sourceAccountId,
          type == 'TRANSFER' ? destinationAccountId : null,
          merchantOrCounterparty?.trim().isEmpty == true
              ? null
              : merchantOrCounterparty?.trim(),
          category?.trim().isEmpty == true ? null : category?.trim(),
          sourceChannel,
          referenceId?.trim().isEmpty == true ? null : referenceId?.trim(),
          dedupHash,
          occurredAt.toUtc().toIso8601String(),
          now,
          now,
        ],
      );

      // Local double-entry balance update for instant offline-first UI
      if (type == 'EXPENSE' && sourceAccountId != null) {
        await tx.execute(
          'UPDATE accounts SET current_balance = current_balance - ?, updated_at = ? WHERE id = ?',
          [amountMyr, now, sourceAccountId],
        );
      } else if (type == 'INCOME' && sourceAccountId != null) {
        await tx.execute(
          'UPDATE accounts SET current_balance = current_balance + ?, updated_at = ? WHERE id = ?',
          [amountMyr, now, sourceAccountId],
        );
      } else if (type == 'TRANSFER') {
        if (sourceAccountId != null) {
          await tx.execute(
            'UPDATE accounts SET current_balance = current_balance - ?, updated_at = ? WHERE id = ?',
            [amountMyr, now, sourceAccountId],
          );
        }
        if (destinationAccountId != null) {
          await tx.execute(
            'UPDATE accounts SET current_balance = current_balance + ?, updated_at = ? WHERE id = ?',
            [amountMyr, now, destinationAccountId],
          );
          // Auto-increment any savings goal linked to the destination account
          await tx.execute(
            'UPDATE savings_goals SET current_amount_myr = current_amount_myr + ?, updated_at = ? '
            'WHERE linked_account_id = ? AND deleted_at IS NULL',
            [amountMyr, now, destinationAccountId],
          );
        }
      }

      if (receipt != null) {
        await tx.execute(
          '''
          INSERT INTO receipts (
            id, user_id, transaction_id, raw_extracted_json, confidence, created_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?)
          ''',
          [
            _uuid.v4(),
            _userId,
            txId,
            receipt.rawJson,
            receipt.confidence,
            now,
            now,
          ],
        );
      }

      // Learn merchant -> category mapping for future scans
      final merchant = merchantOrCounterparty?.trim();
      final cat = category?.trim();
      if (merchant != null &&
          merchant.isNotEmpty &&
          cat != null &&
          cat.isNotEmpty &&
          type != 'TRANSFER') {
        final existing = await tx.getAll(
          'SELECT id FROM merchant_rules WHERE lower(merchant_pattern) = lower(?) AND deleted_at IS NULL LIMIT 1',
          [merchant],
        );
        if (existing.isEmpty) {
          await tx.execute(
            '''
            INSERT INTO merchant_rules (id, user_id, merchant_pattern, category, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?)
            ''',
            [_uuid.v4(), _userId, merchant, cat, now, now],
          );
        } else {
          await tx.execute(
            'UPDATE merchant_rules SET category = ?, updated_at = ? WHERE id = ?',
            [cat, now, existing.first['id']],
          );
        }
      }
    });

    return txId;
  }

  Future<void> softDeleteTransaction(TransactionModel item) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await db.writeTransaction((tx) async {
      await tx.execute(
        'UPDATE transactions SET deleted_at = ?, updated_at = ? WHERE id = ?',
        [now, now, item.id],
      );
      // Reverse local balance impact
      if (item.type == 'EXPENSE' && item.sourceAccountId != null) {
        await tx.execute(
          'UPDATE accounts SET current_balance = current_balance + ?, updated_at = ? WHERE id = ?',
          [item.amountMyr, now, item.sourceAccountId],
        );
      } else if (item.type == 'INCOME' && item.sourceAccountId != null) {
        await tx.execute(
          'UPDATE accounts SET current_balance = current_balance - ?, updated_at = ? WHERE id = ?',
          [item.amountMyr, now, item.sourceAccountId],
        );
      } else if (item.type == 'TRANSFER') {
        if (item.sourceAccountId != null) {
          await tx.execute(
            'UPDATE accounts SET current_balance = current_balance + ?, updated_at = ? WHERE id = ?',
            [item.amountMyr, now, item.sourceAccountId],
          );
        }
        if (item.destinationAccountId != null) {
          await tx.execute(
            'UPDATE accounts SET current_balance = current_balance - ?, updated_at = ? WHERE id = ?',
            [item.amountMyr, now, item.destinationAccountId],
          );
        }
      }
    });
  }

  Future<String?> lookupLearnedCategory(String? merchant) async {
    if (merchant == null || merchant.trim().isEmpty) return null;
    final rows = await db.getAll(
      'SELECT category FROM merchant_rules WHERE lower(merchant_pattern) = lower(?) AND deleted_at IS NULL LIMIT 1',
      [merchant.trim()],
    );
    if (rows.isEmpty) return null;
    return rows.first['category'] as String?;
  }

  // ==================== Daily Budget ====================

  Stream<BudgetModel?> watchDailyBudget() {
    return db
        .watch(
          "SELECT * FROM budgets WHERE period = 'DAILY' AND category IS NULL "
          'AND deleted_at IS NULL ORDER BY updated_at DESC LIMIT 1',
        )
        .map((rows) => rows.isEmpty ? null : BudgetModel.fromRow(rows.first));
  }

  Future<void> upsertDailyBudget({
    String? existingId,
    required double limitMyr,
    required bool rolloverEnabled,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    if (existingId == null) {
      await db.execute(
        '''
        INSERT INTO budgets (id, user_id, period, category, limit_myr, rollover_enabled, created_at, updated_at)
        VALUES (?, ?, 'DAILY', NULL, ?, ?, ?, ?)
        ''',
        [_uuid.v4(), _userId, limitMyr, rolloverEnabled ? 1 : 0, now, now],
      );
    } else {
      await db.execute(
        'UPDATE budgets SET limit_myr = ?, rollover_enabled = ?, updated_at = ? WHERE id = ?',
        [limitMyr, rolloverEnabled ? 1 : 0, now, existingId],
      );
    }
  }

  // ==================== Savings Goals ====================

  Stream<List<SavingsGoalModel>> watchSavingsGoals() {
    return db
        .watch(
          'SELECT * FROM savings_goals WHERE deleted_at IS NULL ORDER BY created_at DESC',
        )
        .map((rows) => rows.map(SavingsGoalModel.fromRow).toList());
  }

  Future<void> upsertSavingsGoal({
    String? id,
    required String name,
    required double targetAmountMyr,
    required double currentAmountMyr,
    DateTime? targetDate,
    String? linkedAccountId,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final dateStr = targetDate == null
        ? null
        : '${targetDate.year.toString().padLeft(4, '0')}-'
            '${targetDate.month.toString().padLeft(2, '0')}-'
            '${targetDate.day.toString().padLeft(2, '0')}';

    if (id == null) {
      await db.execute(
        '''
        INSERT INTO savings_goals (
          id, user_id, name, target_amount_myr, current_amount_myr,
          target_date, linked_account_id, created_at, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
        ''',
        [
          _uuid.v4(),
          _userId,
          name.trim(),
          targetAmountMyr,
          currentAmountMyr,
          dateStr,
          linkedAccountId,
          now,
          now,
        ],
      );
    } else {
      await db.execute(
        '''
        UPDATE savings_goals
        SET name = ?, target_amount_myr = ?, current_amount_myr = ?,
            target_date = ?, linked_account_id = ?, updated_at = ?
        WHERE id = ?
        ''',
        [
          name.trim(),
          targetAmountMyr,
          currentAmountMyr,
          dateStr,
          linkedAccountId,
          now,
          id,
        ],
      );
    }
  }

  Future<void> addSavingsContribution(String goalId, double amountMyr) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await db.execute(
      'UPDATE savings_goals SET current_amount_myr = current_amount_myr + ?, updated_at = ? WHERE id = ?',
      [amountMyr, now, goalId],
    );
  }

  Future<void> softDeleteSavingsGoal(String id) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await db.execute(
      'UPDATE savings_goals SET deleted_at = ?, updated_at = ? WHERE id = ?',
      [now, now, id],
    );
  }

  // ==================== Gemini Receipt Extraction ====================

  Future<ExtractedReceipt> extractReceipt({
    required Uint8List bytes,
    required String mimeType,
  }) async {
    final res = await _supabase.functions.invoke(
      'extract-receipt',
      body: {
        'image_base64': base64Encode(bytes),
        'mime_type': mimeType,
      },
    );
    final data = res.data;
    if (data is Map<String, dynamic> && data['extracted'] is Map<String, dynamic>) {
      return ExtractedReceipt.fromJson(
        data['extracted'] as Map<String, dynamic>,
      );
    }
    throw Exception('Unexpected extraction response: $data');
  }
}
