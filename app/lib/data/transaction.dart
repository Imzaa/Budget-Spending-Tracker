import 'package:powersync/powersync.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

enum TransactionType {
  expense('EXPENSE', 'Expense'),
  income('INCOME', 'Income'),
  transfer('TRANSFER', 'Transfer');

  const TransactionType(this.code, this.label);
  final String code;
  final String label;

  static TransactionType fromCode(String? code) => TransactionType.values
      .firstWhere((t) => t.code == code, orElse: () => TransactionType.expense);
}

class Transaction {
  Transaction({
    required this.id,
    required this.type,
    required this.amount,
    this.sourceAccountId,
    this.destinationAccountId,
    this.merchant,
    this.category,
    this.referenceId,
    this.dedupHash,
    required this.occurredAt,
    this.deleted = false,
  });

  final String id;
  final TransactionType type;
  final double amount;
  final String? sourceAccountId;
  final String? destinationAccountId;
  final String? merchant;
  final String? category;
  final String? referenceId;
  final String? dedupHash;
  final DateTime occurredAt;
  final bool deleted;
}

class TransactionDao {
  TransactionDao(this._db);

  final PowerSyncDatabase _db;

  Stream<List<Transaction>> watchTransactions({int limit = 200}) {
    return _db
        .watch(
          'SELECT * FROM transactions WHERE deleted_at IS NULL '
          'ORDER BY occurred_at DESC LIMIT ?',
          parameters: [limit],
        )
        .map((results) => results.map(_fromRow).toList());
  }

  /// Inserts a transaction and applies the double-entry balance update
  /// locally. The server's trigger applies the same logic on upload, but
  /// the server only sees an INSERT once (new row id), so balances stay
  /// consistent after sync.
  Future<void> insertTransaction(Transaction tx) async {
    final userId = Supabase.instance.client.auth.currentSession?.user.id;
    if (userId == null) throw StateError('Not signed in');
    final now = DateTime.now().toUtc().toIso8601String();

    await _db.execute(
      'INSERT INTO transactions (id, user_id, type, amount_myr, '
      'source_account_id, destination_account_id, '
      'merchant_or_counterparty, category, source_channel, reference_id, '
      'dedup_hash, occurred_at, created_at, updated_at, device_id) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        tx.id,
        userId,
        tx.type.code,
        tx.amount,
        tx.sourceAccountId,
        tx.destinationAccountId,
        tx.merchant,
        tx.category,
        'MANUAL',
        tx.referenceId,
        tx.dedupHash,
        tx.occurredAt.toUtc().toIso8601String(),
        now,
        now,
        deviceId,
      ],
    );
    await _applyBalances(tx, reverse: false);
  }

  Future<void> deleteTransaction(String id) async {
    final tx = await _getById(id);
    if (tx == null) return;
    final now = DateTime.now().toUtc().toIso8601String();
    await _db.execute(
      'UPDATE transactions SET deleted_at = ?, updated_at = ? WHERE id = ?',
      [now, now, id],
    );
    await _applyBalances(tx, reverse: true);
  }

  /// Dedup v1: exact reference match (DuitNow/FPX ref).
  Future<Transaction?> findByReference(String referenceId) async {
    final results = await _db.getAll(
      'SELECT * FROM transactions WHERE deleted_at IS NULL '
      'AND reference_id = ?',
      [referenceId],
    );
    return results.isEmpty ? null : _fromRow(results.first);
  }

  /// Dedup v1: same amount within ±5 minutes.
  Future<Transaction?> findNearby(
      double amount, DateTime windowStart, DateTime windowEnd) async {
    final results = await _db.getAll(
      'SELECT * FROM transactions WHERE deleted_at IS NULL '
      'AND amount_myr = ? AND occurred_at >= ? AND occurred_at <= ?',
      [
        amount,
        windowStart.toUtc().toIso8601String(),
        windowEnd.toUtc().toIso8601String(),
      ],
    );
    return results.isEmpty ? null : _fromRow(results.first);
  }

  Future<Transaction?> _getById(String id) async {
    final results =
        await _db.getAll('SELECT * FROM transactions WHERE id = ?', [id]);
    if (results.isEmpty) return null;
    return _fromRow(results.first);
  }

  /// Debits/credits the involved accounts. EXPENSE decrements the source,
  /// INCOME increments it, TRANSFER moves source → destination.
  Future<void> _applyBalances(Transaction tx, {required bool reverse}) async {
    final sign = reverse ? -1.0 : 1.0;
    switch (tx.type) {
      case TransactionType.expense:
        await _adjustBalance(tx.sourceAccountId, -tx.amount * sign);
        break;
      case TransactionType.income:
        await _adjustBalance(tx.sourceAccountId, tx.amount * sign);
        break;
      case TransactionType.transfer:
        await _adjustBalance(tx.sourceAccountId, -tx.amount * sign);
        await _adjustBalance(tx.destinationAccountId, tx.amount * sign);
        break;
    }
  }

  Future<void> _adjustBalance(String? accountId, double delta) async {
    if (accountId == null) return;
    await _db.execute(
      'UPDATE accounts SET current_balance = current_balance + ?, '
      'updated_at = ? WHERE id = ?',
      [delta, DateTime.now().toUtc().toIso8601String(), accountId],
    );
  }

  Transaction _fromRow(Map<String, dynamic> row) {
    DateTime parseTime(dynamic v, DateTime fallback) {
      final s = v as String?;
      if (s == null) return fallback;
      return DateTime.tryParse(s)?.toLocal() ?? fallback;
    }

    return Transaction(
      id: row['id'] as String,
      type: TransactionType.fromCode(row['type'] as String?),
      amount: double.tryParse('${row['amount_myr'] ?? 0}') ?? 0,
      sourceAccountId: row['source_account_id'] as String?,
      destinationAccountId: row['destination_account_id'] as String?,
      merchant: row['merchant_or_counterparty'] as String?,
      category: row['category'] as String?,
      referenceId: row['reference_id'] as String?,
      dedupHash: row['dedup_hash'] as String?,
      occurredAt: parseTime(row['occurred_at'], DateTime.now()),
      deleted: row['deleted_at'] != null,
    );
  }
}

const deviceId = 'local-device';
