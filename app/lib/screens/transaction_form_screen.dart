import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../data/budget_repository.dart';
import '../data/models.dart';
import '../services/android_ime_guard.dart';
import '../services/merchant_categorizer.dart';
import '../services/notification_alert_service.dart';
import '../services/receipt_ocr_pipeline.dart';
import '../services/transfer_matcher.dart';
import '../widgets/account_form_dialog.dart';

Future<bool?> openTransactionForm(
  BuildContext context, {
  required BudgetRepository repo,
  ExtractedReceipt? extracted,
  TransactionModel? existing,
  String sourceChannel = 'MANUAL',
  String? initialType,
}) {
  return Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => TransactionFormScreen(
        repo: repo,
        extracted: extracted,
        existing: existing,
        sourceChannel: sourceChannel,
        initialType: initialType,
      ),
    ),
  );
}

class TransactionFormScreen extends StatefulWidget {
  const TransactionFormScreen({
    super.key,
    required this.repo,
    this.extracted,
    this.existing,
    this.sourceChannel = 'MANUAL',
    this.initialType,
  });

  final BudgetRepository repo;
  final ExtractedReceipt? extracted;
  final TransactionModel? existing;
  final String sourceChannel;
  final String? initialType;

  @override
  State<TransactionFormScreen> createState() => _TransactionFormScreenState();
}

