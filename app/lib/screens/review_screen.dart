import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../data/account.dart';
import '../data/app_data.dart';
import '../data/transaction.dart';
import '../services/extraction_service.dart';
import 'transaction_entry_screen.dart' show kCategories;

const _uuid = Uuid();

/// Human-in-the-loop review of the Gemini extraction. Every field is
/// editable; auto-save only at confidence >= 95% is a Phase 2 refinement —
/// Phase 1 always shows this screen before saving.
class ReviewScreen extends StatefulWidget {
  const ReviewScreen({super.key, required this.data, required this.result});

  final AppData data;
  final ExtractionResult result;

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  late final TextEditingController _amountController = TextEditingController(
    text: widget.result.amountMyr > 0
        ? widget.result.amountMyr.toStringAsFixed(2)
        : '',
  );
  late final TextEditingController _merchantController =
      TextEditingController(text: widget.result.merchant ?? '');
  late TransactionType _type = _mapType(widget.result.suggestedType);
  String? _sourceAccountId;
  String? _destinationAccountId;
  late String? _category = _mapCategory(widget.result.suggestedCategory);
  late DateTime _occurredAt =
      widget.result.occurredAt ?? DateTime.now();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _amountController.dispose();
    _merchantController.dispose();
    super.dispose();
  }

  TransactionType _mapType(String suggested) => switch (suggested) {
        'INCOME' => TransactionType.income,
        'TRANSFER' => TransactionType.transfer,
        _ => TransactionType.expense,
      };

  String? _mapCategory(String? suggested) {
    if (suggested == null) return null;
    final normalized = suggested.toLowerCase();
    return kCategories
        .where((c) => c.toLowerCase() == normalized)
        .firstOrNull;
  }

  Future<void> _pickDate() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _occurredAt,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (date != null && mounted) {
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

  /// Dedup v1: same reference id, or (amount + 5-minute window), already
  /// recorded → warn instead of double-logging.
  Future<Transaction?> _findDuplicate(double amount) async {
    final referenceId = widget.result.referenceId;
    if (referenceId != null && referenceId.isNotEmpty) {
      final byRef = await widget.data.transactions.findByReference(referenceId);
      if (byRef != null) return byRef;
    }
    final windowStart =
        _occurredAt.subtract(const Duration(minutes: 5)).toUtc();
    final windowEnd = _occurredAt.add(const Duration(minutes: 5)).toUtc();
    return widget.data.transactions.findNearby(amount, windowStart, windowEnd);
  }

  Future<void> _save() async {
    final amount = double.tryParse(_amountController.text.trim());
    if (amount == null || amount <= 0) {
      setState(() => _error = 'Check the amount before saving.');
      return;
    }
    if (_sourceAccountId == null ||
        (_type == TransactionType.transfer && _destinationAccountId == null)) {
      setState(() => _error = 'Choose the account(s) involved.');
      return;
    }
    if (_type == TransactionType.transfer &&
        _sourceAccountId == _destinationAccountId) {
      setState(() => _error = 'Source and destination must be different.');
      return;
    }

    final duplicate = await _findDuplicate(amount);
    if (duplicate != null) {
      if (!mounted) return;
      final overwrite = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Possible duplicate'),
          content: Text(
            'A similar transaction already exists: '
            'RM ${duplicate.amount.toStringAsFixed(2)} '
            '(${duplicate.merchant ?? duplicate.category ?? duplicate.type.label}) '
            'on ${DateFormat('d MMM, h:mm a').format(duplicate.occurredAt)}.\n\n'
            'Save anyway?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Discard scan'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Save anyway'),
            ),
          ],
        ),
      );
      if (overwrite != true) {
        if (mounted) context.pop();
        return;
      }
    }

    setState(() {
      _busy = true;
      _error = null;
    });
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
        referenceId: widget.result.referenceId,
        dedupHash: _dedupHash(amount),
        occurredAt: _occurredAt,
      ));
      if (mounted) context.pop();
    } catch (e) {
      if (mounted) setState(() => _error = 'Save failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _dedupHash(double amount) {
    final referenceId = widget.result.referenceId;
    if (referenceId != null && referenceId.isNotEmpty) {
      return 'ref:$referenceId';
    }
    // amount + minute-precision timestamp
    return 'amt:${amount.toStringAsFixed(2)}:'
        '${_occurredAt.toUtc().toIso8601String().substring(0, 16)}';
  }

  @override
  Widget build(BuildContext context) {
    final result = widget.result;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Review transaction'),
        leading: BackButton(onPressed: () => context.pop()),
      ),
      body: StreamBuilder<List<Account>>(
        stream: widget.data.accounts.watchAccounts(),
        builder: (context, snapshot) {
          final accounts = snapshot.data ?? const <Account>[];
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                color: Theme.of(context).colorScheme.secondaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.auto_awesome, size: 18),
                          const SizedBox(width: 8),
                          Text(
                            'Extracted with ${(result.confidence * 100).round()}% '
                            'confidence — verify before saving.',
                            style:
                                Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                      if (result.referenceId != null) ...[
                        const SizedBox(height: 4),
                        Text('Ref: ${result.referenceId}',
                            style:
                                Theme.of(context).textTheme.bodySmall),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              SegmentedButton<TransactionType>(
                segments: const [
                  ButtonSegment(
                      value: TransactionType.expense, label: Text('Expense')),
                  ButtonSegment(
                      value: TransactionType.income, label: Text('Income')),
                  ButtonSegment(
                      value: TransactionType.transfer, label: Text('Transfer')),
                ],
                selected: {_type},
                onSelectionChanged: (s) => setState(() => _type = s.first),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _amountController,
                decoration: const InputDecoration(
                  labelText: 'Amount (RM)',
                  border: OutlineInputBorder(),
                  prefixText: 'RM ',
                ),
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _merchantController,
                decoration: InputDecoration(
                  labelText: _type == TransactionType.transfer
                      ? 'Counterparty / note'
                      : 'Merchant',
                  border: const OutlineInputBorder(),
                ),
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
              if (_error != null) ...[
                Text(
                  _error!,
                  style:
                      TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                const SizedBox(height: 12),
              ],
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
          );
        },
      ),
    );
  }
}
