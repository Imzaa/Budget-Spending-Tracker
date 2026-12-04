import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:budget_tracking/data/models.dart' show TransactionModel;
import 'package:budget_tracking/services/merchant_categorizer.dart';
import 'package:budget_tracking/services/recurring_detector.dart';
import 'package:budget_tracking/services/statement_parser.dart';

void main() {
  group('StatementParser', () {
    test('parses Maybank-style rows (d/m/yyyy, plain amounts)', () {
      final csv = [
        'Date,Description,Amount,Balance',
        '31/12/2026,"FPX TRANSFER ZUS COFFEE",-18.50,1234.56',
        '30/12/2026,"SALARY DECEMBER",2500.00,1253.06',
      ].join('\n');

      final result = statementParser.parseCsv(csv);
      expect(result.rows, hasLength(2));
      expect(result.skippedLines, contains(1)); // header

      final expense = result.rows.first;
      expect(expense.date, DateTime(2026, 12, 31));
      expect(expense.description, 'FPX TRANSFER ZUS COFFEE');
      expect(expense.amount, 18.50);
      expect(expense.direction, 'OUT'); // negative = debit = expense

      final income = result.rows[1];
      expect(income.direction, 'IN');
      expect(income.amount, 2500.00);
    });

    test('parses CIMB-style Dr/Cr markers', () {
      final csv = [
        'Transaction Date,Description,Amount',
        '15/12/2026,"NETFLIX.COM",55.00 Dr',
        '16/12/2026,"REFUND LAZADA",25.00 Cr',
      ].join('\n');

      final result = statementParser.parseCsv(csv);
      expect(result.rows, hasLength(2));
      expect(result.rows[0].direction, 'OUT');
      expect(result.rows[0].amount, 55.00);
      expect(result.rows[1].direction, 'IN');
    });

    test('rejects files with no recognizable rows', () {
      expect(
        () => statementParser.parseCsv('random text\nmore text'),
        throwsA(isA<StatementImportException>()),
      );
    });

    test('skips blank lines and separator rows', () {
      final csv = [
        'Date,Description,Amount,Balance',
        '',
        '---------------',
        '01/01/2027,"KOPI",12.00,100.00',
      ].join('\n');
      final result = statementParser.parseCsv(csv);
      expect(result.rows, hasLength(1));
    });

    test('rejects invalid Excel bytes gracefully', () {
      expect(
        () => statementParser.parseExcel(Uint8List.fromList([1, 2, 3, 4])),
        throwsA(isA<StatementImportException>()),
      );
    });

    test('parses Malaysian bank email alert body', () {
      final parsed = statementParser.parseNotificationEmailText(
        'You have paid RM32.50 to JAYA GROCER via FPX ref FPX778899 on 04 Dec 2026.',
        from: 'noreply@maybank2u.com.my',
      );
      expect(parsed, isNotNull);
      expect(parsed!.amountMyr, 32.50);
      expect(parsed.institution, 'Maybank');
      expect(parsed.referenceId, 'FPX778899');
      expect(parsed.direction, 'EXPENSE');
    });
  });

  group('MerchantCategorizer', () {
    test('maps common Malaysian merchants to categories', () {
      expect(MerchantCategorizer.suggestCategory('ZUS COFFEE'), 'FOOD');
      expect(MerchantCategorizer.suggestCategory('PETRONAS SETEL'), 'TRANSPORT');
      expect(MerchantCategorizer.suggestCategory('99 SPEEDMART'), 'GROCERIES');
      expect(MerchantCategorizer.suggestCategory('TENAGA NASIONAL'), 'BILLS');
      expect(MerchantCategorizer.suggestCategory('SHOPEE MALAYSIA'), 'SHOPPING');
    });
  });

  group('detectRecurringPayments', () {
    TransactionModel tx(String merchant, double amount, DateTime date) {
      return TransactionModel(
        id: 'id-${date.toIso8601String()}-$merchant',
        userId: 'u',
        type: 'EXPENSE',
        amountMyr: amount,
        merchantOrCounterparty: merchant,
        category: 'OTHER',
        sourceChannel: 'MANUAL',
        occurredAt: date,
      );
    }

    test('detects a monthly subscription', () {
      final txs = [
        for (var m = 1; m <= 4; m++)
          tx('NETFLIX.COM', 55.0, DateTime(2026, m, 5)),
        tx('RANDOM SHOP', 10.0, DateTime(2026, 2, 10)),
      ];
      final recurring = detectRecurringPayments(txs);
      expect(recurring, hasLength(1));
      expect(recurring.first.merchant, 'NETFLIX.COM');
      expect(recurring.first.medianAmountMyr, 55.0);
      expect(recurring.first.intervalDescription, 'monthly');
      expect(recurring.first.occurrences, 4);
    });

    test('ignores merchants with only 2 occurrences', () {
      final txs = [
        tx('TWO-TIME SHOP', 20.0, DateTime(2026, 1, 1)),
        tx('TWO-TIME SHOP', 20.0, DateTime(2026, 2, 1)),
      ];
      expect(detectRecurringPayments(txs), isEmpty);
    });

    test('ignores varying amounts (not a subscription)', () {
      final txs = [
        tx('PETROL', 30.0, DateTime(2026, 1, 5)),
        tx('PETROL', 80.0, DateTime(2026, 2, 5)),
        tx('PETROL', 55.0, DateTime(2026, 3, 5)),
      ];
      expect(detectRecurringPayments(txs), isEmpty);
    });
  });
}
