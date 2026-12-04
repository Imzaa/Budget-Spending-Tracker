import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../data/account.dart';
import '../data/app_data.dart';
import '../data/transaction.dart';

/// Transaction history grouped by day, live-updating from the local
/// PowerSync database (works offline; updates when sync lands).
class TransactionsScreen extends StatelessWidget {
  const TransactionsScreen({super.key, required this.data});

  final AppData data;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Transactions')),
      body: StreamBuilder<List<Transaction>>(
        stream: data.transactions.watchTransactions(),
        builder: (context, txSnapshot) {
          return StreamBuilder<List<Account>>(
            stream: data.accounts.watchAccounts(),
            builder: (context, accountSnapshot) {
              final transactions = txSnapshot.data ?? const <Transaction>[];
              final accounts = {
                for (final a in accountSnapshot.data ?? const <Account>[])
                  a.id: a,
              };
              if (transactions.isEmpty) {
                return const Center(
                  child: Text('No transactions yet.\n'
                      'Tap + to record your first one.'),
                );
              }
              return _TransactionList(
                transactions: transactions,
                accountNames: {
                  for (final entry in accounts.entries)
                    entry.key: entry.value.name,
                },
                onDelete: (tx) => _confirmDelete(context, tx),
              );
            },
          );
        },
      ),
    );
  }

  Future<void> _confirmDelete(
      BuildContext context, Transaction tx) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete transaction?'),
        content: Text(
          'RM ${tx.amount.toStringAsFixed(2)} — ${tx.merchant ?? tx.category ?? tx.type.label}. '
          'Account balances will be adjusted back.',
        ),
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
      try {
        await data.transactions.deleteTransaction(tx.id);
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('Delete failed: $e')));
        }
      }
    }
  }
}

class _TransactionList extends StatelessWidget {
  const _TransactionList({
    required this.transactions,
    required this.accountNames,
    required this.onDelete,
  });

  final List<Transaction> transactions;
  final Map<String, String> accountNames;
  final void Function(Transaction) onDelete;

  @override
  Widget build(BuildContext context) {
    // Group by local day.
    final groups = <String, List<Transaction>>{};
    for (final tx in transactions) {
      final day = DateFormat('d MMMM yyyy').format(tx.occurredAt);
      groups.putIfAbsent(day, () => []).add(tx);
    }
    return ListView(
      children: [
        for (final entry in groups.entries) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(
              entry.key,
              style: Theme.of(context)
                  .textTheme
                  .labelLarge
                  ?.copyWith(color: Theme.of(context).colorScheme.primary),
            ),
          ),
          for (final tx in entry.value)
            Dismissible(
              key: ValueKey(tx.id),
              direction: DismissDirection.endToStart,
              background: Container(
                color: Theme.of(context).colorScheme.errorContainer,
                alignment: Alignment.centerRight,
                padding: const EdgeInsets.only(right: 24),
                child: Icon(Icons.delete,
                    color: Theme.of(context).colorScheme.error),
              ),
              onDismissed: (_) => onDelete(tx),
              child: ListTile(
                leading: _iconFor(tx.type),
                title: Text(
                  tx.merchant ?? tx.category ?? tx.type.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(_subtitleFor(tx)),
                trailing: Text(
                  '${_signFor(tx.type)}RM ${tx.amount.toStringAsFixed(2)}',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: _colorFor(context, tx.type),
                      ),
                ),
              ),
            ),
        ],
      ],
    );
  }

  String _subtitleFor(Transaction tx) {
    switch (tx.type) {
      case TransactionType.expense:
        return [
          if (tx.category != null) tx.category!,
          accountNames[tx.sourceAccountId] ?? '',
        ].where((s) => s.isNotEmpty).join(' · ');
      case TransactionType.income:
        return 'Income · ${accountNames[tx.sourceAccountId] ?? ''}';
      case TransactionType.transfer:
        return '${accountNames[tx.sourceAccountId] ?? '?'} → '
            '${accountNames[tx.destinationAccountId] ?? '?'}';
    }
  }

  String _signFor(TransactionType type) => switch (type) {
        TransactionType.expense => '-',
        TransactionType.income => '+',
        // Transfers move money, not spend — shown without a sign.
        TransactionType.transfer => '',
      };

  Color? _colorFor(BuildContext context, TransactionType type) => switch (type) {
        TransactionType.expense => Theme.of(context).colorScheme.error,
        TransactionType.income => Theme.of(context).colorScheme.primary,
        TransactionType.transfer => Theme.of(context).colorScheme.outline,
      };

  Widget _iconFor(TransactionType type) => switch (type) {
        TransactionType.expense => const Icon(Icons.shopping_bag_outlined),
        TransactionType.income => const Icon(Icons.trending_up),
        TransactionType.transfer => const Icon(Icons.swap_horiz),
      };
}
