import 'dart:convert';

import '../data/models.dart';
import 'merchant_categorizer.dart';

/// Layout-aware parser for Malaysian physical thermal receipts and
/// bank/e-wallet DuitNow confirmation screens (Maybank/MAE, CIMB OCTO,
/// Touch 'n Go eWallet, GXBank, GrabPay, Public Bank, RHB, Hong Leong).
class MalaysianReceiptParser {
  MalaysianReceiptParser._();

  static ExtractedReceipt parseOcrText(
    String rawText, {
    String? ownerDisplayName,
    String? ownerEmail,
  }) {
    final normalized = rawText.replaceAll('\r\n', '\n').trim();
    final lines = normalized
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final institution = _detectInstitution(normalized);
    final isTransferLayout = _looksLikeTransfer(normalized);
    final isIncoming = _looksIncoming(normalized);
    final paymentMethod = _detectPaymentMethod(normalized, institution);

    final amount = _extractTotalAmount(lines, normalized);
    final sst = _extractTaxAmount(
      lines,
      RegExp(r'\b(sst|gst|service\s*tax|tax)\b', caseSensitive: false),
    );
    final serviceCharge = _extractTaxAmount(
      lines,
      RegExp(r'\b(service\s*(?:charge|chg)|svc\s*chg)\b', caseSensitive: false),
    );
    final referenceId = _extractReferenceId(normalized);
    final occurredAt = _extractDateTime(normalized);
    final (senderName, receiverName) = _extractSenderReceiver(lines);
    final merchant = _extractMerchant(
      lines: lines,
      receiverName: receiverName,
      institution: institution,
      isTransfer: isTransferLayout,
    );
    final lineItems = _extractLineItems(lines);

    String suggestedType = 'EXPENSE';
    String kind = isTransferLayout
        ? 'TRANSFER_CONFIRMATION'
        : (institution != null ? 'PAYMENT_CONFIRMATION' : 'RECEIPT');

    if (isIncoming && !isTransferLayout) {
      suggestedType = 'INCOME';
    }

    // F4: Same-owner transfer detection on OCR text
    final lower = normalized.toLowerCase();
    final sameOwnerByProfile = _matchesOwner(
      receiverName ?? merchant,
      ownerDisplayName,
      ownerEmail,
    );
    final sameSenderReceiver = senderName != null &&
        receiverName != null &&
        senderName.toLowerCase().trim() == receiverName.toLowerCase().trim();
    final ownWalletReload = lower.contains('top up') ||
        lower.contains('top-up') ||
        lower.contains('reload ewallet') ||
        lower.contains('own account') ||
        lower.contains('akaun sendiri');

    if (sameOwnerByProfile || sameSenderReceiver || ownWalletReload) {
      suggestedType = 'TRANSFER';
      kind = 'TRANSFER_CONFIRMATION';
    }

    String? transferSubtype;
    if (suggestedType == 'TRANSFER') {
      if (ownWalletReload ||
          (institution != null &&
              institution.toLowerCase().contains('touch'))) {
        transferSubtype = 'E-Wallet Top-Up';
      } else if (lower.contains('ibg') || lower.contains('instapay')) {
        transferSubtype = 'IBG/InstaPay';
      } else {
        transferSubtype = 'DuitNow';
      }
    }

    final suggestedCategory = suggestedType == 'TRANSFER'
        ? 'TRANSFER'
        : suggestedType == 'INCOME'
            ? 'SALARY'
            : MerchantCategorizer.suggestCategory(
                merchant ?? normalized,
                fallback: 'OTHER',
              );

    // Honest confidence score
    var confidence = 0.2;
    if (amount > 0) confidence += 0.35;
    if (merchant != null && merchant.isNotEmpty) confidence += 0.2;
    if (referenceId != null || occurredAt != null) confidence += 0.1;
    if (institution != null || lineItems.isNotEmpty) confidence += 0.15;
    if (confidence > 0.96) confidence = 0.96;

    final jsonMap = <String, dynamic>{
      'kind': kind,
      'merchant_or_counterparty': merchant,
      'amount_myr': amount,
      if (occurredAt != null) 'occurred_at': occurredAt.toIso8601String(),
      'reference_id': ?referenceId,
      'source_institution': ?institution,
      'payment_method': ?paymentMethod,
      'sender_name': ?senderName,
      'receiver_name': ?receiverName,
      'transfer_subtype': ?transferSubtype,
      'suggested_type': suggestedType,
      'suggested_category': suggestedCategory,
      'line_items': lineItems.map((e) => e.toJson()).toList(),
      'sst_amount': ?sst,
      'service_charge_amount': ?serviceCharge,
      'confidence': confidence,
    };

    return ExtractedReceipt(
      kind: kind,
      amountMyr: amount,
      suggestedType: suggestedType,
      confidence: confidence,
      merchantOrCounterparty: merchant,
      occurredAt: occurredAt,
      referenceId: referenceId,
      sourceInstitution: institution,
      paymentMethod: paymentMethod,
      senderName: senderName,
      receiverName: receiverName,
      transferSubtype: transferSubtype,
      suggestedCategory: suggestedCategory,
      sstAmount: sst,
      serviceChargeAmount: serviceCharge,
      lineItems: lineItems,
      ocrRawText: normalized,
      ocrEngine: 'ML_KIT',
      rawJson: jsonEncode(jsonMap),
    );
  }

