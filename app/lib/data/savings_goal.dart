import 'package:powersync/powersync.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

class SavingsGoal {
  SavingsGoal({
    required this.id,
    required this.name,
    required this.targetAmountMyr,
    this.currentAmountMyr = 0,
    this.targetDate,
    this.linkedAccountId,
  });

  final String id;
  final String name;
  final double targetAmountMyr;
  final double currentAmountMyr;
  final DateTime? targetDate;
  final String? linkedAccountId;

  double get progress =>
      targetAmountMyr <= 0 ? 0 : (currentAmountMyr / targetAmountMyr).clamp(0.0, 1.0);
}

class SavingsGoalDao {
  SavingsGoalDao(this._db);

  final PowerSyncDatabase _db;

  Stream<List<SavingsGoal>> watchGoals() {
    return _db
        .watch('SELECT * FROM savings_goals WHERE deleted_at IS NULL '
            'ORDER BY created_at')
        .map((results) => results.map(_fromRow).toList());
  }

  Future<void> upsertGoal(SavingsGoal goal) async {
    final userId = Supabase.instance.client.auth.currentSession?.user.id;
    if (userId == null) throw StateError('Not signed in');
    final now = DateTime.now().toUtc().toIso8601String();
    final existing = await _db
        .getAll('SELECT id FROM savings_goals WHERE id = ?', [goal.id]);
    if (existing.isEmpty) {
      await _db.execute(
        'INSERT INTO savings_goals (id, user_id, name, target_amount_myr, '
        'current_amount_myr, target_date, linked_account_id, created_at, '
        'updated_at, device_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          goal.id,
          userId,
          goal.name,
          goal.targetAmountMyr,
          goal.currentAmountMyr,
          goal.targetDate?.toIso8601String(),
          goal.linkedAccountId,
          now,
          now,
          deviceId,
        ],
      );
    } else {
      await _db.execute(
        'UPDATE savings_goals SET name = ?, target_amount_myr = ?, '
        'current_amount_myr = ?, target_date = ?, linked_account_id = ?, '
        'updated_at = ? WHERE id = ?',
        [
          goal.name,
          goal.targetAmountMyr,
          goal.currentAmountMyr,
          goal.targetDate?.toIso8601String(),
          goal.linkedAccountId,
          now,
          goal.id,
        ],
      );
    }
  }

  Future<void> deleteGoal(String id) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await _db.execute(
      'UPDATE savings_goals SET deleted_at = ?, updated_at = ? WHERE id = ?',
      [now, now, id],
    );
  }

  /// Adds (or removes, if negative) progress on a goal. Used when a
  /// transfer lands in the goal's linked account.
  Future<void> adjustProgress(String goalId, double delta) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await _db.execute(
      'UPDATE savings_goals SET current_amount_myr = '
      'MAX(0, current_amount_myr + ?), updated_at = ? WHERE id = ?',
      [delta, now, goalId],
    );
  }

  SavingsGoal _fromRow(Map<String, dynamic> row) {
    final targetDate = row['target_date'] as String?;
    return SavingsGoal(
      id: row['id'] as String,
      name: row['name'] as String,
      targetAmountMyr: double.tryParse('${row['target_amount_myr'] ?? 0}') ?? 0,
      currentAmountMyr:
          double.tryParse('${row['current_amount_myr'] ?? 0}') ?? 0,
      targetDate: targetDate == null ? null : DateTime.tryParse(targetDate),
      linkedAccountId: row['linked_account_id'] as String?,
    );
  }
}

const _uuid = Uuid();
const deviceId = 'local-device';

String newGoalId() => _uuid.v4();
