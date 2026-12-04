import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/db_scope.dart';
import '../data/models.dart';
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
