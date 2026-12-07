import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/budget_repository.dart';
import '../data/db_scope.dart';
import '../data/models.dart';
import '../design/app_theme.dart';
import '../design/app_motion.dart';
import '../services/data_export.dart';
import '../services/device_service.dart';
import '../services/recurring_detector.dart';
import '../widgets/account_form_dialog.dart';

final _rmFormat = NumberFormat.currency(locale: 'ms_MY', symbol: 'RM ');

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _onDeviceOnly = false;
  bool _backupReceipts = true;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    final onDev = await DeviceService.instance.getOnDeviceOcrOnly();
    final backup = await DeviceService.instance.getBackupReceiptsToCloud();
    if (!mounted) return;
    setState(() {
      _onDeviceOnly = onDev;
      _backupReceipts = backup;
    });
  }

  Future<void> _confirmEraseAllData(
    BuildContext context,
    BudgetRepository repo,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete All Financial Data?'),
        content: const Text(
          'PDPA Right to Erasure: This permanently deletes all your accounts, transactions, budgets, goals, and receipts across all synced devices.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete Everything'),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) {
      await repo.deleteAllUserData();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('All financial data deleted.')),
        );
      }
    }
  }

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
          Reveal(
            child: Card(
              color: AppColors.ink,
              child: ListTile(
                contentPadding: const EdgeInsets.all(20),
                leading: const CircleAvatar(
                  backgroundColor: AppColors.lime,
                  child: Icon(Icons.person_outline, color: AppColors.ink),
                ),
                title: Text(
                  (user?.userMetadata?['display_name'] as String?)
                              ?.isNotEmpty ==
                          true
                      ? user!.userMetadata!['display_name'] as String
                      : 'Your account',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                subtitle: Text(
                  user?.email ?? '',
                  style: const TextStyle(
                    color: Color(0xFFB7C5B8),
                    fontSize: 11,
                  ),
                ),
                trailing: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.lime,
                    side: const BorderSide(color: Color(0xFF53634F)),
                  ),
                  onPressed: () => Supabase.instance.client.auth.signOut(),
                  icon: const Icon(Icons.logout, size: 18),
                  label: const Text('Sign out'),
                ),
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
                syncError ?? 'Changes save locally first and sync automatically across devices.',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: TextButton(
                onPressed: () => context.pushNamed('devices'),
                child: const Text('Devices'),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            'Payment Automation',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.notifications_active_outlined),
                  title: const Text('Auto-Capture Payments'),
                  subtitle: const Text(
                    'Android bank notification listener, email alert parser & Share Sheet',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.pushNamed('auto-capture'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.upload_file_outlined),
                  title: const Text('Import Statement (CSV / Excel / PDF)'),
                  subtitle: const Text(
                    'Maybank2u, CIMB Clicks, TNG, GXBank — duplicates skipped',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.pushNamed('import'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Text(
            'Privacy & PDPA Controls',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  title: const Text('On-device OCR only'),
                  subtitle: const Text(
                    'Never send receipt images to Gemini Cloud AI (ML Kit only)',
                  ),
                  value: _onDeviceOnly,
                  onChanged: (v) async {
                    await DeviceService.instance.setOnDeviceOcrOnly(v);
                    if (mounted) setState(() => _onDeviceOnly = v);
                  },
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('Back up receipt images to cloud'),
                  subtitle: const Text(
                    'Encrypted per-user storage so receipts appear on all devices',
                  ),
                  value: _backupReceipts,
                  onChanged: (v) async {
                    await DeviceService.instance.setBackupReceiptsToCloud(v);
                    if (mounted) setState(() => _backupReceipts = v);
                  },
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.download_outlined),
                  title: const Text('Export my data (CSV)'),
                  subtitle: const Text(
                    'PDPA data portability — accounts, transactions, goals',
                  ),
                  onTap: repo == null
                      ? null
                      : () => exportAllData(context, repo),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: Icon(
                    Icons.delete_forever_outlined,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  title: Text(
                    'Delete all my financial data',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                  subtitle: const Text('PDPA right to erasure'),
                  onTap: repo == null
                      ? null
                      : () => _confirmEraseAllData(context, repo),
                ),
              ],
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
                final recurring = detectRecurringPayments(
                  snap.data ?? const [],
                );
                if (recurring.isEmpty) {
                  return const Card(
                    child: ListTile(
                      leading: Icon(Icons.event_repeat),
                      title: Text('No recurring payments detected'),
                      subtitle: Text(
                        'Subscriptions and bills (Netflix, telco) appear here once there are 3+ regular occurrences.',
                      ),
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
                          style: Theme.of(context).textTheme.titleSmall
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
                        onTap: () => showAccountFormDialog(
                          context,
                          repo: repo,
                          existing: acc,
                        ),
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
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(fontWeight: FontWeight.bold),
                            ),
                            IconButton(
                              tooltip: 'Delete account',
                              icon: Icon(
                                Icons.delete_outline,
                                size: 20,
                                color: Theme.of(context).colorScheme.error,
                              ),
                              onPressed: () => confirmAndDeleteAccount(
                                context,
                                repo: repo,
                                account: acc,
                              ),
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
