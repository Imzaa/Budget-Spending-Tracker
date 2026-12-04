import 'package:material_ui/material_ui.dart';

import 'budget_repository.dart';

/// Provides [BudgetRepository] (when the local PowerSync DB is open) to
/// descendant screens.
class DatabaseScope extends InheritedWidget {
  const DatabaseScope({
    super.key,
    required this.repository,
    required this.syncError,
    required super.child,
  });

  final BudgetRepository? repository;
  final String? syncError;

  static BudgetRepository? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<DatabaseScope>()
        ?.repository;
  }

  static DatabaseScope? scopeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<DatabaseScope>();
  }

  @override
  bool updateShouldNotify(DatabaseScope oldWidget) {
    return repository != oldWidget.repository ||
        syncError != oldWidget.syncError;
  }
}
