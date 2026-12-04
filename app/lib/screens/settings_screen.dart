import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/db_scope.dart';
import '../data/models.dart';
import '../services/data_export.dart';
import '../services/recurring_detector.dart';
import '../widgets/account_form_dialog.dart';

final _rmFormat = NumberFormat.currency(locale: 'ms_MY', symbol: 'RM ');

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final user = Supabase.instance.client.auth.currentUser;
    final scope = DatabaseScope.scopeOf(context);
    final repo = scope?.repository;
    final syncError = scope?.syncError;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: [
          Card(
            child: ListTile(
              leading: const CircleAvatar(child: Icon(Icons.person_outline)),
              title: Text(
                (user?.userMetadata?['display_name'] as String?)?.isNotEmpty ==
                        true
                    ? user!.userMetadata!['display_name'] as String
                    : 'Signed-in Account',
              ),
              subtitle: Text(user?.email ?? ''),
              trailing: OutlinedButton.icon(
                onPressed: () => Supabase.instance.client.auth.signOut(),
                icon: const Icon(Icons.logout, size: 18),
                label: const Text('Sign out'),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: Icon(
                syncError == null
                    ? Icons.cloud_done_outlined
                    : Icons.cloud_off_outlined,
                color: syncError == null
                    ? Colors.green.shade700
                    : Theme.of(context).colorScheme.error,
              ),
              title: Text(
                syncError == null
                    ? 'Multi-Device Sync Active'
                    : 'Sync Issue (Offline-First Mode Active)',
              ),
              subtitle: Text(
                syncError ??
                    'Changes save locally first and sync automatically across devices.',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            'Data & Privacy',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.upload_file_outlined),
              title: const Text('Import bank statement (CSV)'),
              subtitle: const Text(
                  'Maybank2u / CIMB Clicks / e-wallet exports — '
                  'parsed on-device, duplicates skipped'),
              onTap: () => context.pushNamed('import'),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.download_outlined),
              title: const Text('Export my data (CSV)'),
              subtitle: const Text(
                  'PDPA data portability — accounts, transactions, '
                  'goals as CSV via the share sheet'),
              onTap: repo == null
                  ? null
                  : () => exportAllData(context, repo),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            'Recurring Payments',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          if (repo == null)
            const Center(child: CircularProgressIndicator())
          else
            StreamBuilder<List<TransactionModel>>(
              stream: repo.watchTransactions(limit: 500),
              builder: (context, snap) {
                final recurring =
                    detectRecurringPayments(snap.data ?? const []);
                if (recurring.isEmpty) {
                  return Card(
                    child: ListTile(
                      leading: const Icon(Icons.event_repeat),
                      title: const Text('No recurring payments detected'),
                      subtitle: const Text(
                          'Subscriptions and bills (Netflix, telco) appear '
                          'here once there are 3+ regular occurrences.'),
                    ),
                  );
                }
                return Column(
                  children: recurring.map((r) {
                    return Card(
                      child: ListTile(
                        leading: const Icon(Icons.event_repeat),
                        title: Text(r.merchant),
                        subtitle: Text(
                          '${r.intervalDescription} · '
                          '${r.occurrences} occurrences · last '
                          '${DateFormat('d MMM').format(r.lastOccurrence)}',
                        ),
                        trailing: Text(
                          _rmFormat.format(r.medianAmountMyr),
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                      ),
                    );
                  }).toList(),
                );
              },
            ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'My Bank & E-Wallet Accounts',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (repo != null)
                TextButton.icon(
                  onPressed: () => showAccountFormDialog(context, repo: repo),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add'),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (repo == null)
            const Center(child: CircularProgressIndicator())
          else
            StreamBuilder<List<AccountModel>>(
              stream: repo.watchAccounts(),
              builder: (context, snap) {
                final accounts = snap.data ?? const <AccountModel>[];
                if (accounts.isEmpty) {
                  return Card(
                    child: ListTile(
                      title: const Text('No accounts configured'),
                      subtitle: const Text(
                        'Register your Malaysian banks & e-wallets to track balances and auto-detect owner-to-owner transfers.',
                      ),
                      trailing: FilledButton.tonal(
                        onPressed: () =>
                            showAccountFormDialog(context, repo: repo),
                        child: const Text('Add'),
                      ),
                    ),
                  );
                }
                return Column(
                  children: accounts.map((acc) {
                    return Card(
                      child: ListTile(
                        title: Text(acc.name),
                        subtitle: Text(
                          [
                            acc.institution ?? acc.accountType,
                            if (acc.last4OrAlias != null)
                              'Alias: ${acc.last4OrAlias}',
                            if (acc.isOwnerRegistered) 'Owner transfer match',
                          ].join(' · '),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _rmFormat.format(acc.currentBalance),
                              style: Theme.of(context)
                                  .textTheme
                                  .titleSmall
                                  ?.copyWith(fontWeight: FontWeight.bold),
                            ),
                            IconButton(
                              tooltip: 'Edit',
                              icon: const Icon(Icons.edit_outlined, size: 20),
                              onPressed: () => showAccountFormDialog(
                                context,
                                repo: repo,
                                existing: acc,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Delete',
                              icon: const Icon(Icons.delete_outline, size: 20),
                              onPressed: () => repo.softDeleteAccount(acc.id),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                );
              },
            ),
        ],
      ),
    );
  }
}
