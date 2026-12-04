import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import '../data/budget_repository.dart';
import '../screens/transaction_form_screen.dart' show openTransactionForm;
import 'receipt_ocr_pipeline.dart';

/// Receives images shared from banking/e-wallet apps via the system Share Sheet
/// and routes them through the hybrid ReceiptOcrPipeline + confirmation form.
class ShareReceiver {
  final StreamController<String> _sharedImages =
      StreamController<String>.broadcast();

  Stream<String> get sharedImages => _sharedImages.stream;

  StreamSubscription? _sub;

  void start() {
    if (kIsWeb) return;

    ReceiveSharingIntent.instance.getInitialMedia().then((files) {
      _emitImage(files);
      ReceiveSharingIntent.instance.reset();
    }).catchError((Object e) {
      debugPrint('initial share error: $e');
    });

    _sub = ReceiveSharingIntent.instance.getMediaStream().listen(
      _emitImage,
      onError: (Object e) => debugPrint('share stream error: $e'),
    );
  }

  void _emitImage(List<SharedMediaFile> files) {
    final image = files
        .where(
          (f) =>
              f.type == SharedMediaType.image ||
              f.path.toLowerCase().endsWith('.jpg') ||
              f.path.toLowerCase().endsWith('.jpeg') ||
              f.path.toLowerCase().endsWith('.png') ||
              f.path.toLowerCase().endsWith('.webp'),
        )
        .firstOrNull;
    if (image != null && image.path.isNotEmpty) {
      _sharedImages.add(image.path);
    }
  }

  void dispose() {
    _sub?.cancel();
    _sharedImages.close();
  }
}

Future<void> handleSharedReceipt(
  BuildContext context,
  BudgetRepository repo,
  Uint8List bytes,
  String mimeType,
) async {
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const AlertDialog(
      content: Row(
        children: [
          CircularProgressIndicator(),
          SizedBox(width: 16),
          Expanded(child: Text('Extracting shared receipt...')),
        ],
      ),
    ),
  );

  try {
    final extracted = await ReceiptOcrPipeline.process(
      repo: repo,
      bytes: bytes,
      mimeType: mimeType,
    );
    if (!context.mounted) return;
    Navigator.of(context, rootNavigator: true).pop();
    await openTransactionForm(
      context,
      repo: repo,
      extracted: extracted,
      sourceChannel: 'SHARE_SHEET',
    );
  } catch (e) {
    if (!context.mounted) return;
    Navigator.of(context, rootNavigator: true).pop();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Could not extract shared receipt: $e')),
    );
  }
}
