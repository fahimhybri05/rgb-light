import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:home_widget/home_widget.dart';
import 'package:material_ui/material_ui.dart';

import 'app_scope.dart';
import 'ble/connection_manager.dart';
import 'ble/presence.dart';
import 'core/time_format.dart';
import 'data/store.dart';
import 'features/home/home_screen.dart';
import 'features/onboarding/onboarding_screen.dart';
import 'features/widget/home_widget_bridge.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    systemNavigationBarColor: Colors.transparent,
  ));
  final store = AppStore(kIsWeb ? MemoryBackend() : FileBackend());
  await store.load();
  final lights = ConnectionManager(store, scanner: kIsWeb ? null : UniversalBleScanner());
  if (!kIsWeb) {
    await HomeWidget.registerInteractivityCallback(widgetCallback);
  }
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
      widget.store.flush().catchError((Object e) => debugPrint('Pause flush failed: $e'));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _widget.stop();
    super.dispose();
  }

  ThemeMode _resolveThemeMode(String m) => switch (m) {
        'light' => ThemeMode.light,
        'system' => ThemeMode.system,
        _ => ThemeMode.dark,
      };

  @override
  Widget build(BuildContext context) {
    return AppScope(
      store: widget.store,
      lights: widget.lights,
      child: ListenableBuilder(
        listenable: widget.store,
        builder: (context, _) {
          final mode = _resolveThemeMode(widget.store.themeMode);
          final use24h = widget.store.timeFormat != '12h';
          appUse24h = use24h; // every hhmm()/hhmmss() follows it
          return MaterialApp(
            title: 'Light Control',
            debugShowCheckedModeBanner: false,
            theme: buildTheme(Brightness.light, use24h),
            darkTheme: buildTheme(Brightness.dark, use24h),
            themeMode: mode,
            // the system time picker follows the app's clock format too
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: use24h),
              child: child!,
            ),
            home: (widget.store.onboardingDone || widget.store.lights.isNotEmpty)
                ? const HomeScreen()
                : const OnboardingScreen(),
          );
        },
      ),
    );
  }
}
