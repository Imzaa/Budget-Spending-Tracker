import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../data/budget_repository.dart';

/// PDPA data export: writes the user's full data (accounts,
/// transactions, budgets, goals) as a single CSV and opens the share
/// sheet so it can be saved anywhere. Nothing leaves the device
/// unless the user chooses to share.
Future<void> exportAllData(
  BuildContext context,
  BudgetRepository repo,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final box = context.findRenderObject() as RenderBox?;
  final origin = box != null
      ? box.localToGlobal(Offset.zero) & box.size
      : null;

  try {
    final accounts = await repo.getAccounts();
    final transactions = await repo.watchTransactions().first;
    final dailyBudget = await repo.watchDailyBudget().first;
    final goals = await repo.watchSavingsGoals().first;

    final buffer = StringBuffer()
      ..writeln('# BudgetTracking data export — ${DateTime.now().toIso8601String()}')
      ..writeln()
      ..writeln('## accounts')
      ..writeln('id,name,institution,account_type,balance_myr')
      ..writeAll(accounts.map((a) => _row([
            a.id,
            a.name,
            a.institution ?? '',
            a.accountType,
            a.currentBalance.toStringAsFixed(2),
          ])), '\n')
      ..writeln()
      ..writeln('## transactions')
      ..writeln('id,date,type,amount_myr,merchant,category,source_channel,reference_id')
      ..writeAll(transactions.map((t) => _row([
            t.id,
            t.occurredAt.toIso8601String(),
            t.type,
            t.amountMyr.toStringAsFixed(2),
            t.merchantOrCounterparty ?? '',
            t.category ?? '',
            t.sourceChannel,
            t.referenceId ?? '',
          ])), '\n');

    if (goals.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln('## savings_goals')
        ..writeln('id,name,target_myr,current_myr,target_date')
        ..writeAll(goals.map((g) => _row([
              g.id,
              g.name,
              g.targetAmountMyr.toStringAsFixed(2),
              g.currentAmountMyr.toStringAsFixed(2),
              g.targetDate?.toIso8601String() ?? '',
            ])), '\n');
    }

    if (dailyBudget != null) {
      buffer
        ..writeln()
        ..writeln('## daily_budget')
        ..writeln('period,limit_myr,rollover_enabled')
        ..writeln(_row([
          dailyBudget.period,
          dailyBudget.limitMyr.toStringAsFixed(2),
          dailyBudget.rolloverEnabled ? '1' : '0',
        ]));
    }

    await SharePlus.instance.share(
      ShareParams(
        text: buffer.toString(),
        title: 'BudgetTracking data export',
        sharePositionOrigin: origin,
      ),
    );
  } catch (e) {
    messenger.showSnackBar(
      SnackBar(content: Text('Export failed: $e')),
    );
  }
}

String _row(List<String> cells) => cells
    .map((c) =>
        c.contains(',') || c.contains('"') || c.contains('\n')
            ? '"${c.replaceAll('"', '""')}"'
            : c)
    .join(',');
