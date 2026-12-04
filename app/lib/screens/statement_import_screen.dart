import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/budget_repository.dart';
import '../data/db_scope.dart';
import '../data/models.dart';
import '../services/merchant_categorizer.dart';
import '../services/statement_parser.dart';
import '../services/transfer_matcher.dart';

/// Multi-format statement importer (CSV, Excel .xlsx, and PDF) for Malaysian
/// banks & e-wallets (Maybank2u, CIMB Clicks, TNG, GXBank).
class StatementImportScreen extends StatefulWidget {
  const StatementImportScreen({super.key});

  @override
  State<StatementImportScreen> createState() => _StatementImportScreenState();
}

class _StatementImportScreenState extends State<StatementImportScreen> {
  StatementImportResult? _result;
  String? _fileName;
  String? _error;
  String? _selectedAccountId;
  bool _parsing = false;
  bool _importing = false;
  int _imported = 0;
  int _duplicates = 0;
  int _transfersDetected = 0;

  Future<void> _pickFile(BudgetRepository repo) async {
    setState(() {
      _error = null;
      _result = null;
      _fileName = null;
      _imported = 0;
      _duplicates = 0;
      _transfersDetected = 0;
      _parsing = true;
    });
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['csv', 'txt', 'xlsx', 'pdf'],
      );
      if (picked.isEmpty) {
        setState(() => _parsing = false);
        return;
      }
      final file = picked.first;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        setState(() {
          _error = 'Could not read the file.';
          _parsing = false;
        });
        return;
      }

      final lowerName = file.name.toLowerCase();
      final StatementImportResult result;
      if (lowerName.endsWith('.xlsx')) {
        result = statementParser.parseExcel(bytes);
      } else if (lowerName.endsWith('.pdf')) {
        result = await statementParser.parsePdfViaCloud(repo, bytes);
      } else {
        final contents = utf8.decode(bytes, allowMalformed: true);
        result = statementParser.parseCsv(contents);
      }

      if (!mounted) return;
      setState(() {
        _result = result;
        _fileName = file.name;
      });
    } on StatementImportException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not parse file: $e');
    } finally {
      if (mounted) setState(() => _parsing = false);
    }
  }

  Future<void> _import(
    BudgetRepository repo,
    List<AccountModel> accounts,
  ) async {
    final result = _result;
    final accountId = _selectedAccountId;
    if (result == null || accountId == null) return;

    setState(() => _importing = true);
    var imported = 0;
    var duplicates = 0;
    var transfersDetected = 0;

    try {
      final selectedAccount =
          accounts.where((a) => a.id == accountId).firstOrNull;
      for (final row in result.rows) {
        final dedupKey =
            'stmt:${row.date.toIso8601String().substring(0, 10)}:'
            '${row.description.trim().toLowerCase()}:'
            '${row.amount.toStringAsFixed(2)}:${row.direction}';
        if (await repo.hasDuplicateTransaction(dedupKey)) {
          duplicates++;
          continue;
        }

        // F4: Detect owner-to-owner transfers from imported description
        final otherAccount = TransferMatcher.matchOwnerAccount(
          accounts.where((a) => a.id != accountId).toList(),
          row.description,
        );
        final matchesProfile = TransferMatcher.matchesOwnerProfile(
          row.description,
          ownerDisplayName: repo.userDisplayName,
          ownerEmail: repo.userEmail,
        );
        final looksTransferDesc = RegExp(
          r'\b(transfer|duitnow|ibg|instapay|top up|reload)\b',
          caseSensitive: false,
        ).hasMatch(row.description);

        if (row.direction == 'OUT' &&
            otherAccount != null &&
            (looksTransferDesc || matchesProfile)) {
          await repo.addTransaction(
            type: 'TRANSFER',
            amountMyr: row.amount,
            sourceAccountId: accountId,
            destinationAccountId: otherAccount.id,
            merchantOrCounterparty: row.description,
            category: 'TRANSFER',
            sourceChannel: 'IMPORT',
            transferSubtype: TransferMatcher.inferTransferSubtype(
              source: selectedAccount,
              destination: otherAccount,
              rawText: row.description,
            ),
            occurredAt: row.date,
            dedupHashOverride: dedupKey,
          );
          transfersDetected++;
          imported++;
          continue;
        }

        final learned = await repo.lookupLearnedCategory(row.description);
        final category = row.direction == 'IN'
            ? (learned ?? 'SALARY')
            : (learned ??
                MerchantCategorizer.suggestCategory(
                  row.description,
                  fallback: 'OTHER',
                ));

        await repo.addTransaction(
          type: row.direction == 'IN' ? 'INCOME' : 'EXPENSE',
          amountMyr: row.amount,
          sourceAccountId: accountId,
          merchantOrCounterparty: row.description,
          category: category,
          sourceChannel: 'IMPORT',
          occurredAt: row.date,
          dedupHashOverride: dedupKey,
        );
        imported++;
      }

      if (!mounted) return;
      setState(() {
        _imported = imported;
        _duplicates = duplicates;
        _transfersDetected = transfersDetected;
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Import failed: $e');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = DatabaseScope.maybeOf(context);
    if (repo == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Import Statement'),
        leading: BackButton(onPressed: () => context.pop()),
      ),
      body: StreamBuilder<List<AccountModel>>(
        stream: repo.watchAccounts(),
        builder: (context, snapshot) {
          final accounts = snapshot.data ?? const <AccountModel>[];
          final validSelected =
              accounts.any((a) => a.id == _selectedAccountId)
                  ? _selectedAccountId
                  : null;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                'Import a CSV, Excel (.xlsx), or PDF statement from Maybank2u, '
                'CIMB Clicks, TNG eWallet, or GXBank. Categories and '
                'owner-to-owner transfers are detected automatically, and '
                'duplicates are skipped.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: (_importing || _parsing)
                    ? null
                    : () => _pickFile(repo),
                icon: const Icon(Icons.upload_file),
                label: Text(
                  _parsing
                      ? 'Parsing statement...'
                      : (_fileName ?? 'Choose CSV, Excel (.xlsx), or PDF'),
                ),
              ),
              if (_parsing) ...[
                const SizedBox(height: 8),
                const LinearProgressIndicator(),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              if (_result != null) ...[
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  key: ValueKey('stmt_acc_${accounts.length}_$validSelected'),
                  initialValue: validSelected,
                  decoration: const InputDecoration(
                    labelText: 'Import into account',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final account in accounts)
                      DropdownMenuItem(
                        value: account.id,
                        child: Text(account.name),
                      ),
                  ],
                  onChanged: (v) => setState(() => _selectedAccountId = v),
                ),
                const SizedBox(height: 16),
                Text(
                  '${_result!.rows.length} transactions found'
                  '${_result!.skippedLines.isNotEmpty ? ' · ${_result!.skippedLines.length} lines skipped (headers etc.)' : ''}',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                ..._result!.rows.take(8).map((row) => ListTile(
                      dense: true,
                      leading: Icon(
                        row.direction == 'IN'
                            ? Icons.south_west
                            : Icons.north_east,
                        color: row.direction == 'IN'
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).colorScheme.error,
                      ),
                      title: Text(
                        row.description,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${row.date.toLocal().toString().substring(0, 10)} · '
                        '${MerchantCategorizer.suggestCategory(row.description)}',
                      ),
                      trailing: Text(
                        '${row.direction == 'IN' ? '+' : '-'}'
                        'RM ${row.amount.toStringAsFixed(2)}',
                      ),
                    )),
                if (_result!.rows.length > 8)
                  Padding(
                    padding: const EdgeInsets.only(left: 16),
                    child: Text('…and ${_result!.rows.length - 8} more'),
                  ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _importing || validSelected == null
                      ? null
                      : () => _import(repo, accounts),
                  icon: _importing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download),
                  label: Text(
                    _importing
                        ? 'Importing…'
                        : 'Import ${_result!.rows.length} transactions',
                  ),
                ),
                if (_imported > 0 || _duplicates > 0) ...[
                  const SizedBox(height: 16),
                  Text(
                    'Imported $_imported transactions'
                    '${_transfersDetected > 0 ? ' ($_transfersDetected auto-classified as owner transfer)' : ''}'
                    '${_duplicates > 0 ? ' · $_duplicates duplicates skipped' : ''}.',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ],
              ],
            ],
          );
        },
      ),
    );
  }
}
