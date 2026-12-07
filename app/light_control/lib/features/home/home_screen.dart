import 'package:material_ui/material_ui.dart';
import 'package:universal_ble/universal_ble.dart';

import '../../app_scope.dart';
import '../../theme/tokens.dart';
import '../scenes/scenes_screen.dart';
import '../settings/more_screen.dart';
import 'lights_tab.dart';

/// Three places, reachable with a thumb: lights, scenes, and everything else.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;
  bool _started = false;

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
      // Shown on the lights tab as "Bluetooth is off or not allowed"
    }
    await scope.lights.connectAll();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: IndexedStack(
          index: _tab,
          children: const [LightsTab(), ScenesScreen(), MoreScreen()],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        backgroundColor: Lc.twilight,
        indicatorColor: Lc.haze,
        surfaceTintColor: Colors.transparent,
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.light_outlined), selectedIcon: Icon(Icons.light), label: 'Lights'),
          NavigationDestination(icon: Icon(Icons.auto_awesome_outlined), selectedIcon: Icon(Icons.auto_awesome), label: 'Scenes'),
          NavigationDestination(icon: Icon(Icons.tune_outlined), selectedIcon: Icon(Icons.tune), label: 'More'),
        ],
      ),
    );
  }
}
