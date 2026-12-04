import 'package:flutter_test/flutter_test.dart';

import 'package:budget_tracking/services/malaysian_receipt_parser.dart';

void main() {
  group('MalaysianReceiptParser', () {
    test('parses physical thermal receipt with line items, SST, service charge', () {
      const ocrText = '''
RESTORAN PELITA NASI KANDAR
Tax Invoice
04/12/2026 13:15
Receipt No: PLT998877
Nasi Briyani Ayam 14.50
Teh Tarik Ice 3.50
Subtotal 18.00
Service Charge 1.80
SST 6% 1.08
Grand Total RM 20.88
Paid by Visa
''';

      final parsed = MalaysianReceiptParser.parseOcrText(ocrText);
      expect(parsed.kind, 'RECEIPT');
      expect(parsed.amountMyr, 20.88);
      expect(parsed.serviceChargeAmount, 1.80);
      expect(parsed.sstAmount, 1.08);
      expect(parsed.referenceId, 'PLT998877');
      expect(parsed.paymentMethod, 'Card');
      expect(parsed.suggestedType, 'EXPENSE');
      expect(parsed.suggestedCategory, 'FOOD');
      expect(parsed.lineItems.length, greaterThanOrEqualTo(2));
      expect(parsed.confidence, greaterThanOrEqualTo(0.75));
    });

    test('parses Maybank MAE DuitNow QR payment confirmation', () {
      const maeText = '''
Maybank MAE
Payment Successful
DuitNow QR
Paid to: ZUS COFFEE BANGSAR
Amount: RM 14.90
Reference No: M2U88441122
Date: 04 Dec 2026, 09:42 AM
''';

      final parsed = MalaysianReceiptParser.parseOcrText(maeText);
      expect(parsed.sourceInstitution, 'Maybank');
      expect(parsed.paymentMethod, 'DuitNow QR');
      expect(parsed.merchantOrCounterparty, 'ZUS COFFEE BANGSAR');
      expect(parsed.amountMyr, 14.90);
      expect(parsed.referenceId, 'M2U88441122');
      expect(parsed.suggestedCategory, 'FOOD');
      expect(parsed.suggestedType, 'EXPENSE');
    });

    test('parses TNG eWallet reload and classifies same-owner as TRANSFER', () {
      const tngText = '''
Touch 'n Go eWallet
Transfer Successful
From: KHAIRUL AZMI
To: KHAIRUL AZMI
Top Up eWallet
RM 100.00
Transaction ID: TNG2026120401
04/12/2026 15:20
''';

      final parsed = MalaysianReceiptParser.parseOcrText(
        tngText,
        ownerDisplayName: 'Khairul Azmi',
      );
      expect(parsed.sourceInstitution, "Touch 'n Go eWallet");
      expect(parsed.suggestedType, 'TRANSFER');
      expect(parsed.suggestedCategory, 'TRANSFER');
      expect(parsed.amountMyr, 100.00);
      expect(parsed.referenceId, 'TNG2026120401');
      expect(parsed.transferSubtype, 'E-Wallet Top-Up');
    });

    test('parses CIMB OCTO interbank transfer', () {
      const cimbText = '''
CIMB OCTO
DuitNow Transfer Successful
From Account: CIMB Savings
Recipient: AHMAD RAZAK
Amount: RM 250.00
DuitNow Ref: CIMB99221100
04-12-2026 11:05
''';

      final parsed = MalaysianReceiptParser.parseOcrText(cimbText);
      expect(parsed.sourceInstitution, 'CIMB');
      expect(parsed.merchantOrCounterparty, 'AHMAD RAZAK');
      expect(parsed.amountMyr, 250.00);
      expect(parsed.referenceId, 'CIMB99221100');
    });
  });
}
