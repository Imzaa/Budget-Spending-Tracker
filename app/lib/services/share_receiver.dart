import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import '../data/budget_repository.dart';
import '../screens/transaction_form_screen.dart'
    show openTransactionForm;

/// Receives images shared from other apps (banking/e-wallet receipt
/// screenshots via the Android share sheet) and routes them through
/// the same Gemini extraction + review flow as in-app scanning.
///
/// Handles both share paths:
/// - cold start: the app was *launched* by the share action
/// - warm resume: the app was already running in the background
class ShareReceiver {
  final StreamController<String> _sharedImages =
      StreamController<String>.broadcast();

  /// Emits the local file path of each shared image, once per share.
  Stream<String> get sharedImages => _sharedImages.stream;

  StreamSubscription? _sub;

  void start() {
    if (kIsWeb) return; // share intents are Android/iOS only

    // Cold start: launched by share.
    ReceiveSharingIntent.instance.getInitialMedia().then((files) {
      _emitImage(files);
      ReceiveSharingIntent.instance.reset();
    }).catchError((Object e) {
      debugPrint('initial share error: $e');
    });

    // Warm resume: already running.
    _sub = ReceiveSharingIntent.instance.getMediaStream().listen(
      _emitImage,
      onError: (Object e) => debugPrint('share stream error: $e'),
    );
  }

  void _emitImage(List<SharedMediaFile> files) {
    final image = files
        .where((f) => f.type == SharedMediaType.image)
        .firstOrNull;
    if (image?.path != null && image!.path.isNotEmpty) {
      _sharedImages.add(image.path);
    }
  }

  void dispose() {
    _sub?.cancel();
    _sharedImages.close();
  }
}

extension<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}

/// Extracts a shared receipt image and opens the review form with the
/// result — the same flow the in-app scanner uses, tagged
/// SHARE_SHEET so dedup can correlate the two sources.
Future<void> handleSharedReceipt(
  BuildContext context,
  BudgetRepository repo,
  Uint8List bytes,
  String mimeType,
) async {
  final extracted = await repo.extractReceipt(
    bytes: bytes,
    mimeType: mimeType,
  );
  if (!context.mounted) return;
  await openTransactionForm(
    context,
    repo: repo,
    extracted: extracted,
    sourceChannel: 'SHARE_SHEET',
  );
}
