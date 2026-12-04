import 'package:powersync/powersync.dart';

import 'account.dart';
import 'transaction.dart';

/// App-wide data access. Wired in main.dart once the database is open.
class AppData {
  AppData(this.db);

  final PowerSyncDatabase db;

  late final AccountDao accounts = AccountDao(db);
  late final TransactionDao transactions = TransactionDao(db);
}
