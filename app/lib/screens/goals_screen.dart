import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../data/budget_repository.dart';
import '../data/db_scope.dart';
import '../data/models.dart';
import '../services/android_ime_guard.dart';
import '../services/notification_alert_service.dart';

final _rmFormat = NumberFormat.currency(locale: 'ms_MY', symbol: 'RM ');

class GoalsScreen extends StatelessWidget {
  const GoalsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = DatabaseScope.maybeOf(context);
    if (repo == null) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Goals & Category Budgets'),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Savings Goals', icon: Icon(Icons.flag_outlined)),
              Tab(text: 'Category Budgets', icon: Icon(Icons.pie_chart_outline)),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _SavingsGoalsTab(repo: repo),
            _CategoryBudgetsTab(repo: repo),
          ],
        ),
      ),
    );
  }
}

class _SavingsGoalsTab extends StatelessWidget {
  const _SavingsGoalsTab({required this.repo});

  final BudgetRepository repo;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: StreamBuilder<List<AccountModel>>(
        stream: repo.watchAccounts(),
        builder: (context, accSnap) {
          final accounts = accSnap.data ?? const <AccountModel>[];
          final accMap = {for (final a in accounts) a.id: a};
          return StreamBuilder<List<SavingsGoalModel>>(
            stream: repo.watchSavingsGoals(),
            builder: (context, goalSnap) {
              final goals = goalSnap.data ?? const <SavingsGoalModel>[];
              if (goals.isEmpty) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.flag_outlined, size: 52),
                        const SizedBox(height: 12),
                        Text(
                          'No savings goals yet',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Create a target (Emergency Fund, Travel, Gadget) and optionally link a savings account so transfers automatically count toward it.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: () => showDialog<void>(
                            context: context,
                            builder: (_) =>
                                _GoalDialog(repo: repo, accounts: accounts),
                          ),
                          icon: const Icon(Icons.add),
                          label: const Text('Create Savings Goal'),
                        ),
                      ],
                    ),
                  ),
                );
              }

              return ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
                itemCount: goals.length + 1,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton.tonalIcon(
                        onPressed: () => showDialog<void>(
                          context: context,
                          builder: (_) =>
                              _GoalDialog(repo: repo, accounts: accounts),
                        ),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('New Goal'),
                      ),
                    );
                  }
                  final goal = goals[index - 1];
                  final linked = accMap[goal.linkedAccountId];
                  final daily = goal.requiredDailyMyr;
                  final monthly = goal.requiredMonthlyMyr;
                  final pct = (goal.progress * 100).round();

                  return Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  goal.name,
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium
                                      ?.copyWith(fontWeight: FontWeight.bold),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Edit',
                                icon: const Icon(Icons.edit_outlined, size: 20),
                                onPressed: () => showDialog<void>(
                                  context: context,
                                  builder: (_) => _GoalDialog(
                                    repo: repo,
                                    accounts: accounts,
                                    existing: goal,
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Delete',
                                icon: const Icon(Icons.delete_outline, size: 20),
                                onPressed: () =>
                                    repo.softDeleteSavingsGoal(goal.id),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                '${_rmFormat.format(goal.currentAmountMyr)} / ${_rmFormat.format(goal.targetAmountMyr)}',
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                              Text(
                                '$pct%',
                                style: Theme.of(context)
                                    .textTheme
                                    .titleSmall
                                    ?.copyWith(fontWeight: FontWeight.bold),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          LinearProgressIndicator(
                            value: goal.progress,
                            minHeight: 8,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              if (pct >= 100)
                                Chip(
                                  avatar: const Icon(Icons.emoji_events, size: 16),
                                  label: const Text('Goal reached!'),
                                  backgroundColor:
                                      Colors.green.withValues(alpha: 0.15),
                                  side: BorderSide.none,
                                  visualDensity: VisualDensity.compact,
                                )
                              else if (pct >= 50)
                                Chip(
                                  label: Text(
                                    pct >= 75 ? '75%+ milestone' : '50%+ milestone',
                                  ),
                                  visualDensity: VisualDensity.compact,
                                ),
                              if (goal.targetDate != null)
                                Chip(
                                  avatar: const Icon(Icons.event, size: 16),
                                  label: Text(
                                    'Target: ${DateFormat('d MMM yyyy').format(goal.targetDate!)}',
                                  ),
                                  visualDensity: VisualDensity.compact,
                                ),
                              if (daily != null)
                                Chip(
                                  label: Text(
                                    'Need ${_rmFormat.format(daily)}/day (${_rmFormat.format(monthly!)}/mo)',
                                  ),
                                  visualDensity: VisualDensity.compact,
                                ),
                              if (linked != null)
                                Chip(
                                  avatar: const Icon(Icons.link, size: 16),
                                  label: Text('Linked: ${linked.name}'),
                                  visualDensity: VisualDensity.compact,
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerRight,
                            child: FilledButton.tonalIcon(
                              onPressed: () => showDialog<void>(
                                context: context,
                                builder: (_) =>
                                    _ContributeDialog(repo: repo, goal: goal),
                              ),
                              icon: const Icon(Icons.add, size: 18),
                              label: const Text('Add Savings'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          );
        },
      ),
    );
  }
}

class _CategoryBudgetsTab extends StatelessWidget {
  const _CategoryBudgetsTab({required this.repo});

  final BudgetRepository repo;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return StreamBuilder<List<BudgetModel>>(
      stream: repo.watchMonthlyBudgets(),
      builder: (context, budgetSnap) {
        final budgets = budgetSnap.data ?? const <BudgetModel>[];
        return StreamBuilder<List<TransactionModel>>(
          stream: repo.watchTransactions(limit: 300),
          builder: (context, txSnap) {
            final monthExpenses = (txSnap.data ?? const <TransactionModel>[])
                .where((t) =>
                    t.type == 'EXPENSE' &&
                    t.occurredAt.year == now.year &&
                    t.occurredAt.month == now.month)
                .toList();

            if (budgets.isEmpty) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.pie_chart_outline, size: 52),
                      const SizedBox(height: 12),
                      Text(
                        'No monthly category budgets',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Cap monthly spending per category (Food, Transport, Bills, Shopping) and get alerts at 80% & 100%.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: () => showDialog<void>(
                          context: context,
                          builder: (_) => _CategoryBudgetDialog(repo: repo),
                        ),
                        icon: const Icon(Icons.add),
                        label: const Text('Add Category Budget'),
                      ),
                    ],
                  ),
                ),
              );
            }

            return ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
              itemCount: budgets.length + 1,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.tonalIcon(
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) => _CategoryBudgetDialog(repo: repo),
                      ),
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('New Category Budget'),
                    ),
                  );
                }
                final b = budgets[index - 1];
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

                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                b.category ?? 'Overall Monthly Budget',
                                style: Theme.of(context)
                                    .textTheme
                                    .titleMedium
                                    ?.copyWith(fontWeight: FontWeight.bold),
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.edit_outlined, size: 20),
                              onPressed: () => showDialog<void>(
                                context: context,
                                builder: (_) => _CategoryBudgetDialog(
                                  repo: repo,
                                  existing: b,
                                ),
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline, size: 20),
                              onPressed: () => repo.softDeleteBudget(b.id),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              '${_rmFormat.format(spent)} / ${_rmFormat.format(b.limitMyr)}',
                            ),
                            Text(
                              '${(ratio * 100).round()}%',
                              style: TextStyle(
                                color: color,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        LinearProgressIndicator(
                          value: ratio.clamp(0.0, 1.0),
                          color: color,
                          minHeight: 8,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}

class _ContributeDialog extends StatefulWidget {
  const _ContributeDialog({required this.repo, required this.goal});

  final BudgetRepository repo;
  final SavingsGoalModel goal;

  @override
  State<_ContributeDialog> createState() => _ContributeDialogState();
}

class _ContributeDialogState extends State<_ContributeDialog> {
  final _ctrl = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final amt = double.tryParse(_ctrl.text.trim());
    if (amt == null || amt <= 0) return;
    setState(() => _saving = true);
    try {
      await widget.repo.addSavingsContribution(widget.goal.id, amt);
      final updated = SavingsGoalModel(
        id: widget.goal.id,
        userId: widget.goal.userId,
        name: widget.goal.name,
        targetAmountMyr: widget.goal.targetAmountMyr,
        currentAmountMyr: widget.goal.currentAmountMyr + amt,
        targetDate: widget.goal.targetDate,
        linkedAccountId: widget.goal.linkedAccountId,
      );
      unawaited(NotificationAlertService.checkGoalMilestone(updated));
      if (mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Add to ${widget.goal.name}'),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
        enableInlinePrediction: false,
        smartDashesType: SmartDashesType.disabled,
        smartQuotesType: SmartQuotesType.disabled,
        inputFormatters: [
          AntiResurrectionInputFormatter.forController(_ctrl),
        ],
        decoration: const InputDecoration(
          labelText: 'Amount (RM)',
          prefixText: 'RM ',
          border: OutlineInputBorder(),
        ),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Adding...' : 'Add'),
        ),
      ],
    );
  }
}

