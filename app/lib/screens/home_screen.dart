import 'dart:math' as math;

import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../design/app_theme.dart';
import '../design/app_motion.dart';
import '../widgets/design_components.dart';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../data/budget_repository.dart';
import '../data/db_scope.dart';
import '../data/models.dart';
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
  for (
    var d = effectiveStart;
    d.isBefore(today);
    d = d.add(const Duration(days: 1))
  ) {
    final spent = transactions
        .where(
          (t) =>
              t.type == 'EXPENSE' &&
              t.occurredAt.year == d.year &&
              t.occurredAt.month == d.month &&
              t.occurredAt.day == d.day,
        )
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
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return Scaffold(
      body: SafeArea(
        child: StreamBuilder<BudgetModel?>(
          stream: repo.watchDailyBudget(),
          builder: (context, budgetSnap) => StreamBuilder<List<BudgetModel>>(
            stream: repo.watchMonthlyBudgets(),
            builder: (context, monthlySnap) => StreamBuilder<List<AccountModel>>(
              stream: repo.watchAccounts(),
              builder: (context, accountSnap) =>
                  StreamBuilder<List<TransactionModel>>(
                    stream: repo.watchTransactions(limit: 300),
                    builder: (context, txSnap) {
                      final accounts =
                          accountSnap.data ?? const <AccountModel>[];
                      final txs = txSnap.data ?? const <TransactionModel>[];
                      final monthlyBudgets =
                          monthlySnap.data ?? const <BudgetModel>[];
                      final accountMap = {for (final a in accounts) a.id: a};
                      final now = DateTime.now();
                      final expenses = txs.where((t) => t.type == 'EXPENSE');
                      final todaySpent = expenses
                          .where((t) => DateUtils.isSameDay(t.occurredAt, now))
                          .fold<double>(0, (sum, t) => sum + t.amountMyr);
                      final monthSpent = expenses
                          .where(
                            (t) =>
                                t.occurredAt.year == now.year &&
                                t.occurredAt.month == now.month,
                          )
                          .fold<double>(0, (sum, t) => sum + t.amountMyr);
                      final totalBalance = accounts.fold<double>(
                        0,
                        (sum, a) => sum + a.currentBalance,
                      );
                      final pending = txs
                          .where((t) => t.isPendingReview)
                          .toList();
                      final user = Supabase.instance.client.auth.currentUser;
                      final fullName =
                          user?.userMetadata?['display_name'] as String?;
                      final name = fullName?.trim().isNotEmpty == true
                          ? fullName!.trim().split(RegExp(r'\s+')).first
                          : 'there';
                      Future<void> editBudget() => showDialog<void>(
                        context: context,
                        builder: (_) => _DailyBudgetDialog(
                          repo: repo,
                          existing: budgetSnap.data,
                        ),
                      );
                      final balanceCard = _BalanceHero(
                        balance: totalBalance,
                        accountCount: accounts.length,
                        todaySpent: todaySpent,
                        monthSpent: monthSpent,
                      );
                      final dailyCard = _DailyBudgetCard(
                        budget: budgetSnap.data,
                        todaySpent: todaySpent,
                        rolloverAmount: _computeRollover(
                          budgetSnap.data,
                          txs,
                          now,
                        ),
                        onEditBudget: editBudget,
                      );
                      return LayoutBuilder(
                        builder: (context, constraints) {
                          final wide = constraints.maxWidth >= 820;
                          return ListView(
                            padding: EdgeInsets.fromLTRB(
                              wide ? 36 : 20,
                              26,
                              wide ? 36 : 20,
                              100,
                            ),
                            children: [
                              Reveal(
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            DateFormat('EEEE, d MMMM')
                                                .format(now)
                                                .toUpperCase(),
                                            style: const TextStyle(
                                              fontSize: 9,
                                              letterSpacing: 1.6,
                                              fontWeight: FontWeight.w800,
                                              color: AppColors.muted,
                                            ),
                                          ),
                                          const SizedBox(height: 8),
                                          Text(
                                            'Hey, $name.',
                                            style: Theme.of(context)
                                                .textTheme
                                                .headlineLarge,
                                          ),
                                          const SizedBox(height: 5),
                                          const Text(
                                            'Let’s make money feel a little simpler.',
                                            style: TextStyle(
                                              color: AppColors.muted,
                                              fontSize: 12,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    InkWell(
                                      onTap: () => context.go('/settings'),
                                      borderRadius: BorderRadius.circular(18),
                                      child: Container(
                                        width: 46,
                                        height: 46,
                                        decoration: BoxDecoration(
                                          color: AppColors.lavender,
                                          borderRadius: BorderRadius.circular(
                                            18,
                                          ),
                                          border: Border.all(
                                            color: Colors.white,
                                            width: 3,
                                          ),
                                        ),
                                        alignment: Alignment.center,
                                        child: Text(
                                          name.substring(0, 1).toUpperCase(),
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w800,
                                            fontSize: 18,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 26),
                              if (pending.isNotEmpty) ...[
                                _PendingCapturesCard(
                                  pending: pending,
                                  repo: repo,
                                ),
                                const SizedBox(height: 18),
                              ],
                              Reveal(
                                delay: 70,
                                child: wide
                                    ? Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Expanded(flex: 6, child: balanceCard),
                                          const SizedBox(width: 20),
                                          Expanded(flex: 5, child: dailyCard),
                                        ],
                                      )
                                    : Column(
                                        children: [
                                          balanceCard,
                                          const SizedBox(height: 16),
                                          dailyCard,
                                        ],
                                      ),
                              ),
                              const SizedBox(height: 20),
                              Reveal(
                                delay: 130,
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: _QuickAction(
                                        icon: Icons.add_rounded,
                                        label: 'Add entry',
                                        color: AppColors.lime,
                                        onTap: () => openTransactionForm(
                                          context,
                                          repo: repo,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: _QuickAction(
                                        icon: Icons.document_scanner_outlined,
                                        label: 'Scan receipt',
                                        color: AppColors.lavender,
                                        onTap: () => context.pushNamed('scan'),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: _QuickAction(
                                        icon: Icons.flag_outlined,
                                        label: 'Set a goal',
                                        color: AppColors.peach,
                                        onTap: () => context.go('/goals'),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 28),
                              Reveal(
                                delay: 190,
                                child: _WeekSpendingCard(
                                  transactions: txs,
                                  now: now,
                                ),
                              ),
                              if (monthlyBudgets.isNotEmpty) ...[
                                const SizedBox(height: 20),
                                _MonthlyBudgetsSection(
                                  budgets: monthlyBudgets,
                                  transactions: txs,
                                  onManage: () => context.go('/goals'),
                                ),
                              ],
                              if (monthSpent > 0) ...[
                                const SizedBox(height: 20),
                                InsightsCard(
                                  transactions: txs,
                                  dailyBudgetLimit: budgetSnap.data?.limitMyr,
                                ),
                              ],
                              const SizedBox(height: 28),
                              SectionHeading(
                                title: 'Your wallets',
                                subtitle: 'All your balances, a little more organised.',
                                action: TextButton.icon(
                                  onPressed: () => showAccountFormDialog(
                                    context,
                                    repo: repo,
                                  ),
                                  icon: const Icon(Icons.add, size: 17),
                                  label: const Text('Add'),
                                ),
                              ),
                              if (accounts.isEmpty)
                                Card(
                                  child: FriendlyEmptyState(
                                    icon: Icons.account_balance_wallet_outlined,
                                    title: 'A home for your money',
                                    message: 'Add your bank, e-wallet or cash account to start seeing the bigger picture.',
                                    color: AppColors.lime.withValues(alpha: .4),
                                    action: FilledButton.icon(
                                      onPressed: () => showAccountFormDialog(
                                        context,
                                        repo: repo,
                                      ),
                                      icon: const Icon(Icons.add, size: 18),
                                      label: const Text(
                                        'Add your first wallet',
                                      ),
                                    ),
                                  ),
                                )
                              else
                                SizedBox(
                                  height: 154,
                                  child: ListView.separated(
                                    scrollDirection: Axis.horizontal,
                                    itemCount: accounts.length,
                                    separatorBuilder: (_, _) =>
                                        const SizedBox(width: 12),
                                    itemBuilder: (context, index) {
                                      final account = accounts[index];
                                      final color = [
                                        const Color(0xFFE8F2D9),
                                        AppColors.lavender,
                                        AppColors.peach,
                                        const Color(0xFFE0EDF5),
                                      ][index % 4];
                                      return SizedBox(
                                        width: 214,
                                        child: Card(
                                          color: color,
                                          child: InkWell(
                                            onTap: () => showAccountFormDialog(
                                              context,
                                              repo: repo,
                                              existing: account,
                                            ),
                                            onLongPress: () =>
                                                confirmAndDeleteAccount(
                                                  context,
                                                  repo: repo,
                                                  account: account,
                                                ),
                                            child: Padding(
                                              padding: const EdgeInsets.all(18),
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Row(
                                                    children: [
                                                      Icon(
                                                        _iconForAccountType(
                                                          account.accountType,
                                                        ),
                                                        size: 20,
                                                      ),
                                                      const Spacer(),
                                                      Flexible(
                                                        child: Text(
                                                          account.accountType
                                                              .replaceAll(
                                                                '_',
                                                                ' ',
                                                              ),
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style:
                                                              const TextStyle(
                                                                fontSize: 8,
                                                                letterSpacing:
                                                                    1,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w800,
                                                              ),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                  const Spacer(),
                                                  Text(
                                                    account.name,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 4),
                                                  AnimatedMoney(
                                                    value:
                                                        account.currentBalance,
                                                    style: Theme.of(context)
                                                        .textTheme
                                                        .titleLarge,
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
                              if (accounts.length >= 2)
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: TextButton.icon(
                                    onPressed: () => openTransactionForm(
                                      context,
                                      repo: repo,
                                      initialType: 'TRANSFER',
                                    ),
                                    icon: const Icon(
                                      Icons.swap_horiz_rounded,
                                      size: 18,
                                    ),
                                    label: const Text(
                                      'Move money between wallets',
                                    ),
                                  ),
                                ),
                              const SizedBox(height: 28),
                              SectionHeading(
                                title: 'Recent activity',
                                subtitle: 'The little things add up.',
                                action: TextButton(
                                  onPressed: () => context.go('/transactions'),
                                  child: const Text('View all →'),
                                ),
                              ),
                              if (txs.isEmpty)
                                Card(
                                  child: FriendlyEmptyState(
                                    icon: Icons.receipt_long_outlined,
                                    title: 'Your story starts here',
                                    message: 'Track your first purchase, income or transfer. Future you will thank you.',
                                    action: OutlinedButton.icon(
                                      onPressed: () => openTransactionForm(
                                        context,
                                        repo: repo,
                                      ),
                                      icon: const Icon(Icons.add, size: 18),
                                      label: const Text('Add an entry'),
                                    ),
                                  ),
                                )
                              else
                                Card(
                                  child: Column(
                                    children: [
                                      for (
                                        var i = 0;
                                        i < math.min(txs.length, 5);
                                        i++
                                      ) ...[
                                        if (i > 0)
                                          const Divider(
                                            height: 1,
                                            indent: 68,
                                            endIndent: 20,
                                          ),
                                        _ActivityRow(
                                          tx: txs[i],
                                          source:
                                              accountMap[txs[i].sourceAccountId]
                                                  ?.name,
                                          destination:
                                              accountMap[txs[i]
                                                      .destinationAccountId]
                                                  ?.name,
                                          onTap: () => openTransactionForm(
                                            context,
                                            repo: repo,
                                            existing: txs[i],
                                            sourceChannel: txs[i].sourceChannel,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                            ],
                          );
                        },
                      );
                    },
                  ),
            ),
          ),
        ),
      ),
    );
  }

  IconData _iconForAccountType(String type) => switch (type) {
    'EWALLET' => Icons.phone_android_rounded,
    'CREDIT_CARD' => Icons.credit_card_rounded,
    'CASH' => Icons.payments_outlined,
    _ => Icons.account_balance_outlined,
  };
}

class _BalanceHero extends StatelessWidget {
  const _BalanceHero({
    required this.balance,
    required this.accountCount,
    required this.todaySpent,
    required this.monthSpent,
  });
  final double balance;
  final int accountCount;
  final double todaySpent;
  final double monthSpent;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(24),
    decoration: BoxDecoration(
      color: AppColors.ink,
      borderRadius: BorderRadius.circular(28),
    ),
    child: Stack(
      children: [
        Positioned(
          right: -12,
          top: -4,
          child: ExcludeSemantics(
            child: Opacity(
              opacity: .18,
              child: Transform.rotate(
                angle: -.45,
                child: const Icon(
                  Icons.stacked_line_chart_rounded,
                  color: AppColors.lime,
                  size: 110,
                ),
              ),
            ),
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  'TOTAL BALANCE',
                  style: TextStyle(
                    color: Color(0xFFB7C5B8),
                    fontSize: 9,
                    letterSpacing: 1.7,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: .08),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Text(
                    'MYR',
                    style: TextStyle(
                      color: AppColors.lime,
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 15),
            AnimatedMoney(
              value: balance,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 38,
                letterSpacing: -1.6,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '$accountCount ${accountCount == 1 ? 'wallet' : 'wallets'} · one clear picture',
              style: const TextStyle(color: Color(0xFFB7C5B8), fontSize: 10),
            ),
            const SizedBox(height: 23),
            Divider(color: Colors.white.withValues(alpha: .12), height: 1),
            const SizedBox(height: 17),
            Row(
              children: [
                Expanded(
                  child: _HeroMetric(
                    label: 'Spent today',
                    value: todaySpent,
                    icon: Icons.north_east_rounded,
                  ),
                ),
                Container(
                  width: 1,
                  height: 30,
                  color: Colors.white.withValues(alpha: .12),
                ),
                const SizedBox(width: 20),
                Expanded(
                  child: _HeroMetric(
                    label: 'Spent this month',
                    value: monthSpent,
                    icon: Icons.calendar_today_outlined,
                  ),
                ),
              ],
            ),
          ],
        ),
      ],
    ),
  );
}

class _HeroMetric extends StatelessWidget {
  const _HeroMetric({
    required this.label,
    required this.value,
    required this.icon,
  });
  final String label;
  final double value;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Icon(icon, size: 12, color: AppColors.lime),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              style: const TextStyle(color: Color(0xFFB7C5B8), fontSize: 9),
            ),
          ),
        ],
      ),
      const SizedBox(height: 5),
      AnimatedMoney(
        value: value,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 16,
          fontWeight: FontWeight.w700,
          letterSpacing: -.3,
        ),
      ),
    ],
  );
}

class _QuickAction extends StatefulWidget {
  const _QuickAction({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  @override
  State<_QuickAction> createState() => _QuickActionState();
}

class _QuickActionState extends State<_QuickAction> {
  bool _hovered = false;
  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    child: AnimatedScale(
      scale: _hovered ? 1.035 : 1,
      duration: Duration(
        milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 200,
      ),
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: AppColors.line),
        ),
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 4),
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: widget.color,
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Icon(widget.icon, size: 21),
                ),
                const SizedBox(height: 9),
                Text(
                  widget.label,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _WeekSpendingCard extends StatelessWidget {
  const _WeekSpendingCard({required this.transactions, required this.now});
  final List<TransactionModel> transactions;
  final DateTime now;
  @override
  Widget build(BuildContext context) {
    final days = List.generate(
      7,
      (i) => DateTime(
        now.year,
        now.month,
        now.day,
      ).subtract(Duration(days: 6 - i)),
    );
    final values = days
        .map(
          (day) => transactions
              .where(
                (t) =>
                    t.type == 'EXPENSE' &&
                    DateUtils.isSameDay(t.occurredAt, day),
              )
              .fold<double>(0, (sum, t) => sum + t.amountMyr),
        )
        .toList();
    final maxValue = values.fold<double>(0, math.max);
    final total = values.fold<double>(0, (a, b) => a + b);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Your week, at a glance',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                const Icon(
                  Icons.bar_chart_rounded,
                  color: AppColors.green,
                  size: 22,
                ),
              ],
            ),
            const SizedBox(height: 7),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                AnimatedMoney(
                  value: total,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(width: 7),
                const Padding(
                  padding: EdgeInsets.only(bottom: 4),
                  child: Text(
                    'in the last 7 days',
                    style: TextStyle(fontSize: 10, color: AppColors.muted),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 22),
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: Duration(
                milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 950,
              ),
              curve: Curves.easeOutCubic,
              builder: (context, progress, _) => Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i < days.length; i++)
                    Expanded(
                      child: Tooltip(
                        message:
                            '${DateFormat('d MMM').format(days[i])}: ${_rmFormat.format(values[i])}',
                        child: Column(
                          children: [
                            SizedBox(
                              height: 88,
                              child: Align(
                                alignment: Alignment.bottomCenter,
                                child: Container(
                                  width: 24,
                                  height: maxValue > 0
                                      ? math.max(
                                          4,
                                          88 * values[i] / maxValue * progress,
                                        )
                                      : 4,
                                  decoration: BoxDecoration(
                                    color: i == 6
                                        ? AppColors.lime
                                        : AppColors.ink.withValues(
                                            alpha: maxValue > 0 && values[i] > 0
                                                ? .8
                                                : .12,
                                          ),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              DateFormat('E').format(days[i]).substring(0, 1),
                              style: TextStyle(
                                fontSize: 9,
                                color: i == 6 ? AppColors.ink : AppColors.muted,
                                fontWeight: i == 6
                                    ? FontWeight.w800
                                    : FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Text(
              total == 0
                  ? 'Your spending story starts with the first entry.'
                  : 'Small check-ins. Smarter everyday decisions.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _ActivityRow extends StatelessWidget {
  const _ActivityRow({
    required this.tx,
    this.source,
    this.destination,
    required this.onTap,
  });
  final TransactionModel tx;
  final String? source;
  final String? destination;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final income = tx.type == 'INCOME';
    final transfer = tx.type == 'TRANSFER';
    final color = transfer
        ? AppColors.lavender
        : income
        ? const Color(0xFFE8F2D9)
        : AppColors.peach;
    return ListTile(
      onTap: onTap,
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Icon(
          transfer
              ? Icons.swap_horiz_rounded
              : income
              ? Icons.south_west_rounded
              : Icons.north_east_rounded,
          size: 19,
          color: AppColors.ink,
        ),
      ),
      title: Text(
        tx.merchantOrCounterparty ??
            (transfer ? 'Between wallets' : tx.category ?? tx.type),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        transfer
            ? '${source ?? 'Account'} → ${destination ?? 'Account'}'
            : [
                if (tx.category != null) tx.category!,
                DateFormat('d MMM').format(tx.occurredAt),
              ].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Text(
        '${income
            ? '+'
            : transfer
            ? ''
            : '−'}${_rmFormat.format(tx.amountMyr)}',
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w800,
          color: income ? AppColors.green : AppColors.ink,
        ),
      ),
    );
  }
}

class _PendingCapturesCard extends StatelessWidget {
  const _PendingCapturesCard({required this.pending, required this.repo});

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
                    style: Theme.of(context).textTheme.titleSmall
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
        .where(
          (t) =>
              t.type == 'EXPENSE' &&
              t.occurredAt.year == now.year &&
              t.occurredAt.month == now.month,
        )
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
                TextButton(onPressed: onManage, child: const Text('Manage')),
              ],
            ),
            const SizedBox(height: 8),
            ...budgets.take(4).map((b) {
              final spent = monthExpenses
                  .where(
                    (t) =>
                        b.category == null ||
                        (t.category ?? '').toUpperCase() ==
                            b.category!.toUpperCase(),
                  )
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
            decoration: const InputDecoration(
              labelText: 'Daily Limit (RM)',
              prefixText: 'RM ',
              border: OutlineInputBorder(),
            ),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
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
              DropdownMenuItem(
                value: 'NONE',
                child: Text('Reset daily (no rollover)'),
              ),
              DropdownMenuItem(
                value: 'WEEKLY',
                child: Text('Roll into 7-day window'),
              ),
              DropdownMenuItem(
                value: 'MONTHLY',
                child: Text('Roll within calendar month'),
              ),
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
    final limit = budget?.limitMyr ?? 0;
    final effectiveLimit = limit + rolloverAmount;
    final ratio = effectiveLimit > 0 ? todaySpent / effectiveLimit : 0.0;
    final remaining = effectiveLimit - todaySpent;
    final isOver = effectiveLimit > 0 && todaySpent > effectiveLimit;
    final warning = effectiveLimit > 0 && ratio >= .8;
    final color = isOver
        ? Theme.of(context).colorScheme.error
        : warning
        ? const Color(0xFFB97832)
        : AppColors.green;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppColors.lavender,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.donut_large_rounded, size: 17),
                ),
                const SizedBox(width: 9),
                const Expanded(
                  child: Text(
                    'Daily breathing room',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
                  ),
                ),
                IconButton(
                  tooltip: budget == null ? 'Set budget' : 'Edit daily budget',
                  onPressed: onEditBudget,
                  icon: const Icon(Icons.tune_rounded, size: 18),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (budget == null) ...[
              Text(
                'A little structure.\nMore freedom.',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 9),
              const Text(
                'Choose a daily limit and know what’s left to enjoy.',
                style: TextStyle(fontSize: 11, color: AppColors.muted),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: onEditBudget,
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Set daily budget'),
              ),
            ] else ...[
              Row(
                children: [
                  SizedBox(
                    width: 90,
                    height: 90,
                    child: Semantics(
                      label:
                          '${(ratio * 100).round()} percent of daily budget used',
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: ratio.clamp(0.0, 1.0)),
                        duration: Duration(
                          milliseconds: MediaQuery.disableAnimationsOf(context)
                              ? 0
                              : 950,
                        ),
                        curve: Curves.easeOutCubic,
                        builder: (_, progress, _) => Stack(
                          alignment: Alignment.center,
                          children: [
                            SizedBox.expand(
                              child: CircularProgressIndicator(
                                value: progress,
                                strokeWidth: 8,
                                strokeCap: StrokeCap.round,
                                color: color,
                                backgroundColor: AppColors.line,
                              ),
                            ),
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '${(ratio * 100).round()}%',
                                  style: TextStyle(
                                    fontSize: 21,
                                    fontWeight: FontWeight.w800,
                                    color: color,
                                  ),
                                ),
                                const Text(
                                  'used today',
                                  style: TextStyle(
                                    fontSize: 8,
                                    color: AppColors.muted,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 20),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isOver ? 'OVER YOUR LIMIT' : 'LEFT FOR TODAY',
                          style: TextStyle(
                            fontSize: 8,
                            letterSpacing: 1.2,
                            fontWeight: FontWeight.w800,
                            color: color,
                          ),
                        ),
                        const SizedBox(height: 5),
                        AnimatedMoney(
                          value: remaining.abs(),
                          style: Theme.of(context).textTheme.headlineSmall
                              ?.copyWith(color: isOver ? color : AppColors.ink),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          '${_rmFormat.format(todaySpent)} of ${_rmFormat.format(effectiveLimit)} spent',
                          style: const TextStyle(
                            fontSize: 10,
                            color: AppColors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Icon(
                    isOver
                        ? Icons.error_outline_rounded
                        : warning
                        ? Icons.info_outline_rounded
                        : Icons.check_circle_outline_rounded,
                    size: 14,
                    color: color,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      isOver
                          ? 'Daily budget exceeded. Time for a quick check-in.'
                          : warning
                          ? 'You’ve used 80% of today’s budget. Keep an eye on it.'
                          : 'You’re within your daily budget. Nice and steady.',
                      style: TextStyle(color: color, fontSize: 9),
                    ),
                  ),
                ],
              ),
              if (rolloverAmount > 0) ...[
                const SizedBox(height: 6),
                Text(
                  'Includes ${_rmFormat.format(rolloverAmount)} carried forward.',
                  style: const TextStyle(fontSize: 9, color: AppColors.muted),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
