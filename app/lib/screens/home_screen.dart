import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../data/budget_repository.dart';
import '../data/db_scope.dart';
import '../data/models.dart';
import '../widgets/account_form_dialog.dart';
import '../widgets/insights_card.dart';
import 'transaction_form_screen.dart';

final _rmFormat = NumberFormat.currency(locale: 'ms_MY', symbol: 'RM ');

/// Rollover: unused budget from the previous days carries forward.
/// Only days since the last 7 are considered (cap: one week of
/// accumulation); transfers never count as spending (F4).
double _computeRollover(
  BudgetModel? budget,
  List<TransactionModel> transactions,
  DateTime now,
) {
  if (budget == null || !budget.rolloverEnabled || budget.limitMyr <= 0) {
    return 0;
  }
  const windowDays = 7;
  var carry = 0.0;
  for (var i = 1; i <= windowDays; i++) {
    final day = DateTime(now.year, now.month, now.day - i);
    bool isSameDay(DateTime a, DateTime b) =>
        a.year == b.year && a.month == b.month && a.day == b.day;
    final spent = transactions
        .where((t) => t.type == 'EXPENSE' && isSameDay(t.occurredAt, day))
        .fold<double>(0, (sum, t) => sum + t.amountMyr);
    carry += (budget.limitMyr - spent).clamp(0.0, budget.limitMyr);
  }
  return carry;
}

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = DatabaseScope.maybeOf(context);
    if (repo == null) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Budget Tracking'),
        actions: [
          IconButton(
            tooltip: 'Add transaction',
            icon: const Icon(Icons.add),
            onPressed: () => openTransactionForm(context, repo: repo),
          ),
        ],
      ),
      body: StreamBuilder<BudgetModel?>(
        stream: repo.watchDailyBudget(),
        builder: (context, budgetSnap) {
          final budget = budgetSnap.data;
          return StreamBuilder<List<AccountModel>>(
            stream: repo.watchAccounts(),
            builder: (context, accSnap) {
              final accounts = accSnap.data ?? const <AccountModel>[];
              final accountMap = {for (final a in accounts) a.id: a};
              return StreamBuilder<List<TransactionModel>>(
                stream: repo.watchTransactions(limit: 100),
                builder: (context, txSnap) {
                  final txs = txSnap.data ?? const <TransactionModel>[];
                  final now = DateTime.now();
                  bool isSameDay(DateTime a, DateTime b) =>
                      a.year == b.year && a.month == b.month && a.day == b.day;

                  // F3/F4 rule: TRANSFER and INCOME never count toward daily spend.
                  final todaySpent = txs
                      .where(
                        (t) =>
                            t.type == 'EXPENSE' && isSameDay(t.occurredAt, now),
                      )
                      .fold<double>(0, (sum, t) => sum + t.amountMyr);

                  final totalBalance = accounts.fold<double>(
                    0,
                    (sum, a) => sum + a.currentBalance,
                  );

                  return ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                    children: [
                      _DailyBudgetCard(
                        budget: budget,
                        todaySpent: todaySpent,
                        rolloverAmount: _computeRollover(
                          budget,
                          txs,
                          now,
                        ),
                        onEditBudget: () =>
                            _showBudgetDialog(context, repo, budget),
                      ),
                      const SizedBox(height: 16),
                      InsightsCard(
                        transactions: txs,
                        dailyBudgetLimit: budget?.limitMyr,
                      ),
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'My Accounts',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              Text(
                                'Total: ${_rmFormat.format(totalBalance)}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                          TextButton.icon(
                            onPressed: () =>
                                showAccountFormDialog(context, repo: repo),
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text('Add'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (accounts.isEmpty)
                        Card(
                          child: ListTile(
                            leading: const Icon(Icons.account_balance_wallet_outlined),
                            title: const Text('No accounts yet'),
                            subtitle: const Text(
                              'Add Maybank, CIMB, TNG eWallet, GXBank, or Cash to track balances & self-transfers.',
                            ),
                            trailing: FilledButton.tonal(
                              onPressed: () =>
                                  showAccountFormDialog(context, repo: repo),
                              child: const Text('Setup'),
                            ),
                          ),
                        )
                      else
                        SizedBox(
                          height: 112,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: accounts.length,
                            separatorBuilder: (_, _) => const SizedBox(width: 8),
                            itemBuilder: (context, index) {
                              final acc = accounts[index];
                              return SizedBox(
                                width: 176,
                                child: Card(
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(12),
                                    onTap: () => showAccountFormDialog(
                                      context,
                                      repo: repo,
                                      existing: acc,
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Row(
                                            children: [
                                              Expanded(
                                                child: Text(
                                                  acc.name,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: Theme.of(context)
                                                      .textTheme
                                                      .titleSmall,
                                                ),
                                              ),
                                              Icon(
                                                _iconForAccountType(
                                                    acc.accountType),
                                                size: 16,
                                              ),
                                            ],
                                          ),
                                          Text(
                                            acc.institution ??
                                                acc.accountType
                                                    .replaceAll('_', ' '),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall,
                                          ),
                                          Text(
                                            _rmFormat
                                                .format(acc.currentBalance),
                                            style: Theme.of(context)
                                                .textTheme
                                                .titleMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.bold,
                                                ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      const SizedBox(height: 20),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Recent Activity',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          TextButton(
                            onPressed: () => context.go('/transactions'),
                            child: const Text('See all'),
                          ),
                        ],
                      ),
                      if (txs.isEmpty)
                        Card(
                          child: ListTile(
                            leading: const Icon(Icons.receipt_long_outlined),
                            title: const Text('No transactions yet'),
                            subtitle: const Text(
                              'Tap the scanner button to scan a receipt / DuitNow screenshot, or tap + to add manually.',
                            ),
                          ),
                        )
                      else
                        ...txs.take(5).map((tx) {
                          final src = accountMap[tx.sourceAccountId]?.name;
                          final dst = accountMap[tx.destinationAccountId]?.name;
                          final subtitle = tx.type == 'TRANSFER'
                              ? '${src ?? 'Account'} → ${dst ?? 'Account'}'
                              : [
                                  ?tx.category,
                                  ?src,
                                  DateFormat('d MMM, HH:mm')
                                      .format(tx.occurredAt),
                                ].join(' · ');
                          return Card(
                            child: ListTile(
                              leading: CircleAvatar(
                                child: Icon(
                                  tx.type == 'TRANSFER'
                                      ? Icons.swap_horiz
                                      : tx.type == 'INCOME'
                                          ? Icons.arrow_downward
                                          : Icons.arrow_upward,
                                ),
                              ),
                              title: Text(
                                tx.merchantOrCounterparty ??
                                    (tx.type == 'TRANSFER'
                                        ? 'Internal Transfer'
                                        : tx.category ?? tx.type),
                              ),
                              subtitle: Text(subtitle),
                              trailing: Text(
                                '${tx.type == 'EXPENSE' ? '-' : tx.type == 'INCOME' ? '+' : ''}${_rmFormat.format(tx.amountMyr)}',
                                style: Theme.of(context)
                                    .textTheme
                                    .titleSmall
                                    ?.copyWith(
                                      color: tx.type == 'EXPENSE'
                                          ? Theme.of(context).colorScheme.error
                                          : tx.type == 'INCOME'
                                              ? Colors.green.shade700
                                              : Theme.of(context)
                                                  .colorScheme
                                                  .primary,
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                            ),
                          );
                        }),
                    ],
                  );
                },
              );
            },
          );
        },
      ),
    );
  }

  IconData _iconForAccountType(String type) {
    switch (type) {
      case 'EWALLET':
        return Icons.phone_android;
      case 'CREDIT_CARD':
        return Icons.credit_card;
      case 'CASH':
        return Icons.payments_outlined;
      default:
        return Icons.account_balance;
    }
  }

  Future<void> _showBudgetDialog(
    BuildContext context,
    BudgetRepository repo,
    BudgetModel? existing,
  ) async {
    final limitCtrl = TextEditingController(
      text: existing != null ? existing.limitMyr.toStringAsFixed(2) : '50.00',
    );
    var rollover = existing?.rolloverEnabled ?? false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Daily Spending Budget'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: limitCtrl,
                decoration: const InputDecoration(
                  labelText: 'Daily Limit (RM)',
                  prefixText: 'RM ',
                  border: OutlineInputBorder(),
                ),
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Rollover unused budget'),
                subtitle: const Text(
                  'Carry unspent allowance to the next day',
                ),
                value: rollover,
                onChanged: (v) => setLocal(() => rollover = v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final val = double.tryParse(limitCtrl.text.trim());
                if (val == null || val <= 0) return;
                await repo.upsertDailyBudget(
                  existingId: existing?.id,
                  limitMyr: val,
                  rolloverEnabled: rollover,
                );
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    limitCtrl.dispose();
  }
}

class _DailyBudgetCard extends StatelessWidget {
  const _DailyBudgetCard({
    required this.budget,
    required this.todaySpent,
    required this.rolloverAmount,
    required this.onEditBudget,
  });

  final BudgetModel? budget;
  final double todaySpent;

  /// Unused daily budget carried forward from previous days
  /// (0 when rollover is disabled). Capped at 7 days of accumulation.
  final double rolloverAmount;
  final VoidCallback onEditBudget;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final effectiveLimit = (budget?.limitMyr ?? 0) + rolloverAmount;
    final limit = budget?.limitMyr ?? 0;
    final ratio =
        effectiveLimit > 0 ? (todaySpent / effectiveLimit) : 0.0;
    final remaining = effectiveLimit - todaySpent;
    final isOver = effectiveLimit > 0 && todaySpent > effectiveLimit;
    final isWarning = effectiveLimit > 0 && !isOver && ratio >= 0.8;

    final progressColor = isOver
        ? scheme.error
        : isWarning
            ? Colors.orange.shade700
            : scheme.primary;

    return Card(
      color: scheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Safe-to-Spend Today',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                TextButton.icon(
                  onPressed: onEditBudget,
                  icon: const Icon(Icons.tune, size: 18),
                  label: Text(budget == null ? 'Set budget' : 'Edit'),
                ),
              ],
            ),
            if (budget == null) ...[
              const SizedBox(height: 8),
              Text(
                'Spent today: ${_rmFormat.format(todaySpent)}',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 4),
              const Text(
                'Set a daily budget to track your remaining allowance and get 80% / 100% alerts.',
              ),
            ] else ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  SizedBox(
                    width: 84,
                    height: 84,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        CircularProgressIndicator(
                          value: ratio.clamp(0.0, 1.0),
                          strokeWidth: 8,
                          color: progressColor,
                          backgroundColor: scheme.surfaceContainerHighest,
                        ),
                        Center(
                          child: Text(
                            '${(ratio * 100).round()}%',
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: progressColor,
                                ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 20),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isOver
                              ? 'Over by ${_rmFormat.format(remaining.abs())}'
                              : _rmFormat.format(remaining),
                          style: Theme.of(context)
                              .textTheme
                              .headlineSmall
                              ?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: isOver ? scheme.error : null,
                              ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Spent ${_rmFormat.format(todaySpent)} of ${_rmFormat.format(limit)}',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                        if (isOver || isWarning) ...[
                          const SizedBox(height: 6),
                          Chip(
                            label: Text(
                              isOver
                                  ? 'Daily limit exceeded (100%+)'
                                  : 'Approaching daily limit (80%+)',
                            ),
                            backgroundColor:
                                progressColor.withValues(alpha: 0.15),
                            side: BorderSide.none,
                            visualDensity: VisualDensity.compact,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
