import '../data/models.dart';

/// F4 Same-Owner Inter-Account Transfer Matcher:
/// Recognizes Bank A -> Bank A, Bank A -> Bank B (DuitNow/IBG/InstaPay),
/// and Bank -> Own E-Wallet top-ups from receipts, owner profiles, and
/// matching outgoing/incoming transaction pairs across registered accounts.
class TransferMatcher {
  TransferMatcher._();

  static AccountModel? matchOwnerAccount(
    List<AccountModel> accounts,
    String? text,
  ) {
    if (text == null || text.trim().isEmpty) return null;
    final needle = text.toLowerCase().trim();
    for (final acc in accounts.where((a) => a.isOwnerRegistered)) {
      final candidates = <String>[
        acc.name,
        if (acc.institution != null) acc.institution!,
        if (acc.last4OrAlias != null) acc.last4OrAlias!,
      ];
      for (final c in candidates) {
        final clean = c.trim().toLowerCase();
        if (clean.length < 3) continue;
        if (needle.contains(clean) || clean.contains(needle)) {
          return acc;
        }
      }
    }
    return null;
  }

  static bool matchesOwnerProfile(
    String? text, {
    String? ownerDisplayName,
    String? ownerEmail,
  }) {
    if (text == null || text.trim().isEmpty) return false;
    final lower = text.toLowerCase().trim();

    if (ownerDisplayName != null && ownerDisplayName.trim().length >= 3) {
      final cleanName = ownerDisplayName.trim().toLowerCase();
      if (lower.contains(cleanName) || cleanName.contains(lower)) {
        return true;
      }
      final nameTokens = cleanName
          .split(RegExp(r'\s+'))
          .where((w) => w.length >= 3)
          .toSet();
      final textTokens = lower
          .split(RegExp(r'\s+'))
          .where((w) => w.length >= 3)
          .toSet();
      if (nameTokens.length >= 2 &&
          nameTokens.intersection(textTokens).length >= 2) {
        return true;
      }
    }

    if (ownerEmail != null && ownerEmail.contains('@')) {
      final local = ownerEmail.split('@').first.toLowerCase();
      if (local.length >= 5 && lower.contains(local)) {
        return true;
      }
    }
    return false;
  }

  static String inferTransferSubtype({
    AccountModel? source,
    AccountModel? destination,
    String? rawText,
  }) {
    final text = (rawText ?? '').toLowerCase();
    if (destination?.accountType == 'EWALLET' ||
        text.contains('top up') ||
        text.contains('top-up') ||
        text.contains('reload') ||
        text.contains('ewallet') ||
        text.contains('e-wallet')) {
      return 'E-Wallet Top-Up';
    }
    final srcInst = source?.institution?.trim().toLowerCase();
    final dstInst = destination?.institution?.trim().toLowerCase();
    if (srcInst != null &&
        srcInst.isNotEmpty &&
        dstInst != null &&
        srcInst == dstInst) {
      return 'Same-Bank';
    }
    if (text.contains('ibg') || text.contains('instapay')) {
      return 'IBG/InstaPay';
    }
    return 'DuitNow';
  }

  /// Scans unlinked EXPENSE + INCOME rows across two different owner accounts
  /// with matching amount (±RM0.02) and close timestamps (±30 min, or same day
  /// for imported statements) and proposes them as owner-to-owner transfers.
  static List<TransferPairCandidate> findUnlinkedPairs(
    List<TransactionModel> transactions,
    List<AccountModel> accounts,
  ) {
    final ownerAccountMap = <String, AccountModel>{
      for (final a in accounts.where((a) => a.isOwnerRegistered)) a.id: a,
    };
    if (ownerAccountMap.length < 2) return const [];

    final expenses = transactions
        .where((t) =>
            t.type == 'EXPENSE' &&
            t.transferPairId == null &&
            t.sourceAccountId != null &&
            ownerAccountMap.containsKey(t.sourceAccountId))
        .toList();
    final incomes = transactions
        .where((t) =>
            t.type == 'INCOME' &&
            t.transferPairId == null &&
            t.sourceAccountId != null &&
            ownerAccountMap.containsKey(t.sourceAccountId))
        .toList();

    final usedIncomeIds = <String>{};
    final pairs = <TransferPairCandidate>[];

    for (final outTx in expenses) {
      for (final inTx in incomes) {
        if (usedIncomeIds.contains(inTx.id)) continue;
        if (outTx.sourceAccountId == inTx.sourceAccountId) continue;
        if ((outTx.amountMyr - inTx.amountMyr).abs() > 0.02) continue;

        final diff = outTx.occurredAt.difference(inTx.occurredAt).abs();
        final isImportPair =
            outTx.sourceChannel == 'IMPORT' || inTx.sourceChannel == 'IMPORT';
        final sameDay = outTx.occurredAt.year == inTx.occurredAt.year &&
            outTx.occurredAt.month == inTx.occurredAt.month &&
            outTx.occurredAt.day == inTx.occurredAt.day;

        final closeEnough =
            diff <= const Duration(minutes: 30) || (isImportPair && sameDay);
        if (!closeEnough) continue;

        final srcName = ownerAccountMap[outTx.sourceAccountId!]!.name;
        final dstName = ownerAccountMap[inTx.sourceAccountId!]!.name;
        usedIncomeIds.add(inTx.id);
        pairs.add(
          TransferPairCandidate(
            outgoing: outTx,
            incoming: inTx,
            reason:
                '$srcName → $dstName (RM ${outTx.amountMyr.toStringAsFixed(2)})',
          ),
        );
        break;
      }
    }

    return pairs;
  }
}
