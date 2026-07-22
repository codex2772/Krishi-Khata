import 'package:flutter/widgets.dart';

import 'core/config/config_service.dart';
import 'data/local/database.dart';
import 'features/inventory/data/product_repository.dart';
import 'features/inventory/data/stock_service.dart';

/// Dependency holder for the current store, exposed to the widget tree. Keeps
/// screens free of global singletons and trivially testable (wrap with a test
/// [AppScope] over an in-memory DB).
class AppScope extends InheritedWidget {
  const AppScope({
    super.key,
    required this.db,
    required this.storeId,
    required this.config,
    required this.products,
    required this.stock,
    required super.child,
  });

  final AppDatabase db;
  final String storeId;
  final ConfigService config;
  final ProductRepository products;
  final StockService stock;

  static AppScope of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'No AppScope found in context');
    return scope!;
  }

  @override
  bool updateShouldNotify(AppScope oldWidget) =>
      db != oldWidget.db || storeId != oldWidget.storeId;
}
