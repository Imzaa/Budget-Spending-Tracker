import 'dart:convert';
import 'dart:typed_data';

const kTransactionCategories = <String>[
  'FOOD',
  'TRANSPORT',
  'SHOPPING',
  'BILLS',
  'ENTERTAINMENT',
  'GROCERIES',
  'HEALTH',
  'SALARY',
  'TRANSFER',
  'OTHER',
];

const kAccountTypes = <String>[
  'BANK',
  'EWALLET',
  'CREDIT_CARD',
  'CASH',
];

const kPaymentMethods = <String>[
  'DuitNow QR',
  'FPX',
  'Card',
  'E-Wallet',
  'Bank Transfer',
  'Cash',
];

const kTransferSubtypes = <String>[
  'DuitNow',
  'IBG/InstaPay',
  'E-Wallet Top-Up',
  'Same-Bank',
];

const kRolloverModes = <String>[
  'NONE',
  'WEEKLY',
  'MONTHLY',
];

const kMalaysianInstitutions = <String>[
  'Maybank',
  'CIMB',
  'Touch \'n Go eWallet',
  'GXBank',
  'Public Bank',
  'RHB',
  'Hong Leong Bank',
  'AmBank',
  'Bank Islam',
  'GrabPay',
  'ShopeePay',
  'Boost',
  'MAE',
  'ASB',
  'Tabung Haji',
  'Cash',
];

double _toDouble(dynamic value) {
  if (value == null) return 0.0;
  if (value is num) return value.toDouble();
  return double.tryParse(value.toString()) ?? 0.0;
}

bool _toBool(dynamic value) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) return value == 'true' || value == '1';
  return false;
}

DateTime _toDateTime(dynamic value) {
  if (value is DateTime) return value;
  if (value is String && value.isNotEmpty) {
    return DateTime.tryParse(value)?.toLocal() ?? DateTime.now();
  }
  return DateTime.now();
}

DateTime? _toNullableDateTime(dynamic value) {
  if (value == null) return null;
  if (value is DateTime) return value;
  if (value is String && value.isNotEmpty) {
    return DateTime.tryParse(value)?.toLocal();
  }
  return null;
}

class AccountModel {
  const AccountModel({
    required this.id,
    required this.userId,
    required this.name,
    this.institution,
    required this.accountType,
    required this.currentBalance,
    this.last4OrAlias,
    required this.isOwnerRegistered,
  });

  final String id;
  final String userId;
  final String name;
  final String? institution;
  final String accountType;
  final double currentBalance;
  final String? last4OrAlias;
  final bool isOwnerRegistered;

  factory AccountModel.fromRow(Map<String, dynamic> row) {
    return AccountModel(
      id: row['id'] as String,
      userId: (row['user_id'] ?? '') as String,
      name: (row['name'] ?? '') as String,
      institution: row['institution'] as String?,
      accountType: (row['account_type'] ?? 'BANK') as String,
      currentBalance: _toDouble(row['current_balance']),
      last4OrAlias: row['last4_or_alias'] as String?,
      isOwnerRegistered: _toBool(row['is_owner_registered']),
    );
  }
}

class TransactionModel {
  const TransactionModel({
    required this.id,
    required this.userId,
    required this.type,
    required this.amountMyr,
    this.sourceAccountId,
    this.destinationAccountId,
    this.transferPairId,
    this.merchantOrCounterparty,
    this.category,
    required this.sourceChannel,
    this.paymentMethod,
    this.transferSubtype,
    this.isPendingReview = false,
    this.referenceId,
    this.dedupHash,
    required this.occurredAt,
  });

  final String id;
  final String userId;
  final String type; // EXPENSE | INCOME | TRANSFER
  final double amountMyr;
  final String? sourceAccountId;
  final String? destinationAccountId;
  final String? transferPairId;
  final String? merchantOrCounterparty;
  final String? category;
  final String sourceChannel;
  final String? paymentMethod;
  final String? transferSubtype;
  final bool isPendingReview;
  final String? referenceId;
  final String? dedupHash;
  final DateTime occurredAt;

  factory TransactionModel.fromRow(Map<String, dynamic> row) {
    return TransactionModel(
      id: row['id'] as String,
      userId: (row['user_id'] ?? '') as String,
      type: (row['type'] ?? 'EXPENSE') as String,
      amountMyr: _toDouble(row['amount_myr']),
      sourceAccountId: row['source_account_id'] as String?,
      destinationAccountId: row['destination_account_id'] as String?,
      transferPairId: row['transfer_pair_id'] as String?,
      merchantOrCounterparty: row['merchant_or_counterparty'] as String?,
      category: row['category'] as String?,
      sourceChannel: (row['source_channel'] ?? 'MANUAL') as String,
      paymentMethod: row['payment_method'] as String?,
      transferSubtype: row['transfer_subtype'] as String?,
      isPendingReview: _toBool(row['is_pending_review']),
      referenceId: row['reference_id'] as String?,
      dedupHash: row['dedup_hash'] as String?,
      occurredAt: _toDateTime(row['occurred_at']),
    );
  }
}