class _GoalDialog extends StatefulWidget {
  const _GoalDialog({
    required this.repo,
    required this.accounts,
    this.existing,
  });

  final BudgetRepository repo;
  final List<AccountModel> accounts;
  final SavingsGoalModel? existing;

  @override
  State<_GoalDialog> createState() => _GoalDialogState();
}

class _GoalDialogState extends State<_GoalDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _targetCtrl;
  late final TextEditingController _currentCtrl;
  DateTime? _targetDate;
  String? _linkedAccountId;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _targetCtrl = TextEditingController(
      text: e != null ? e.targetAmountMyr.toStringAsFixed(2) : '',
    );
    _currentCtrl = TextEditingController(
      text: e != null ? e.currentAmountMyr.toStringAsFixed(2) : '0.00',
    );
    _targetDate = e?.targetDate;
    _linkedAccountId =
        widget.accounts.any((a) => a.id == e?.linkedAccountId)
            ? e?.linkedAccountId
            : null;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _targetCtrl.dispose();
    _currentCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    final target = double.tryParse(_targetCtrl.text.trim());
    final current = double.tryParse(_currentCtrl.text.trim()) ?? 0.0;
    if (name.isEmpty || target == null || target <= 0) return;

    setState(() => _saving = true);
    try {
      await widget.repo.upsertSavingsGoal(
        id: widget.existing?.id,
        name: name,
        targetAmountMyr: target,
        currentAmountMyr: current,
        targetDate: _targetDate,
        linkedAccountId: _linkedAccountId,
      );
      if (mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null ? 'New Savings Goal' : 'Edit Goal'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _nameCtrl,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              enableInlinePrediction: false,
              smartDashesType: SmartDashesType.disabled,
              smartQuotesType: SmartQuotesType.disabled,
              inputFormatters: [
                AntiResurrectionInputFormatter.forController(_nameCtrl),
              ],
              decoration: const InputDecoration(
                labelText: 'Goal Name *',
                hintText: 'e.g. Emergency Fund, Japan Trip',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _targetCtrl,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              enableInlinePrediction: false,
              smartDashesType: SmartDashesType.disabled,
              smartQuotesType: SmartQuotesType.disabled,
              inputFormatters: [
                AntiResurrectionInputFormatter.forController(_targetCtrl),
              ],
              decoration: const InputDecoration(
                labelText: 'Target Amount (RM) *',
                prefixText: 'RM ',
                border: OutlineInputBorder(),
              ),
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _currentCtrl,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              enableInlinePrediction: false,
              smartDashesType: SmartDashesType.disabled,
              smartQuotesType: SmartQuotesType.disabled,
              inputFormatters: [
                AntiResurrectionInputFormatter.forController(_currentCtrl),
              ],
              decoration: const InputDecoration(
                labelText: 'Saved So Far (RM)',
                prefixText: 'RM ',
                border: OutlineInputBorder(),
              ),
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
            ),
            const SizedBox(height: 12),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event),
              title: const Text('Target Date (optional)'),
              subtitle: Text(
                _targetDate == null
                    ? 'No deadline'
                    : DateFormat('d MMM yyyy').format(_targetDate!),
              ),
              trailing: TextButton(
                onPressed: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: _targetDate ??
                        DateTime.now().add(const Duration(days: 90)),
                    firstDate: DateTime.now(),
                    lastDate: DateTime(2040),
                  );
                  if (picked != null && mounted) {
                    setState(() => _targetDate = picked);
                  }
                },
                child: const Text('Pick'),
              ),
            ),
            if (widget.accounts.isNotEmpty) ...[
              const SizedBox(height: 8),
              DropdownButtonFormField<String?>(
                key: ValueKey('goal_acc_$_linkedAccountId'),
                initialValue: _linkedAccountId,
                decoration: const InputDecoration(
                  labelText: 'Link Savings Account (optional)',
                  helperText:
                      'Transfers into this account auto-update this goal',
                  border: OutlineInputBorder(),
                ),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('None'),
                  ),
                  ...widget.accounts.map(
                    (a) => DropdownMenuItem<String?>(
                      value: a.id,
                      child: Text(a.name),
                    ),
                  ),
                ],
                onChanged: (v) => setState(() => _linkedAccountId = v),
              ),
            ],
          ],
        ),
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

