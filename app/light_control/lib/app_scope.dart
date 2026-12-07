import 'package:flutter/widgets.dart';

import 'ble/connection_manager.dart';
import 'data/store.dart';

/// Gives every screen the store and the connection manager.
class AppScope extends InheritedWidget {
  final AppStore store;
  final ConnectionManager lights;

  const AppScope({super.key, required this.store, required this.lights, required super.child});

  static AppScope of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!;

  @override
  bool updateShouldNotify(AppScope old) => old.store != store || old.lights != lights;
}
