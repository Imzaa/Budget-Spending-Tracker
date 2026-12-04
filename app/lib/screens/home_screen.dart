import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../data/budget_repository.dart';
import '../data/db_scope.dart';
import '../data/models.dart';
import '../services/android_ime_guard.dart';
import '../widgets/account_form_dialog.dart';
import '../widgets/insights_card.dart';
import 'transaction_form_screen.dart';

final _rmFormat = NumberFormat.currency(locale: 'ms_MY', symbol: 'RM ');

/// Computes unused daily budget carried forward since the budget was created,
/// capped by the selected rollover mode (`NONE` | `WEEKLY` | `MONTHLY`).
/// Transfers never count as spending (F4).
double _computeRollover(
  BudgetModel? budget,
  List<TransactionModel> transactions,
  DateTime now,
) {
  if (budget == null || budget.limitMyr <= 0) return 0;
  final mode = budget.effectiveRolloverMode;
  if (mode == 'NONE') return 0;

  final today = DateTime(now.year, now.month, now.day);
  final createdLocal = budget.createdAt?.toLocal();
  final minDate = mode == 'WEEKLY'
      ? today.subtract(const Duration(days: 7))
      : DateTime(now.year, now.month, 1);

  final startDay = createdLocal != null
      ? DateTime(createdLocal.year, createdLocal.month, createdLocal.day)
      : today;
  final effectiveStart = startDay.isAfter(minDate) ? startDay : minDate;

  if (!effectiveStart.isBefore(today)) return 0;

  var carry = 0.0;
  for (var d = effectiveStart;
      d.isBefore(today);
      d = d.add(const Duration(days: 1))) {
    final spent = transactions
        .where((t) =>
            t.type == 'EXPENSE' &&
            t.occurredAt.year == d.year &&
            t.occurredAt.month == d.month &&
            t.occurredAt.day == d.day)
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
          return StreamBuilder<List<BudgetModel>>(
            stream: repo.watchMonthlyBudgets(),
            builder: (context, catBudgetSnap) {
              final monthlyBudgets =
                  catBudgetSnap.data ?? const <BudgetModel>[];
              return StreamBuilder<List<AccountModel>>(
                stream: repo.watchAccounts(),
                builder: (context, accSnap) {
                  final accounts = accSnap.data ?? const <AccountModel>[];
                  final accountMap = {for (final a in accounts) a.id: a};
                  return StreamBuilder<List<TransactionModel>>(
                    stream: repo.watchTransactions(limit: 300),
                    builder: (context, txSnap) {
                      final txs = txSnap.data ?? const <TransactionModel>[];
                      final now = DateTime.now();
                      bool isSameDay(DateTime a, DateTime b) =>
                          a.year == b.year &&
                          a.month == b.month &&
                          a.day == b.day;

                      final pending =
                          txs.where((t) => t.isPendingReview).toList();

                      // F3/F4 rule: TRANSFER and INCOME never count toward spend.
                      final todaySpent = txs
                          .where((t) =>
                              t.type == 'EXPENSE' &&
                              isSameDay(t.occurredAt, now))
                          .fold<double>(0, (sum, t) => sum + t.amountMyr);

                      final totalBalance = accounts.fold<double>(
                        0,
                        (sum, a) => sum + a.currentBalance,
                      );

                      return ListView(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                        children: [
                          if (pending.isNotEmpty) ...[
                            _PendingCapturesCard(
                              pending: pending,
                              repo: repo,
                            ),
                            const SizedBox(height: 12),
                          ],
                          _DailyBudgetCard(
                            budget: budget,
                            todaySpent: todaySpent,
                            rolloverAmount: _computeRollover(
                              budget,
                              txs,
                              now,
                            ),
                            onEditBudget: () => showDialog<void>(
                              context: context,
                              builder: (_) => _DailyBudgetDialog(
                                repo: repo,
                                existing: budget,
                              ),
                            ),
                          ),
                          if (monthlyBudgets.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            _MonthlyBudgetsSection(
                              budgets: monthlyBudgets,
                              transactions: txs,
                              onManage: () => context.go('/goals'),
                            ),
                          ],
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
                                    style:
                                        Theme.of(context).textTheme.titleMedium,
                                  ),
                                  Text(
                                    'Total: ${_rmFormat.format(totalBalance)}',
                                    style:
                                        Theme.of(context).textTheme.bodySmall,
                                  ),
                                ],
                              ),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (accounts.length >= 2)
                                    TextButton.icon(
                                      onPressed: () => openTransactionForm(
                                        context,
                                        repo: repo,
                                        initialType: 'TRANSFER',
                                      ),
                                      icon: const Icon(
                                        Icons.swap_horiz,
                                        size: 18,
                                      ),
                                      label: const Text('Transfer'),
                                    ),
                                  TextButton.icon(
                                    onPressed: () => showAccountFormDialog(
                                      context,
                                      repo: repo,
                                    ),
                                    icon: const Icon(Icons.add, size: 18),
                                    label: const Text('Add'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          if (accounts.isEmpty)
                            Card(
                              child: ListTile(
                                leading: const Icon(
                                    Icons.account_balance_wallet_outlined),
                                title: const Text('No accounts yet'),
                                subtitle: const Text(
                                  'Add Maybank, CIMB, TNG eWallet, GXBank, or Cash to track balances & self-transfers.',
                                ),
                                trailing: FilledButton.tonal(
                                  onPressed: () => showAccountFormDialog(
                                    context,
                                    repo: repo,
                                  ),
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
                                separatorBuilder: (_, _) =>
                                    const SizedBox(width: 8),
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
                                        onLongPress: () =>
                                            confirmAndDeleteAccount(
                                          context,
                                          repo: repo,
                                          account: acc,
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
                                                      fontWeight:
                                                          FontWeight.bold,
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
                              final dst =
                                  accountMap[tx.destinationAccountId]?.name;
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
                                  onTap: () => openTransactionForm(
                                    context,
                                    repo: repo,
                                    existing: tx,
                                    sourceChannel: tx.sourceChannel,
                                  ),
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
                                              ? Theme.of(context)
                                                  .colorScheme
                                                  .error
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
}

class _PendingCapturesCard extends StatelessWidget {
  const _PendingCapturesCard({
    required this.pending,
    required this.repo,
  });

  final List<TransactionModel> pending;
  final BudgetRepository repo;

  @override
  Widget build(BuildContext context) {
    final first = pending.first;
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.notifications_active_outlined, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${pending.length} Auto-Captured Payment(s) to Review',
                    style: Theme.of(context)
                        .textTheme
                        .titleSmall
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${first.merchantOrCounterparty ?? first.sourceChannel} · '
              '${_rmFormat.format(first.amountMyr)} (${first.sourceChannel})',
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                FilledButton.tonal(
                  onPressed: () => openTransactionForm(
                    context,
                    repo: repo,
                    existing: first,
                    sourceChannel: first.sourceChannel,
                  ),
                  child: const Text('Review'),
                ),
                OutlinedButton(
                  onPressed: () => repo.approvePendingTransaction(first),
                  child: const Text('Confirm'),
                ),
                TextButton(
                  onPressed: () => repo.softDeleteTransaction(first),
                  child: const Text('Dismiss'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MonthlyBudgetsSection extends StatelessWidget {
  const _MonthlyBudgetsSection({
    required this.budgets,
    required this.transactions,
    required this.onManage,
  });

  final List<BudgetModel> budgets;
  final List<TransactionModel> transactions;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final monthExpenses = transactions
        .where((t) =>
            t.type == 'EXPENSE' &&
            t.occurredAt.year == now.year &&
            t.occurredAt.month == now.month)
        .toList();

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
                  'Monthly Category Budgets',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                TextButton(
                  onPressed: onManage,
                  child: const Text('Manage'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ...budgets.take(4).map((b) {
              final spent = monthExpenses
                  .where((t) =>
                      b.category == null ||
                      (t.category ?? '').toUpperCase() ==
                          b.category!.toUpperCase())
                  .fold<double>(0, (s, t) => s + t.amountMyr);
              final ratio = b.limitMyr > 0 ? spent / b.limitMyr : 0.0;
              final color = ratio >= 1.0
                  ? Theme.of(context).colorScheme.error
                  : ratio >= 0.8
                      ? Colors.orange.shade700
                      : Theme.of(context).colorScheme.primary;
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(b.category ?? 'Overall Monthly'),
                        Text(
                          '${_rmFormat.format(spent)} / ${_rmFormat.format(b.limitMyr)}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    LinearProgressIndicator(
                      value: ratio.clamp(0.0, 1.0),
                      color: color,
                      minHeight: 6,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}

class _DailyBudgetDialog extends StatefulWidget {
  const _DailyBudgetDialog({required this.repo, this.existing});

  final BudgetRepository repo;
  final BudgetModel? existing;

  @override
  State<_DailyBudgetDialog> createState() => _DailyBudgetDialogState();
}

class _DailyBudgetDialogState extends State<_DailyBudgetDialog> {
  late final TextEditingController _limitCtrl;
  late String _rolloverMode;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _limitCtrl = TextEditingController(
      text: e != null ? e.limitMyr.toStringAsFixed(2) : '50.00',
    );
    _rolloverMode = e?.effectiveRolloverMode ?? 'NONE';
  }

  @override
  void dispose() {
    _limitCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final val = double.tryParse(_limitCtrl.text.trim());
    if (val == null || val <= 0) return;
    setState(() => _saving = true);
    try {
      await widget.repo.upsertDailyBudget(
        existingId: widget.existing?.id,
        limitMyr: val,
        rolloverMode: _rolloverMode,
      );
      if (mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Daily Spending Budget'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _limitCtrl,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            enableInlinePrediction: false,
            smartDashesType: SmartDashesType.disabled,
            smartQuotesType: SmartQuotesType.disabled,
            inputFormatters: [
              AntiResurrectionInputFormatter.forController(_limitCtrl),
            ],
            decoration: const InputDecoration(
              labelText: 'Daily Limit (RM)',
              prefixText: 'RM ',
              border: OutlineInputBorder(),
            ),
            keyboardType:
                const TextInputType.numberWithOptions(decimal: true),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            key: ValueKey('rollover_$_rolloverMode'),
            initialValue: _rolloverMode,
            decoration: const InputDecoration(
              labelText: 'Unspent Budget Rollover (F3)',
              border: OutlineInputBorder(),
            ),
            items: const [
              DropdownMenuItem(value: 'NONE', child: Text('Reset daily (no rollover)')),
              DropdownMenuItem(value: 'WEEKLY', child: Text('Roll into 7-day window')),
              DropdownMenuItem(value: 'MONTHLY', child: Text('Roll within calendar month')),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _rolloverMode = v);
            },
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving...' : 'Save'),
        ),
      ],
    );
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
  final double rolloverAmount;
  final VoidCallback onEditBudget;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final limit = budget?.limitMyr ?? 0;
    final effectiveLimit = limit + rolloverAmount;
    final ratio = effectiveLimit > 0 ? (todaySpent / effectiveLimit) : 0.0;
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
                          rolloverAmount > 0
                              ? 'Spent ${_rmFormat.format(todaySpent)} of ${_rmFormat.format(limit)} (+${_rmFormat.format(rolloverAmount)} rollover)'
                              : 'Spent ${_rmFormat.format(todaySpent)} of ${_rmFormat.format(limit)}',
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
