import 'package:powersync/powersync.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

enum BudgetPeriod {
  daily('DAILY'),
  monthly('MONTHLY');

  const BudgetPeriod(this.code);
  final String code;

  static BudgetPeriod fromCode(String? code) => BudgetPeriod.values
      .firstWhere((p) => p.code == code, orElse: () => BudgetPeriod.daily);
}

class Budget {
  Budget({
    required this.id,
    required this.period,
    required this.limitMyr,
    this.category,
    this.rolloverEnabled = false,
  });

  final String id;
  final BudgetPeriod period;
  final double limitMyr;
  final String? category; // null = overall budget
  final bool rolloverEnabled;
}

class BudgetDao {
  BudgetDao(this._db);

  final PowerSyncDatabase _db;

  Stream<List<Budget>> watchBudgets() {
    return _db
        .watch('SELECT * FROM budgets WHERE deleted_at IS NULL')
        .map((results) => results.map(_fromRow).toList());
  }

  Stream<Budget?> watchDailyBudget() {
    return _db
        .watch(
          "SELECT * FROM budgets WHERE deleted_at IS NULL AND period = 'DAILY' "
          "AND category IS NULL",
        )
        .map((results) => results.isEmpty ? null : _fromRow(results.first));
  }

  /// Total EXPENSE spending today (local time). Transfers excluded —
  /// moving your own money is not spending.
  Stream<double> watchSpentToday() {
    final startOfDay = DateTime.now();
    final dayStart =
        DateTime(startOfDay.year, startOfDay.month, startOfDay.day);
    final dayEnd = dayStart.add(const Duration(days: 1));
    return _db
        .watch(
          "SELECT COALESCE(SUM(amount_myr), 0) AS total FROM transactions "
          "WHERE deleted_at IS NULL AND type = 'EXPENSE' "
          "AND occurred_at >= ? AND occurred_at < ?",
          parameters: [
            dayStart.toUtc().toIso8601String(),
            dayEnd.toUtc().toIso8601String(),
          ],
        )
        .map((results) =>
            double.tryParse('${results.first['total'] ?? 0}') ?? 0.0);
  }

  Future<void> saveDailyBudget(double limitMyr, {bool rollover = false}) async {
    final userId = Supabase.instance.client.auth.currentSession?.user.id;
    if (userId == null) throw StateError('Not signed in');
    final now = DateTime.now().toUtc().toIso8601String();
    final existing = await _db.getAll(
      "SELECT id FROM budgets WHERE deleted_at IS NULL AND period = 'DAILY' "
      "AND category IS NULL",
    );
    if (existing.isEmpty) {
      await _db.execute(
        'INSERT INTO budgets (id, user_id, period, category, limit_myr, '
        'rollover_enabled, created_at, updated_at, device_id) '
        'VALUES (?, ?, ?, NULL, ?, ?, ?, ?, ?)',
        [dailyBudgetId(userId), userId, 'DAILY', limitMyr,
         rollover ? 1 : 0, now, now, deviceId],
      );
    } else {
      await _db.execute(
        'UPDATE budgets SET limit_myr = ?, rollover_enabled = ?, '
        'updated_at = ? WHERE id = ?',
        [limitMyr, rollover ? 1 : 0, now, existing.first['id']],
      );
    }
  }

  Budget _fromRow(Map<String, dynamic> row) => Budget(
        id: row['id'] as String,
        period: BudgetPeriod.fromCode(row['period'] as String?),
        limitMyr: double.tryParse('${row['limit_myr'] ?? 0}') ?? 0,
        category: row['category'] as String?,
        rolloverEnabled: row['rollover_enabled'] == 1,
      );

  /// Deterministic id for the singleton daily budget so multiple devices
  /// converge on the same row instead of creating duplicates.
  String dailyBudgetId(String userId) => 'daily-$userId';
}

const deviceId = 'local-device';
