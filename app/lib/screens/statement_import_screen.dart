import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/budget_repository.dart';
import '../data/db_scope.dart';
import '../data/models.dart';
import '../services/statement_parser.dart';

/// Import a CSV statement (Maybank2u, CIMB Clicks, e-wallet exports).
/// Parses on-device, previews rows, and imports into an account with
/// dedup protecting against re-importing the same statement.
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
  bool _importing = false;
  int _imported = 0;
  int _duplicates = 0;

  Future<void> _pickFile() async {
    setState(() {
      _error = null;
      _result = null;
      _fileName = null;
      _imported = 0;
      _duplicates = 0;
    });
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['csv', 'txt'],
      );
      if (picked.isEmpty) return;
      final file = picked.first;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        setState(() => _error = 'Could not read the file.');
        return;
      }
      final contents = utf8.decode(bytes, allowMalformed: true);
      final result = statementParser.parseCsv(contents);
      setState(() {
        _result = result;
        _fileName = file.name;
      });
    } on StatementImportException catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = 'Could not read file: $e');
    }
  }

  Future<void> _import(BudgetRepository repo) async {
    final result = _result;
    final accountId = _selectedAccountId;
    if (result == null || accountId == null) return;
    setState(() => _importing = true);
    var imported = 0;
    var duplicates = 0;
    try {
      for (final row in result.rows) {
        // Dedup key for statement rows: date+description+amount — stable
        // across re-imports of the same statement.
        final dedupKey =
            'stmt:${row.date.toIso8601String().substring(0, 10)}:'
            '${row.description.trim().toLowerCase()}:'
            '${row.amount.toStringAsFixed(2)}:${row.direction}';
        if (await repo.hasDuplicateTransaction(dedupKey)) {
          duplicates++;
          continue;
        }
        await repo.addTransaction(
          type: row.direction == 'IN' ? 'INCOME' : 'EXPENSE',
          amountMyr: row.amount,
          sourceAccountId: accountId,
          merchantOrCounterparty: row.description,
          category: 'OTHER',
          sourceChannel: 'IMPORT',
          referenceId: null,
          occurredAt: row.date,
          dedupHashOverride: dedupKey,
        );
        imported++;
      }
      setState(() {
        _imported = imported;
        _duplicates = duplicates;
      });
    } catch (e) {
      setState(() => _error = 'Import failed: $e');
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
        title: const Text('Import statement'),
        leading: BackButton(onPressed: () => context.pop()),
      ),
      body: StreamBuilder<List<AccountModel>>(
        stream: repo.watchAccounts(),
        builder: (context, snapshot) {
          final accounts = snapshot.data ?? const <AccountModel>[];
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                'Import a CSV statement from Maybank2u, CIMB Clicks, or '
                'your e-wallet. Everything parses on your device; '
                're-importing the same statement is automatically skipped.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: _importing ? null : _pickFile,
                icon: const Icon(Icons.upload_file),
                label: Text(_fileName == null
                    ? 'Choose CSV file'
                    : _fileName!),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style:
                      TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              if (_result != null) ...[
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  initialValue: _selectedAccountId,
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
                      subtitle: Text(row.date.toLocal().toString().substring(0, 10)),
                      trailing: Text(
                        '${row.direction == 'IN' ? '+' : '-'}'
                        'RM ${row.amount.toStringAsFixed(2)}',
                      ),
                    )),
                if (_result!.rows.length > 8)
                  Padding(
                    padding: const EdgeInsets.only(left: 16),
                    child: Text(
                        '…and ${_result!.rows.length - 8} more'),
                  ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _importing || _selectedAccountId == null
                      ? null
                      : () => _import(repo),
                  icon: _importing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download),
                  label: Text(_importing
                      ? 'Importing…'
                      : 'Import ${_result!.rows.length} transactions'),
                ),
                if (_imported > 0 || _duplicates > 0) ...[
                  const SizedBox(height: 16),
                  Text(
                    'Imported $_imported transactions'
                    '${_duplicates > 0 ? ' · $_duplicates duplicates skipped' : ''}.',
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.primary),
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
