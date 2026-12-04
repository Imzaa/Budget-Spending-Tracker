import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path_provider/path_provider.dart';

import '../data/budget_repository.dart';
import '../data/models.dart';
import 'device_service.dart';
import 'malaysian_receipt_parser.dart';

/// Two-stage hybrid OCR pipeline (F1):
/// 1. On-device first (Google ML Kit Text Recognition + MalaysianReceiptParser) — free, offline, private.
/// 2. Cloud fallback (Gemini Interactions API via `extract-receipt`) when on Web,
///    when on-device confidence < 0.75 (or amount missing), or when `forceCloud` is requested,
///    unless the user enabled the "On-device OCR only" privacy toggle.
class ReceiptOcrPipeline {
  ReceiptOcrPipeline._();

  static Future<ExtractedReceipt> process({
    required BudgetRepository repo,
    required Uint8List bytes,
    required String mimeType,
    bool forceCloud = false,
  }) async {
    final onDeviceOnly = await DeviceService.instance.getOnDeviceOcrOnly();

    ExtractedReceipt? localResult;
    String? rawText;

    if (!kIsWeb && !forceCloud) {
      rawText = await _recognizeTextOnDevice(bytes, mimeType);
      if (rawText != null && rawText.trim().isNotEmpty) {
        localResult = MalaysianReceiptParser.parseOcrText(
          rawText,
          ownerDisplayName: repo.userDisplayName,
          ownerEmail: repo.userEmail,
        ).copyWith(
          imageBytes: bytes,
          imageMimeType: mimeType,
        );
      }
    }

    final needsCloud = forceCloud ||
        kIsWeb ||
        localResult == null ||
        localResult.confidence < 0.75 ||
        localResult.amountMyr <= 0;

    if (!needsCloud || (onDeviceOnly && !forceCloud)) {
      if (localResult != null) return localResult;
      return ExtractedReceipt(
        kind: 'RECEIPT',
        amountMyr: 0,
        suggestedType: 'EXPENSE',
        confidence: 0.1,
        ocrRawText: rawText,
        ocrEngine: 'ML_KIT',
        imageBytes: bytes,
        imageMimeType: mimeType,
        rawJson: '{}',
      );
    }

    try {
      final cloud = await repo.extractReceipt(bytes: bytes, mimeType: mimeType);
      return cloud.copyWith(
        ocrRawText: cloud.ocrRawText ?? rawText,
        imageBytes: bytes,
        imageMimeType: mimeType,
      );
    } catch (e) {
      // Offline / upstream resilience: return on-device parse if available.
      if (localResult != null) return localResult;
      rethrow;
    }
  }

  static Future<String?> _recognizeTextOnDevice(
    Uint8List bytes,
    String mimeType,
  ) async {
    final ext = mimeType.contains('png')
        ? 'png'
        : mimeType.contains('webp')
            ? 'webp'
            : 'jpg';
    final tempDir = await getTemporaryDirectory();
    final tempFile = File(
      '${tempDir.path}/scan_${DateTime.now().microsecondsSinceEpoch}.$ext',
    );
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      await tempFile.writeAsBytes(bytes, flush: true);
      final input = InputImage.fromFilePath(tempFile.path);
      final recognized = await recognizer.processImage(input);
      return recognized.text;
    } catch (_) {
      return null;
    } finally {
      await recognizer.close();
      if (await tempFile.exists()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
    }
  }
}
