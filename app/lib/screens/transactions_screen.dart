import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db_scope.dart';
import '../data/models.dart';
import '../design/app_theme.dart';
import '../widgets/design_components.dart';
import '../services/transfer_matcher.dart';
import 'transaction_form_screen.dart';

final _rmFormat = NumberFormat.currency(locale: 'ms_MY', symbol: 'RM ');

class TransactionsScreen extends StatefulWidget {
  const TransactionsScreen({super.key});

  @override
  State<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends State<TransactionsScreen> {
  final _searchCtrl = TextEditingController();
  String _filter = 'ALL';
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final repo = DatabaseScope.maybeOf(context);
    if (repo == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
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
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 0, 24, 16),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Your money trail, all in one place.',
                style: TextStyle(color: AppColors.muted, fontSize: 12),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: TextField(
              controller: _searchCtrl,
              decoration: InputDecoration(
                hintText: 'Search merchant, category, ref...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _query.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchCtrl.value = TextEditingValue.empty;
                          setState(() => _query = '');
                        },
                      )
                    : null,
                isDense: true,
              ),
              onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Row(
              children: ['ALL', 'EXPENSE', 'INCOME', 'TRANSFER', 'PENDING'].map(
                (f) {
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(f[0] + f.substring(1).toLowerCase()),
                      selected: _filter == f,
                      onSelected: (_) => setState(() => _filter = f),
                    ),
                  );
                },
              ).toList(),
            ),
          ),
          Expanded(
            child: StreamBuilder<List<AccountModel>>(
              stream: repo.watchAccounts(),
              builder: (context, accSnap) {
                final accounts = accSnap.data ?? const <AccountModel>[];
                final accountMap = {for (final a in accounts) a.id: a};
                return StreamBuilder<List<TransactionModel>>(
                  stream: repo.watchTransactions(limit: 300),
                  builder: (context, txSnap) {
                    final all = txSnap.data ?? const <TransactionModel>[];
                    final transferPairs = TransferMatcher.findUnlinkedPairs(
                      all,
                      accounts,
                    );

                    final filteredByType = _filter == 'ALL'
                        ? all
                        : _filter == 'PENDING'
                        ? all.where((t) => t.isPendingReview).toList()
                        : all.where((t) => t.type == _filter).toList();

                    final items = _query.isEmpty
                        ? filteredByType
                        : filteredByType.where((t) {
                            final text = [
                              t.merchantOrCounterparty ?? '',
                              t.category ?? '',
                              t.referenceId ?? '',
                              t.paymentMethod ?? '',
                            ].join(' ').toLowerCase();
                            return text.contains(_query);
                          }).toList();

                    if (items.isEmpty && transferPairs.isEmpty) {
                      return Center(
                        child: SingleChildScrollView(
                          child: FriendlyEmptyState(
                            icon: Icons.swap_vert_rounded,
                            title: _query.isNotEmpty
                                ? 'Nothing matches just yet'
                                : 'Make your first money move',
                            message: _query.isNotEmpty
                                ? 'Try a different merchant, category or reference.'
                                : 'A coffee, a payday, a little transfer. Give every ringgit a place in your story.',
                            action: FilledButton.icon(
                              onPressed: () =>
                                  openTransactionForm(context, repo: repo),
                              icon: const Icon(Icons.add, size: 18),
                              label: const Text('Add manually'),
                            ),
                          ),
                        ),
                      );
                    }

                    return ListView(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                      children: [
                        if (transferPairs.isNotEmpty) ...[
                          Card(
                            color: Theme.of(context)
                                .colorScheme
                                .secondaryContainer,
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Owner Transfer Pair Detected (${transferPairs.length})',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleSmall
                                        ?.copyWith(fontWeight: FontWeight.bold),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${transferPairs.first.reason} — exclude from spending?',
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                  ),
                                  const SizedBox(height: 8),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: FilledButton.tonalIcon(
                                      onPressed: () =>
                                          repo.convertPairToTransfer(
                                            transferPairs.first,
                                          ),
                                      icon: const Icon(
                                        Icons.swap_horiz,
                                        size: 18,
                                      ),
                                      label: const Text('Link as Transfer'),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                        ],
                        ...items.map((tx) {
                          final src = accountMap[tx.sourceAccountId]?.name;
                          final dst = accountMap[tx.destinationAccountId]?.name;
                          final details = tx.type == 'TRANSFER'
                              ? [
                                  '${src ?? 'Account'} → ${dst ?? 'Account'}',
                                  ?tx.transferSubtype,
                                ].join(' · ')
                              : [
                                  ?tx.category,
                                  ?src,
                                  ?tx.paymentMethod,
                                  tx.sourceChannel,
                                  if (tx.isPendingReview) 'Pending review',
                                ].join(' · ');

                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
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
                                    '${tx.type == 'EXPENSE'
                                        ? '-'
                                        : tx.type == 'INCOME'
                                        ? '+'
                                        : ''}${_rmFormat.format(tx.amountMyr)}',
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
                                    icon: const Icon(
                                      Icons.delete_outline,
                                      size: 20,
                                    ),
                                    onPressed: () async {
                                      final ok = await showDialog<bool>(
                                        context: context,
                                        builder: (ctx) => AlertDialog(
                                          title: const Text(
                                            'Delete transaction?',
                                          ),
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
                        }),
                      ],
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
