import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db_scope.dart';
import '../data/models.dart';
import 'transaction_form_screen.dart';

final _rmFormat = NumberFormat.currency(locale: 'ms_MY', symbol: 'RM ');

class TransactionsScreen extends StatefulWidget {
  const TransactionsScreen({super.key});

  @override
  State<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends State<TransactionsScreen> {
  String _filter = 'ALL';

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
        title: const Text('Transactions'),
        actions: [
          IconButton(
            tooltip: 'Add transaction',
            icon: const Icon(Icons.add),
            onPressed: () => openTransactionForm(context, repo: repo),
          ),
        ],
      ),
      body: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: ['ALL', 'EXPENSE', 'INCOME', 'TRANSFER'].map((f) {
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(f[0] + f.substring(1).toLowerCase()),
                    selected: _filter == f,
                    onSelected: (_) => setState(() => _filter = f),
                  ),
                );
              }).toList(),
            ),
          ),
          Expanded(
            child: StreamBuilder<List<AccountModel>>(
              stream: repo.watchAccounts(),
              builder: (context, accSnap) {
                final accountMap = {
                  for (final a in accSnap.data ?? const <AccountModel>[]) a.id: a
                };
                return StreamBuilder<List<TransactionModel>>(
                  stream: repo.watchTransactions(limit: 300),
                  builder: (context, txSnap) {
                    final all = txSnap.data ?? const <TransactionModel>[];
                    final items = _filter == 'ALL'
                        ? all
                        : all.where((t) => t.type == _filter).toList();

                    if (items.isEmpty) {
                      return Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.receipt_long_outlined, size: 48),
                            const SizedBox(height: 12),
                            Text(
                              _filter == 'ALL'
                                  ? 'No transactions yet'
                                  : 'No ${_filter.toLowerCase()} transactions',
                            ),
                            const SizedBox(height: 12),
                            FilledButton.tonalIcon(
                              onPressed: () =>
                                  openTransactionForm(context, repo: repo),
                              icon: const Icon(Icons.add),
                              label: const Text('Add manually'),
                            ),
                          ],
                        ),
                      );
                    }

                    return ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                      itemCount: items.length,
                      itemBuilder: (context, index) {
                        final tx = items[index];
                        final src = accountMap[tx.sourceAccountId]?.name;
                        final dst = accountMap[tx.destinationAccountId]?.name;
                        final details = tx.type == 'TRANSFER'
                            ? '${src ?? 'Account'} → ${dst ?? 'Account'}'
                            : [
                                ?tx.category,
                                ?src,
                                tx.sourceChannel,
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
                                      ? 'Owner Transfer'
                                      : tx.category ?? tx.type),
                            ),
                            subtitle: Text(
                              '$details\n${DateFormat('d MMM yyyy, HH:mm').format(tx.occurredAt)}',
                            ),
                            isThreeLine: true,
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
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
                                        fontWeight: FontWeight.bold,
                                      ),
                                ),
                                IconButton(
                                  tooltip: 'Delete',
                                  icon: const Icon(Icons.delete_outline, size: 20),
                                  onPressed: () async {
                                    final ok = await showDialog<bool>(
                                      context: context,
                                      builder: (ctx) => AlertDialog(
                                        title: const Text('Delete transaction?'),
                                        content: const Text(
                                          'Account balances will be adjusted automatically.',
                                        ),
                                        actions: [
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.of(ctx).pop(false),
                                            child: const Text('Cancel'),
                                          ),
                                          FilledButton(
                                            onPressed: () =>
                                                Navigator.of(ctx).pop(true),
                                            child: const Text('Delete'),
                                          ),
                                        ],
                                      ),
                                    );
                                    if (ok == true) {
                                      await repo.softDeleteTransaction(tx);
                                    }
                                  },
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
          ),
        ],
      ),
    );
  }
}
