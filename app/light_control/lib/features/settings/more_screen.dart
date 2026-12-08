import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import '../../widgets/lc_logo.dart';
import '../transfer/transfer_screen.dart';
import '../widget/home_widget_bridge.dart';

/// Settings: appearance, backups, home-screen widget, help.
class MoreScreen extends StatelessWidget {
  const MoreScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final scope = AppScope.of(context);
    return ListenableBuilder(
      listenable: scope.store,
      builder: (context, _) {
        final store = scope.store;
        final target = store.widgetTarget;
        final targetName = target == null
            ? 'Not set'
            : store.groups.where((g) => g.id == target).firstOrNull?.name ?? store.lightByMac(target)?.name ?? 'Not set';
        return ListView(
          padding: const EdgeInsets.fromLTRB(Lc.s4, Lc.s5, Lc.s4, 108),
          children: [
            Padding(
              padding: const EdgeInsets.only(left: Lc.s1, bottom: Lc.s4),
              child: Row(
                children: [
                  const LcLogo(size: 42, showTile: true),
                  const SizedBox(width: Lc.s3),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Settings', style: LcText.title.copyWith(color: p.textPrimary)),
                        Text('Light Control · Afterglow', style: LcText.small.copyWith(color: p.textSecondary)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Panel(
              title: 'Appearance',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Theme', style: LcText.small.copyWith(color: p.textSecondary)),
                  const SizedBox(height: Lc.s2),
                  _Segments(
                    options: const [('dark', 'Dark'), ('light', 'Light'), ('system', 'System')],
                    value: store.themeMode,
                    onPick: store.setThemeMode,
                  ),
                  const SizedBox(height: Lc.s4),
                  Text('Time format', style: LcText.small.copyWith(color: p.textSecondary)),
                  const SizedBox(height: Lc.s2),
                  _Segments(
                    options: const [('24h', '24-hour'), ('12h', '12-hour (AM/PM)')],
                    value: store.timeFormat,
                    onPick: store.setTimeFormat,
                  ),
                ],
              ),
            ),
            const SizedBox(height: Lc.s4),
            Panel(
              title: 'Aquarium',
              child: SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Aquarium mode', style: LcText.bodyStrong.copyWith(color: p.textPrimary)),
                subtitle: Text(
                  'Feeding light, algae control, moonlight and aquarium wave templates. Off: plain RGB light control.',
                  style: LcText.small.copyWith(color: p.textSecondary),
                ),
                value: store.aquarium,
                onChanged: store.setAquarium,
              ),
            ),
            const SizedBox(height: Lc.s4),
            Panel(
              title: 'Back up and move',
              child: Column(children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.ios_share_rounded),
                  title: const Text('Export settings'),
                  subtitle: const Text('Lights, their presets, schedules and waves, groups and scenes, in one file'),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ExportScreen())),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.file_open_outlined),
                  title: const Text('Import settings'),
                  subtitle: const Text('From a Light Control export file'),
                  onTap: () => startImport(context),
                ),
              ]),
            ),
            const SizedBox(height: Lc.s4),
            Panel(
              title: 'Home-screen widget',
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.widgets_outlined),
                title: const Text('Widget controls'),
                subtitle: Text(targetName),
                onTap: () => pickWidgetTarget(context),
              ),
            ),
            const SizedBox(height: Lc.s4),
            Panel(
              title: 'Help',
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('Pairing PIN', style: LcText.bodyStrong.copyWith(color: p.textPrimary)),
                Text('A new light uses 123456. Change it on the light\'s Device page.', style: LcText.small.copyWith(color: p.textSecondary)),
                const SizedBox(height: Lc.s3),
                Text('Forgot the PIN', style: LcText.bodyStrong.copyWith(color: p.textPrimary)),
                Text('Hold the BOOT button on the light for 8 seconds while it runs. Its small LED blinks, '
                    'then it restarts with factory settings and PIN 123456.',
                    style: LcText.small.copyWith(color: p.textSecondary)),
                const SizedBox(height: Lc.s3),
                Text('A light stays out of reach', style: LcText.bodyStrong.copyWith(color: p.textPrimary)),
                Text('Move closer, check its power, and turn Bluetooth off and on. '
                    'A light serves up to 3 phones at once.',
                    style: LcText.small.copyWith(color: p.textSecondary)),
              ]),
            ),
            const SizedBox(height: Lc.s4),
            TextButton(
              onPressed: () => showLicensePage(
                context: context,
                applicationName: 'Light Control',
                applicationIcon: const Padding(
                  padding: EdgeInsets.all(Lc.s3),
                  child: LcLogo(size: 56, showTile: true),
                ),
              ),
              child: const Text('Open-source licenses'),
            ),
          ],
        );
      },
    );
  }
}

/// A row of choices in a pill, one selected.
class _Segments extends StatelessWidget {
  final List<(String, String)> options; // (value, label)
  final String value;
  final ValueChanged<String> onPick;
  const _Segments({required this.options, required this.value, required this.onPick});

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: p.surfaceHigh,
        borderRadius: BorderRadius.circular(Lc.rPill),
        border: Border.all(color: p.border),
      ),
      child: Row(
        children: [
          for (final (v, label) in options)
            Expanded(
              child: Semantics(
                button: true,
                selected: value == v,
                child: GestureDetector(
                  onTap: () => onPick(v),
                  child: AnimatedContainer(
                    duration: Lc.quick,
                    padding: const EdgeInsets.symmetric(vertical: Lc.s2),
                    decoration: BoxDecoration(
                      color: value == v ? p.brand : Colors.transparent,
                      borderRadius: BorderRadius.circular(Lc.rPill),
                    ),
                    child: Text(
                      label,
                      textAlign: TextAlign.center,
                      style: LcText.small.copyWith(
                        fontWeight: value == v ? FontWeight.w700 : FontWeight.w400,
                        color: value == v ? Colors.white : p.textSecondary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
