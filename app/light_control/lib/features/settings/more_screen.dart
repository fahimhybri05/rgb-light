import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import '../transfer/transfer_screen.dart';
import '../widget/home_widget_bridge.dart';

/// Everything that is not a light: backups, the home-screen widget, help.
class MoreScreen extends StatelessWidget {
  const MoreScreen({super.key});

  @override
  Widget build(BuildContext context) {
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
          padding: const EdgeInsets.fromLTRB(Lc.s4, Lc.s5, Lc.s4, Lc.s6),
          children: [
            const Padding(
              padding: EdgeInsets.only(left: Lc.s2, bottom: Lc.s4),
              child: Text('More', style: LcText.title),
            ),
            Panel(
              title: 'Back up and move',
              child: Column(children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.ios_share),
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
                Text('Pairing PIN', style: LcText.bodyStrong),
                Text('A new light uses 123456. Change it on the light\'s Device page.', style: LcText.small),
                const SizedBox(height: Lc.s3),
                Text('Forgot the PIN', style: LcText.bodyStrong),
                Text('Hold the BOOT button on the light for 8 seconds while it runs. Its small LED blinks, '
                    'then it restarts with factory settings and PIN 123456.',
                    style: LcText.small),
                const SizedBox(height: Lc.s3),
                Text('A light stays out of reach', style: LcText.bodyStrong),
                Text('Move closer, check its power, and turn Bluetooth off and on. '
                    'A light serves up to 3 phones at once.',
                    style: LcText.small),
              ]),
            ),
            const SizedBox(height: Lc.s4),
            TextButton(
              onPressed: () => showLicensePage(context: context, applicationName: 'Light Control'),
              child: const Text('Open-source licenses'),
            ),
          ],
        );
      },
    );
  }
}
