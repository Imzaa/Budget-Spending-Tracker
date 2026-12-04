import 'dart:convert';
import 'dart:typed_data';

import 'package:excel/excel.dart';

import '../data/budget_repository.dart';

/// Statement row parsed from a bank/e-wallet export (CSV, XLSX, or PDF).
class StatementRow {
  StatementRow({
    required this.date,
    required this.description,
    required this.amount,
    required this.direction, // 'OUT' | 'IN'
    this.balance,
  });

  final DateTime date;
  final String description;
  final double amount;
  final String direction;
  final double? balance;
}

class StatementImportException implements Exception {
  StatementImportException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Result of an import run.
class StatementImportResult {
  StatementImportResult({
    required this.rows,
    required this.skippedLines,
  });

  final List<StatementRow> rows;
  final List<int> skippedLines; // 1-based line/row numbers
}

/// Parsed Malaysian bank/e-wallet email notification.
class ParsedEmailTransaction {
  const ParsedEmailTransaction({
    required this.amountMyr,
    required this.direction, // 'EXPENSE' | 'INCOME'
    this.merchant,
    this.referenceId,
    this.institution,
    this.paymentMethod,
  });

  final double amountMyr;
  final String direction;
  final String? merchant;
  final String? referenceId;
  final String? institution;
  final String? paymentMethod;
}

/// Parses CSV, Excel (.xlsx), and PDF bank/e-wallet statements plus
/// Malaysian bank/e-wallet email notification bodies.
StatementParser statementParser = StatementParser();

class StatementParser {
  /// Parses a full CSV file's contents.
  StatementImportResult parseCsv(String contents) {
    final lines = const LineSplitter().convert(contents);
    final rows = <StatementRow>[];
    final skipped = <int>[];

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) continue;
      final cells = _splitCsvLine(line);
      final row = _parseCells(cells);
      if (row == null) {
        skipped.add(i + 1);
      } else {
        rows.add(row);
      }
    }

