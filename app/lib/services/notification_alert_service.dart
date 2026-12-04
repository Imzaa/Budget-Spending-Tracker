import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../data/budget_repository.dart';
import '../data/models.dart';

/// Fires local alerts for:
/// - Daily budget 80% / 100% thresholds (F3)
/// - Monthly category budget 80% / 100% thresholds (F3)
/// - Savings goal milestones (50% / 75% / 100%) (F3)
class NotificationAlertService {
  NotificationAlertService._();

  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  static bool _initialized = false;
  static final Set<String> _sentSessionKeys = {};

  static bool get _supported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  static Future<void> initialize() async {
    if (!_supported || _initialized) return;
    try {
      const android = AndroidInitializationSettings('@mipmap/ic_launcher');
      const darwin = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: android,
          iOS: darwin,
        ),
      );
      _initialized = true;
    } catch (_) {}
  }

  static Future<void> requestPermissions() async {
    if (!_supported) return;
    await initialize();
    try {
      if (Platform.isAndroid) {
        await _plugin
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>()
            ?.requestNotificationsPermission();
      } else if (Platform.isIOS) {
        await _plugin
            .resolvePlatformSpecificImplementation<
                IOSFlutterLocalNotificationsPlugin>()
            ?.requestPermissions(alert: true, badge: true, sound: true);
      }
    } catch (_) {}
  }

  static Future<void> _showOnce({
    required String dedupKey,
    required int id,
    required String title,
    required String body,
  }) async {
    if (!_supported || _sentSessionKeys.contains(dedupKey)) return;
    _sentSessionKeys.add(dedupKey);
    await initialize();
    try {
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'budget_alerts',
            'Budget & Goal Alerts',
            channelDescription:
                'Alerts for daily/category budget limits and goal milestones.',
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
          ),
          iOS: DarwinNotificationDetails(),
        ),
      );
    } catch (_) {}
  }

  /// Evaluates daily and monthly category budgets after saving an EXPENSE.
  static Future<void> checkBudgetsAfterExpense(
    BudgetRepository repo, {
    String? category,
  }) async {
    if (!_supported) return;
    final now = DateTime.now();
    final todayKey = '${now.year}-${now.month}-${now.day}';
    final monthKey = '${now.year}-${now.month}';

    final dailyBudget = await repo.watchDailyBudget().first;
    final monthlyBudgets = await repo.watchMonthlyBudgets().first;
    final txs = await repo.getTransactions(limit: 500);

    if (dailyBudget != null && dailyBudget.limitMyr > 0) {
      final spentToday = txs
          .where((t) =>
              t.type == 'EXPENSE' &&
              t.occurredAt.year == now.year &&
              t.occurredAt.month == now.month &&
              t.occurredAt.day == now.day)
          .fold<double>(0, (sum, t) => sum + t.amountMyr);

      final ratio = spentToday / dailyBudget.limitMyr;
      if (ratio >= 1.0) {
        await _showOnce(
          dedupKey: 'daily_100_$todayKey',
          id: 1001,
          title: 'Daily budget exceeded',
          body:
              'You spent RM ${spentToday.toStringAsFixed(2)} today (limit RM ${dailyBudget.limitMyr.toStringAsFixed(2)}).',
        );
      } else if (ratio >= 0.8) {
        await _showOnce(
          dedupKey: 'daily_80_$todayKey',
          id: 1002,
          title: '80% of daily budget used',
          body:
              'RM ${(dailyBudget.limitMyr - spentToday).toStringAsFixed(2)} left for today.',
        );
      }
    }

    if (category != null && category.isNotEmpty) {
      for (final b in monthlyBudgets) {
        if (b.category != null &&
            b.category!.toUpperCase() != category.toUpperCase()) {
          continue;
        }
        final monthSpent = txs
            .where((t) =>
                t.type == 'EXPENSE' &&
                t.occurredAt.year == now.year &&
                t.occurredAt.month == now.month &&
                (b.category == null ||
                    (t.category ?? '').toUpperCase() ==
                        b.category!.toUpperCase()))
            .fold<double>(0, (sum, t) => sum + t.amountMyr);

        if (b.limitMyr <= 0) continue;
        final ratio = monthSpent / b.limitMyr;
        final label = b.category ?? 'Monthly overall';
        if (ratio >= 1.0) {
          await _showOnce(
            dedupKey: 'cat_100_${label}_$monthKey',
            id: 2000 + label.hashCode.abs() % 500,
            title: '$label budget exceeded',
            body:
                'RM ${monthSpent.toStringAsFixed(2)} spent vs RM ${b.limitMyr.toStringAsFixed(2)} limit.',
          );
        } else if (ratio >= 0.8) {
          await _showOnce(
            dedupKey: 'cat_80_${label}_$monthKey',
            id: 2500 + label.hashCode.abs() % 500,
            title: '$label budget at ${(ratio * 100).round()}%',
            body:
                'RM ${(b.limitMyr - monthSpent).toStringAsFixed(2)} remaining this month.',
          );
        }
      }
    }
  }

  static Future<void> checkGoalMilestone(SavingsGoalModel goal) async {
    if (!_supported || goal.targetAmountMyr <= 0) return;
    final pct = (goal.progress * 100).round();
    if (pct >= 100) {
      await _showOnce(
        dedupKey: 'goal_100_${goal.id}',
        id: 3000 + goal.id.hashCode.abs() % 500,
        title: 'Goal reached: ${goal.name}!',
        body:
            'You saved RM ${goal.currentAmountMyr.toStringAsFixed(2)} of RM ${goal.targetAmountMyr.toStringAsFixed(2)}.',
      );
    } else if (pct >= 75) {
      await _showOnce(
        dedupKey: 'goal_75_${goal.id}',
        id: 3500 + goal.id.hashCode.abs() % 500,
        title: '${goal.name} is 75% funded!',
        body:
            'Only RM ${goal.remainingMyr.toStringAsFixed(2)} left to reach your target.',
      );
    } else if (pct >= 50) {
      await _showOnce(
        dedupKey: 'goal_50_${goal.id}',
        id: 3800 + goal.id.hashCode.abs() % 500,
        title: 'Halfway to ${goal.name}!',
        body:
            'RM ${goal.currentAmountMyr.toStringAsFixed(2)} saved so far.',
      );
    }
  }
}
