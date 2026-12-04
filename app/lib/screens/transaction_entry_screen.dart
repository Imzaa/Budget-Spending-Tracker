import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../data/account.dart';
import '../data/app_data.dart';
import '../data/transaction.dart';

const _uuid = Uuid();

const kCategories = [
  'Food',
  'Groceries',
  'Transport',
  'Shopping',
  'Bills',
  'Entertainment',
  'Health',
  'Education',
  'Travel',
  'Other',
];

/// Manual transaction entry. Supports EXPENSE / INCOME / TRANSFER;
/// transfers pick source + destination accounts (double-entry).
class TransactionEntryScreen extends StatefulWidget {
  const TransactionEntryScreen({super.key, required this.data});

  final AppData data;

  @override
  State<TransactionEntryScreen> createState() =>
      _TransactionEntryScreenState();
}

class _TransactionEntryScreenState extends State<TransactionEntryScreen> {
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _merchantController = TextEditingController();
  late TransactionType _type = TransactionType.expense;
  String? _sourceAccountId;
  String? _destinationAccountId;
  String? _category;
  DateTime _occurredAt = DateTime.now();
  bool _busy = false;

  @override
  void dispose() {
    _amountController.dispose();
    _merchantController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _occurredAt,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (date != null) {
      if (!mounted) return;
      final time = await showTimePicker(
        context: context,
        initialTime: TimeOfDay.fromDateTime(_occurredAt),
      );
      if (time != null && mounted) {
        setState(() => _occurredAt = DateTime(
              date.year,
              date.month,
              date.day,
              time.hour,
              time.minute,
            ));
      }
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_sourceAccountId == null ||
        (_type == TransactionType.transfer && _destinationAccountId == null)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choose the account(s) involved')),
      );
      return;
    }
    if (_type == TransactionType.transfer &&
        _sourceAccountId == _destinationAccountId) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Source and destination must be different')),
      );
      return;
    }
    final amount = double.tryParse(_amountController.text.trim());
    if (amount == null || amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter an amount greater than zero')),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.data.transactions.insertTransaction(Transaction(
        id: _uuid.v4(),
        type: _type,
        amount: amount,
        sourceAccountId: _sourceAccountId,
        destinationAccountId: _destinationAccountId,
        merchant: _merchantController.text.trim().isEmpty
            ? null
            : _merchantController.text.trim(),
        category: _type == TransactionType.transfer ? 'TRANSFER' : _category,
        occurredAt: _occurredAt,
      ));
      if (mounted) context.pop();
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('New transaction'),
        leading: BackButton(onPressed: () => context.pop()),
      ),
      body: StreamBuilder<List<Account>>(
        stream: widget.data.accounts.watchAccounts(),
        builder: (context, snapshot) {
          final accounts = snapshot.data ?? const <Account>[];
          if (accounts.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Add an account first to record transactions.'),
                    const SizedBox(height: 12),
                    FilledButton.tonal(
                      onPressed: () => context.pushNamed('accounts'),
                      child: const Text('Manage accounts'),
                    ),
                  ],
                ),
              ),
            );
          }
          return Form(
            key: _formKey,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                SegmentedButton<TransactionType>(
                  segments: const [
                    ButtonSegment(
                        value: TransactionType.expense, label: Text('Expense')),
                    ButtonSegment(
                        value: TransactionType.income, label: Text('Income')),
                    ButtonSegment(
                        value: TransactionType.transfer,
                        label: Text('Transfer')),
                  ],
                  selected: {_type},
                  onSelectionChanged: (s) => setState(() {
                    _type = s.first;
                    if (_type != TransactionType.transfer) {
                      _destinationAccountId = null;
                    }
                  }),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _amountController,
                  decoration: const InputDecoration(
                    labelText: 'Amount (RM)',
                    border: OutlineInputBorder(),
                    prefixText: 'RM ',
                  ),
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  validator: (v) {
                    final amount = double.tryParse(v?.trim() ?? '');
                    if (amount == null || amount <= 0) {
                      return 'Enter an amount greater than zero';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _sourceAccountId,
                  decoration: InputDecoration(
                    labelText: _type == TransactionType.transfer
                        ? 'From account'
                        : 'Account',
                    border: const OutlineInputBorder(),
                  ),
                  items: [
                    for (final account in accounts)
                      DropdownMenuItem(
                        value: account.id,
                        child: Text(account.name),
                      ),
                  ],
                  onChanged: (v) => setState(() => _sourceAccountId = v),
                ),
                if (_type == TransactionType.transfer) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: _destinationAccountId,
                    decoration: const InputDecoration(
                      labelText: 'To account',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (final account in accounts)
                        DropdownMenuItem(
                          value: account.id,
                          child: Text(account.name),
                        ),
                    ],
                    onChanged: (v) =>
                        setState(() => _destinationAccountId = v),
                  ),
                ],
                if (_type != TransactionType.transfer) ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _merchantController,
                    decoration: InputDecoration(
                      labelText: _type == TransactionType.income
                          ? 'Source (optional)'
                          : 'Merchant (optional)',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: _category,
                    decoration: const InputDecoration(
                      labelText: 'Category',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (final category in kCategories)
                        DropdownMenuItem(
                          value: category,
                          child: Text(category),
                        ),
                    ],
                    onChanged: (v) => setState(() => _category = v),
                  ),
                ],
                const SizedBox(height: 12),
                InkWell(
                  onTap: _pickDate,
                  borderRadius: BorderRadius.circular(8),
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      labelText: 'Date & time',
                      border: OutlineInputBorder(),
                    ),
                    child: Text(
                      DateFormat('EEE, d MMM yyyy · h:mm a').format(_occurredAt),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _busy ? null : _save,
                  child: _busy
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Save transaction'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