    if (rows.isEmpty) {
      throw StatementImportException(
        'No transaction rows found — is this a bank statement CSV?',
      );
    }
    return StatementImportResult(rows: rows, skippedLines: skipped);
  }

  /// Parses an Excel (.xlsx) bank/e-wallet statement using pure-Dart `excel`.
  StatementImportResult parseExcel(Uint8List bytes) {
    final Excel workbook;
    try {
      workbook = Excel.decodeBytes(bytes);
    } catch (e) {
      throw StatementImportException(
        'Could not decode Excel file (.xlsx required): $e',
      );
    }

    final rows = <StatementRow>[];
    final skipped = <int>[];
    var rowNumber = 0;

    for (final sheet in workbook.tables.values) {
      for (final rawRow in sheet.rows) {
        rowNumber++;
        final cells = rawRow
            .map((cell) => _cellToString(cell?.value))
            .where((s) => s.isNotEmpty)
            .toList();
        if (cells.length < 3) {
          if (cells.isNotEmpty) skipped.add(rowNumber);
          continue;
        }
        final row = _parseCells(cells);
        if (row == null) {
          skipped.add(rowNumber);
        } else {
          rows.add(row);
        }
      }
    }

    if (rows.isEmpty) {
      throw StatementImportException(
        'No transaction rows found in Excel sheets.',
      );
    }
    return StatementImportResult(rows: rows, skippedLines: skipped);
  }

  /// Parses a PDF bank/e-wallet statement via the `extract-receipt` Edge Function.
  Future<StatementImportResult> parsePdfViaCloud(
    BudgetRepository repo,
    Uint8List bytes,
  ) async {
    final rawRows = await repo.extractPdfStatement(bytes: bytes);
    final rows = <StatementRow>[];
    final skipped = <int>[];

    for (var i = 0; i < rawRows.length; i++) {
      final item = rawRows[i];
      final date = _parseDate((item['date'] ?? '').toString().trim());
      final desc = (item['description'] ?? '').toString().trim();
      final amt = (item['amount'] as num?)?.toDouble() ??
          double.tryParse((item['amount'] ?? '').toString());
      final dir = (item['direction'] ?? 'OUT').toString().toUpperCase();
      if (date == null || desc.isEmpty || amt == null || amt <= 0) {
        skipped.add(i + 1);
        continue;
      }
      rows.add(
        StatementRow(
          date: date,
          description: desc,
          amount: amt.abs(),
          direction: dir == 'IN' ? 'IN' : 'OUT',
        ),
      );
    }

    if (rows.isEmpty) {
      throw StatementImportException(
        'No transaction rows extracted from the PDF statement.',
      );
    }
    return StatementImportResult(rows: rows, skippedLines: skipped);
  }

  /// On-device parser for Malaysian bank/e-wallet notification emails
  /// (Maybank2u, CIMB OCTO, TNG eWallet, GXBank, Grab, Shopee, Public Bank, RHB, HLB).
  ParsedEmailTransaction? parseNotificationEmailText(
    String body, {
    String from = '',
  }) {
    final text = body.trim();
    if (text.isEmpty) return null;

    final amountMatch = RegExp(
      r'(?:RM|MYR)\s*([\d,]+(?:\.\d{2})?)',
      caseSensitive: false,
    ).firstMatch(text);
    if (amountMatch == null) return null;

    final amount = double.tryParse(amountMatch.group(1)!.replaceAll(',', ''));
    if (amount == null || amount <= 0) return null;

    final combined = '$from $text'.toLowerCase();
    String? institution;
    String paymentMethod = 'FPX';
    if (combined.contains('maybank') || combined.contains('mae')) {
      institution = 'Maybank';
      paymentMethod = 'DuitNow';
    } else if (combined.contains('cimb') || combined.contains('octo')) {
      institution = 'CIMB';
      paymentMethod = 'DuitNow';
    } else if (combined.contains('tng') || combined.contains('touch')) {
      institution = 'Touch \'n Go eWallet';
      paymentMethod = 'E-Wallet';
    } else if (combined.contains('gxbank')) {
      institution = 'GXBank';
      paymentMethod = 'DuitNow';
    } else if (combined.contains('grab')) {
      institution = 'GrabPay';
      paymentMethod = 'E-Wallet';
    } else if (combined.contains('shopee')) {
      institution = 'ShopeePay';
      paymentMethod = 'E-Wallet';
    } else if (combined.contains('public bank') || combined.contains('pbengage')) {
      institution = 'Public Bank';
    } else if (combined.contains('rhb')) {
      institution = 'RHB';
    } else if (combined.contains('hong leong') || combined.contains('hlb')) {
      institution = 'Hong Leong Bank';
    }

    final merchantMatch = RegExp(
      r'(?:paid to|transfer to|order from|to|at|merchant|beneficiary)\s*:?\s*([A-Z0-9 .&\x27\/-]{2,50})',
      caseSensitive: false,
    ).firstMatch(text);
    var merchant = merchantMatch?.group(1)?.trim();
    if (merchant != null) {
      merchant = merchant
          .replaceAll(
            RegExp(r'\b(via|on|ref|reference|date|time|status)\b.*$',
                caseSensitive: false),
            '',
          )
          .trim();
      if (merchant.length < 2) merchant = null;
    }

    final refMatch = RegExp(
      r'(?:ref(?:erence)?(?:\s*no\.?)?|txn\s*id|order\s*(?:id|sn)|duitnow\s*ref|fpx\s*ref)[\s:#-]*([A-Z0-9-]{6,32})',
      caseSensitive: false,
    ).firstMatch(text);

    final isIncoming = RegExp(
      r'\b(received|credited|incoming|deposit|refund)\b',
      caseSensitive: false,
    ).hasMatch(text);

    return ParsedEmailTransaction(
      amountMyr: amount,
      direction: isIncoming ? 'INCOME' : 'EXPENSE',
      merchant: merchant,
      referenceId: refMatch?.group(1)?.trim(),
      institution: institution,
      paymentMethod: paymentMethod,
    );
  }

  String _cellToString(CellValue? value) {
    if (value == null) return '';
    return switch (value) {
      TextCellValue(:final value) => value.text ?? value.toString(),
      IntCellValue(:final value) => value.toString(),
      DoubleCellValue(:final value) => value.toString(),
      DateCellValue(:final year, :final month, :final day) =>
        '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}',
      DateTimeCellValue(:final year, :final month, :final day) =>
        '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}',
      BoolCellValue(:final value) => value.toString(),
      FormulaCellValue(:final formula) => formula,
      _ => value.toString(),
    }.trim();
  }

  StatementRow? _parseCells(List<String> cells) {
    if (cells.length < 3) return null;
    final shapes = [
      [0, 1, 2, 3], // Date, Description, Amount, Balance
      [1, 2, 0, 4], // CIMB: ref, date, desc, amount, balance
      [1, 3, 2, null], // some e-wallet exports
      [0, 1, 3, 4], // Date, Description, Debit/Credit split fallback
    ];
    for (final shape in shapes) {
      final row = _tryShape(cells, shape);
      if (row != null) return row;
    }
    return null;
  }

  StatementRow? _tryShape(List<String> cells, List<int?> shape) {
    final dateIdx = shape[0]!;
    final descIdx = shape[1]!;
    final amountIdx = shape[2]!;
    final balanceIdx = shape[3];

    if (dateIdx >= cells.length ||
        descIdx >= cells.length ||
        amountIdx >= cells.length) {
      return null;
    }

    final date = _parseDate(cells[dateIdx].trim());
    if (date == null) return null;

    final description = cells[descIdx].trim();
    if (description.isEmpty) return null;
    if (_looksLikeHeader(description)) return null;

    final (amount, direction) = _parseAmount(cells[amountIdx].trim());
    if (amount == null || amount <= 0) return null;

    double? balance;
    if (balanceIdx != null && balanceIdx < cells.length) {
      balance = double.tryParse(cells[balanceIdx].trim().replaceAll(',', ''));
    }

    return StatementRow(
      date: date,
      description: description,
      amount: amount,
      direction: direction,
      balance: balance,
    );
  }

  DateTime? _parseDate(String raw) {
    final patterns = [
      RegExp(r'^(\d{1,2})[/\-.](\d{1,2})[/\-.](\d{4})$'),
      RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$'),
      RegExp(r'^(\d{1,2})\s+([A-Za-z]{3,})\s+(\d{4})$'),
    ];
    for (final pattern in patterns) {
      final match = pattern.firstMatch(raw);
      if (match == null) continue;
      if (pattern == patterns[1]) {
        return DateTime.tryParse(
          '${match.group(1)}-${_pad(match.group(2)!)}-${_pad(match.group(3)!)}',
        );
      }
      if (pattern == patterns[0]) {
        final d = int.parse(match.group(1)!);
        final m = int.parse(match.group(2)!);
        final y = int.parse(match.group(3)!);
        return DateTime(y, m, d);
      }
      final month = _monthFromName(match.group(2)!);
      if (month == null) return null;
      return DateTime(
        int.parse(match.group(3)!),
        month,
        int.parse(match.group(1)!),
      );
    }
    return null;
  }

  String _pad(String s) => s.padLeft(2, '0');

  int? _monthFromName(String name) {
    const months = [
      'jan',
      'feb',
      'mar',
      'apr',
      'may',
      'jun',
      'jul',
      'aug',
      'sep',
      'oct',
      'nov',
      'dec',
    ];
    final idx = months.indexOf(name.toLowerCase().substring(0, 3));
    return idx < 0 ? null : idx + 1;
  }

  (double?, String) _parseAmount(String raw) {
    var text = raw.replaceAll(' ', '').replaceAll(',', '');
    var direction = 'IN';

    if (text.isEmpty) return (null, direction);

    if (text.toLowerCase().endsWith('cr')) {
      direction = 'IN';
      text = text.substring(0, text.length - 2);
    } else if (text.toLowerCase().endsWith('dr')) {
      direction = 'OUT';
      text = text.substring(0, text.length - 2);
    }

    var negative = false;
    if (text.startsWith('(') && text.endsWith(')')) {
      negative = true;
      text = text.substring(1, text.length - 1);
    }

    if (text.endsWith('-')) {
      negative = true;
      text = text.substring(0, text.length - 1);
    }
    if (text.startsWith('+')) {
      text = text.substring(1);
    }
    text = text.replaceFirst(RegExp(r'^(RM|MYR)', caseSensitive: false), '');

    final value = double.tryParse(text);
    if (value == null) return (null, direction);
    if (negative || text.startsWith('-')) {
      return (value.abs(), 'OUT');
    }
    return (value.abs(), direction);
  }

  bool _looksLikeHeader(String text) {
    final lower = text.toLowerCase();
    return lower.contains('description') ||
        lower.contains('particulars') ||
        lower.contains('transaction details') ||
        lower.contains('narration');
  }

  List<String> _splitCsvLine(String line) {
    final cells = <String>[];
    var inQuotes = false;
    final buffer = StringBuffer();
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (ch == '"') {
        inQuotes = !inQuotes;
        continue;
      }
      if (ch == ',' && !inQuotes) {
        cells.add(buffer.toString());
        buffer.clear();
      } else {
        buffer.write(ch);
      }
    }
    cells.add(buffer.toString());
    return cells;
  }
}
