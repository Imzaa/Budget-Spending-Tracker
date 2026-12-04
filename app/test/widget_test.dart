import 'package:flutter_test/flutter_test.dart';

import 'package:budget_tracking/powersync/schema.dart';

void main() {
  test('client schema mirrors the server tables', () {
    final tableNames = schema.tables.map((t) => t.name).toSet();
    expect(tableNames, containsAll(<String>[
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
}
