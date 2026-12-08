import 'package:material_ui/material_ui.dart';
import 'package:universal_ble/universal_ble.dart';

import '../../app_scope.dart';
import '../../widgets/glass_card.dart';
import '../routines/routines_screen.dart';
import '../scenes/scenes_screen.dart';
import '../settings/more_screen.dart';
import 'lights_tab.dart';

/// Four places, reachable with a thumb: Home, Scenes, Routines, Settings.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;
  bool _started = false;

  static const _navItems = [
    (icon: Icons.light_outlined, activeIcon: Icons.light_rounded, label: 'Home'),
    (icon: Icons.auto_awesome_outlined, activeIcon: Icons.auto_awesome_rounded, label: 'Scenes'),
    (icon: Icons.schedule_rounded, activeIcon: Icons.watch_later_rounded, label: 'Routines'),
    (icon: Icons.tune_rounded, activeIcon: Icons.tune_rounded, label: 'Settings'),
  ];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _start();
  }

  Future<void> _start() async {
    final scope = AppScope.of(context);
    try {
      await UniversalBle.requestPermissions();
    } catch (_) {
      // Shown on the lights tab as a Bluetooth notice
    }
    await scope.lights.connectAll();
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([scope.store, scope.lights]),
      builder: (context, _) {
        final activeColors = <Color>[
          for (final l in scope.store.lights)
            if (scope.lights.maybe(l.id)?.isOnline == true && scope.lights.maybe(l.id)?.state?.on == true)
              scope.lights.maybe(l.id)!.state!.shownColor,
        ];
        return Scaffold(
          extendBody: true,
          body: Stack(
            children: [
              AmbientBleed(colors: activeColors),
              SafeArea(
                bottom: false,
                child: IndexedStack(
                  index: _tab,
                  children: const [LightsTab(), ScenesScreen(), RoutinesScreen(), MoreScreen()],
                ),
              ),
            ],
          ),
          bottomNavigationBar: FloatingNavPill(
            selectedIndex: _tab,
            onSelect: (i) => setState(() => _tab = i),
            items: _navItems,
          ),
        );
      },
    );
  }
}
