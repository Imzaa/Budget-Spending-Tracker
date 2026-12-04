import 'package:flutter_test/flutter_test.dart';

import 'package:budget_tracking/data/models.dart';
import 'package:budget_tracking/services/dedup_engine.dart';
import 'package:budget_tracking/services/transfer_matcher.dart';

void main() {
  group('DedupEngine', () {
    final baseTime = DateTime(2026, 12, 4, 14, 0);
    final existing = [
      TransactionModel(
        id: 'tx-1',
        userId: 'u1',
        type: 'EXPENSE',
        amountMyr: 18.50,
        merchantOrCounterparty: 'ZUS COFFEE KL',
        category: 'FOOD',
        sourceChannel: 'NOTIFICATION',
        referenceId: 'DN-555111',
        occurredAt: baseTime,
      ),
    ];

    test('matches exact reference_id within ±RM0.02 even across time drift', () {
      final matches = DedupEngine.findMatches(
        amountMyr: 18.51,
        occurredAt: baseTime.add(const Duration(minutes: 45)),
        referenceId: 'dn-555111',
        merchant: 'ZUS',
        candidates: existing,
      );
      expect(matches, hasLength(1));
      expect(matches.first.score, 1.0);
    });

    test('fuzzy matches ±RM0.02 within ±10 min and similar merchant', () {
      final matches = DedupEngine.findMatches(
        amountMyr: 18.49,
        occurredAt: baseTime.add(const Duration(minutes: 6)),
        merchant: 'ZUS Coffee Malaysia',
        candidates: existing,
      );
      expect(matches, hasLength(1));
      expect(matches.first.existing.id, 'tx-1');
    });

    test('does not match outside 10-minute window without matching ref', () {
      final matches = DedupEngine.findMatches(
        amountMyr: 18.50,
        occurredAt: baseTime.add(const Duration(minutes: 25)),
        merchant: 'ZUS COFFEE KL',
        candidates: existing,
      );
      expect(matches, isEmpty);
    });
  });

  group('TransferMatcher', () {
    const accounts = [
      AccountModel(
        id: 'acc-maybank',
        userId: 'u1',
        name: 'Maybank MAE',
        institution: 'Maybank',
        accountType: 'BANK',
        currentBalance: 1000,
        last4OrAlias: '4321',
        isOwnerRegistered: true,
      ),
      AccountModel(
        id: 'acc-tng',
        userId: 'u1',
        name: 'TNG eWallet',
        institution: "Touch 'n Go eWallet",
        accountType: 'EWALLET',
        currentBalance: 200,
        isOwnerRegistered: true,
      ),
    ];

    test('finds unlinked outgoing + incoming owner transfer pair', () {
      final t = DateTime(2026, 12, 4, 16, 0);
      final txs = [
        TransactionModel(
          id: 'out-1',
          userId: 'u1',
          type: 'EXPENSE',
          amountMyr: 150.00,
          sourceAccountId: 'acc-maybank',
          merchantOrCounterparty: 'TNG Reload',
          sourceChannel: 'NOTIFICATION',
          occurredAt: t,
        ),
        TransactionModel(
          id: 'in-1',
          userId: 'u1',
          type: 'INCOME',
          amountMyr: 150.00,
          sourceAccountId: 'acc-tng',
          merchantOrCounterparty: 'Received from Maybank',
          sourceChannel: 'NOTIFICATION',
          occurredAt: t.add(const Duration(minutes: 2)),
        ),
      ];

      final pairs = TransferMatcher.findUnlinkedPairs(txs, accounts);
      expect(pairs, hasLength(1));
      expect(pairs.first.outgoing.id, 'out-1');
      expect(pairs.first.incoming.id, 'in-1');
    });
  });
}
