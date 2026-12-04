import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config.dart';

/// Structured extraction result — the contract with the
/// extract-receipt Edge Function's Gemini response schema.
class ExtractionResult {
  ExtractionResult({
    required this.kind,
    required this.suggestedType,
    required this.amountMyr,
    required this.confidence,
    this.merchant,
    this.occurredAt,
    this.referenceId,
    this.sourceInstitution,
    this.suggestedCategory,
    this.lineItems = const [],
    this.sstAmount,
    this.serviceChargeAmount,
  });

  final String kind; // RECEIPT | TRANSFER_CONFIRMATION | PAYMENT_CONFIRMATION | UNKNOWN
  final String suggestedType; // EXPENSE | INCOME | TRANSFER
  final double amountMyr;
  final double confidence;
  final String? merchant;
  final DateTime? occurredAt;
  final String? referenceId;
  final String? sourceInstitution;
  final String? suggestedCategory;
  final List<({String description, double amount})> lineItems;
  final double? sstAmount;
  final double? serviceChargeAmount;

  bool get highConfidence => confidence >= 0.95;

  factory ExtractionResult.fromJson(Map<String, dynamic> json) =>
      ExtractionResult(
        kind: json['kind'] as String? ?? 'UNKNOWN',
        suggestedType: json['suggested_type'] as String? ?? 'EXPENSE',
        amountMyr: (json['amount_myr'] as num?)?.toDouble() ?? 0,
        confidence: (json['confidence'] as num?)?.toDouble() ?? 0,
        merchant: json['merchant_or_counterparty'] as String?,
        occurredAt: DateTime.tryParse(json['occurred_at'] as String? ?? ''),
        referenceId: json['reference_id'] as String?,
        sourceInstitution: json['source_institution'] as String?,
        suggestedCategory: json['suggested_category'] as String?,
        lineItems: [
          for (final item in (json['line_items'] as List? ?? const []))
            (
              description: (item['description'] as String?) ?? '',
              amount: (item['amount'] as num?)?.toDouble() ?? 0,
            ),
        ],
        sstAmount: (json['sst_amount'] as num?)?.toDouble(),
        serviceChargeAmount:
            (json['service_charge_amount'] as num?)?.toDouble(),
      );
}

class ExtractionException implements Exception {
  ExtractionException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Calls the extract-receipt Edge Function with a receipt image.
class ExtractionService {
  ExtractionService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  Future<ExtractionResult> extractReceipt(String imagePath) async {
    final bytes = await File(imagePath).readAsBytes();
    if (bytes.length > 8 * 1024 * 1024) {
      throw ExtractionException('Image is too large (max 8 MB).');
    }

    final uri = Uri.parse('$kSupabaseUrl/functions/v1/extract-receipt');
    final session = Supabase.instance.client.auth.currentSession;
    if (session == null) {
      throw ExtractionException('Sign in before scanning receipts.');
    }

    final response = await _client.post(
      uri,
      headers: {
        'Authorization': 'Bearer ${session.accessToken}',
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'image_base64': base64Encode(bytes),
        'mime_type': _mimeTypeFor(imagePath),
      }),
    );

    if (response.statusCode == 401) {
      throw ExtractionException('Session expired — sign in again.');
    }
    if (response.statusCode == 502) {
      final body = jsonDecode(response.body);
      throw ExtractionException(
          'Extraction failed (${body['error'] ?? 'upstream error'}). '
          'Try re-taking the photo.');
    }
    if (response.statusCode != 200) {
      throw ExtractionException(
          'Extraction service error (HTTP ${response.statusCode}). '
          'Is the extract-receipt function deployed?');
    }

    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final extracted = body['extracted'] as Map<String, dynamic>?;
    if (extracted == null) {
      throw ExtractionException('Unexpected response from extraction service.');
    }
    return ExtractionResult.fromJson(extracted);
  }

  String _mimeTypeFor(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.heic')) return 'image/heic';
    return 'image/jpeg';
  }
}
