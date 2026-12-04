import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../data/budget_repository.dart';
import '../data/models.dart';
import '../widgets/account_form_dialog.dart';

Future<bool?> openTransactionForm(
  BuildContext context, {
  required BudgetRepository repo,
  ExtractedReceipt? extracted,
  String sourceChannel = 'MANUAL',
}) {
  return Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => TransactionFormScreen(
        repo: repo,
        extracted: extracted,
        sourceChannel: sourceChannel,
      ),
    ),
  );
}

class TransactionFormScreen extends StatefulWidget {
  const TransactionFormScreen({
    super.key,
    required this.repo,
    this.extracted,
    this.sourceChannel = 'MANUAL',
  });

  final BudgetRepository repo;
  final ExtractedReceipt? extracted;
  final String sourceChannel;

  @override
  State<TransactionFormScreen> createState() => _TransactionFormScreenState();
}

class _TransactionFormScreenState extends State<TransactionFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _amountCtrl = TextEditingController();
  final _merchantCtrl = TextEditingController();
  final _refCtrl = TextEditingController();

  String _type = 'EXPENSE';
  String _category = 'FOOD';
  String? _sourceAccountId;
  String? _destinationAccountId;
  DateTime _occurredAt = DateTime.now();
  bool _saving = false;
  bool _isDuplicateWarning = false;
  String? _f4Hint;
  List<AccountModel> _accounts = const [];

  @override
  void initState() {
    super.initState();
    _initFields();
  }

  Future<void> _initFields() async {
    final accounts = await widget.repo.getAccounts();
    final e = widget.extracted;

    String type = 'EXPENSE';
    String category = 'FOOD';
    String? srcId = accounts.isNotEmpty ? accounts.first.id : null;
    String? dstId;
    String? f4Hint;

    if (e != null) {
      type = e.suggestedType;
      _amountCtrl.text = e.amountMyr > 0 ? e.amountMyr.toStringAsFixed(2) : '';
      _merchantCtrl.text = e.merchantOrCounterparty ?? '';
      _refCtrl.text = e.referenceId ?? '';
      _occurredAt = e.occurredAt ?? DateTime.now();

      final learned = await widget.repo.lookupLearnedCategory(
        e.merchantOrCounterparty,
      );
      final rawCat = (learned ?? e.suggestedCategory ?? 'OTHER').toUpperCase();
      category = kTransactionCategories.contains(rawCat) ? rawCat : 'OTHER';

      // F4: Auto-match owner accounts for source and destination
      final matchedSource =
          widget.repo.matchOwnerAccount(accounts, e.sourceInstitution);
      final matchedDest =
          widget.repo.matchOwnerAccount(accounts, e.merchantOrCounterparty);

      if (matchedSource != null) {
        srcId = matchedSource.id;
      }
      if (matchedDest != null && matchedDest.id != srcId) {
        dstId = matchedDest.id;
        if (e.kind == 'TRANSFER_CONFIRMATION' || type == 'TRANSFER') {
          type = 'TRANSFER';
          category = 'TRANSFER';
          f4Hint =
              'Detected owner-to-owner transfer: ${matchedSource?.name ?? 'Source'} → ${matchedDest.name}';
        }
      } else if (type == 'TRANSFER' && accounts.length >= 2) {
        dstId = accounts.firstWhere((a) => a.id != srcId).id;
      }
    }

    bool dup = false;
    if (e != null && e.amountMyr > 0) {
      final hash = BudgetRepository.computeDedupHash(
        amountMyr: e.amountMyr,
        occurredAt: _occurredAt,
        referenceId: e.referenceId,
      );
      dup = await widget.repo.hasDuplicateTransaction(hash);
    }

    if (!mounted) return;
    setState(() {
      _accounts = accounts;
      _type = type;
      _category = category;
      _sourceAccountId = srcId;
      _destinationAccountId = dstId;
      _f4Hint = f4Hint;
      _isDuplicateWarning = dup;
    });
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _merchantCtrl.dispose();
    _refCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDateTime() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _occurredAt,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_occurredAt),
    );
    if (!mounted) return;
    setState(() {
      _occurredAt = DateTime(
        date.year,
        date.month,
        date.day,
        time?.hour ?? _occurredAt.hour,
        time?.minute ?? _occurredAt.minute,
      );
    });
  }

  Future<void> _save({bool forceDuplicate = false}) async {
    if (!_formKey.currentState!.validate()) return;
    final amount = double.parse(_amountCtrl.text.trim());

    if (_type == 'TRANSFER') {
      if (_sourceAccountId == null || _destinationAccountId == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Select both source and destination accounts.'),
          ),
        );
        return;
      }
      if (_sourceAccountId == _destinationAccountId) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Source and destination accounts must be different.'),
          ),
        );
        return;
      }
    }

    if (!forceDuplicate) {
      final hash = BudgetRepository.computeDedupHash(
        amountMyr: amount,
        occurredAt: _occurredAt,
        referenceId: _refCtrl.text,
      );
      final isDup = await widget.repo.hasDuplicateTransaction(hash);
      if (isDup && mounted) {
        final proceed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Possible duplicate'),
            content: const Text(
              'A transaction with the same amount and reference/time already exists. Save anyway?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Save anyway'),
              ),
            ],
          ),
        );
        if (proceed != true) return;
        return _save(forceDuplicate: true);
      }
    }

    setState(() => _saving = true);
    try {
      await widget.repo.addTransaction(
        type: _type,
        amountMyr: amount,
        sourceAccountId: _sourceAccountId,
        destinationAccountId: _type == 'TRANSFER' ? _destinationAccountId : null,
        merchantOrCounterparty: _merchantCtrl.text,
        category: _type == 'TRANSFER' ? 'TRANSFER' : _category,
        sourceChannel: widget.sourceChannel,
        referenceId: _refCtrl.text,
        occurredAt: _occurredAt,
        receipt: widget.extracted,
        skipDedupHash: forceDuplicate,
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save transaction: $e')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final extracted = widget.extracted;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          extracted != null ? 'Confirm Extracted Receipt' : 'Add Transaction',
        ),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (extracted != null) ...[
              Card(
                color: extracted.confidence >= 0.8
                    ? scheme.primaryContainer
                    : scheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            extracted.confidence >= 0.8
                                ? Icons.verified_outlined
                                : Icons.warning_amber_rounded,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'AI Confidence: ${(extracted.confidence * 100).round()}% · ${extracted.kind}',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                        ],
                      ),
                      if (extracted.confidence < 0.8) ...[
                        const SizedBox(height: 4),
                        const Text(
                          'Low confidence — please double-check all fields before saving.',
                        ),
                      ],
                      if (extracted.sstAmount != null ||
                          extracted.serviceChargeAmount != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          [
                            if (extracted.sstAmount != null)
                              'SST: RM ${extracted.sstAmount!.toStringAsFixed(2)}',
                            if (extracted.serviceChargeAmount != null)
                              'Service charge: RM ${extracted.serviceChargeAmount!.toStringAsFixed(2)}',
                          ].join(' · '),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                      if (extracted.lineItems.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Items (${extracted.lineItems.length}): '
                          '${extracted.lineItems.take(4).map((i) => '${i.description} (RM ${i.amount.toStringAsFixed(2)})').join(', ')}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (_f4Hint != null) ...[
              Card(
                color: scheme.secondaryContainer,
                child: ListTile(
                  leading: const Icon(Icons.swap_horiz),
                  title: Text(_f4Hint!),
                  subtitle: const Text(
                    'Logged as Transfer — excluded from daily spending.',
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (_isDuplicateWarning) ...[
              Card(
                color: scheme.errorContainer,
                child: const ListTile(
                  leading: Icon(Icons.copy_all),
                  title: Text('Possible duplicate detected'),
                  subtitle: Text(
                    'A matching transaction with the same amount and reference/time already exists.',
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(
                  value: 'EXPENSE',
                  label: Text('Expense'),
                  icon: Icon(Icons.arrow_upward),
                ),
                ButtonSegment(
                  value: 'INCOME',
                  label: Text('Income'),
                  icon: Icon(Icons.arrow_downward),
                ),
                ButtonSegment(
                  value: 'TRANSFER',
                  label: Text('Transfer'),
                  icon: Icon(Icons.swap_horiz),
                ),
              ],
              selected: {_type},
              onSelectionChanged: (v) {
                setState(() {
                  _type = v.first;
                  if (_type == 'TRANSFER') {
                    _category = 'TRANSFER';
                    if (_destinationAccountId == null && _accounts.length >= 2) {
                      _destinationAccountId = _accounts
                          .firstWhere((a) => a.id != _sourceAccountId)
                          .id;
                    }
                  }
                });
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _amountCtrl,
              decoration: const InputDecoration(
                labelText: 'Amount (MYR) *',
                prefixText: 'RM ',
                border: OutlineInputBorder(),
              ),
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              validator: (v) {
                final n = double.tryParse(v?.trim() ?? '');
                if (n == null || n <= 0) return 'Enter an amount greater than 0';
                return null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _merchantCtrl,
              decoration: InputDecoration(
                labelText: _type == 'TRANSFER'
                    ? 'Transfer Note / Recipient'
                    : 'Merchant / Description',
                hintText: _type == 'TRANSFER'
                    ? 'e.g. Top up TNG eWallet'
                    : 'e.g. ZUS Coffee, Grab, Jaya Grocer',
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            if (_accounts.isEmpty)
              OutlinedButton.icon(
                onPressed: () async {
                  await showAccountFormDialog(context, repo: widget.repo);
                  final refreshed = await widget.repo.getAccounts();
                  if (mounted) {
                    setState(() {
                      _accounts = refreshed;
                      _sourceAccountId ??=
                          refreshed.isNotEmpty ? refreshed.first.id : null;
                    });
                  }
                },
                icon: const Icon(Icons.add),
                label: const Text('Add a bank / e-wallet account first'),
              )
            else ...[
              DropdownButtonFormField<String>(
                initialValue: _sourceAccountId,
                decoration: InputDecoration(
                  labelText:
                      _type == 'INCOME' ? 'Into Account' : 'From Account',
                  border: const OutlineInputBorder(),
                ),
                items: _accounts
                    .map(
                      (a) => DropdownMenuItem(
                        value: a.id,
                        child: Text(
                          '${a.name} (RM ${a.currentBalance.toStringAsFixed(2)})',
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (v) => setState(() => _sourceAccountId = v),
              ),
              if (_type == 'TRANSFER') ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _destinationAccountId,
                  decoration: const InputDecoration(
                    labelText: 'To Owner Account *',
                    border: OutlineInputBorder(),
                  ),
                  items: _accounts
                      .map(
                        (a) => DropdownMenuItem(
                          value: a.id,
                          child: Text(
                            '${a.name} (RM ${a.currentBalance.toStringAsFixed(2)})',
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setState(() => _destinationAccountId = v),
                ),
              ],
            ],
            if (_type != 'TRANSFER') ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _category,
                decoration: const InputDecoration(
                  labelText: 'Category',
                  border: OutlineInputBorder(),
                ),
                items: kTransactionCategories
                    .where((c) => c != 'TRANSFER')
                    .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                    .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _category = v);
                },
              ),
            ],
            const SizedBox(height: 12),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.schedule),
              title: const Text('Date & Time'),
              subtitle:
                  Text(DateFormat('EEE, d MMM yyyy · HH:mm').format(_occurredAt)),
              trailing: TextButton(
                onPressed: _pickDateTime,
                child: const Text('Change'),
              ),
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _refCtrl,
              decoration: const InputDecoration(
                labelText: 'DuitNow / FPX Reference ID (optional)',
                hintText: 'Used for duplicate detection',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check),
              label: Text(_saving ? 'Saving...' : 'Save Transaction'),
            ),
          ],
        ),
      ),
    );
  }
}
