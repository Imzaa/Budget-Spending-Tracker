import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../data/account.dart';
import '../data/app_data.dart';
import '../data/savings_goal.dart';

/// Savings goals with live progress bars; add/edit via dialog with
/// optional target date and linked account.
class GoalsScreen extends StatelessWidget {
  const GoalsScreen({super.key, required this.data});

  final AppData data;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Savings Goals')),
      body: StreamBuilder<List<SavingsGoal>>(
        stream: data.goals.watchGoals(),
        builder: (context, goalSnapshot) {
          return StreamBuilder<List<Account>>(
            stream: data.accounts.watchAccounts(),
            builder: (context, accountSnapshot) {
              final goals = goalSnapshot.data ?? const <SavingsGoal>[];
              final accounts = accountSnapshot.data ?? const <Account>[];
              if (goals.isEmpty) {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('No goals yet — Emergency Fund, Japan Trip…'),
                      const SizedBox(height: 12),
                      FilledButton.tonal(
                        onPressed: () => _editGoal(context, null, accounts),
                        child: const Text('Create a goal'),
                      ),
                    ],
                  ),
                );
              }
              final accountNames = {
                for (final a in accounts) a.id: a.name,
              };
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  for (final goal in goals)
                    _GoalCard(
                      goal: goal,
                      linkedAccountName:
                          accountNames[goal.linkedAccountId],
                      onEdit: () => _editGoal(context, goal, accounts),
                      onDelete: () => _confirmDelete(context, goal),
                    ),
                ],
              );
            },
          );
        },
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () async {
          final accounts =
              await data.accounts.watchAccounts().first;
          if (context.mounted) _editGoal(context, null, accounts);
        },
        child: const Icon(Icons.add),
      ),
    );
  }

  Future<void> _editGoal(
      BuildContext context, SavingsGoal? existing, List<Account> accounts) {
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => _GoalDialog(
        data: data,
        existing: existing,
        accounts: accounts,
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, SavingsGoal goal) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete "${goal.name}"?'),
        content: const Text('The goal and its progress are removed. '
            'Transactions are not affected.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await data.goals.deleteGoal(goal.id);
    }
  }
}

class _GoalCard extends StatelessWidget {
  const _GoalCard({
    required this.goal,
    required this.linkedAccountName,
    required this.onEdit,
    required this.onDelete,
  });

  final SavingsGoal goal;
  final String? linkedAccountName;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final requiredPerDay = _requiredDailyContribution();
    return Card(
      child: InkWell(
        onTap: onEdit,
        borderRadius: BorderRadius.circular(12),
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
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  PopupMenuButton<String>(
                    onSelected: (v) {
                      if (v == 'delete') onDelete();
                    },
                    itemBuilder: (context) => const [
                      PopupMenuItem(
                        value: 'delete',
                        child: Text('Delete'),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: goal.progress,
                minHeight: 8,
                borderRadius: BorderRadius.circular(4),
              ),
              const SizedBox(height: 8),
              Text(
                'RM ${goal.currentAmountMyr.toStringAsFixed(2)} of '
                'RM ${goal.targetAmountMyr.toStringAsFixed(2)} '
                '(${(goal.progress * 100).round()}%)',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              if (goal.targetDate != null) ...[
                const SizedBox(height: 4),
                Text(
                  'Target: ${DateFormat('d MMM yyyy').format(goal.targetDate!)}'
                  '${requiredPerDay != null ? ' · need RM ${requiredPerDay.toStringAsFixed(2)}/day' : ''}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              if (linkedAccountName != null) ...[
                const SizedBox(height: 4),
                Text(
                  'Linked to $linkedAccountName',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.primary,
                      ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  double? _requiredDailyContribution() {
    final target = goal.targetDate;
    if (target == null) return null;
    final daysLeft = target.difference(DateTime.now()).inDays;
    if (daysLeft <= 0) return null;
    final remaining = goal.targetAmountMyr - goal.currentAmountMyr;
    if (remaining <= 0) return 0;
    return remaining / daysLeft;
  }
}

class _GoalDialog extends StatefulWidget {
  const _GoalDialog({
    required this.data,
    required this.accounts,
    this.existing,
  });

  final AppData data;
  final List<Account> accounts;
  final SavingsGoal? existing;

  @override
  State<_GoalDialog> createState() => _GoalDialogState();
}

class _GoalDialogState extends State<_GoalDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _targetController;
  late final TextEditingController _currentController;
  late DateTime? _targetDate;
  late String? _linkedAccountId;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _nameController = TextEditingController(text: existing?.name);
    _targetController = TextEditingController(
      text: existing == null ? '' : existing.targetAmountMyr.toStringAsFixed(2),
    );
    _currentController = TextEditingController(
      text: existing == null
          ? ''
          : existing.currentAmountMyr.toStringAsFixed(2),
    );
    _targetDate = existing?.targetDate;
    _linkedAccountId = existing?.linkedAccountId;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _targetController.dispose();
    _currentController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null ? 'New goal' : 'Edit goal'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: 'Name (e.g. Japan Trip)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _targetController,
              decoration: const InputDecoration(
                labelText: 'Target amount (RM)',
                border: OutlineInputBorder(),
                prefixText: 'RM ',
              ),
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _currentController,
              decoration: const InputDecoration(
                labelText: 'Already saved (RM)',
                border: OutlineInputBorder(),
                prefixText: 'RM ',
              ),
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
            ),
            const SizedBox(height: 12),
            InkWell(
              onTap: () async {
                final date = await showDatePicker(
                  context: context,
                  initialDate: _targetDate ?? DateTime.now().add(const Duration(days: 90)),
                  firstDate: DateTime.now(),
                  lastDate: DateTime.now().add(const Duration(days: 365 * 10)),
                );
                if (date != null) setState(() => _targetDate = date);
              },
              child: InputDecorator(
                decoration: const InputDecoration(
                  labelText: 'Target date (optional)',
                  border: OutlineInputBorder(),
                ),
                child: Text(_targetDate == null
                    ? 'No deadline'
                    : DateFormat('d MMM yyyy').format(_targetDate!)),
              ),
            ),
            if (widget.accounts.isNotEmpty) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _linkedAccountId,
                decoration: const InputDecoration(
                  labelText: 'Link to account (optional)',
                  border: OutlineInputBorder(),
                ),
                items: [
                  const DropdownMenuItem(
                    value: null,
                    child: Text('None'),
                  ),
                  for (final account in widget.accounts)
                    DropdownMenuItem(
                      value: account.id,
                      child: Text(account.name),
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
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: _busy
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Save'),
        ),
      ],
    );
  }

  Future<void> _save() async {
    final name = _nameController.text.trim();
    final target = double.tryParse(_targetController.text.trim());
    if (name.isEmpty || target == null || target <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a name and a target amount')),
      );
      return;
    }
    final current = double.tryParse(_currentController.text.trim()) ?? 0.0;
    setState(() => _busy = true);
    try {
      await widget.data.goals.upsertGoal(SavingsGoal(
        id: widget.existing?.id ?? newGoalId(),
        name: name,
        targetAmountMyr: target,
        currentAmountMyr: current,
        targetDate: _targetDate,
        linkedAccountId: _linkedAccountId,
      ));
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Save failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
