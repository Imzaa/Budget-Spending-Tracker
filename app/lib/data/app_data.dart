import 'package:powersync/powersync.dart';

import 'account.dart';
import 'budget.dart';
import 'savings_goal.dart';
import 'transaction.dart';

/// App-wide data access. Wired in main.dart once the database is open.
class AppData {
  AppData(this.db);

  final PowerSyncDatabase db;

  late final AccountDao accounts = AccountDao(db);
  late final TransactionDao transactions = TransactionDao(db);
  late final BudgetDao budgets = BudgetDao(db);
  late final SavingsGoalDao goals = SavingsGoalDao(db);
}
