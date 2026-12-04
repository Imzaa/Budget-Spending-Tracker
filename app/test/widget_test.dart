import 'package:flutter_test/flutter_test.dart';

import 'package:budget_tracking/data/budget_repository.dart';
import 'package:budget_tracking/powersync/schema.dart';

void main() {
  test('client schema mirrors the server tables', () {
    final tableNames = schema.tables.map((t) => t.name).toSet();
    expect(tableNames, containsAll(<String>[
      'profiles',
      'accounts',
      'transactions',
      'budgets',
      'savings_goals',
      'receipts',
      'merchant_rules',
    ]));
  });

  test('every sync table carries the sync columns', () {
    for (final table in schema.tables) {
      final columns = table.columns.map((c) => c.name).toSet();
      // 'id' is implicit on every PowerSync table.
      expect(columns, containsAll(<String>[
        'created_at',
        'updated_at',
        'device_id',
        'deleted_at',
      ]), reason: '${table.name} is missing sync columns');
    }
  });

  test('dedup hash matches same reference_id regardless of timestamp drift', () {
    final h1 = BudgetRepository.computeDedupHash(
      amountMyr: 18.5,
      occurredAt: DateTime.utc(2026, 12, 4, 10, 0),
      referenceId: 'dn-12345',
    );
    final h2 = BudgetRepository.computeDedupHash(
      amountMyr: 18.50,
      occurredAt: DateTime.utc(2026, 12, 4, 10, 12),
      referenceId: ' DN-12345 ',
    );
    expect(h1, equals(h2));
  });

  test('dedup hash buckets transactions without reference_id into 5-min windows', () {
    final h1 = BudgetRepository.computeDedupHash(
      amountMyr: 12.0,
      occurredAt: DateTime.utc(2026, 12, 4, 10, 1),
    );
    final h2 = BudgetRepository.computeDedupHash(
      amountMyr: 12.0,
      occurredAt: DateTime.utc(2026, 12, 4, 10, 4),
    );
    final h3 = BudgetRepository.computeDedupHash(
      amountMyr: 12.0,
      occurredAt: DateTime.utc(2026, 12, 4, 10, 8),
    );
    expect(h1, equals(h2));
    expect(h1, isNot(equals(h3)));
  });
}
