import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:budget_tracking/auth/auth_screen.dart';
import 'package:budget_tracking/data/budget_repository.dart';
import 'package:budget_tracking/powersync/schema.dart';

void main() {
  test('client schema mirrors all 9 server tables', () {
    final tableNames = schema.tables.map((t) => t.name).toSet();
    expect(
      tableNames,
      containsAll(<String>[
        'profiles',
        'accounts',
        'transactions',
        'budgets',
        'savings_goals',
        'receipts',
        'merchant_rules',
        'devices',
        'consents',
      ]),
    );
  });

  test('every sync table carries the sync columns', () {
    for (final table in schema.tables) {
      final columns = table.columns.map((c) => c.name).toSet();
      expect(
        columns,
        containsAll(<String>[
          'created_at',
          'updated_at',
          'device_id',
          'deleted_at',
        ]),
        reason: '${table.name} is missing sync columns',
      );
    }
  });

  test('new planning columns exist on transactions, budgets, and receipts', () {
    final txCols = schema.tables
        .firstWhere((t) => t.name == 'transactions')
        .columns
        .map((c) => c.name)
        .toSet();
    expect(
      txCols,
      containsAll(<String>[
        'transfer_pair_id',
        'payment_method',
        'transfer_subtype',
        'is_pending_review',
      ]),
    );

    final budgetCols = schema.tables
        .firstWhere((t) => t.name == 'budgets')
        .columns
        .map((c) => c.name)
        .toSet();
    expect(budgetCols, contains('rollover_mode'));

    final receiptCols = schema.tables
        .firstWhere((t) => t.name == 'receipts')
        .columns
        .map((c) => c.name)
        .toSet();
    expect(receiptCols, contains('ocr_raw_text'));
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

  testWidgets('AuthScreen disables Android IME composing/suggestions on text fields', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    await tester.pumpWidget(const MaterialApp(home: AuthScreen()));

    final textFields = tester.widgetList<TextField>(find.byType(TextField)).toList();
    expect(textFields, hasLength(2));
    for (final field in textFields) {
      expect(field.autocorrect, isFalse);
      expect(field.enableSuggestions, isFalse);
      expect(field.enableIMEPersonalizedLearning, isFalse);
      expect(field.enableInlinePrediction, isFalse);
    }
    final emailField = textFields.firstWhere((f) => !f.obscureText);
    expect(emailField.keyboardType, TextInputType.visiblePassword);
  });
}