  static bool _matchesOwner(String? text, String? displayName, String? email) {
    if (text == null || text.trim().isEmpty) return false;
    final lower = text.toLowerCase();
    if (displayName != null && displayName.trim().length >= 3) {
      final clean = displayName.trim().toLowerCase();
      if (lower.contains(clean) || clean.contains(lower)) return true;
    }
    if (email != null && email.contains('@')) {
      final local = email.split('@').first.toLowerCase();
      if (local.length >= 5 && lower.contains(local)) return true;
    }
    return false;
  }

  static String? _detectInstitution(String text) {
    final lower = text.toLowerCase();
    if (lower.contains('maybank') || lower.contains('mae')) return 'Maybank';
    if (lower.contains('cimb') || lower.contains('octo')) return 'CIMB';
    if (lower.contains('touch \'n go') ||
        lower.contains('touch n go') ||
        lower.contains('tng ewallet') ||
        lower.contains('tng digital')) {
      return 'Touch \'n Go eWallet';
    }
    if (lower.contains('gxbank')) return 'GXBank';
    if (lower.contains('grabpay') || lower.contains('grab')) return 'GrabPay';
    if (lower.contains('shopeepay')) return 'ShopeePay';
    if (lower.contains('public bank') || lower.contains('pb engage')) {
      return 'Public Bank';
    }
    if (lower.contains('rhb')) return 'RHB';
    if (lower.contains('hong leong') || lower.contains('hlb')) {
      return 'Hong Leong Bank';
    }
    if (lower.contains('ambank')) return 'AmBank';
    if (lower.contains('bank islam')) return 'Bank Islam';
    return null;
  }

  static bool _looksLikeTransfer(String text) {
    final lower = text.toLowerCase();
    return lower.contains('transfer') ||
        lower.contains('pindahan') ||
        lower.contains('duitnow') ||
        lower.contains('ibg') ||
        lower.contains('instapay') ||
        lower.contains('top up') ||
        lower.contains('reload');
  }

  static bool _looksIncoming(String text) {
    final lower = text.toLowerCase();
    return lower.contains('received from') ||
        lower.contains('money received') ||
        lower.contains('credited') ||
        lower.contains('diterima daripada');
  }

  static String? _detectPaymentMethod(String text, String? institution) {
    final lower = text.toLowerCase();
    if (lower.contains('duitnow qr')) return 'DuitNow QR';
    if (lower.contains('fpx')) return 'FPX';
    if (lower.contains('duitnow')) return 'Bank Transfer';
    if (lower.contains('visa') ||
        lower.contains('mastercard') ||
        lower.contains('debit card') ||
        lower.contains('credit card')) {
      return 'Card';
    }
    if (institution == 'Touch \'n Go eWallet' ||
        institution == 'GrabPay' ||
        institution == 'ShopeePay') {
      return 'E-Wallet';
    }
    if (lower.contains('cash') || lower.contains('tunai')) return 'Cash';
    return null;
  }

