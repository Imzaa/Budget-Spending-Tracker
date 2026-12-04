import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../data/models.dart';

/// Cross-channel deduplication engine (F2.4):
/// Checks exact DuitNow/FPX reference ID matches AND fuzzy matches on
/// amount (±RM0.02), timestamp (±10 min), and normalized merchant similarity.
class DedupEngine {
  DedupEngine._();

  static const double amountToleranceMyr = 0.02;
  static const Duration timeWindow = Duration(minutes: 10);

  /// Deterministic dedup hash matching Supabase `email-webhook` Edge Function.
  static String computeDedupHash({
    required double amountMyr,
    required DateTime occurredAt,
    String? referenceId,
  }) {
    final cleanRef = referenceId?.trim().toUpperCase() ?? '';
    final normalizedAmount = amountMyr.toStringAsFixed(2);
    final bucket = occurredAt.toUtc().millisecondsSinceEpoch ~/ (5 * 60 * 1000);
    final payload = cleanRef.isNotEmpty
        ? 'ref:$cleanRef|amt:$normalizedAmount'
        : 'bucket:$bucket|amt:$normalizedAmount';
    return sha256.convert(utf8.encode(payload)).toString();
  }

  /// Normalized token Jaccard similarity in `[0.0, 1.0]`.
  static double merchantSimilarity(String? a, String? b) {
    final ta = _tokenize(a);
    final tb = _tokenize(b);
    if (ta.isEmpty || tb.isEmpty) return 0.0;
    if (ta.join(' ') == tb.join(' ')) return 1.0;

    final setA = ta.toSet();
    final setB = tb.toSet();
    final intersection = setA.intersection(setB).length;
    final union = setA.union(setB).length;
    if (union == 0) return 0.0;

    final jaccard = intersection / union;
    // Boost if one normalized string contains the other
    final joinedA = ta.join(' ');
    final joinedB = tb.join(' ');
    if (joinedA.contains(joinedB) || joinedB.contains(joinedA)) {
      return jaccard < 0.7 ? 0.7 : jaccard;
    }
    return jaccard;
  }

  static List<String> _tokenize(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    final cleaned = raw
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.length >= 2 && !_stopWords.contains(w))
        .toList();
    return cleaned;
  }

  static const _stopWords = {
    'sdn',
    'bhd',
    'malaysia',
    'plt',
    'enterprise',
    'trading',
    'the',
    'and',
    'via',
    'duitnow',
    'fpx',
    'qr',
    'payment',
    'transfer',
  };

  /// Finds matching candidate transactions ordered by confidence descending.
  static List<DedupMatch> findMatches({
    required double amountMyr,
    required DateTime occurredAt,
    String? referenceId,
    String? merchant,
    required List<TransactionModel> candidates,
    String? excludeTransactionId,
  }) {
    final cleanRef = referenceId?.trim().toUpperCase() ?? '';
    final matches = <DedupMatch>[];

    for (final tx in candidates) {
      if (excludeTransactionId != null && tx.id == excludeTransactionId) {
        continue;
      }
      final amountDiff = (tx.amountMyr - amountMyr).abs();
      if (amountDiff > amountToleranceMyr) continue;

      final txRef = tx.referenceId?.trim().toUpperCase() ?? '';
      if (cleanRef.isNotEmpty && txRef.isNotEmpty && cleanRef == txRef) {
        matches.add(
          DedupMatch(
            existing: tx,
            reason: 'Matching reference ID ($cleanRef) & amount',
            score: 1.0,
          ),
        );
        continue;
      }

      final timeDiff = tx.occurredAt.difference(occurredAt).abs();
      if (timeDiff > timeWindow) continue;

      final hasMerchA = merchant != null && merchant.trim().isNotEmpty;
      final hasMerchB = tx.merchantOrCounterparty != null &&
          tx.merchantOrCounterparty!.trim().isNotEmpty;

      if (!hasMerchA || !hasMerchB) {
        matches.add(
          DedupMatch(
            existing: tx,
            reason:
                'Same amount (±RM0.02) within ${timeDiff.inMinutes} min',
            score: 0.8,
          ),
        );
        continue;
      }

      final sim = merchantSimilarity(merchant, tx.merchantOrCounterparty);
      if (sim >= 0.4) {
        matches.add(
          DedupMatch(
            existing: tx,
            reason:
                'Same amount & similar merchant (${(sim * 100).round()}% match) within ${timeDiff.inMinutes} min',
            score: 0.75 + (sim * 0.2),
          ),
        );
      }
    }

    matches.sort((a, b) => b.score.compareTo(a.score));
    return matches;
  }
}