class _TransactionFormScreenState extends State<TransactionFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _amountCtrl = TextEditingController();
  final _merchantCtrl = TextEditingController();
  final _refCtrl = TextEditingController();

  ExtractedReceipt? _extracted;
  ReceiptModel? _existingReceipt;
  String? _receiptSignedUrl;

  String _type = 'EXPENSE';
  String _category = 'FOOD';
  String? _paymentMethod;
  String? _transferSubtype;
  String? _sourceAccountId;
  String? _destinationAccountId;
  DateTime _occurredAt = DateTime.now();
  bool _isPendingReview = false;
  bool _saving = false;
  bool _enhancingCloud = false;
  List<DedupMatch> _dupMatches = const [];
  String? _f4Hint;
  List<AccountModel> _accounts = const [];

  @override
  void initState() {
    super.initState();
    _extracted = widget.extracted;
    _initFields();
  }

  String? _validAccountId(String? id, List<AccountModel> accounts) {
    if (id == null) return null;
    return accounts.any((a) => a.id == id) ? id : null;
  }

  Future<void> _initFields() async {
    final accounts = await widget.repo.getAccounts();
    final existing = widget.existing;
    final e = _extracted;

    String type = widget.initialType ?? 'EXPENSE';
    String category = type == 'TRANSFER' ? 'TRANSFER' : 'FOOD';
    String? paymentMethod;
    String? transferSubtype = type == 'TRANSFER' ? 'DuitNow' : null;
    String? srcId = accounts.isNotEmpty ? accounts.first.id : null;
    String? dstId;
    String? f4Hint;
    bool pendingReview = false;
    ReceiptModel? existingReceipt;
    String? signedUrl;

    if (existing != null) {
      type = existing.type;
      _amountCtrl.text = existing.amountMyr.toStringAsFixed(2);
      _merchantCtrl.text = existing.merchantOrCounterparty ?? '';
      _refCtrl.text = existing.referenceId ?? '';
      _occurredAt = existing.occurredAt;
      srcId = _validAccountId(existing.sourceAccountId, accounts) ?? srcId;
      dstId = _validAccountId(existing.destinationAccountId, accounts);
      paymentMethod = kPaymentMethods.contains(existing.paymentMethod)
          ? existing.paymentMethod
          : null;
      transferSubtype = kTransferSubtypes.contains(existing.transferSubtype)
          ? existing.transferSubtype
          : (type == 'TRANSFER' ? 'DuitNow' : null);
      pendingReview = existing.isPendingReview;
      final rawCat = (existing.category ?? 'OTHER').toUpperCase();
      category = kTransactionCategories.contains(rawCat) ? rawCat : 'OTHER';

      existingReceipt =
          await widget.repo.getReceiptForTransaction(existing.id);
      if (existingReceipt?.storagePath != null) {
        signedUrl = await widget.repo
            .getReceiptSignedUrl(existingReceipt!.storagePath!);
      }
    } else if (e != null) {
      await _applyExtracted(e, accounts, (
        t,
        cat,
        pm,
        sub,
        sId,
        dId,
        hint,
      ) {
        type = t;
        category = cat;
        paymentMethod = pm;
        transferSubtype = sub;
        srcId = sId;
        dstId = dId;
        f4Hint = hint;
      });
    } else if (type == 'TRANSFER' && accounts.length >= 2) {
      dstId = accounts.firstWhere((a) => a.id != srcId).id;
    }

    List<DedupMatch> dupMatches = const [];
    if (existing == null && e != null && e.amountMyr > 0) {
      dupMatches = await widget.repo.findDuplicateMatches(
        amountMyr: e.amountMyr,
        occurredAt: _occurredAt,
        referenceId: e.referenceId,
        merchant: e.merchantOrCounterparty,
      );
    }

    if (!mounted) return;
    setState(() {
      _accounts = accounts;
      _type = type;
      _category = category;
      _paymentMethod = paymentMethod;
      _transferSubtype = transferSubtype;
      _sourceAccountId = _validAccountId(srcId, accounts);
      _destinationAccountId = _validAccountId(dstId, accounts);
      _f4Hint = f4Hint;
      _isPendingReview = pendingReview;
      _dupMatches = dupMatches;
      _existingReceipt = existingReceipt;
      _receiptSignedUrl = signedUrl;
    });
  }

  Future<void> _applyExtracted(
    ExtractedReceipt e,
    List<AccountModel> accounts,
    void Function(
      String type,
      String category,
      String? paymentMethod,
      String? transferSubtype,
      String? srcId,
      String? dstId,
      String? f4Hint,
    ) apply,
  ) async {
    var type = e.suggestedType;
    _amountCtrl.text = e.amountMyr > 0 ? e.amountMyr.toStringAsFixed(2) : '';
    _merchantCtrl.text = e.merchantOrCounterparty ?? '';
    _refCtrl.text = e.referenceId ?? '';
    _occurredAt = e.occurredAt ?? DateTime.now();

    final learned = await widget.repo.lookupLearnedCategory(
      e.merchantOrCounterparty,
    );
    final dirCat = MerchantCategorizer.suggestCategory(
      e.merchantOrCounterparty,
      fallback: 'OTHER',
    );
    final rawCat =
        (learned ?? (dirCat != 'OTHER' ? dirCat : e.suggestedCategory) ?? 'OTHER')
            .toUpperCase();
    var category = kTransactionCategories.contains(rawCat) ? rawCat : 'OTHER';

    final pm = kPaymentMethods.contains(e.paymentMethod) ? e.paymentMethod : null;
    var srcId = accounts.isNotEmpty ? accounts.first.id : null;
    String? dstId;
    String? f4Hint;

    final matchedSource =
        TransferMatcher.matchOwnerAccount(accounts, e.sourceInstitution);
    final matchedDest = TransferMatcher.matchOwnerAccount(
      accounts,
      e.receiverName ?? e.merchantOrCounterparty,
    );
    final profileMatch = TransferMatcher.matchesOwnerProfile(
      e.receiverName ?? e.merchantOrCounterparty,
      ownerDisplayName: widget.repo.userDisplayName,
      ownerEmail: widget.repo.userEmail,
    );

    if (matchedSource != null) {
      srcId = matchedSource.id;
    }

    if ((matchedDest != null && matchedDest.id != srcId) ||
        profileMatch ||
        e.kind == 'TRANSFER_CONFIRMATION' ||
        type == 'TRANSFER') {
      if (matchedDest != null && matchedDest.id != srcId) {
        dstId = matchedDest.id;
      } else if (accounts.length >= 2) {
        dstId = accounts.firstWhere((a) => a.id != srcId).id;
      }
      if (matchedDest != null || profileMatch || type == 'TRANSFER') {
        type = 'TRANSFER';
        category = 'TRANSFER';
        f4Hint = matchedDest != null
            ? 'Detected owner-to-owner transfer: ${matchedSource?.name ?? 'Source'} → ${matchedDest.name}'
            : 'Detected transfer to your own profile/account';
      }
    }

    final srcAcc = accounts.where((a) => a.id == srcId).firstOrNull;
    final dstAcc = accounts.where((a) => a.id == dstId).firstOrNull;
    final subtype = type == 'TRANSFER'
        ? (kTransferSubtypes.contains(e.transferSubtype)
            ? e.transferSubtype
            : TransferMatcher.inferTransferSubtype(
                source: srcAcc,
                destination: dstAcc,
                rawText: e.ocrRawText,
              ))
        : null;

    apply(type, category, pm, subtype, srcId, dstId, f4Hint);
  }

  Future<void> _enhanceWithCloudAi() async {
    final bytes = _extracted?.imageBytes;
    final mime = _extracted?.imageMimeType ?? 'image/jpeg';
    if (bytes == null) return;

    setState(() => _enhancingCloud = true);
    try {
      final cloud = await ReceiptOcrPipeline.process(
        repo: widget.repo,
        bytes: bytes,
        mimeType: mime,
        forceCloud: true,
      );
      if (!mounted) return;
      _extracted = cloud;
      await _applyExtracted(cloud, _accounts, (
        t,
        cat,
        pm,
        sub,
        sId,
        dId,
        hint,
      ) {
        setState(() {
          _type = t;
          _category = cat;
          _paymentMethod = pm;
          _transferSubtype = sub;
          _sourceAccountId = _validAccountId(sId, _accounts);
          _destinationAccountId = _validAccountId(dId, _accounts);
          _f4Hint = hint;
        });
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Cloud AI enhancement failed: $e')),
      );
    } finally {
      if (mounted) setState(() => _enhancingCloud = false);
    }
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

    if (widget.existing == null && !forceDuplicate) {
      final matches = await widget.repo.findDuplicateMatches(
        amountMyr: amount,
        occurredAt: _occurredAt,
        referenceId: _refCtrl.text,
        merchant: _merchantCtrl.text,
      );
      if (matches.isNotEmpty && mounted) {
        final top = matches.first;
        final choice = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Possible Duplicate Detected'),
            content: Text(
              'Matched: ${top.existing.merchantOrCounterparty ?? top.existing.type} '
              '(RM ${top.existing.amountMyr.toStringAsFixed(2)})\n'
              'Reason: ${top.reason}\n\n'
              'Would you like to merge this receipt into the existing transaction, or save separately?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop('cancel'),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop('separate'),
                child: const Text('Save separately'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop('merge'),
                child: const Text('Merge & enrich'),
              ),
            ],
          ),
        );
        if (choice == 'cancel' || choice == null) return;
        if (choice == 'separate') {
          return _save(forceDuplicate: true);
        }
        if (choice == 'merge') {
          setState(() => _saving = true);
          try {
            String? storagePath;
            if (_extracted?.imageBytes != null) {
              storagePath = await widget.repo.uploadReceiptImage(
                receiptId: const Uuid().v4(),
                bytes: _extracted!.imageBytes!,
                mimeType: _extracted!.imageMimeType ?? 'image/jpeg',
              );
            }
            await widget.repo.mergeIntoExistingTransaction(
              existing: top.existing,
              receipt: _extracted,
              receiptStoragePath: storagePath,
              newReferenceId: _refCtrl.text,
              newPaymentMethod: _paymentMethod,
              newMerchant: _merchantCtrl.text,
            );
            if (mounted) Navigator.of(context).pop(true);
            return;
          } finally {
            if (mounted) setState(() => _saving = false);
          }
        }
      }
    }

    setState(() => _saving = true);
    try {
      if (widget.existing != null) {
        await widget.repo.updateTransaction(
          existing: widget.existing!,
          type: _type,
          amountMyr: amount,
          sourceAccountId: _sourceAccountId,
          destinationAccountId:
              _type == 'TRANSFER' ? _destinationAccountId : null,
          merchantOrCounterparty: _merchantCtrl.text,
          category: _type == 'TRANSFER' ? 'TRANSFER' : _category,
          paymentMethod: _paymentMethod,
          transferSubtype: _type == 'TRANSFER' ? _transferSubtype : null,
          isPendingReview: false,
          referenceId: _refCtrl.text,
          occurredAt: _occurredAt,
        );
      } else {
        String? storagePath;
        if (_extracted?.imageBytes != null) {
          storagePath = await widget.repo.uploadReceiptImage(
            receiptId: const Uuid().v4(),
            bytes: _extracted!.imageBytes!,
            mimeType: _extracted!.imageMimeType ?? 'image/jpeg',
          );
        }
        await widget.repo.addTransaction(
          type: _type,
          amountMyr: amount,
          sourceAccountId: _sourceAccountId,
          destinationAccountId:
              _type == 'TRANSFER' ? _destinationAccountId : null,
          merchantOrCounterparty: _merchantCtrl.text,
          category: _type == 'TRANSFER' ? 'TRANSFER' : _category,
          sourceChannel: widget.sourceChannel,
          paymentMethod: _paymentMethod,
          transferSubtype: _type == 'TRANSFER' ? _transferSubtype : null,
          isPendingReview: false,
          referenceId: _refCtrl.text,
          occurredAt: _occurredAt,
          receipt: _extracted,
          receiptStoragePath: storagePath,
          skipDedupHash: forceDuplicate,
        );
      }

      if (_type == 'EXPENSE') {
        unawaited(
          NotificationAlertService.checkBudgetsAfterExpense(
            widget.repo,
            category: _category,
          ),
        );
      }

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
    final extracted = _extracted;
    final scheme = Theme.of(context).colorScheme;
    final isEdit = widget.existing != null;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          isEdit
              ? (_isPendingReview ? 'Review Captured Payment' : 'Edit Transaction')
              : (extracted != null
                  ? 'Confirm Extracted Receipt'
                  : 'Add Transaction'),
        ),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_receiptSignedUrl != null) ...[
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Image.network(
                      _receiptSignedUrl!,
                      height: 200,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('Receipt preview unavailable offline.'),
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.all(8),
                      child: Text(
                        'Encrypted Receipt Backup (Supabase Storage)',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (extracted != null) ...[
              Card(
                color: extracted.confidence >= 0.75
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
                            extracted.confidence >= 0.75
                                ? Icons.verified_outlined
                                : Icons.warning_amber_rounded,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${extracted.ocrEngine == 'ML_KIT' ? 'On-Device ML Kit' : extracted.ocrEngine == 'QR' ? 'DuitNow QR Decode' : 'Gemini Cloud AI'} · ${(extracted.confidence * 100).round()}% · ${extracted.kind}',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                          ),
                        ],
                      ),
                      if (extracted.confidence < 0.75) ...[
                        const SizedBox(height: 4),
                        const Text(
                          'Low confidence — verify every field or enhance with Cloud AI.',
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
                          '${extracted.lineItems.take(5).map((i) => '${i.description} (RM ${i.amount.toStringAsFixed(2)})').join(', ')}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                      if (extracted.imageBytes != null &&
                          extracted.ocrEngine != 'CLOUD_AI') ...[
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed:
                              _enhancingCloud ? null : _enhanceWithCloudAi,
                          icon: _enhancingCloud
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.auto_awesome, size: 16),
                          label: Text(
                            _enhancingCloud
                                ? 'Enhancing...'
                                : 'Enhance with Cloud AI',
                          ),
                        ),
                      ],
                      if (extracted.ocrRawText != null &&
                          extracted.ocrRawText!.isNotEmpty)
                        ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          title: const Text(
                            'View raw OCR text',
                            style: TextStyle(fontSize: 13),
                          ),
                          children: [
                            Text(
                              extracted.ocrRawText!,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (_existingReceipt?.ocrRawText != null &&
                _existingReceipt!.ocrRawText!.isNotEmpty) ...[
              ExpansionTile(
                title: const Text('Stored Receipt OCR Text'),
                children: [
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(
                      _existingReceipt!.ocrRawText!,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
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
            if (_dupMatches.isNotEmpty) ...[
              Card(
                color: scheme.errorContainer,
                child: ListTile(
                  leading: const Icon(Icons.copy_all),
                  title: const Text('Possible duplicate detected'),
                  subtitle: Text(_dupMatches.first.reason),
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
                    _transferSubtype ??= 'DuitNow';
                    if (_destinationAccountId == null && _accounts.length >= 2) {
                      _destinationAccountId = _accounts
                          .firstWhere((a) => a.id != _sourceAccountId)
                          .id;
                    }
                  } else if (_category == 'TRANSFER') {
                    _category = _type == 'INCOME' ? 'SALARY' : 'FOOD';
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
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              enableInlinePrediction: false,
              smartDashesType: SmartDashesType.disabled,
              smartQuotesType: SmartQuotesType.disabled,
              inputFormatters: [
                AntiResurrectionInputFormatter.forController(_amountCtrl),
              ],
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
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              enableInlinePrediction: false,
              smartDashesType: SmartDashesType.disabled,
              smartQuotesType: SmartQuotesType.disabled,
              inputFormatters: [
                AntiResurrectionInputFormatter.forController(_merchantCtrl),
              ],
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
                key: ValueKey('src_${_accounts.length}_$_sourceAccountId'),
                initialValue: _validAccountId(_sourceAccountId, _accounts),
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
                  key: ValueKey('dst_${_accounts.length}_$_destinationAccountId'),
                  initialValue:
                      _validAccountId(_destinationAccountId, _accounts),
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
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: ValueKey('sub_$_transferSubtype'),
                  initialValue: _transferSubtype ?? 'DuitNow',
                  decoration: const InputDecoration(
                    labelText: 'Transfer Type (F4)',
                    border: OutlineInputBorder(),
                  ),
                  items: kTransferSubtypes
                      .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                      .toList(),
                  onChanged: (v) => setState(() => _transferSubtype = v),
                ),
              ],
            ],
            if (_type != 'TRANSFER') ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: ValueKey('cat_$_category'),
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
            DropdownButtonFormField<String?>(
              key: ValueKey('pm_$_paymentMethod'),
              initialValue: _paymentMethod,
              decoration: const InputDecoration(
                labelText: 'Payment Method (optional)',
                border: OutlineInputBorder(),
              ),
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('Unspecified'),
                ),
                ...kPaymentMethods.map(
                  (m) => DropdownMenuItem<String?>(value: m, child: Text(m)),
                ),
              ],
              onChanged: (v) => setState(() => _paymentMethod = v),
            ),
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
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              enableInlinePrediction: false,
              smartDashesType: SmartDashesType.disabled,
              smartQuotesType: SmartQuotesType.disabled,
              inputFormatters: [
                AntiResurrectionInputFormatter.forController(_refCtrl),
              ],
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
              label: Text(
                _saving
                    ? 'Saving...'
                    : (isEdit ? 'Update Transaction' : 'Save Transaction'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