  static double _extractTotalAmount(List<String> lines, String fullText) {
    final totalKeyword = RegExp(
      r'\b(grand\s*total|total\s*(?:paid|amount|incl|myr|rm)?|jumlah|amount\s*paid|you\s*paid|net\s*total)\b',
      caseSensitive: false,
    );
    final skipKeyword = RegExp(
      r'\b(subtotal|sub-total|sub\s*total|balance|change|cash\s*tendered|baki)\b',
      caseSensitive: false,
    );
    final amountPattern = RegExp(
      r'(?:RM|MYR)?\s*([\d,]+\.\d{2})\b',
      caseSensitive: false,
    );

    // Pass 1: Explicit Total / Jumlah lines (search bottom-up so final total wins)
    for (var i = lines.length - 1; i >= 0; i--) {
      final line = lines[i];
      if (skipKeyword.hasMatch(line)) continue;
      if (totalKeyword.hasMatch(line)) {
        final matches = amountPattern.allMatches(line).toList();
        if (matches.isNotEmpty) {
          final parsed = _parseAmount(matches.last.group(1)!);
          if (parsed > 0) return parsed;
        }
        if (i + 1 < lines.length) {
          final nextMatches = amountPattern.allMatches(lines[i + 1]).toList();
          if (nextMatches.isNotEmpty) {
            final parsed = _parseAmount(nextMatches.first.group(1)!);
            if (parsed > 0) return parsed;
          }
        }
      }
    }

    // Pass 2: Explicit RM / MYR prefixed amounts (take largest reasonable non-balance figure)
    final rmPattern = RegExp(
      r'(?:RM|MYR)\s*([\d,]+\.\d{2})\b',
      caseSensitive: false,
    );
    var best = 0.0;
    for (final line in lines) {
      if (skipKeyword.hasMatch(line)) continue;
      for (final m in rmPattern.allMatches(line)) {
        final v = _parseAmount(m.group(1)!);
        if (v > best && v < 1000000) best = v;
      }
    }
    if (best > 0) return best;

    // Pass 3: Fallback standalone decimal in fullText
    final fallback = rmPattern.firstMatch(fullText);
    if (fallback != null) {
      return _parseAmount(fallback.group(1)!);
    }
    return 0.0;
  }

  static double? _extractTaxAmount(List<String> lines, RegExp keyword) {
    final amountPattern = RegExp(r'(?:RM|MYR)?\s*([\d,]+\.\d{2})\b', caseSensitive: false);
    for (final line in lines) {
      if (!keyword.hasMatch(line)) continue;
      final matches = amountPattern.allMatches(line).toList();
      if (matches.isNotEmpty) {
        final val = _parseAmount(matches.last.group(1)!);
        if (val >= 0) return val;
      }
    }
    return null;
  }

  static String? _extractReferenceId(String text) {
    final patterns = [
      RegExp(
        r'(?:DuitNow\s*Ref(?:erence)?|FPX\s*Ref(?:erence)?|Reference\s*(?:ID|No\.?)|Ref(?:erence)?\s*(?:ID|No\.?)?|Transaction\s*(?:ID|Ref|No\.?)|Receipt\s*No\.?)\s*[:#-]?\s*([A-Z0-9-]{6,32})',
        caseSensitive: false,
      ),
      RegExp(r'\bRef\s*[:#]\s*([A-Z0-9-]{6,32})', caseSensitive: false),
    ];
    for (final p in patterns) {
      final m = p.firstMatch(text);
      if (m != null) {
        final val = m.group(1)!.trim();
        if (val.isNotEmpty && !RegExp(r'^(number|no|id)$', caseSensitive: false).hasMatch(val)) {
          return val;
        }
      }
    }
    return null;
  }

  static DateTime? _extractDateTime(String text) {
    // dd/MM/yyyy or dd-MM-yyyy with optional time
    final numericDate = RegExp(
      r'\b(\d{1,2})[/\-](\d{1,2})[/\-](\d{4})(?:[,\s]+(\d{1,2}):(\d{2})(?::\d{2})?\s*(AM|PM)?)?',
      caseSensitive: false,
    ).firstMatch(text);
    if (numericDate != null) {
      final d = int.parse(numericDate.group(1)!);
      final m = int.parse(numericDate.group(2)!);
      final y = int.parse(numericDate.group(3)!);
      if (m >= 1 && m <= 12 && d >= 1 && d <= 31) {
        var hh = int.tryParse(numericDate.group(4) ?? '') ?? 12;
        final mm = int.tryParse(numericDate.group(5) ?? '') ?? 0;
        final ampm = numericDate.group(6)?.toUpperCase();
        if (ampm == 'PM' && hh < 12) hh += 12;
        if (ampm == 'AM' && hh == 12) hh = 0;
        return DateTime(y, m, d, hh, mm);
      }
    }

    // dd MMM yyyy with optional time (e.g. "04 Dec 2026, 02:30 PM")
    final namedDate = RegExp(
      r'\b(\d{1,2})\s+(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*\s+(\d{4})(?:[,\s]+(\d{1,2}):(\d{2})(?::\d{2})?\s*(AM|PM)?)?',
      caseSensitive: false,
    ).firstMatch(text);
    if (namedDate != null) {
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
      final d = int.parse(namedDate.group(1)!);
      final m = months.indexOf(namedDate.group(2)!.toLowerCase().substring(0, 3)) + 1;
      final y = int.parse(namedDate.group(3)!);
      var hh = int.tryParse(namedDate.group(4) ?? '') ?? 12;
      final mm = int.tryParse(namedDate.group(5) ?? '') ?? 0;
      final ampm = namedDate.group(6)?.toUpperCase();
      if (ampm == 'PM' && hh < 12) hh += 12;
      if (ampm == 'AM' && hh == 12) hh = 0;
      return DateTime(y, m, d, hh, mm);
    }
    return null;
  }

