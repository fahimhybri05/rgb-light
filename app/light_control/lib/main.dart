import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:home_widget/home_widget.dart';

import 'app_scope.dart';
import 'ble/connection_manager.dart';
import 'data/store.dart';
import 'features/home/home_screen.dart';
import 'features/widget/home_widget_bridge.dart';
import 'theme/app_theme.dart';
import 'theme/tokens.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    systemNavigationBarColor: Lc.dusk,
    statusBarIconBrightness: Brightness.light,
  ));
  final store = AppStore(FileBackend());
  await store.load();
  final lights = ConnectionManager(store);
  await HomeWidget.registerInteractivityCallback(widgetCallback);
  runApp(LightControlApp(store: store, lights: lights));
}

class LightControlApp extends StatefulWidget {
  final AppStore store;
  final ConnectionManager lights;

  const LightControlApp({super.key, required this.store, required this.lights});

  @override
  State<LightControlApp> createState() => _LightControlAppState();
}

class _LightControlAppState extends State<LightControlApp> with WidgetsBindingObserver {
  late final WidgetBridge _widget = WidgetBridge(widget.store, widget.lights);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _widget.start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) widget.lights.resume();
    if (s == AppLifecycleState.paused) {
      widget.lights.pause();
      widget.store.flush();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _widget.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      store: widget.store,
      lights: widget.lights,
      child: MaterialApp(
        title: 'Light Control',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        home: const HomeScreen(),
      ),
    );
  }
}
