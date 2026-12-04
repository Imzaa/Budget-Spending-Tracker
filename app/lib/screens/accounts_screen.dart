import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../data/account.dart';
import '../data/app_data.dart';

const _uuid = Uuid();

/// Lists the user's accounts with live balances; add/edit via a bottom
/// sheet. Reachable from Settings and Home.
class AccountsScreen extends StatelessWidget {
  const AccountsScreen({super.key, required this.data});

  final AppData data;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Accounts'),
        leading: BackButton(onPressed: () => context.pop()),
      ),
      body: StreamBuilder<List<Account>>(
        stream: data.accounts.watchAccounts(),
        builder: (context, snapshot) {
          final accounts = snapshot.data ?? const <Account>[];
          if (accounts.isEmpty) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('No accounts yet.'),
                  const SizedBox(height: 12),
                  FilledButton.tonal(
                    onPressed: () => _showAccountSheet(context, null),
                    child: const Text('Add your first account'),
                  ),
                ],
              ),
            );
          }
          return ListView.builder(
            itemCount: accounts.length,
            itemBuilder: (context, i) {
              final account = accounts[i];
              return ListTile(
                leading: _iconFor(account.type),
                title: Text(account.name),
                subtitle: Text(
                  account.institution?.isNotEmpty == true
                      ? '${account.type.label} · ${account.institution}'
                      : account.type.label,
                ),
                trailing: Text(
                  'RM ${account.currentBalance.toStringAsFixed(2)}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                onTap: () => _showAccountSheet(context, account),
              );
            },
          );
        },
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _showAccountSheet(context, null),
        child: const Icon(Icons.add),
      ),
    );
  }

  Widget _iconFor(AccountType type) {
    return switch (type) {
      AccountType.bank => const Icon(Icons.account_balance),
      AccountType.ewallet => const Icon(Icons.wallet),
      AccountType.creditCard => const Icon(Icons.credit_card),
      AccountType.cash => const Icon(Icons.payments),
    };
  }

  Future<void> _showAccountSheet(BuildContext context, Account? existing) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 16,
          bottom: MediaQuery.of(sheetContext).viewInsets.bottom + 16,
        ),
        child: AccountForm(
          data: data,
          existing: existing,
          onDone: () => Navigator.of(sheetContext).pop(),
        ),
      ),
    );
  }
}

class AccountForm extends StatefulWidget {
  const AccountForm({
    super.key,
    required this.data,
    required this.onDone,
    this.existing,
  });

  final AppData data;
  final Account? existing;
  final VoidCallback onDone;

  @override
  State<AccountForm> createState() => _AccountFormState();
}

class _AccountFormState extends State<AccountForm> {
  late final TextEditingController _nameController =
      TextEditingController(text: widget.existing?.name);
  late final TextEditingController _institutionController =
      TextEditingController(text: widget.existing?.institution ?? '');
  late final TextEditingController _balanceController = TextEditingController(
      text: widget.existing == null
          ? ''
          : widget.existing!.currentBalance.toStringAsFixed(2));
  late AccountType _type = widget.existing?.type ?? AccountType.bank;
  bool _busy = false;

  @override
  void dispose() {
    _nameController.dispose();
    _institutionController.dispose();
    _balanceController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _nameController.text.trim();
    final balance = double.tryParse(_balanceController.text.trim()) ?? 0.0;
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Give the account a name')),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.data.accounts.upsertAccount(Account(
        id: widget.existing?.id ?? _uuid.v4(),
        name: name,
        type: _type,
        institution: _institutionController.text.trim().isEmpty
            ? null
            : _institutionController.text.trim(),
        currentBalance: balance,
      ));
      widget.onDone();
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
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.existing == null ? 'Add account' : 'Edit account',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 16),
        SegmentedButton<AccountType>(
          segments: const [
            ButtonSegment(value: AccountType.bank, label: Text('Bank')),
            ButtonSegment(value: AccountType.ewallet, label: Text('E-wallet')),
            ButtonSegment(value: AccountType.creditCard, label: Text('Card')),
            ButtonSegment(value: AccountType.cash, label: Text('Cash')),
          ],
          selected: {_type},
          onSelectionChanged: (s) => setState(() => _type = s.first),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _nameController,
          decoration: const InputDecoration(
            labelText: 'Name (e.g. Maybank MAE, TNG eWallet)',
            border: OutlineInputBorder(),
          ),
          textCapitalization: TextCapitalization.words,
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _institutionController,
          decoration: const InputDecoration(
            labelText: 'Institution (optional)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _balanceController,
          decoration: const InputDecoration(
            labelText: 'Current balance (RM)',
            border: OutlineInputBorder(),
          ),
          keyboardType:
              const TextInputType.numberWithOptions(decimal: true),
        ),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(widget.existing == null ? 'Add account' : 'Save'),
        ),
      ],
    );
  }
}