class _CategoryBudgetDialog extends StatefulWidget {
  const _CategoryBudgetDialog({required this.repo, this.existing});

  final BudgetRepository repo;
  final BudgetModel? existing;

  @override
  State<_CategoryBudgetDialog> createState() => _CategoryBudgetDialogState();
}

class _CategoryBudgetDialogState extends State<_CategoryBudgetDialog> {
  late final TextEditingController _limitCtrl;
  String? _category;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _limitCtrl = TextEditingController(
      text: e != null ? e.limitMyr.toStringAsFixed(2) : '500.00',
    );
    _category = e?.category ?? 'FOOD';
  }

  @override
  void dispose() {
    _limitCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final limit = double.tryParse(_limitCtrl.text.trim());
    if (limit == null || limit <= 0) return;
    setState(() => _saving = true);
    try {
      await widget.repo.upsertMonthlyBudget(
        existingId: widget.existing?.id,
        category: _category,
        limitMyr: limit,
      );
      if (mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.existing == null
            ? 'New Monthly Category Budget'
            : 'Edit Category Budget',
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<String?>(
            key: ValueKey('mb_cat_$_category'),
            initialValue: _category,
            decoration: const InputDecoration(
              labelText: 'Category',
              border: OutlineInputBorder(),
            ),
            items: [
              const DropdownMenuItem<String?>(
                value: null,
                child: Text('Overall Monthly (All Categories)'),
              ),
              ...kTransactionCategories
                  .where((c) => c != 'TRANSFER' && c != 'SALARY')
                  .map(
                    (c) => DropdownMenuItem<String?>(
                      value: c,
                      child: Text(c),
                    ),
                  ),
            ],
            onChanged: (v) => setState(() => _category = v),
          ),
          const SizedBox(height: 12),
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
              labelText: 'Monthly Limit (RM)',
              prefixText: 'RM ',
              border: OutlineInputBorder(),
            ),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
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
