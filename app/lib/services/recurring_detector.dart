import '../data/models.dart';

/// A recurring payment detected from transaction history.
class RecurringPayment {
  RecurringPayment({
    required this.merchant,
    required this.medianAmountMyr,
    required this.intervalDays,
    required this.lastOccurrence,
    required this.occurrences,
  });

  final String merchant;
  final double medianAmountMyr;
  final int intervalDays;
  final DateTime lastOccurrence;
  final int occurrences;

  /// Human description, e.g. "every ~30 days".
  String get intervalDescription {
    if (intervalDays >= 28 && intervalDays <= 32) return 'monthly';
    if (intervalDays >= 6 && intervalDays <= 8) return 'weekly';
    if (intervalDays >= 13 && intervalDays <= 15) return 'bi-weekly';
    return 'every ~$intervalDays days';
  }
}

/// Detects recurring payments (Netflix, telco bills, subscriptions) from
/// expense history: same merchant (case-insensitive), similar amounts
/// (±10%), at regular intervals (weekly/bi-weekly/monthly ±2 days).
///
/// Requires at least 3 occurrences to report a pattern.
List<RecurringPayment> detectRecurringPayments(
  List<TransactionModel> transactions, {
  int minOccurrences = 3,
}) {
  // Group expenses by normalized merchant, keeping chronological order.
  final byMerchant = <String, List<TransactionModel>>{};
  final sorted = List<TransactionModel>.from(transactions)
    ..sort((a, b) => a.occurredAt.compareTo(b.occurredAt));
  for (final t in sorted) {
    if (t.type != 'EXPENSE') continue;
    final merchant = t.merchantOrCounterparty?.trim();
    if (merchant == null || merchant.isEmpty) continue;
    final key = merchant.toLowerCase();
    byMerchant.putIfAbsent(key, () => []).add(t);
  }

  final results = <RecurringPayment>[];
  for (final group in byMerchant.values) {
    if (group.length < minOccurrences) continue;

    // Median interval between consecutive occurrences.
    final intervals = <int>[];
    for (var i = 1; i < group.length; i++) {
      intervals.add(
          group[i].occurredAt.difference(group[i - 1].occurredAt).inDays);
    }
    intervals.sort();
    final medianInterval =
        intervals[intervals.length ~/ 2]; // ≈ 7, 14, or 30 days

    final isCyclic = (medianInterval >= 6 && medianInterval <= 8) ||
        (medianInterval >= 13 && medianInterval <= 15) ||
        (medianInterval >= 28 && medianInterval <= 32);
    if (!isCyclic) continue;

    // All intervals near the median → a real schedule. Monthly gets a
    // wider tolerance (calendar months run 28–31 days); others ±2.
    final tolerance = medianInterval >= 28 ? 4 : 2;
    final regular =
        intervals.every((i) => (i - medianInterval).abs() <= tolerance);
    if (!regular) continue;

    // Amounts within ±10% of the median → same subscription tier.
    final amounts = group.map((t) => t.amountMyr).toList()..sort();
    final medianAmount = amounts[amounts.length ~/ 2];
    final amountStable =
        amounts.every((a) => (a - medianAmount).abs() <= medianAmount * 0.10);
    if (!amountStable) continue;

    results.add(RecurringPayment(
      merchant: group.first.merchantOrCounterparty!.trim(),
      medianAmountMyr: medianAmount,
      intervalDays: medianInterval,
      lastOccurrence: group.last.occurredAt,
      occurrences: group.length,
    ));
  }

  // Biggest amounts first — the subscriptions that matter.
  results.sort((a, b) => b.medianAmountMyr.compareTo(a.medianAmountMyr));
  return results;
}
