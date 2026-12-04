/// On-device parser for EMVCo merchant-presented QR payloads (the format
/// used by DuitNow QR and virtually all Malaysian merchant QR codes).
///
/// The payload is TLV: a sequence of (2-char tag, 2-char length, value)
/// fields. Nested objects (tags 26–51) contain merchant sub-fields with
/// 2-char ids. Decoded entirely on-device — nothing leaves the phone,
/// per the plan's "instant decode at the counter before anything hits
/// the cloud".
class EmvQrData {
  EmvQrData({
    required this.raw,
    this.merchantName,
    this.merchantCity,
    this.amountMyr,
    this.referenceId,
    this.currency,
    this.countryCode,
    this.merchantAccountInfo = const {},
    this.isValidDuitNow = false,
  });

  /// The full raw QR payload string.
  final String raw;

  /// Tag 59 (or 4 inside tag 28/26 when only ASCII available).
  final String? merchantName;

  /// Tag 60.
  final String? merchantCity;

  /// Tag 54 — dynamic amount when the merchant encodes it (dynamic QR).
  /// Null for static QRs where the cashier types the amount.
  final double? amountMyr;

  /// Tag 62 sub-id 05 / tag 62 sub 06 — merchant transaction reference,
  /// used as our reference_id for dedup.
  final String? referenceId;

  /// Tag 53 (ISO 4217; 458 = MYR).
  final String? currency;

  /// Tag 58.
  final String? countryCode;

  /// Tag 26+ nested values, e.g. the DuitNow merchant identifier.
  final Map<String, String> merchantAccountInfo;

  /// True when the payload identifies DuitNow specifically (tag 26/28
  /// containing DuitNow/MEPS identifiers or 'my' GUID prefixes).
  final bool isValidDuitNow;

  bool get hasAmount => amountMyr != null && amountMyr! > 0;

  /// Extract what we can from an arbitrary scanned string. Returns null
  /// for non-EMV payloads (URLs, plain text, other QR standards).
  static EmvQrData? tryParse(String payload) {
    final trimmed = payload.trim();
    if (trimmed.length < 10) return null;

    final fields = <String, String>{};
    var nestedAccount = <String, String>{};
    var merchantTemplate = <String, String>{};
    var additionalData = <String, String>{};

    var i = 0;
    while (i + 4 <= trimmed.length) {
      final tag = trimmed.substring(i, i + 2);
      final len = int.tryParse(trimmed.substring(i + 2, i + 4));
      if (len == null) return null; // not TLV → not an EMV payload
      final start = i + 4;
      final end = start + len;
      if (end > trimmed.length) return null;
      final value = trimmed.substring(start, end);

      if (tag == '26' || tag == '28') {
        nestedAccount = _parseNested(value);
        fields[tag] = value;
      } else if (tag == '29' || tag == '30' || tag == '31') {
        // Other account builders (cards, wallets) — keep for completeness.
        fields[tag] = value;
      } else if (tag == '62') {
        additionalData = _parseNested(value);
        fields[tag] = value;
      } else if (tag == '59' || tag == '60' || tag == '53' || tag == '58') {
        merchantTemplate[tag] = value;
        fields[tag] = value;
      } else {
        fields[tag] = value;
      }
      i = end;
    }
    if (i != trimmed.length) return null;

    final amount = double.tryParse(fields['54'] ?? '');
    final currency = fields['53'];
    if (fields.isEmpty) return null;

    // DuitNow detection: national QR guid in tag 26/28.
    final duitNow = _isDuitNow(nestedAccount, fields);

    return EmvQrData(
      raw: trimmed,
      merchantName: _decodeName(merchantTemplate['59'] ?? merchantTemplate['60']),
      merchantCity: _decodeName(fields['60']),
      amountMyr: (amount != null && amount > 0) ? amount : null,
      referenceId: additionalData['05'] ?? additionalData['06'],
      currency: currency,
      countryCode: fields['58'],
      merchantAccountInfo: nestedAccount,
      isValidDuitNow: duitNow,
    );
  }

  static Map<String, String> _parseNested(String value) {
    final out = <String, String>{};
    var i = 0;
    while (i + 4 <= value.length) {
      final id = value.substring(i, i + 2);
      final len = int.tryParse(value.substring(i + 2, i + 4));
      if (len == null) break;
      final start = i + 4;
      final end = start + len;
      if (end > value.length) break;
      out[id] = value.substring(start, end);
      i = end;
    }
    return out;
  }

  static bool _isDuitNow(Map<String, String> account, Map<String, String> fields) {
    // DuitNow QR uses GUID "MY.DUITNOW" prefix under tag 26/28 id 00.
    final joined = account.values.join(' ').toUpperCase();
    if (joined.contains('DUITNOW') || joined.contains('DUIT_NOW')) return true;
    if (joined.contains('MY.MEPS')) return true;
    // UnionPay/Visa/Master merchant QRs also EMVCo but not DuitNow.
    return fields.containsKey('26') && joined.contains('A000000');
  }

  /// Tag 59/60 names are typically raw bytes in the QR's charset —
  /// normalized here (trailing NULs stripped, non-printables removed).
  static String? _decodeName(String? value) {
    if (value == null) return null;
    final cleaned = value.replaceAll(RegExp(r'[^\x20-\x7E]'), '').trim();
    return cleaned.isEmpty ? null : cleaned;
  }

  /// Short human summary for the confirmation UI.
  String get summary {
    final parts = <String?>[
      merchantName,
      merchantCity,
      hasAmount ? 'RM ${amountMyr!.toStringAsFixed(2)}' : null,
    ];
    final filtered = parts.whereType<String>().toList();
    return filtered.isEmpty ? 'Merchant QR code' : filtered.join(' · ');
  }
}
