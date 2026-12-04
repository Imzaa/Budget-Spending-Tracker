import 'package:material_ui/material_ui.dart';

import '../data/budget_repository.dart';
import '../data/models.dart';
import '../services/android_ime_guard.dart';

Future<void> showAccountFormDialog(
  BuildContext context, {
  required BudgetRepository repo,
  AccountModel? existing,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _AccountFormDialog(repo: repo, existing: existing),
  );
}

Future<bool> confirmAndDeleteAccount(
  BuildContext context, {
  required BudgetRepository repo,
  required AccountModel account,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Delete "${account.name}"?'),
      content: const Text(
        'This removes the bank/e-wallet account from your list. Existing transaction history is kept.',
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
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  if (confirmed != true) return false;

  final messenger = context.mounted ? ScaffoldMessenger.maybeOf(context) : null;
  await repo.softDeleteAccount(account.id);
  messenger?.showSnackBar(
    SnackBar(content: Text('Deleted "${account.name}"')),
  );
  return true;
}

class _AccountFormDialog extends StatefulWidget {
  const _AccountFormDialog({required this.repo, this.existing});

  final BudgetRepository repo;
  final AccountModel? existing;

  @override
  State<_AccountFormDialog> createState() => _AccountFormDialogState();
}

class _AccountFormDialogState extends State<_AccountFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _institutionController;
  late final TextEditingController _balanceController;
  late final TextEditingController _aliasController;
  late String _accountType;
  late bool _isOwnerRegistered;
  bool _saving = false;
  String? _error;

  static const _quickInstitutions = <String>[
    'Maybank',
    'CIMB',
    'Touch \'n Go eWallet',
    'GXBank',
    'Public Bank',
    'RHB',
    'Hong Leong Bank',
    'GrabPay',
    'ShopeePay',
    'Cash',
  ];

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameController = TextEditingController(text: e?.name ?? '');
    _institutionController = TextEditingController(text: e?.institution ?? '');
    _balanceController = TextEditingController(
      text: e != null ? e.currentBalance.toStringAsFixed(2) : '0.00',
    );
    _aliasController = TextEditingController(text: e?.last4OrAlias ?? '');
    _accountType = e?.accountType ?? 'BANK';
    _isOwnerRegistered = e?.isOwnerRegistered ?? true;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _institutionController.dispose();
    _balanceController.dispose();
    _aliasController.dispose();
    super.dispose();
  }

  void _pickInstitution(String value) {
    _institutionController.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    if (_nameController.text.trim().isEmpty) {
      _nameController.value = TextEditingValue(
        text: value,
        selection: TextSelection.collapsed(offset: value.length),
      );
    }
    if (value.contains('eWallet') ||
        value == 'GrabPay' ||
        value == 'ShopeePay') {
      setState(() => _accountType = 'EWALLET');
    } else if (value == 'Cash') {
      setState(() => _accountType = 'CASH');
    } else {
      setState(() => _accountType = 'BANK');
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.repo.upsertAccount(
        id: widget.existing?.id,
        name: _nameController.text,
        institution: _institutionController.text,
        accountType: _accountType,
        currentBalance: double.tryParse(_balanceController.text.trim()) ?? 0.0,
        last4OrAlias: _aliasController.text,
        isOwnerRegistered: _isOwnerRegistered,
      );
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Could not save account: $e');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final existing = widget.existing;
    if (existing == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final deleted = await confirmAndDeleteAccount(
        context,
        repo: widget.repo,
        account: existing,
      );
      if (deleted && mounted) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Could not delete account: $e');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    return AlertDialog(
      title: Text(isEdit ? 'Edit Account' : 'Add Account'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: 'Account Name *',
                  hintText: 'e.g. Maybank MAE, TNG eWallet, Cash',
                  border: OutlineInputBorder(),
                ),
                autocorrect: false,
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                enableInlinePrediction: false,
                smartDashesType: SmartDashesType.disabled,
                smartQuotesType: SmartQuotesType.disabled,
                inputFormatters: [
                  AntiResurrectionInputFormatter.forController(_nameController),
                ],
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Name is required' : null,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: ValueKey('type_$_accountType'),
                initialValue: _accountType,
                decoration: const InputDecoration(
                  labelText: 'Account Type',
                  border: OutlineInputBorder(),
                ),
                items: kAccountTypes
                    .map(
                      (t) => DropdownMenuItem(
                        value: t,
                        child: Text(t.replaceAll('_', ' ')),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _accountType = v);
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _institutionController,
                decoration: const InputDecoration(
                  labelText: 'Bank / E-Wallet',
                  hintText: 'Maybank, CIMB, GXBank, TNG...',
                  border: OutlineInputBorder(),
                ),
                autocorrect: false,
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                enableInlinePrediction: false,
                smartDashesType: SmartDashesType.disabled,
                smartQuotesType: SmartQuotesType.disabled,
                inputFormatters: [
                  AntiResurrectionInputFormatter.forController(
                    _institutionController,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: _quickInstitutions
                    .map(
                      (inst) => ActionChip(
                        label: Text(inst, style: const TextStyle(fontSize: 12)),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _pickInstitution(inst),
                      ),
                    )
                    .toList(),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _balanceController,
                decoration: const InputDecoration(
                  labelText: 'Current Balance (RM)',
                  prefixText: 'RM ',
                  border: OutlineInputBorder(),
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                autocorrect: false,
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                enableInlinePrediction: false,
                smartDashesType: SmartDashesType.disabled,
                smartQuotesType: SmartQuotesType.disabled,
                inputFormatters: [
                  AntiResurrectionInputFormatter.forController(
                    _balanceController,
                  ),
                ],
                validator: (v) => double.tryParse(v?.trim() ?? '') == null
                    ? 'Enter a valid amount'
                    : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _aliasController,
                decoration: const InputDecoration(
                  labelText: 'Last 4 digits or Alias (optional)',
                  hintText: 'Used to auto-detect self-transfers',
                  border: OutlineInputBorder(),
                ),
                autocorrect: false,
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                enableInlinePrediction: false,
                smartDashesType: SmartDashesType.disabled,
                smartQuotesType: SmartQuotesType.disabled,
                inputFormatters: [
                  AntiResurrectionInputFormatter.forController(_aliasController),
                ],
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('My own account'),
                subtitle: const Text(
                  'Enables owner-to-owner transfer matching on receipts',
                ),
                value: _isOwnerRegistered,
                onChanged: (v) => setState(() => _isOwnerRegistered = v),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (isEdit)
          TextButton.icon(
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: _saving ? null : _delete,
            icon: const Icon(Icons.delete_outline, size: 18),
            label: const Text('Delete'),
          ),
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving...' : 'Save'),
        ),
      ],
    );
  }
}
