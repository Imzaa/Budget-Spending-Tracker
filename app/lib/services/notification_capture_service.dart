import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

import '../data/budget_repository.dart';
import '../data/models.dart';
import 'dedup_engine.dart';
import 'device_service.dart';
import 'merchant_categorizer.dart';
import 'transfer_matcher.dart';

/// Bridges Android's `PaymentNotificationListener` to Flutter and turns
/// Malaysian bank/e-wallet push notifications into pending-review transactions.
class NotificationCaptureService {
  NotificationCaptureService._();

  static const MethodChannel _channel =
      MethodChannel('com.budgettracking/notifications');

  static bool get isSupported => !kIsWeb && Platform.isAndroid;

  static Future<bool> isPermissionGranted() async {
    if (!isSupported) return false;
    try {
      final res =
          await _channel.invokeMethod<bool>('isNotificationAccessEnabled');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> openPermissionSettings() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<bool>('openNotificationAccessSettings');
    } catch (_) {}
  }

  /// Drains queued Android bank notifications and logs non-duplicate entries as
  /// `isPendingReview: true` so the user can review/confirm them on Home.
  static Future<int> drainAndProcess(BudgetRepository repo) async {
    if (!isSupported) return 0;
    final enabled = await DeviceService.instance.getNotifListenerEnabled();
    if (!enabled) return 0;

    final String rawJson;
    try {
      rawJson =
          await _channel.invokeMethod<String>('drainCapturedNotifications') ??
              '[]';
    } catch (_) {
      return 0;
    }

    final decoded = jsonDecode(rawJson);
    if (decoded is! List || decoded.isEmpty) return 0;

    final accounts = await repo.getAccounts();
    final existingTxs = await repo.getTransactions(limit: 200);
    var savedCount = 0;

    for (final raw in decoded.whereType<Map<String, dynamic>>()) {
      final item = PendingNotificationItem.fromJson(raw);
      final parsed = parseNotification(item);
      if (parsed == null) continue;

      final matches = DedupEngine.findMatches(
        amountMyr: parsed.amountMyr,
        occurredAt: item.postedAt,
        referenceId: parsed.referenceId,
        merchant: parsed.merchant,
        candidates: existingTxs,
      );
      if (matches.isNotEmpty) continue;

      final matchedSource =
          TransferMatcher.matchOwnerAccount(accounts, parsed.institution);
      final learnedCat = await repo.lookupLearnedCategory(parsed.merchant);
      final category = learnedCat ??
          MerchantCategorizer.suggestCategory(
            parsed.merchant,
            fallback: 'OTHER',
          );

      await repo.addTransaction(
        type: parsed.isIncoming ? 'INCOME' : 'EXPENSE',
        amountMyr: parsed.amountMyr,
        sourceAccountId: matchedSource?.id,
        merchantOrCounterparty: parsed.merchant ?? '${parsed.institution} Alert',
        category: parsed.isIncoming ? 'SALARY' : category,
        sourceChannel: 'NOTIFICATION',
        paymentMethod: parsed.paymentMethod,
        isPendingReview: true,
        referenceId: parsed.referenceId,
        occurredAt: item.postedAt,
      );
      savedCount++;
    }
    return savedCount;
  }

  static ({
    double amountMyr,
    String? merchant,
    String? referenceId,
    String institution,
    String paymentMethod,
    bool isIncoming,
  })? parseNotification(PendingNotificationItem item) {
    final full = '${item.title} ${item.text}'.trim();
    final amtMatch = RegExp(
      r'(?:RM|MYR)\s*([\d,]+(?:\.\d{1,2})?)',
      caseSensitive: false,
    ).firstMatch(full);
    if (amtMatch == null) return null;

    final amount = double.tryParse(amtMatch.group(1)!.replaceAll(',', ''));
    if (amount == null || amount <= 0) return null;

    final institution = _institutionFromPackage(item.packageName, full);
    final merchantMatch = RegExp(
      r'(?:paid to|transfer to|to|at|from)\s+([A-Z0-9 .&\x27\/-]{2,45})',
      caseSensitive: false,
    ).firstMatch(full);
    var merchant = merchantMatch?.group(1)?.trim();
    if (merchant != null) {
      merchant = merchant
          .replaceAll(
            RegExp(r'\b(via|on|ref|reference|date|time|with|using)\b.*$',
                caseSensitive: false),
            '',
          )
          .trim();
      if (merchant.length < 2) merchant = null;
    }

    final refMatch = RegExp(
      r'(?:ref(?:erence)?|txn|id)[\s:#]*([A-Z0-9-]{6,28})',
      caseSensitive: false,
    ).firstMatch(full);

    final isIncoming = RegExp(
      r'\b(received|credited|incoming|deposit|refund)\b',
      caseSensitive: false,
    ).hasMatch(full);

    final method = full.toLowerCase().contains('duitnow qr')
        ? 'DuitNow QR'
        : full.toLowerCase().contains('fpx')
            ? 'FPX'
            : institution.contains('eWallet') || institution == 'GrabPay'
                ? 'E-Wallet'
                : 'Bank Transfer';

    return (
      amountMyr: amount,
      merchant: merchant,
      referenceId: refMatch?.group(1)?.trim(),
      institution: institution,
      paymentMethod: method,
      isIncoming: isIncoming,
    );
  }

  static String _institutionFromPackage(String pkg, String text) {
    if (pkg.contains('maybank') || text.toLowerCase().contains('mae')) {
      return 'Maybank';
    }
    if (pkg.contains('cimb')) return 'CIMB';
    if (pkg.contains('tng')) return 'Touch \'n Go eWallet';
    if (pkg.contains('gxbank')) return 'GXBank';
    if (pkg.contains('grab')) return 'GrabPay';
    if (pkg.contains('pbebank')) return 'Public Bank';
    if (pkg.contains('rhb')) return 'RHB';
    if (pkg.contains('hongleong')) return 'Hong Leong Bank';
    if (pkg.contains('shopee')) return 'ShopeePay';
    if (pkg.contains('boost')) return 'Boost';
    return 'Bank App';
  }
}
