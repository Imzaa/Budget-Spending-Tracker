import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:budget_tracking/auth/auth_screens.dart';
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

  testWidgets('LoginScreen renders email + password fields', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: LoginScreen()));

    expect(find.text('Sign in to continue'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(2));
    expect(find.widgetWithText(TextField, 'Email'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Password'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
    expect(find.text('New here? Create an account'), findsOneWidget);
  });

  testWidgets('RegisterScreen renders name, email, password fields', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: RegisterScreen()),
    );

    expect(find.text('Create your account'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(3));
    expect(find.text('Create account'), findsOneWidget);
    expect(find.text('Already have an account? Sign in'), findsOneWidget);
  });

  testWidgets('AuthGate switches login ↔ register', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: AuthGate()));

    expect(find.text('Sign in to continue'), findsOneWidget);
    await tester.tap(find.text('New here? Create an account'));
    await tester.pumpAndSettle();

    expect(find.text('Create your account'), findsOneWidget);
    await tester.tap(find.text('Already have an account? Sign in'));
    await tester.pumpAndSettle();

    expect(find.text('Sign in to continue'), findsOneWidget);
  });

  test('auth validators reject bad input', () {
    expect(validateEmail(''), isNotNull);
    expect(validateEmail('not-an-email'), isNotNull);
    expect(validateEmail('user@example.com'), isNull);
    expect(validatePassword(''), isNotNull);
    expect(validatePassword('12345'), isNotNull);
    expect(validatePassword('123456'), isNull);
  });
}
