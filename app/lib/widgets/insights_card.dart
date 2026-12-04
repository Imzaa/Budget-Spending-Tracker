import 'package:material_ui/material_ui.dart';

import '../data/models.dart';

/// Monthly & weekly spending insights (F3):
/// - Weekly summary (this week vs previous 7 days)
/// - Burn-rate projection ("at this rate you'll exceed your budget on the Nth")
/// - Top spending categories this month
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
    final weekStart = DateTime(now.year, now.month, now.day)
        .subtract(const Duration(days: 6));
    final prevWeekStart = weekStart.subtract(const Duration(days: 7));

    // Transfers excluded (F4).
    final expenses =
        transactions.where((t) => t.type == 'EXPENSE').toList();

    final monthExpenses = expenses
        .where((t) =>
            !t.occurredAt.isBefore(monthStart) &&
            t.occurredAt.isBefore(DateTime(now.year, now.month + 1, 1)))
        .toList();

    if (monthExpenses.isEmpty) {
      return const SizedBox.shrink();
    }

    final thisWeekSpent = expenses
        .where((t) => !t.occurredAt.isBefore(weekStart))
        .fold<double>(0, (sum, t) => sum + t.amountMyr);

    final lastWeekSpent = expenses
        .where((t) =>
            !t.occurredAt.isBefore(prevWeekStart) &&
            t.occurredAt.isBefore(weekStart))
        .fold<double>(0, (sum, t) => sum + t.amountMyr);

    final totalSpent =
        monthExpenses.fold<double>(0, (sum, t) => sum + t.amountMyr);

    final byCategory = <String, double>{};
    for (final t in monthExpenses) {
      final cat = t.category ?? 'OTHER';
      byCategory[cat] = (byCategory[cat] ?? 0) + t.amountMyr;
    }
    final ranked = byCategory.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final top = ranked.take(6).toList();
    final maxCategory = top.isEmpty ? 0.0 : top.first.value;

    final dayOfMonth = now.day;
    final avgPerDay = totalSpent / dayOfMonth;
    final daysInMonth = DateTime(now.year, now.month + 1, 0).day;
    final projectedMonth = avgPerDay * daysInMonth;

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

    final weekDiff = thisWeekSpent - lastWeekSpent;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Spending Insights',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(
                  '7-day: RM ${thisWeekSpent.toStringAsFixed(2)}',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'This month: RM ${totalSpent.toStringAsFixed(2)} · '
              'RM ${avgPerDay.toStringAsFixed(2)}/day avg · '
              'projected RM ${projectedMonth.toStringAsFixed(2)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (lastWeekSpent > 0) ...[
              const SizedBox(height: 2),
              Text(
                weekDiff >= 0
                    ? 'Weekly trend: +RM ${weekDiff.toStringAsFixed(2)} vs previous 7 days'
                    : 'Weekly trend: -RM ${weekDiff.abs().toStringAsFixed(2)} vs previous 7 days',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: weekDiff > 0
                          ? Theme.of(context).colorScheme.error
                          : Colors.green.shade700,
                    ),
              ),
            ],
            if (exhaustionDay != null) ...[
              const SizedBox(height: 4),
              Text(
                'At this pace, you will exceed your monthly pace on the '
                '$exhaustionDay${_ordinal(exhaustionDay)}.',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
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
