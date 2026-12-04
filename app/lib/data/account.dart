import 'package:powersync/powersync.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Account types matching the server enum.
enum AccountType {
  bank('BANK', 'Bank'),
  ewallet('EWALLET', 'E-wallet'),
  creditCard('CREDIT_CARD', 'Credit card'),
  cash('CASH', 'Cash');

  const AccountType(this.code, this.label);
  final String code;
  final String label;

  static AccountType fromCode(String? code) => AccountType.values
      .firstWhere((t) => t.code == code, orElse: () => AccountType.bank);
}

class Account {
  Account({
    required this.id,
    required this.name,
    required this.type,
    this.institution,
    this.last4OrAlias,
    this.currentBalance = 0,
    this.isOwnerRegistered = false,
    this.deleted = false,
  });

  final String id;
  final String name;
  final AccountType type;
  final String? institution;
  final String? last4OrAlias;
  final double currentBalance;
  final bool isOwnerRegistered;
  final bool deleted;

  static Account fromRow(Map<String, dynamic> row) => Account(
        id: row['id'] as String,
        name: row['name'] as String,
        type: AccountType.fromCode(row['account_type'] as String?),
        institution: row['institution'] as String?,
        last4OrAlias: row['last4_or_alias'] as String?,
        currentBalance:
            double.tryParse('${row['current_balance'] ?? 0}') ?? 0,
        isOwnerRegistered: row['is_owner_registered'] == 1,
        deleted: row['deleted_at'] != null,
      );
}

class AccountDao {
  AccountDao(this._db);

  final PowerSyncDatabase _db;

  Stream<List<Account>> watchAccounts() {
    return _db
        .watch('SELECT * FROM accounts WHERE deleted_at IS NULL ORDER BY name')
        .map((results) => results.map(Account.fromRow).toList());
  }

  Future<void> upsertAccount(Account account) async {
    final userId = Supabase.instance.client.auth.currentSession?.user.id;
    if (userId == null) throw StateError('Not signed in');
    final now = DateTime.now().toUtc().toIso8601String();
    // PowerSync exposes synced tables as SQLite views, which cannot use
    // INSERT .. ON CONFLICT — check-then-insert-or-update instead.
    final existing = await _db
        .getAll('SELECT id FROM accounts WHERE id = ?', [account.id]);
    if (existing.isEmpty) {
      await _db.execute(
        'INSERT INTO accounts (id, user_id, name, institution, '
        'account_type, last4_or_alias, current_balance, '
        'is_owner_registered, created_at, updated_at, device_id) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          account.id,
          userId,
          account.name,
          account.institution,
          account.type.code,
          account.last4OrAlias,
          account.currentBalance,
          account.isOwnerRegistered ? 1 : 0,
          now,
          now,
          deviceId,
        ],
      );
    } else {
      await _db.execute(
        'UPDATE accounts SET name = ?, institution = ?, account_type = ?, '
        'last4_or_alias = ?, current_balance = ?, is_owner_registered = ?, '
        'updated_at = ? WHERE id = ?',
        [
          account.name,
          account.institution,
          account.type.code,
          account.last4OrAlias,
          account.currentBalance,
          account.isOwnerRegistered ? 1 : 0,
          now,
          account.id,
        ],
      );
    }
  }

  Future<void> deleteAccount(String id) async {
    // Tombstone delete so the removal syncs to other devices.
    final now = DateTime.now().toUtc().toIso8601String();
    await _db.execute(
      'UPDATE accounts SET deleted_at = ?, updated_at = ? WHERE id = ?',
      [now, now, id],
    );
  }
}

const deviceId = 'local-device';
