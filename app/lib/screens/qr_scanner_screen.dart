import 'dart:convert';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../data/db_scope.dart';
import '../data/models.dart';
import '../services/emv_qr_parser.dart';
import '../services/merchant_categorizer.dart';
import 'transaction_form_screen.dart';

/// Live DuitNow / EMVCo QR scanner. Decodes entirely on-device; the
/// decoded details go straight to the transaction form (no cloud call).
class QrScannerScreen extends StatefulWidget {
  const QrScannerScreen({super.key});

  @override
  State<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends State<QrScannerScreen> {
  final MobileScannerController _controller = MobileScannerController();
  bool _navigated = false;
  bool _hintShown = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_navigated) return;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue;
      if (raw == null || raw.isEmpty) continue;
      final data = EmvQrData.tryParse(raw);
      if (data != null) {
        _navigated = true;
        _controller.stop();
        context.pushReplacementNamed('qr-result', extra: data);
        return;
      }
    }
    if (mounted && capture.barcodes.isNotEmpty && !_hintShown) {
      setState(() => _hintShown = true);
      Future.delayed(
        const Duration(seconds: 3),
        () => mounted ? setState(() => _hintShown = false) : null,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan DuitNow QR'),
        leading: BackButton(onPressed: () => context.pop()),
      ),
      body: Stack(
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
          ),
          if (_hintShown)
            Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Card(
                  color: Theme.of(context).colorScheme.inverseSurface,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      'Not a merchant QR — aim at the DuitNow QR code '
                      'at the counter.',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onInverseSurface,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class QrResultScreen extends StatelessWidget {
  const QrResultScreen({super.key, required this.data});

  final EmvQrData data;

  Future<void> _continueToForm(BuildContext context) async {
    final repo = DatabaseScope.maybeOf(context);
    if (repo == null) return;
    await openTransactionForm(
      context,
      repo: repo,
      extracted: _asExtractedReceipt(),
      sourceChannel: 'CAMERA',
    );
    if (context.mounted) context.goNamed('home');
  }

  ExtractedReceipt _asExtractedReceipt() {
    final category = MerchantCategorizer.suggestCategory(
      data.merchantName,
      fallback: 'OTHER',
    );
    return ExtractedReceipt(
      kind: data.isValidDuitNow ? 'PAYMENT_CONFIRMATION' : 'UNKNOWN',
      amountMyr: data.amountMyr ?? 0,
      suggestedType: 'EXPENSE',
      confidence: 1.0,
      merchantOrCounterparty: data.merchantName,
      occurredAt: DateTime.now(),
      referenceId: data.referenceId,
      paymentMethod: data.isValidDuitNow ? 'DuitNow QR' : null,
      suggestedCategory: category,
      ocrEngine: 'QR',
      rawJson: jsonEncode({
        'emv_raw': data.raw,
        'merchant_name': data.merchantName,
        'merchant_city': data.merchantCity,
        'amount_myr': data.amountMyr,
        'reference_id': data.referenceId,
        'is_duitnow': data.isValidDuitNow,
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('QR scanned'),
        leading: BackButton(onPressed: () => context.pop()),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(
                data.isValidDuitNow ? Icons.qr_code_2 : Icons.qr_code,
                size: 72,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: 16),
              Text(
                data.summary,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                data.hasAmount
                    ? 'Amount included — verify it matches the counter.'
                    : 'No amount in the QR — enter it as the cashier totals you up.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              if (data.referenceId != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Ref: ${data.referenceId}',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: () => _continueToForm(context),
                icon: const Icon(Icons.arrow_forward),
                label: const Text('Continue'),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => context.goNamed('home'),
                child: const Text('Discard'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
