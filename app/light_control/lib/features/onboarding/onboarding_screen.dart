import 'package:material_ui/material_ui.dart';
import 'package:universal_ble/universal_ble.dart';

import '../../app_scope.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/lc_logo.dart';
import '../../widgets/light_orb.dart';
import '../scan/scan_screen.dart';

/// 3-step atmospheric onboarding for first-time users.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _ctl = PageController();
  int _page = 0;

  static const _pages = [
    (
      color: Color(0xFFFFB26B),
      title: 'Your lights, in one calm place',
      body: 'Control color, brightness, scenes, and daylight waves for every light in your home over Bluetooth.',
    ),
    (
      color: Color(0xFF8B7CFF),
      title: 'Connect directly, no hub needed',
      body: 'Light Control talks straight to your lights over Bluetooth Low Energy. Allow Bluetooth access on the next step so we can find them.',
    ),
    (
      color: Color(0xFF64E3FF),
      title: 'Ready to pair',
      body: 'Power on a light nearby. When your phone asks for a pairing PIN, enter 123456 unless you changed it.',
    ),
  ];

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  Future<void> _next() async {
    if (_page == 1) {
      try {
        await UniversalBle.requestPermissions();
      } catch (_) {}
    }
    if (_page < _pages.length - 1) {
      _ctl.nextPage(duration: Lc.hero, curve: Lc.curve);
    } else {
      await _finish(openScan: true);
    }
  }

  Future<void> _finish({required bool openScan}) async {
    final scope = AppScope.of(context);
    scope.store.setOnboardingDone(true);
    if (openScan && mounted) {
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ScanScreen()));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final current = _pages[_page];
    return Scaffold(
      body: Stack(
        children: [
          AmbientBleed(colors: [current.color], intensity: 1.15),
          SafeArea(
            child: Column(
              children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: Padding(
                    padding: const EdgeInsets.only(right: Lc.s3, top: Lc.s2),
                    child: TextButton(
                      onPressed: () => _finish(openScan: false),
                      child: Text('Skip', style: LcText.bodyStrong.copyWith(color: p.textSecondary)),
                    ),
                  ),
                ),
                Expanded(
                  child: PageView.builder(
                    controller: _ctl,
                    itemCount: _pages.length,
                    onPageChanged: (i) => setState(() => _page = i),
                    itemBuilder: (context, i) {
                      final item = _pages[i];
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: Lc.s6),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (i == 0)
                              const LcLoader(size: 156)
                            else
                              LightOrb(color: item.color, on: true, brightness: 92, glow: 1.0, size: 156),
                            const SizedBox(height: Lc.s7),
                            Text(
                              item.title,
                              textAlign: TextAlign.center,
                              style: LcText.title.copyWith(color: p.textPrimary, fontSize: 26),
                            ),
                            const SizedBox(height: Lc.s4),
                            Text(
                              item.body,
                              textAlign: TextAlign.center,
                              style: LcText.body.copyWith(color: p.textSecondary),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(Lc.s5, Lc.s3, Lc.s5, Lc.s6),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          for (var i = 0; i < _pages.length; i++)
                            AnimatedContainer(
                              duration: Lc.settle,
                              curve: Lc.curve,
                              margin: const EdgeInsets.symmetric(horizontal: 4),
                              width: i == _page ? 24 : 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: i == _page ? p.brand : p.surfaceHigh,
                                borderRadius: BorderRadius.circular(Lc.rPill),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: Lc.s5),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: _next,
                          child: Text(_page == _pages.length - 1 ? 'Find your first light' : 'Continue'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
