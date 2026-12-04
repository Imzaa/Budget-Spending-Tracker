import 'dart:convert';
import 'dart:typed_data';

import 'package:powersync/powersync.dart';
import 'package:sqlite_async/sqlite_async.dart' show SqliteWriteContext;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../services/dedup_engine.dart';
import '../services/device_service.dart';
import '../services/merchant_categorizer.dart';
import '../services/transfer_matcher.dart';
import 'models.dart';

/// Offline-first repository backed by PowerSync SQLite + Supabase Storage/Functions.
class BudgetRepository {
  BudgetRepository({required this.db, SupabaseClient? supabase})
      : _supabase = supabase ?? Supabase.instance.client;

  final PowerSyncDatabase db;
  final SupabaseClient _supabase;
  final Uuid _uuid = const Uuid();

  String get _userId => _supabase.auth.currentUser?.id ?? '';
  String? get userEmail => _supabase.auth.currentUser?.email;
  String? get userDisplayName =>
      _supabase.auth.currentUser?.userMetadata?['display_name'] as String?;

  static String computeDedupHash({
    required double amountMyr,
    required DateTime occurredAt,
    String? referenceId,
  }) =>
      DedupEngine.computeDedupHash(
        amountMyr: amountMyr,
        occurredAt: occurredAt,
        referenceId: referenceId,
      );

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
    final deviceId = await DeviceService.instance.getDeviceId();
    final accountId = id ?? _uuid.v4();
    if (id == null) {
      await db.execute(
        '''
        INSERT INTO accounts (
          id, user_id, name, institution, account_type, current_balance,
          last4_or_alias, is_owner_registered, created_at, updated_at, device_id
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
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
          deviceId,
        ],
      );
    } else {
      await db.execute(
        '''
        UPDATE accounts
        SET name = ?, institution = ?, account_type = ?, current_balance = ?,
            last4_or_alias = ?, is_owner_registered = ?, updated_at = ?, device_id = ?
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
          deviceId,
          accountId,
        ],
      );
    }
    return accountId;
  }

  Future<void> softDeleteAccount(String id) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final deviceId = await DeviceService.instance.getDeviceId();
    await db.writeTransaction((tx) async {
      await tx.execute(
        'UPDATE accounts SET deleted_at = ?, updated_at = ?, device_id = ? WHERE id = ?',
        [now, now, deviceId, id],
      );
      await tx.execute(
        'UPDATE savings_goals SET linked_account_id = NULL, updated_at = ?, device_id = ? '
        'WHERE linked_account_id = ? AND deleted_at IS NULL',
        [now, deviceId, id],
      );
    });
  }

  AccountModel? matchOwnerAccount(List<AccountModel> accounts, String? text) =>
      TransferMatcher.matchOwnerAccount(accounts, text);

  // ==================== Transactions ====================

  Stream<List<TransactionModel>> watchTransactions({int limit = 300}) {
    return db
        .watch(
          'SELECT * FROM transactions WHERE deleted_at IS NULL '
          'ORDER BY occurred_at DESC LIMIT ?',
          parameters: [limit],
        )
        .map((rows) => rows.map(TransactionModel.fromRow).toList());
  }

  Future<List<TransactionModel>> getTransactions({int limit = 500}) async {
    final rows = await db.getAll(
      'SELECT * FROM transactions WHERE deleted_at IS NULL '
      'ORDER BY occurred_at DESC LIMIT ?',
      [limit],
    );
    return rows.map(TransactionModel.fromRow).toList();
  }

  Future<bool> hasDuplicateTransaction(String dedupHash) async {
    final rows = await db.getAll(
      'SELECT id FROM transactions WHERE dedup_hash = ? AND deleted_at IS NULL LIMIT 1',
      [dedupHash],
    );
    return rows.isNotEmpty;
  }

  Future<List<DedupMatch>> findDuplicateMatches({
    required double amountMyr,
    required DateTime occurredAt,
    String? referenceId,
    String? merchant,
    String? excludeTransactionId,
  }) async {
    final recent = await getTransactions(limit: 400);
    return DedupEngine.findMatches(
      amountMyr: amountMyr,
      occurredAt: occurredAt,
      referenceId: referenceId,
      merchant: merchant,
      candidates: recent,
      excludeTransactionId: excludeTransactionId,
    );
  }

  /// Uploads a receipt image to private Supabase Storage (`receipts` bucket).
  /// Returns the storage path on success, or null if upload fails/offline.
  Future<String?> uploadReceiptImage({
    required String receiptId,
    required Uint8List bytes,
    required String mimeType,
  }) async {
    if (_userId.isEmpty) return null;
    final backupEnabled =
        await DeviceService.instance.getBackupReceiptsToCloud();
    if (!backupEnabled) return null;

    final ext = mimeType.contains('png')
        ? 'png'
        : mimeType.contains('webp')
            ? 'webp'
            : 'jpg';
    final path = '$_userId/$receiptId.$ext';
    try {
      await _supabase.storage.from('receipts').uploadBinary(
            path,
            bytes,
            fileOptions: FileOptions(contentType: mimeType, upsert: true),
          );
      return path;
    } catch (_) {
      return null;
    }
  }

  Future<ReceiptModel?> getReceiptForTransaction(String transactionId) async {
    final rows = await db.getAll(
      'SELECT * FROM receipts WHERE transaction_id = ? AND deleted_at IS NULL LIMIT 1',
      [transactionId],
    );
    if (rows.isEmpty) return null;
    return ReceiptModel.fromRow(rows.first);
  }

  Future<String?> getReceiptSignedUrl(String storagePath) async {
    try {
      return await _supabase.storage
          .from('receipts')
          .createSignedUrl(storagePath, 3600);
    } catch (_) {
      return null;
    }
  }

  /// Inserts a transaction with double-entry balance updates (F4),
  /// linked savings goal auto-increment (F3/F4), and optional receipt record.
  Future<String> addTransaction({
    required String type,
    required double amountMyr,
    String? sourceAccountId,
    String? destinationAccountId,
    String? transferPairId,
    String? merchantOrCounterparty,
    String? category,
    String sourceChannel = 'MANUAL',
    String? paymentMethod,
    String? transferSubtype,
    bool isPendingReview = false,
    String? referenceId,
    required DateTime occurredAt,
    ExtractedReceipt? receipt,
    String? receiptStoragePath,
    bool skipDedupHash = false,
    String? dedupHashOverride,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final deviceId = await DeviceService.instance.getDeviceId();
    final txId = _uuid.v4();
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
          transfer_pair_id, merchant_or_counterparty, category, source_channel,
          payment_method, transfer_subtype, is_pending_review, reference_id,
          dedup_hash, occurred_at, created_at, updated_at, device_id
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ''',
        [
          txId,
          _userId,
          type,
          amountMyr,
          sourceAccountId,
          type == 'TRANSFER' ? destinationAccountId : null,
          transferPairId,
          merchantOrCounterparty?.trim().isEmpty == true
              ? null
              : merchantOrCounterparty?.trim(),
          category?.trim().isEmpty == true ? null : category?.trim(),
          sourceChannel,
          paymentMethod?.trim().isEmpty == true ? null : paymentMethod?.trim(),
          type == 'TRANSFER' ? transferSubtype : null,
          isPendingReview ? 1 : 0,
          referenceId?.trim().isEmpty == true ? null : referenceId?.trim(),
          dedupHash,
          occurredAt.toUtc().toIso8601String(),
          now,
          now,
          deviceId,
        ],
      );

      await _applyBalanceDelta(
        tx,
        type: type,
        amountMyr: amountMyr,
        sourceAccountId: sourceAccountId,
        destinationAccountId: destinationAccountId,
        multiplier: 1,
        now: now,
        deviceId: deviceId,
      );

      if (receipt != null) {
        await tx.execute(
          '''
          INSERT INTO receipts (
            id, user_id, transaction_id, storage_path, raw_extracted_json,
            ocr_raw_text, confidence, created_at, updated_at, device_id
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          ''',
          [
            _uuid.v4(),
            _userId,
            txId,
            receiptStoragePath,
            receipt.rawJson,
            receipt.ocrRawText,
            receipt.confidence,
            now,
            now,
            deviceId,
          ],
        );
      }

      await _learnMerchantRule(
        tx,
        merchant: merchantOrCounterparty,
        category: category,
        type: type,
        now: now,
        deviceId: deviceId,
      );
    });

    return txId;
  }

  /// Edits an existing transaction, reversing old account balance impacts and
  /// applying the updated transaction's impact atomically.
  Future<void> updateTransaction({
    required TransactionModel existing,
    required String type,
    required double amountMyr,
    String? sourceAccountId,
    String? destinationAccountId,
    String? merchantOrCounterparty,
    String? category,
    String? paymentMethod,
    String? transferSubtype,
    bool isPendingReview = false,
    String? referenceId,
    required DateTime occurredAt,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final deviceId = await DeviceService.instance.getDeviceId();

    await db.writeTransaction((tx) async {
      // Reverse previous balance impact
      await _applyBalanceDelta(
        tx,
        type: existing.type,
        amountMyr: existing.amountMyr,
        sourceAccountId: existing.sourceAccountId,
        destinationAccountId: existing.destinationAccountId,
        multiplier: -1,
        now: now,
        deviceId: deviceId,
      );

      await tx.execute(
        '''
        UPDATE transactions
        SET type = ?, amount_myr = ?, source_account_id = ?, destination_account_id = ?,
            merchant_or_counterparty = ?, category = ?, payment_method = ?,
            transfer_subtype = ?, is_pending_review = ?, reference_id = ?,
            occurred_at = ?, updated_at = ?, device_id = ?
        WHERE id = ?
        ''',
        [
          type,
          amountMyr,
          sourceAccountId,
          type == 'TRANSFER' ? destinationAccountId : null,
          merchantOrCounterparty?.trim().isEmpty == true
              ? null
              : merchantOrCounterparty?.trim(),
          category?.trim().isEmpty == true ? null : category?.trim(),
          paymentMethod?.trim().isEmpty == true ? null : paymentMethod?.trim(),
          type == 'TRANSFER' ? transferSubtype : null,
          isPendingReview ? 1 : 0,
          referenceId?.trim().isEmpty == true ? null : referenceId?.trim(),
          occurredAt.toUtc().toIso8601String(),
          now,
          deviceId,
          existing.id,
        ],
      );

      await _applyBalanceDelta(
        tx,
        type: type,
        amountMyr: amountMyr,
        sourceAccountId: sourceAccountId,
        destinationAccountId: destinationAccountId,
        multiplier: 1,
        now: now,
        deviceId: deviceId,
      );

      await _learnMerchantRule(
        tx,
        merchant: merchantOrCounterparty,
        category: category,
        type: type,
        now: now,
        deviceId: deviceId,
      );
    });
  }

  /// Merges an incoming capture (e.g. receipt scan or notification) into an
  /// existing transaction during deduplication (F2.4).
  Future<void> mergeIntoExistingTransaction({
    required TransactionModel existing,
    ExtractedReceipt? receipt,
    String? receiptStoragePath,
    String? newReferenceId,
    String? newPaymentMethod,
    String? newMerchant,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final deviceId = await DeviceService.instance.getDeviceId();
    await db.writeTransaction((tx) async {
      await tx.execute(
        '''
        UPDATE transactions
        SET reference_id = COALESCE(NULLIF(?, ''), reference_id),
            payment_method = COALESCE(NULLIF(?, ''), payment_method),
            merchant_or_counterparty = COALESCE(merchant_or_counterparty, NULLIF(?, '')),
            is_pending_review = 0,
            updated_at = ?,
            device_id = ?
        WHERE id = ?
        ''',
        [
          newReferenceId?.trim() ?? '',
          newPaymentMethod?.trim() ?? '',
          newMerchant?.trim() ?? '',
          now,
          deviceId,
          existing.id,
        ],
      );

      if (receipt != null) {
        await tx.execute(
          '''
          INSERT INTO receipts (
            id, user_id, transaction_id, storage_path, raw_extracted_json,
            ocr_raw_text, confidence, created_at, updated_at, device_id
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          ''',
          [
            _uuid.v4(),
            _userId,
            existing.id,
            receiptStoragePath,
            receipt.rawJson,
            receipt.ocrRawText,
            receipt.confidence,
            now,
            now,
            deviceId,
          ],
        );
      }
    });
  }

  Future<void> approvePendingTransaction(TransactionModel item) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final deviceId = await DeviceService.instance.getDeviceId();
    await db.execute(
      'UPDATE transactions SET is_pending_review = 0, updated_at = ?, device_id = ? WHERE id = ?',
      [now, deviceId, item.id],
    );
  }

  /// F4: Converts an unlinked (outgoing EXPENSE, incoming INCOME) pair across
  /// two owner accounts into a single `TRANSFER` record and tombstones the twin.
  Future<void> convertPairToTransfer(TransferPairCandidate pair) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final deviceId = await DeviceService.instance.getDeviceId();
    final out = pair.outgoing;
    final incoming = pair.incoming;

    await db.writeTransaction((tx) async {
      // Reverse old impacts so net effect stays exact when re-applied
      await _applyBalanceDelta(
        tx,
        type: out.type,
        amountMyr: out.amountMyr,
        sourceAccountId: out.sourceAccountId,
        destinationAccountId: out.destinationAccountId,
        multiplier: -1,
        now: now,
        deviceId: deviceId,
      );
      await _applyBalanceDelta(
        tx,
        type: incoming.type,
        amountMyr: incoming.amountMyr,
        sourceAccountId: incoming.sourceAccountId,
        destinationAccountId: incoming.destinationAccountId,
        multiplier: -1,
        now: now,
        deviceId: deviceId,
      );

      // Soft-delete the incoming leg
      await tx.execute(
        'UPDATE transactions SET deleted_at = ?, transfer_pair_id = ?, updated_at = ?, device_id = ? WHERE id = ?',
        [now, out.id, now, deviceId, incoming.id],
      );

      // Promote outgoing leg to TRANSFER
      await tx.execute(
        '''
        UPDATE transactions
        SET type = 'TRANSFER',
            destination_account_id = ?,
            transfer_pair_id = ?,
            category = 'TRANSFER',
            transfer_subtype = COALESCE(transfer_subtype, 'DuitNow'),
            is_pending_review = 0,
            updated_at = ?,
            device_id = ?
        WHERE id = ?
        ''',
        [incoming.sourceAccountId, incoming.id, now, deviceId, out.id],
      );

      // Apply TRANSFER delta (debits source, credits destination, updates linked goals)
      await _applyBalanceDelta(
        tx,
        type: 'TRANSFER',
        amountMyr: out.amountMyr,
        sourceAccountId: out.sourceAccountId,
        destinationAccountId: incoming.sourceAccountId,
        multiplier: 1,
        now: now,
        deviceId: deviceId,
      );
    });
  }

  Future<void> softDeleteTransaction(TransactionModel item) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final deviceId = await DeviceService.instance.getDeviceId();
    await db.writeTransaction((tx) async {
      await tx.execute(
        'UPDATE transactions SET deleted_at = ?, updated_at = ?, device_id = ? WHERE id = ?',
        [now, now, deviceId, item.id],
      );
      await _applyBalanceDelta(
        tx,
        type: item.type,
        amountMyr: item.amountMyr,
        sourceAccountId: item.sourceAccountId,
        destinationAccountId: item.destinationAccountId,
        multiplier: -1,
        now: now,
        deviceId: deviceId,
      );
    });
  }

  Future<void> _applyBalanceDelta(
    SqliteWriteContext tx, {
    required String type,
    required double amountMyr,
    String? sourceAccountId,
    String? destinationAccountId,
    required int multiplier, // +1 to apply, -1 to reverse
    required String now,
    required String deviceId,
  }) async {
    final amt = amountMyr * multiplier;
    if (type == 'EXPENSE' && sourceAccountId != null) {
      await tx.execute(
        'UPDATE accounts SET current_balance = current_balance - ?, updated_at = ?, device_id = ? WHERE id = ?',
        [amt, now, deviceId, sourceAccountId],
      );
    } else if (type == 'INCOME' && sourceAccountId != null) {
      await tx.execute(
        'UPDATE accounts SET current_balance = current_balance + ?, updated_at = ?, device_id = ? WHERE id = ?',
        [amt, now, deviceId, sourceAccountId],
      );
    } else if (type == 'TRANSFER') {
      if (sourceAccountId != null) {
        await tx.execute(
          'UPDATE accounts SET current_balance = current_balance - ?, updated_at = ?, device_id = ? WHERE id = ?',
          [amt, now, deviceId, sourceAccountId],
        );
      }
      if (destinationAccountId != null) {
        await tx.execute(
          'UPDATE accounts SET current_balance = current_balance + ?, updated_at = ?, device_id = ? WHERE id = ?',
          [amt, now, deviceId, destinationAccountId],
        );
        await tx.execute(
          'UPDATE savings_goals SET current_amount_myr = current_amount_myr + ?, updated_at = ?, device_id = ? '
          'WHERE linked_account_id = ? AND deleted_at IS NULL',
          [amt, now, deviceId, destinationAccountId],
        );
      }
    }
  }

  Future<void> _learnMerchantRule(
    SqliteWriteContext tx, {
    required String? merchant,
    required String? category,
    required String type,
    required String now,
    required String deviceId,
  }) async {
    final m = merchant?.trim();
    final c = category?.trim();
    if (m == null || m.isEmpty || c == null || c.isEmpty || type == 'TRANSFER') {
      return;
    }
    final existing = await tx.getAll(
      'SELECT id FROM merchant_rules WHERE lower(merchant_pattern) = lower(?) AND deleted_at IS NULL LIMIT 1',
      [m],
    );
    if (existing.isEmpty) {
      await tx.execute(
        '''
        INSERT INTO merchant_rules (id, user_id, merchant_pattern, category, created_at, updated_at, device_id)
        VALUES (?, ?, ?, ?, ?, ?, ?)
        ''',
        [_uuid.v4(), _userId, m, c, now, now, deviceId],
      );
    } else {
      await tx.execute(
        'UPDATE merchant_rules SET category = ?, updated_at = ?, device_id = ? WHERE id = ?',
        [c, now, deviceId, existing.first['id']],
      );
    }
  }

  Future<String?> lookupLearnedCategory(String? merchant) async {
    if (merchant == null || merchant.trim().isEmpty) return null;
    final clean = merchant.trim();
    final exact = await db.getAll(
      'SELECT category FROM merchant_rules WHERE lower(merchant_pattern) = lower(?) AND deleted_at IS NULL LIMIT 1',
      [clean],
    );
    if (exact.isNotEmpty) return exact.first['category'] as String?;

    final allRules = await db.getAll(
      'SELECT merchant_pattern, category FROM merchant_rules WHERE deleted_at IS NULL',
    );
    final lower = clean.toLowerCase();
    for (final row in allRules) {
      final pat = (row['merchant_pattern'] as String? ?? '').toLowerCase();
      if (pat.length >= 3 && (lower.contains(pat) || pat.contains(lower))) {
        return row['category'] as String?;
      }
    }
    final builtIn = MerchantCategorizer.suggestCategory(clean, fallback: '');
    return builtIn.isEmpty ? null : builtIn;
  }

  // ==================== Daily & Monthly Category Budgets ====================

  Stream<BudgetModel?> watchDailyBudget() {
    return db
        .watch(
          "SELECT * FROM budgets WHERE period = 'DAILY' AND category IS NULL "
          'AND deleted_at IS NULL ORDER BY updated_at DESC LIMIT 1',
        )
        .map((rows) => rows.isEmpty ? null : BudgetModel.fromRow(rows.first));
  }

  Stream<List<BudgetModel>> watchMonthlyBudgets() {
    return db
        .watch(
          "SELECT * FROM budgets WHERE period = 'MONTHLY' AND deleted_at IS NULL "
          'ORDER BY category ASC',
        )
        .map((rows) => rows.map(BudgetModel.fromRow).toList());
  }

  Future<void> upsertDailyBudget({
    String? existingId,
    required double limitMyr,
    required String rolloverMode, // NONE | WEEKLY | MONTHLY
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final deviceId = await DeviceService.instance.getDeviceId();
    final enabled = rolloverMode != 'NONE';
    if (existingId == null) {
      await db.execute(
        '''
        INSERT INTO budgets (
          id, user_id, period, category, limit_myr, rollover_enabled,
          rollover_mode, created_at, updated_at, device_id
        ) VALUES (?, ?, 'DAILY', NULL, ?, ?, ?, ?, ?, ?)
        ''',
        [
          _uuid.v4(),
          _userId,
          limitMyr,
          enabled ? 1 : 0,
          rolloverMode,
          now,
          now,
          deviceId,
        ],
      );
    } else {
      await db.execute(
        'UPDATE budgets SET limit_myr = ?, rollover_enabled = ?, rollover_mode = ?, updated_at = ?, device_id = ? WHERE id = ?',
        [limitMyr, enabled ? 1 : 0, rolloverMode, now, deviceId, existingId],
      );
    }
  }

  Future<void> upsertMonthlyBudget({
    String? existingId,
    String? category, // null = overall monthly budget
    required double limitMyr,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final deviceId = await DeviceService.instance.getDeviceId();
    if (existingId == null) {
      await db.execute(
        '''
        INSERT INTO budgets (
          id, user_id, period, category, limit_myr, rollover_enabled,
          rollover_mode, created_at, updated_at, device_id
        ) VALUES (?, ?, 'MONTHLY', ?, ?, 0, 'NONE', ?, ?, ?)
        ''',
        [_uuid.v4(), _userId, category, limitMyr, now, now, deviceId],
      );
    } else {
      await db.execute(
        'UPDATE budgets SET category = ?, limit_myr = ?, updated_at = ?, device_id = ? WHERE id = ?',
        [category, limitMyr, now, deviceId, existingId],
      );
    }
  }

  Future<void> softDeleteBudget(String id) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final deviceId = await DeviceService.instance.getDeviceId();
    await db.execute(
      'UPDATE budgets SET deleted_at = ?, updated_at = ?, device_id = ? WHERE id = ?',
      [now, now, deviceId, id],
    );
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
    final deviceId = await DeviceService.instance.getDeviceId();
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
          target_date, linked_account_id, created_at, updated_at, device_id
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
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
          deviceId,
        ],
      );
    } else {
      await db.execute(
        '''
        UPDATE savings_goals
        SET name = ?, target_amount_myr = ?, current_amount_myr = ?,
            target_date = ?, linked_account_id = ?, updated_at = ?, device_id = ?
        WHERE id = ?
        ''',
        [
          name.trim(),
          targetAmountMyr,
          currentAmountMyr,
          dateStr,
          linkedAccountId,
          now,
          deviceId,
          id,
        ],
      );
    }
  }

  Future<void> addSavingsContribution(String goalId, double amountMyr) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final deviceId = await DeviceService.instance.getDeviceId();
    await db.execute(
      'UPDATE savings_goals SET current_amount_myr = current_amount_myr + ?, updated_at = ?, device_id = ? WHERE id = ?',
      [amountMyr, now, deviceId, goalId],
    );
  }

  Future<void> softDeleteSavingsGoal(String id) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final deviceId = await DeviceService.instance.getDeviceId();
    await db.execute(
      'UPDATE savings_goals SET deleted_at = ?, updated_at = ?, device_id = ? WHERE id = ?',
      [now, now, deviceId, id],
    );
  }

  // ==================== Devices (F5) ====================

  Stream<List<DeviceModel>> watchDevices() {
    return db
        .watch(
          'SELECT * FROM devices WHERE deleted_at IS NULL ORDER BY last_sync_at DESC',
        )
        .map((rows) => rows.map(DeviceModel.fromRow).toList());
  }

  Future<void> upsertCurrentDevice() async {
    if (_userId.isEmpty) return;
    final deviceService = DeviceService.instance;
    final deviceId = await deviceService.getDeviceId();
    final now = DateTime.now().toUtc().toIso8601String();
    final existing = await db.getAll(
      'SELECT id FROM devices WHERE device_id = ? AND deleted_at IS NULL LIMIT 1',
      [deviceId],
    );
    if (existing.isEmpty) {
      await db.execute(
        '''
        INSERT INTO devices (
          id, user_id, device_name, platform, last_sync_at, created_at, updated_at, device_id
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ''',
        [
          _uuid.v4(),
          _userId,
          deviceService.deviceName,
          deviceService.platformName,
          now,
          now,
          now,
          deviceId,
        ],
      );
    } else {
      await db.execute(
        'UPDATE devices SET device_name = ?, platform = ?, last_sync_at = ?, updated_at = ? WHERE id = ?',
        [
          deviceService.deviceName,
          deviceService.platformName,
          now,
          now,
          existing.first['id'],
        ],
      );
    }
  }

  Future<void> softDeleteDevice(String id) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await db.execute(
      'UPDATE devices SET deleted_at = ?, updated_at = ? WHERE id = ?',
      [now, now, id],
    );
  }

  // ==================== PDPA Data Erasure (§8) ====================

  Future<void> deleteAllUserData() async {
    final now = DateTime.now().toUtc().toIso8601String();
    final deviceId = await DeviceService.instance.getDeviceId();
    await db.writeTransaction((tx) async {
      for (final table in [
        'receipts',
        'transactions',
        'budgets',
        'savings_goals',
        'merchant_rules',
        'accounts',
        'consents',
      ]) {
        await tx.execute(
          'UPDATE $table SET deleted_at = ?, updated_at = ?, device_id = ? WHERE deleted_at IS NULL',
          [now, now, deviceId, ],
        );
      }
    });
  }

  // ==================== Cloud AI Extraction ====================

  Future<ExtractedReceipt> extractReceipt({
    required Uint8List bytes,
    required String mimeType,
  }) async {
    final res = await _supabase.functions.invoke(
      'extract-receipt',
      body: {
        'mode': 'receipt',
        'image_base64': base64Encode(bytes),
        'mime_type': mimeType,
      },
    );
    final data = res.data;
    if (data is Map<String, dynamic> &&
        data['extracted'] is Map<String, dynamic>) {
      return ExtractedReceipt.fromJson(
        data['extracted'] as Map<String, dynamic>,
        ocrEngine: 'CLOUD_AI',
        imageBytes: bytes,
        imageMimeType: mimeType,
      );
    }
    throw Exception('Unexpected extraction response: $data');
  }

  Future<List<Map<String, dynamic>>> extractPdfStatement({
    required Uint8List bytes,
  }) async {
    final res = await _supabase.functions.invoke(
      'extract-receipt',
      body: {
        'mode': 'statement',
        'document_base64': base64Encode(bytes),
        'mime_type': 'application/pdf',
      },
    );
    final data = res.data;
    if (data is Map<String, dynamic> &&
        data['statement'] is Map<String, dynamic>) {
      final rows = (data['statement'] as Map<String, dynamic>)['rows'];
      if (rows is List) {
        return rows.whereType<Map<String, dynamic>>().toList();
      }
    }
    throw Exception('Unexpected PDF statement response: $data');
  }

  Future<Map<String, dynamic>> parseEmailViaEdgeFunction({
    required String text,
    String? subject,
    String? from,
  }) async {
    final res = await _supabase.functions.invoke(
      'email-webhook',
      body: {
        'from': from ?? '',
        'subject': subject ?? '',
        'text': text,
      },
    );
    if (res.data is Map<String, dynamic>) {
      return res.data as Map<String, dynamic>;
    }
    throw Exception('Unexpected email parser response: ${res.data}');
  }
}
