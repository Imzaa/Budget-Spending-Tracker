import 'package:material_ui/material_ui.dart';

import '../data/app_data.dart';
import '../data/budget.dart';

/// Safe-to-Spend Today: daily budget limit minus today's spending.
/// Shows a progress ring and 80%/100% state colors; tapping opens the
/// daily-budget setup dialog.
class SafeToSpendCard extends StatelessWidget {
  const SafeToSpendCard({super.key, required this.data});

  final AppData data;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Budget?>(
      stream: data.budgets.watchDailyBudget(),
      builder: (context, budgetSnapshot) {
        final budget = budgetSnapshot.data;
        return StreamBuilder<double>(
          stream: data.budgets.watchSpentToday(),
          builder: (context, spentSnapshot) {
            final spent = spentSnapshot.data ?? 0;
            if (budget == null) {
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Safe to spend today',
                          style: Theme.of(context).textTheme.labelMedium),
                      const SizedBox(height: 8),
                      Text('Set a daily budget to track your spending.',
                          style: Theme.of(context).textTheme.bodyMedium),
                      const SizedBox(height: 12),
                      FilledButton.tonal(
                        onPressed: () => _editBudget(context, null),
                        child: const Text('Set daily budget'),
                      ),
                    ],
                  ),
                ),
              );
            }
            final remaining = budget.limitMyr - spent;
            final usedFraction = budget.limitMyr <= 0
                ? 1.0
                : (spent / budget.limitMyr).clamp(0.0, 1.0);
            return Card(
              child: InkWell(
                onTap: () => _editBudget(context, budget),
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Safe to spend today',
                                style:
                                    Theme.of(context).textTheme.labelMedium),
                            const SizedBox(height: 4),
                            Text(
                              'RM ${remaining.toStringAsFixed(2)}',
                              style: Theme.of(context)
                                  .textTheme
                                  .headlineMedium
                                  ?.copyWith(
                                    color: _remainingColor(
                                        context, usedFraction, remaining),
                                  ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'of RM ${budget.limitMyr.toStringAsFixed(2)} · '
                              'spent RM ${spent.toStringAsFixed(2)}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 64,
                        height: 64,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            CircularProgressIndicator(
                              value: usedFraction,
                              strokeWidth: 6,
                              color: _progressColor(context, usedFraction),
                              backgroundColor: Theme.of(context)
                                  .colorScheme
                                  .surfaceContainerHighest,
                            ),
                            Center(
                              child: Text(
                                '${(usedFraction * 100).round()}%',
                                style:
                                    Theme.of(context).textTheme.labelMedium,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Color _progressColor(BuildContext context, double fraction) {
    if (fraction >= 1.0) return Theme.of(context).colorScheme.error;
    if (fraction >= 0.8) return Colors.orange;
    return Theme.of(context).colorScheme.primary;
  }

  Color? _remainingColor(
      BuildContext context, double fraction, double remaining) {
    if (remaining < 0) return Theme.of(context).colorScheme.error;
    if (fraction >= 0.8) return Colors.orange;
    return null;
  }

  Future<void> _editBudget(BuildContext context, Budget? existing) {
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => _DailyBudgetDialog(
        data: data,
        existing: existing,
      ),
    );
  }
}

class _DailyBudgetDialog extends StatefulWidget {
  const _DailyBudgetDialog({required this.data, this.existing});

  final AppData data;
  final Budget? existing;

  @override
  State<_DailyBudgetDialog> createState() => _DailyBudgetDialogState();
}

class _DailyBudgetDialogState extends State<_DailyBudgetDialog> {
  late final TextEditingController _limitController = TextEditingController(
    text: widget.existing == null
        ? ''
        : widget.existing!.limitMyr.toStringAsFixed(2),
  );
  late bool _rollover = widget.existing?.rolloverEnabled ?? false;
  bool _busy = false;

  @override
  void dispose() {
    _limitController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final limit = double.tryParse(_limitController.text.trim());
    if (limit == null || limit <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a limit greater than zero')),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.data.budgets.saveDailyBudget(limit, rollover: _rollover);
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

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Daily budget'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _limitController,
            decoration: const InputDecoration(
              labelText: 'Daily limit (RM)',
              border: OutlineInputBorder(),
              prefixText: 'RM ',
            ),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
          ),
          const SizedBox(height: 12),
          SwitchListTile(
            title: const Text('Rollover unused budget'),
            subtitle: const Text('Unspent budget carries to tomorrow '
                '(full rules land with Phase 2)'),
            value: _rollover,
            onChanged: (v) => setState(() => _rollover = v),
          ),
        ],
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
}
