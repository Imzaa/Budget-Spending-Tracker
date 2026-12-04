import 'package:flutter_test/flutter_test.dart';

import 'package:budget_tracking/services/emv_qr_parser.dart';

/// Builds a valid EMVCo TLV payload from (tag, value) pairs.
String buildPayload(Map<String, String> fields) {
  final buffer = StringBuffer();
  for (final entry in fields.entries) {
    final value = entry.value;
    buffer.write(entry.key);
    buffer.write(value.length.toString().padLeft(2, '0'));
    buffer.write(value);
  }
  return buffer.toString();
}

/// Builds the tag 26/28 merchant account template with the DuitNow GUID.
String duitNowAccount({String merchantId = 'D0000001234ABCD'}) {
  final inner = '0024MY.DUITNOW.QR.0112$merchantId';
  return inner.substring(0, 2) +
      (inner.length - 2).toString().padLeft(2, '0') +
      inner.substring(2);
}

/// Builds a nested TLV string from (id, value) pairs (used for tag 62).
String buildNested(Map<String, String> fields) {
  final buffer = StringBuffer();
  for (final entry in fields.entries) {
    final value = entry.value;
    buffer.write(entry.key);
    buffer.write(value.length.toString().padLeft(2, '0'));
    buffer.write(value);
  }
  return buffer.toString();
}

void main() {
  group('EmvQrData.tryParse', () {
    test('parses a dynamic DuitNow QR with amount and merchant', () {
      final payload = buildPayload({
        '00': '01', // payload format indicator
        '26': duitNowAccount(),
        '52': '5999', // MCC
        '53': '458', // MYR
        '54': '18.50', // amount
        '58': 'MY',
        '59': 'ZUS COFFEE',
        '60': 'KUALA LUMPUR',
        '62': buildNested({'05': '2026120412345'}), // tx ref
        '63': 'A1B2', // CRC
      });

      final data = EmvQrData.tryParse(payload);
      expect(data, isNotNull);
      expect(data!.merchantName, 'ZUS COFFEE');
      expect(data.merchantCity, 'KUALA LUMPUR');
      expect(data.amountMyr, 18.50);
      expect(data.currency, '458');
      expect(data.countryCode, 'MY');
      expect(data.referenceId, '2026120412345');
      expect(data.isValidDuitNow, isTrue);
      expect(data.hasAmount, isTrue);
      expect(data.summary, contains('ZUS COFFEE'));
    });

    test('static QR without amount parses with null amount', () {
      final payload = buildPayload({
        '00': '01',
        '26': duitNowAccount(),
        '53': '458',
        '58': 'MY',
        '59': 'MAMAK STALL',
        '60': 'PJ',
        '63': 'FFEE',
      });

      final data = EmvQrData.tryParse(payload);
      expect(data, isNotNull);
      expect(data!.merchantName, 'MAMAK STALL');
      expect(data.hasAmount, isFalse);
      expect(data.amountMyr, isNull);
      expect(data.isValidDuitNow, isTrue);
    });

    test('rejects non-EMV payloads (URL, plain text)', () {
      expect(EmvQrData.tryParse('https://example.com'), isNull);
      expect(EmvQrData.tryParse('hello world this is text'), isNull);
      expect(EmvQrData.tryParse(''), isNull);
      expect(EmvQrData.tryParse('1234'), isNull);
    });

    test('rejects truncated TLV (length overrun)', () {
      // tag 59 claims length 20 but only 5 chars follow.
      expect(EmvQrData.tryParse('59520ABCD'), isNull);
    });

    test('reference id falls back to sub 06 when 05 absent', () {
      final payload = buildPayload({
        '00': '01',
        '26': duitNowAccount(),
        '58': 'MY',
        '59': 'TEST MERCHANT',
        '62': buildNested({'06': 'REF123456'}),
        '63': '0000',
      });
      final data = EmvQrData.tryParse(payload);
      expect(data!.referenceId, 'REF123456');
    });
  });
}
