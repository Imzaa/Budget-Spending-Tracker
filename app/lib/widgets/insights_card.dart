import 'package:material_ui/material_ui.dart';

import '../data/models.dart';

/// Monthly insights: category breakdown with bars + burn-rate projection
/// ("at this rate you'll exceed the daily budget on the Nth").
class InsightsCard extends StatelessWidget {
  const InsightsCard({
    super.key,
    required this.transactions,
    required this.dailyBudgetLimit,
  });

  final List<TransactionModel> transactions;
  final double? dailyBudgetLimit;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final monthStart = DateTime(now.year, now.month, 1);

    // This month's expenses (transfers excluded — F4).
    final monthExpenses = transactions
        .where((t) =>
            t.type == 'EXPENSE' &&
            !t.occurredAt.isBefore(monthStart) &&
            t.occurredAt.isBefore(monthStart.add(const Duration(days: 32))))
        .toList();

    if (monthExpenses.isEmpty) {
      return const SizedBox.shrink();
    }

    final totalSpent =
        monthExpenses.fold<double>(0, (sum, t) => sum + t.amountMyr);

    // Category totals, sorted desc, top 6 shown.
    final byCategory = <String, double>{};
    for (final t in monthExpenses) {
      final cat = t.category ?? 'OTHER';
      byCategory[cat] = (byCategory[cat] ?? 0) + t.amountMyr;
    }
    final ranked = byCategory.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final top = ranked.take(6).toList();
    final maxCategory = top.isEmpty ? 0.0 : top.first.value;

    // Burn rate: average daily spend so far this month.
    final dayOfMonth = now.day;
    final avgPerDay = totalSpent / dayOfMonth;
    final daysInMonth = DateTime(now.year, now.month + 1, 0).day;
    final projectedMonth = avgPerDay * daysInMonth;

    // Budget exhaustion day: when cumulative spend crosses the budget.
    String? exhaustionDay;
    if (dailyBudgetLimit != null && dailyBudgetLimit! > 0 && avgPerDay > 0) {
      final exhaustion = (dailyBudgetLimit! * daysInMonth) / avgPerDay;
      if (exhaustion < daysInMonth) {
        exhaustionDay = DateTime(now.year, now.month, 1)
            .add(Duration(days: exhaustion.floor()))
            .day
            .toString();
      }
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('This month',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              'RM ${totalSpent.toStringAsFixed(2)} spent · '
              'RM ${avgPerDay.toStringAsFixed(2)}/day avg · '
              'projected RM ${projectedMonth.toStringAsFixed(2)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (exhaustionDay != null) ...[
              const SizedBox(height: 4),
              Text(
                '⚠ At this rate you\'ll exceed your budget on the '
                '$exhaustionDay${_ordinal(exhaustionDay)}.',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                  fontSize: 12,
                ),
              ),
            ],
            const SizedBox(height: 12),
            ...top.map((entry) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            entry.key,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          Text(
                            'RM ${entry.value.toStringAsFixed(2)}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      LinearProgressIndicator(
                        value:
                            maxCategory <= 0 ? 0 : entry.value / maxCategory,
                        minHeight: 6,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ],
                  ),
                )),
          ],
        ),
      ),
    );
  }

  String _ordinal(String day) {
    final d = int.tryParse(day) ?? 0;
    if (d >= 11 && d <= 13) return 'th';
    switch (d % 10) {
      case 1:
        return 'st';
      case 2:
        return 'nd';
      case 3:
        return 'rd';
      default:
        return 'th';
    }
  }
}