class BudgetModel {
  const BudgetModel({
    required this.id,
    required this.userId,
    required this.period,
    this.category,
    required this.limitMyr,
    required this.rolloverEnabled,
    this.rolloverMode = 'NONE',
    this.createdAt,
  });

  final String id;
  final String userId;
  final String period; // DAILY | MONTHLY
  final String? category;
  final double limitMyr;
  final bool rolloverEnabled;
  final String rolloverMode; // NONE | WEEKLY | MONTHLY
  final DateTime? createdAt;

  String get effectiveRolloverMode {
    if (rolloverMode != 'NONE') return rolloverMode;
    return rolloverEnabled ? 'WEEKLY' : 'NONE';
  }

  factory BudgetModel.fromRow(Map<String, dynamic> row) {
    final enabled = _toBool(row['rollover_enabled']);
    final mode = (row['rollover_mode'] as String?) ?? (enabled ? 'WEEKLY' : 'NONE');
    return BudgetModel(
      id: row['id'] as String,
      userId: (row['user_id'] ?? '') as String,
      period: (row['period'] ?? 'DAILY') as String,
      category: row['category'] as String?,
      limitMyr: _toDouble(row['limit_myr']),
      rolloverEnabled: enabled,
      rolloverMode: mode,
      createdAt: _toNullableDateTime(row['created_at']),
    );
  }
}

class SavingsGoalModel {
  const SavingsGoalModel({
    required this.id,
    required this.userId,
    required this.name,
    required this.targetAmountMyr,
    required this.currentAmountMyr,
    this.targetDate,
    this.linkedAccountId,
  });

  final String id;
  final String userId;
  final String name;
  final double targetAmountMyr;
  final double currentAmountMyr;
  final DateTime? targetDate;
  final String? linkedAccountId;

  double get progress =>
      targetAmountMyr <= 0 ? 0 : (currentAmountMyr / targetAmountMyr).clamp(0, 1);

  double get remainingMyr =>
      (targetAmountMyr - currentAmountMyr).clamp(0, double.infinity);

  double? get requiredDailyMyr {
    if (targetDate == null || remainingMyr <= 0) return null;
    final days = targetDate!.difference(DateTime.now()).inDays;
    if (days <= 0) return remainingMyr;
    return remainingMyr / days;
  }

  double? get requiredMonthlyMyr {
    final daily = requiredDailyMyr;
    if (daily == null) return null;
    return daily * 30;
  }

  factory SavingsGoalModel.fromRow(Map<String, dynamic> row) {
    return SavingsGoalModel(
      id: row['id'] as String,
      userId: (row['user_id'] ?? '') as String,
      name: (row['name'] ?? '') as String,
      targetAmountMyr: _toDouble(row['target_amount_myr']),
      currentAmountMyr: _toDouble(row['current_amount_myr']),
      targetDate: _toNullableDateTime(row['target_date']),
      linkedAccountId: row['linked_account_id'] as String?,
    );
  }
}

class ReceiptModel {
  const ReceiptModel({
    required this.id,
    required this.userId,
    this.transactionId,
    this.storagePath,
    this.rawExtractedJson,
    this.ocrRawText,
    this.confidence,
  });

  final String id;
  final String userId;
  final String? transactionId;
  final String? storagePath;
  final String? rawExtractedJson;
  final String? ocrRawText;
  final double? confidence;

  factory ReceiptModel.fromRow(Map<String, dynamic> row) {
    return ReceiptModel(
      id: row['id'] as String,
      userId: (row['user_id'] ?? '') as String,
      transactionId: row['transaction_id'] as String?,
      storagePath: row['storage_path'] as String?,
      rawExtractedJson: row['raw_extracted_json'] as String?,
      ocrRawText: row['ocr_raw_text'] as String?,
      confidence: row['confidence'] != null ? _toDouble(row['confidence']) : null,
    );
  }
}

class DeviceModel {
  const DeviceModel({
    required this.id,
    required this.userId,
    required this.deviceName,
    required this.platform,
    required this.lastSyncAt,
    this.deviceId,
  });

  final String id;
  final String userId;
  final String deviceName;
  final String platform;
  final DateTime lastSyncAt;
  final String? deviceId;

  factory DeviceModel.fromRow(Map<String, dynamic> row) {
    return DeviceModel(
      id: row['id'] as String,
      userId: (row['user_id'] ?? '') as String,
      deviceName: (row['device_name'] ?? 'Unknown Device') as String,
      platform: (row['platform'] ?? 'Device') as String,
      lastSyncAt: _toDateTime(row['last_sync_at']),
      deviceId: row['device_id'] as String?,
    );
  }
}

class ExtractedLineItem {
  const ExtractedLineItem({required this.description, required this.amount});

  final String description;
  final double amount;

  factory ExtractedLineItem.fromJson(Map<String, dynamic> json) {
    return ExtractedLineItem(
      description: (json['description'] ?? '') as String,
      amount: _toDouble(json['amount']),
    );
  }

  Map<String, dynamic> toJson() => {
        'description': description,
        'amount': amount,
      };
}

