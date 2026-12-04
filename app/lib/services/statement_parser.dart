import 'dart:convert';

/// Statement row parsed from a bank/e-wallet export.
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
  final List<int> skippedLines; // 1-based line numbers
}

/// Parses CSV statements from Malaysian banks and e-wallets.
///
/// Supported formats (auto-detected per line, tolerating headers and
/// bank chrome):
/// - Maybank2u savings/current: `Date,Description,Amount,Balance`
/// - CIMB Clicks: `Transaction Date,Description,Amount` (Dr/Cr suffix)
/// - Generic 3-4 column: date, description, amount[, balance]
///
/// Amount signs: parentheses like "(45.20)", minus "-45.20", or
/// trailing "Dr"/"Cr" markers are all handled.
StatementParser statementParser = StatementParser();

class StatementParser {
  /// Parses a full CSV file's contents. Lines that don't match any
  /// known shape (headers, separators, footers) are skipped and
  /// reported, not fatal.
  StatementImportResult parseCsv(String contents) {
    final lines = const LineSplitter().convert(contents);
    final rows = <StatementRow>[];
    final skipped = <int>[];

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) {
        continue;
      }
      final row = _parseLine(line);
      if (row == null) {
        skipped.add(i + 1);
      } else {
        rows.add(row);
      }
    }

    if (rows.isEmpty) {
      throw StatementImportException(
          'No transaction rows found — is this a bank statement CSV?');
    }
    return StatementImportResult(rows: rows, skippedLines: skipped);
  }

  StatementRow? _parseLine(String line) {
    // Split on commas, honoring quoted fields.
    final cells = _splitCsvLine(line);
    if (cells.length < 3) return null;

    // Try each (dateIdx, descIdx, amountIdx, balanceIdx) shape.
    final shapes = [
      [0, 1, 2, 3], // Date, Description, Amount, Balance
      [1, 2, 0, 4], // CIMB: ref, date, desc, amount, balance
      [1, 3, 2, null], // some e-wallet exports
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

    // Reject header lines that made it here.
    if (_looksLikeHeader(description)) return null;

    final (amount, direction) = _parseAmount(cells[amountIdx].trim());
    if (amount == null) return null;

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
    // 31/12/2026, 31-12-2026, 2026-12-31, 31 Dec 2026, 31DEC2026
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
            '${match.group(1)}-${_pad(match.group(2)!)}-${_pad(match.group(3)!)}');
      }
      if (pattern == patterns[0]) {
        final d = int.parse(match.group(1)!);
        final m = int.parse(match.group(2)!);
        final y = int.parse(match.group(3)!);
        return DateTime(y, m, d);
      }
      // "31 Dec 2026" style
      final month = _monthFromName(match.group(2)!);
      if (month == null) return null;
      return DateTime(int.parse(match.group(3)!), month,
          int.parse(match.group(1)!));
    }
    return null;
  }

  String _pad(String s) => s.padLeft(2, '0');

  int? _monthFromName(String name) {
    const months = [
      'jan', 'feb', 'mar', 'apr', 'may', 'jun',
      'jul', 'aug', 'sep', 'oct', 'nov', 'dec'
    ];
    final idx = months.indexOf(name.toLowerCase().substring(0, 3));
    return idx < 0 ? null : idx + 1;
  }

  /// Returns (absolute amount, direction). Handles:
  /// -45.20 | (45.20) | 45.20- | 45.20 Dr | 45.20 Cr | +45.20
  /// Positive unmarked amounts are credits (IN) — bank statement
  /// convention: credits increase the account balance.
  (double?, String) _parseAmount(String raw) {
    var text = raw.replaceAll(' ', '').replaceAll(',', '');
    String direction = 'IN';

    if (text.isEmpty) return (null, direction);

    // Trailing Dr/Cr marker (CIMB style).
    if (text.toLowerCase().endsWith('cr')) {
      direction = 'IN';
      text = text.substring(0, text.length - 2);
    } else if (text.toLowerCase().endsWith('dr')) {
      direction = 'OUT';
      text = text.substring(0, text.length - 2);
    }

    // Parentheses = negative.
    var negative = false;
    if (text.startsWith('(') && text.endsWith(')')) {
      negative = true;
      text = text.substring(1, text.length - 1);
    }

    // Trailing minus (some European-style exports).
    if (text.endsWith('-')) {
      negative = true;
      text = text.substring(0, text.length - 1);
    }
    if (text.startsWith('+')) {
      text = text.substring(1);
    }

    final value = double.tryParse(text);
    if (value == null) return (null, direction);
    if (negative || text.startsWith('-')) {
      // Negative amount in a bank statement = debit = money out.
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
