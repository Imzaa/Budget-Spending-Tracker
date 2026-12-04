import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../data/budget_repository.dart';
import '../data/db_scope.dart';
import '../data/models.dart';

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

    return Scaffold(
      appBar: AppBar(
        title: const Text('Savings Goals'),
        actions: [
          IconButton(
            tooltip: 'New goal',
            icon: const Icon(Icons.add),
            onPressed: () => _showGoalDialog(context, repo: repo),
          ),
        ],
      ),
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
                          onPressed: () => _showGoalDialog(context, repo: repo),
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
                itemCount: goals.length,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (context, index) {
                  final goal = goals[index];
                  final linked = accMap[goal.linkedAccountId];
                  final daily = goal.requiredDailyMyr;
                  final monthly = goal.requiredMonthlyMyr;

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
                                onPressed: () => _showGoalDialog(
                                  context,
                                  repo: repo,
                                  existing: goal,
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
                                '${(goal.progress * 100).round()}%',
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
                              onPressed: () =>
                                  _showContributeDialog(context, repo, goal),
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

  Future<void> _showContributeDialog(
    BuildContext context,
    BudgetRepository repo,
    SavingsGoalModel goal,
  ) async {
    final ctrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Add to ${goal.name}'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Amount (RM)',
            prefixText: 'RM ',
            border: OutlineInputBorder(),
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final amt = double.tryParse(ctrl.text.trim());
              if (amt == null || amt <= 0) return;
              await repo.addSavingsContribution(goal.id, amt);
              if (ctx.mounted) Navigator.of(ctx).pop();
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
    ctrl.dispose();
  }

  Future<void> _showGoalDialog(
    BuildContext context, {
    required BudgetRepository repo,
    SavingsGoalModel? existing,
  }) async {
    final accounts = await repo.getAccounts();
    if (!context.mounted) return;

    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final targetCtrl = TextEditingController(
      text: existing != null ? existing.targetAmountMyr.toStringAsFixed(2) : '',
    );
    final currentCtrl = TextEditingController(
      text: existing != null
          ? existing.currentAmountMyr.toStringAsFixed(2)
          : '0.00',
    );
    DateTime? targetDate = existing?.targetDate;
    String? linkedAccountId = existing?.linkedAccountId;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(existing == null ? 'New Savings Goal' : 'Edit Goal'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Goal Name *',
                    hintText: 'e.g. Emergency Fund, Japan Trip',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: targetCtrl,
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
                  controller: currentCtrl,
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
                    targetDate == null
                        ? 'No deadline'
                        : DateFormat('d MMM yyyy').format(targetDate!),
                  ),
                  trailing: TextButton(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: ctx,
                        initialDate: targetDate ??
                            DateTime.now().add(const Duration(days: 90)),
                        firstDate: DateTime.now(),
                        lastDate: DateTime(2040),
                      );
                      if (picked != null) {
                        setLocal(() => targetDate = picked);
                      }
                    },
                    child: const Text('Pick'),
                  ),
                ),
                if (accounts.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String?>(
                    initialValue: linkedAccountId,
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
                      ...accounts.map(
                        (a) => DropdownMenuItem<String?>(
                          value: a.id,
                          child: Text(a.name),
                        ),
                      ),
                    ],
                    onChanged: (v) => setLocal(() => linkedAccountId = v),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final name = nameCtrl.text.trim();
                final target = double.tryParse(targetCtrl.text.trim());
                final current = double.tryParse(currentCtrl.text.trim()) ?? 0.0;
                if (name.isEmpty || target == null || target <= 0) return;
                await repo.upsertSavingsGoal(
                  id: existing?.id,
                  name: name,
                  targetAmountMyr: target,
                  currentAmountMyr: current,
                  targetDate: targetDate,
                  linkedAccountId: linkedAccountId,
                );
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    nameCtrl.dispose();
    targetCtrl.dispose();
    currentCtrl.dispose();
  }
}