  static (String?, String?) _extractSenderReceiver(List<String> lines) {
    String? sender;
    String? receiver;

    final fromLabel = RegExp(
      r'^(?:from|from account|sender|paid from|daripada)\s*[:\-]?\s*(.*)$',
      caseSensitive: false,
    );
    final toLabel = RegExp(
      r'^(?:to|recipient|beneficiary|paid to|transfer to|merchant|kepada)\s*[:\-]?\s*(.*)$',
      caseSensitive: false,
    );

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final fm = fromLabel.firstMatch(line);
      if (fm != null && sender == null) {
        final inline = fm.group(1)!.trim();
        sender = inline.isNotEmpty
            ? inline
            : (i + 1 < lines.length ? lines[i + 1] : null);
      }
      final tm = toLabel.firstMatch(line);
      if (tm != null && receiver == null) {
        final inline = tm.group(1)!.trim();
        receiver = inline.isNotEmpty
            ? inline
            : (i + 1 < lines.length ? lines[i + 1] : null);
      }
    }
    return (sender, receiver);
  }

  static String? _extractMerchant({
    required List<String> lines,
    required String? receiverName,
    required String? institution,
    required bool isTransfer,
  }) {
    if (receiverName != null && receiverName.trim().length >= 2) {
      return receiverName.trim();
    }
    if (lines.isEmpty) return institution;

    final noise = RegExp(
      r'^(successful|payment\s+successful|transfer\s+successful|duitnow|transaction\s+successful|tax\s+invoice|official\s+receipt|resit\s+rasmi|welcome|thank\s+you|rm\s*[\d,.]+|myr\s*[\d,.]+|\d{1,2}[/\-]\d{1,2}[/\-]\d{2,4})$',
      caseSensitive: false,
    );

    for (final line in lines.take(6)) {
      if (noise.hasMatch(line)) continue;
      if (institution != null &&
          line.toLowerCase() == institution.toLowerCase() &&
          !isTransfer) {
        continue;
      }
      if (RegExp(r'^[\d\W]+$').hasMatch(line)) continue;
      if (line.length >= 2 && line.length <= 60) {
        return line;
      }
    }
    return institution;
  }

  static List<ExtractedLineItem> _extractLineItems(List<String> lines) {
    final items = <ExtractedLineItem>[];
    final footerSkip = RegExp(
      r'\b(total|subtotal|sub-total|sst|gst|service\s*charge|svc|tax|cash|change|rounding|discount|balance|paid)\b',
      caseSensitive: false,
    );
    final itemPattern = RegExp(
      r'^(.{2,45}?)\s+(?:RM|MYR)?\s*([\d,]+\.\d{2})$',
      caseSensitive: false,
    );

    for (final line in lines) {
      if (footerSkip.hasMatch(line)) continue;
      final m = itemPattern.firstMatch(line);
      if (m == null) continue;
      final desc = m.group(1)!.trim();
      final amt = _parseAmount(m.group(2)!);
      if (desc.isEmpty || amt <= 0 || amt > 50000) continue;
      if (RegExp(r'^[\d\s/\-:]+$').hasMatch(desc)) continue;
      items.add(ExtractedLineItem(description: desc, amount: amt));
      if (items.length >= 25) break;
    }
    return items;
  }

  static double _parseAmount(String raw) {
    return double.tryParse(raw.replaceAll(',', '').trim()) ?? 0.0;
  }
}