class ExtractedReceipt {
  const ExtractedReceipt({
    required this.kind,
    required this.amountMyr,
    required this.suggestedType,
    required this.confidence,
    this.merchantOrCounterparty,
    this.occurredAt,
    this.referenceId,
    this.sourceInstitution,
    this.paymentMethod,
    this.senderName,
    this.receiverName,
    this.transferSubtype,
    this.suggestedCategory,
    this.sstAmount,
    this.serviceChargeAmount,
    this.lineItems = const [],
    this.ocrRawText,
    this.ocrEngine = 'CLOUD_AI',
    this.imageBytes,
    this.imageMimeType,
    required this.rawJson,
  });

  final String kind;
  final double amountMyr;
  final String suggestedType;
  final double confidence;
  final String? merchantOrCounterparty;
  final DateTime? occurredAt;
  final String? referenceId;
  final String? sourceInstitution;
  final String? paymentMethod;
  final String? senderName;
  final String? receiverName;
  final String? transferSubtype;
  final String? suggestedCategory;
  final double? sstAmount;
  final double? serviceChargeAmount;
  final List<ExtractedLineItem> lineItems;
  final String? ocrRawText;
  final String ocrEngine; // ML_KIT | CLOUD_AI | QR
  final Uint8List? imageBytes;
  final String? imageMimeType;
  final String rawJson;

  ExtractedReceipt copyWith({
    Uint8List? imageBytes,
    String? imageMimeType,
    String? ocrRawText,
  }) {
    return ExtractedReceipt(
      kind: kind,
      amountMyr: amountMyr,
      suggestedType: suggestedType,
      confidence: confidence,
      merchantOrCounterparty: merchantOrCounterparty,
      occurredAt: occurredAt,
      referenceId: referenceId,
      sourceInstitution: sourceInstitution,
      paymentMethod: paymentMethod,
      senderName: senderName,
      receiverName: receiverName,
      transferSubtype: transferSubtype,
      suggestedCategory: suggestedCategory,
      sstAmount: sstAmount,
      serviceChargeAmount: serviceChargeAmount,
      lineItems: lineItems,
      ocrRawText: ocrRawText ?? this.ocrRawText,
      ocrEngine: ocrEngine,
      imageBytes: imageBytes ?? this.imageBytes,
      imageMimeType: imageMimeType ?? this.imageMimeType,
      rawJson: rawJson,
    );
  }

  factory ExtractedReceipt.fromJson(
    Map<String, dynamic> json, {
    String ocrEngine = 'CLOUD_AI',
    String? ocrRawText,
    Uint8List? imageBytes,
    String? imageMimeType,
  }) {
    final items = (json['line_items'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(ExtractedLineItem.fromJson)
        .toList();
    final rawOccurredAt = json['occurred_at'] as String?;
    return ExtractedReceipt(
      kind: (json['kind'] ?? 'UNKNOWN') as String,
      amountMyr: _toDouble(json['amount_myr']),
      suggestedType: (json['suggested_type'] ?? 'EXPENSE') as String,
      confidence: _toDouble(json['confidence']),
      merchantOrCounterparty: json['merchant_or_counterparty'] as String?,
      occurredAt: (rawOccurredAt != null && rawOccurredAt.isNotEmpty)
          ? DateTime.tryParse(rawOccurredAt)?.toLocal()
          : null,
      referenceId: json['reference_id'] as String?,
      sourceInstitution: json['source_institution'] as String?,
      paymentMethod: json['payment_method'] as String?,
      senderName: json['sender_name'] as String?,
      receiverName: json['receiver_name'] as String?,
      transferSubtype: json['transfer_subtype'] as String?,
      suggestedCategory: json['suggested_category'] as String?,
      sstAmount: json['sst_amount'] != null ? _toDouble(json['sst_amount']) : null,
      serviceChargeAmount: json['service_charge_amount'] != null
          ? _toDouble(json['service_charge_amount'])
          : null,
      lineItems: items,
      ocrRawText: ocrRawText,
      ocrEngine: ocrEngine,
      imageBytes: imageBytes,
      imageMimeType: imageMimeType,
      rawJson: jsonEncode(json),
    );
  }
}

class DedupMatch {
  const DedupMatch({
    required this.existing,
    required this.reason,
    required this.score,
  });

  final TransactionModel existing;
  final String reason;
  final double score; // 0.0 - 1.0
}

class TransferPairCandidate {
  const TransferPairCandidate({
    required this.outgoing,
    required this.incoming,
    required this.reason,
  });

  final TransactionModel outgoing;
  final TransactionModel incoming;
  final String reason;
}

class PendingNotificationItem {
  const PendingNotificationItem({
    required this.packageName,
    required this.title,
    required this.text,
    required this.postedAt,
  });

  final String packageName;
  final String title;
  final String text;
  final DateTime postedAt;

  factory PendingNotificationItem.fromJson(Map<String, dynamic> json) {
    final ts = json['posted_at'];
    return PendingNotificationItem(
      packageName: (json['package_name'] ?? '') as String,
      title: (json['title'] ?? '') as String,
      text: (json['text'] ?? '') as String,
      postedAt: ts is int
          ? DateTime.fromMillisecondsSinceEpoch(ts)
          : DateTime.now(),
    );
  }
}
