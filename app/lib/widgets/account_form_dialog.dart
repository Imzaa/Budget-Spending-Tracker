import 'package:material_ui/material_ui.dart';

import '../data/budget_repository.dart';
import '../data/models.dart';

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

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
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
            children: [
              TextFormField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: 'Account Name *',
                  hintText: 'e.g. Maybank MAE, TNG eWallet, Cash',
                  border: OutlineInputBorder(),
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Name is required' : null,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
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
              Autocomplete<String>(
                // Seed the field once with the saved value; the field's own
                // controller manages all later edits.
                initialValue:
                    TextEditingValue(text: widget.existing?.institution ?? ''),
                optionsBuilder: (value) {
                  if (value.text.isEmpty) return kMalaysianInstitutions;
                  final q = value.text.toLowerCase();
                  return kMalaysianInstitutions
                      .where((i) => i.toLowerCase().contains(q));
                },
                onSelected: (v) => _institutionController.text = v,
                fieldViewBuilder: (ctx, ctrl, focus, onSubmit) {
                  // Keep our mirror controller in sync via onChanged only.
                  // The previous implementation added a listener on every
                  // rebuild; stale copies accumulated and re-applied deleted
                  // text while typing.
                  return TextFormField(
                    controller: ctrl,
                    focusNode: focus,
                    onFieldSubmitted: (_) => onSubmit(),
                    onChanged: (text) => _institutionController.text = text,
                    decoration: const InputDecoration(
                      labelText: 'Bank / E-Wallet',
                      hintText: 'Maybank, CIMB, GXBank, TNG...',
                      border: OutlineInputBorder(),
                    ),
                  );
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _balanceController,
                decoration: const InputDecoration(
                  labelText: 'Current Balance (RM)',
                  prefixText: 'RM ',
                  border: OutlineInputBorder(),
                ),
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true, signed: true),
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
            ],
          ),
        ),
      ),
      actions: [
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
