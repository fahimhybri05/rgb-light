import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../app_scope.dart';
import '../../data/transfer.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import '../../widgets/lc_logo.dart';

/// Choose what to export, then share the file (save to Files, send, ...).
class ExportScreen extends StatefulWidget {
  const ExportScreen({super.key});

  @override
  State<ExportScreen> createState() => _ExportScreenState();
}

class _ExportScreenState extends State<ExportScreen> {
  Set<String>? _picked; // null = everything
  bool _busy = false; // one export at a time (a double tap opened two share sheets)

  Future<void> _export() async {
    if (_busy) return;
    setState(() => _busy = true);
    final scope = AppScope.of(context);
    try {
      // Read fresh settings from the lights in reach, so the file is current
      for (final l in scope.store.lights) {
        final c = scope.lights.maybe(l.id);
        if (c != null && c.isOnline) {
          try {
            final cfg = await c.reloadConfig();
            scope.store.noteDevice(l.id, config: cfg);
          } catch (_) {}
        }
      }
      final file = ExportFile.fromStore(scope.store, onlyMacs: _picked);
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/${ExportFile.fileName}');
      await f.writeAsString(file.encode());
      await SharePlus.instance.share(ShareParams(files: [XFile(f.path, mimeType: 'application/json')], subject: 'Light Control settings'));
    } catch (_) {
      if (mounted) toast(context, 'Could not export the settings. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final store = AppScope.of(context).store;
    final missing = store.lights.where((l) => l.config == null).map((l) => l.name).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Export settings')),
      body: ListView(
        padding: const EdgeInsets.all(Lc.s4),
        children: [
          Panel(
            child: Column(children: [
              RadioGroup<bool>(
                groupValue: _picked == null,
                onChanged: (v) => setState(() => _picked = v! ? null : {}),
                child: const Column(children: [
                  RadioListTile<bool>(value: true, title: Text('Everything'), contentPadding: EdgeInsets.zero),
                  RadioListTile<bool>(value: false, title: Text('Chosen lights'), contentPadding: EdgeInsets.zero),
                ]),
              ),
              if (_picked != null)
                for (final l in store.lights)
                  CheckboxListTile(
                    value: _picked!.contains(l.mac),
                    onChanged: (v) => setState(() => v! ? _picked!.add(l.mac) : _picked!.remove(l.mac)),
                    title: Text(l.name, style: LcText.body),
                    contentPadding: const EdgeInsets.only(left: Lc.s5),
                    activeColor: p.brand,
                    checkColor: Colors.white,
                  ),
            ]),
          ),
          if (missing.isNotEmpty) ...[
            const SizedBox(height: Lc.s3),
            Text('Not read yet, so exported without settings: ${missing.join(', ')}. Connect them once to include their settings.',
                style: LcText.small),
          ],
          const SizedBox(height: Lc.s5),
          FilledButton(
            onPressed: _busy || (_picked != null && _picked!.isEmpty) ? null : _export,
            child: _busy ? const LcLoader(size: 22) : const Text('Export and share'),
          ),
        ],
      ),
    );
  }
}

/// Pick a file, show what is in it, then merge or replace.
Future<void> startImport(BuildContext context) async {
  final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['json']);
  if (files.isEmpty || !context.mounted) return;
  final ExportFile file;
  try {
    file = ExportFile.decode(utf8.decode(await files.first.xFile.readAsBytes()));
  } on FormatException catch (e) {
    if (context.mounted) toast(context, e.message);
    return;
  }
  if (!context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ImportScreen(file: file)));
}

class ImportScreen extends StatefulWidget {
  final ExportFile file;
  const ImportScreen({super.key, required this.file});

  @override
  State<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends State<ImportScreen> {
  ImportMode _mode = ImportMode.merge;
  bool _apply = true;
  bool _busy = false;

  Future<void> _import() async {
    final scope = AppScope.of(context);
    if (_mode == ImportMode.replace &&
        !await confirm(context,
            title: 'Replace everything?',
            body: 'Lights, groups and scenes in this app are replaced by the ones in the file.',
            action: 'Replace')) {
      return;
    }
    setState(() => _busy = true);
    applyImport(scope.store, widget.file, _mode);
    var sent = 0;
    if (_apply) {
      for (final e in widget.file.lights) {
        final c = scope.lights.byMac(e.mac);
        if (e.config == null || c == null || !c.isOnline) continue;
        try {
          // The entry's name is the one shown in the app; send that one.
          await c.applyConfig(e.config!.copyWith(name: e.name), withName: true);
          sent++;
        } catch (_) {}
      }
    }
    await scope.lights.connectAll();
    if (!mounted) return;
    final done = _apply ? 'Imported. Settings sent to $sent light${sent == 1 ? '' : 's'} in reach.' : 'Imported.';
    final skipped = widget.file.skippedNote;
    toast(context, skipped == null ? done : '$done $skipped');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.file;
    final store = AppScope.of(context).store;
    final known = f.lights.where((l) => store.lightByMac(l.mac) != null).length;
    return Scaffold(
      appBar: AppBar(title: const Text('Import settings')),
      body: ListView(
        padding: const EdgeInsets.all(Lc.s4),
        children: [
          Panel(
            title: 'In this file',
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${f.lights.length} lights, $known already in this app', style: LcText.body),
              Text('${f.groups.length} groups, ${f.scenes.length} scenes and ${f.templates.length} wave templates', style: LcText.body),
              if (f.exported != null) Text('Exported ${f.exported!.toLocal().toString().substring(0, 16)}', style: LcText.small),
              const SizedBox(height: Lc.s3),
              for (final l in f.lights) Text(l.name, style: LcText.small),
              if (f.skippedNote != null) ...[
                const SizedBox(height: Lc.s3),
                Text(f.skippedNote!, style: LcText.small.copyWith(color: Lc.of(context).danger)),
              ],
            ]),
          ),
          const SizedBox(height: Lc.s4),
          Panel(
            child: RadioGroup<ImportMode>(
              groupValue: _mode,
              onChanged: (v) => setState(() => _mode = v!),
              child: const Column(children: [
                RadioListTile(
                  value: ImportMode.merge,
                  title: Text('Add to what is here'),
                  subtitle: Text('Lights, groups and scenes in the file are added or updated'),
                  contentPadding: EdgeInsets.zero,
                ),
                RadioListTile(
                  value: ImportMode.replace,
                  title: Text('Replace what is here'),
                  subtitle: Text('Only the contents of the file remain'),
                  contentPadding: EdgeInsets.zero,
                ),
              ]),
            ),
          ),
          const SizedBox(height: Lc.s4),
          Panel(
            child: SwitchRow(
              label: 'Send settings to the lights',
              detail: 'Lights in reach get the presets, schedule, wave and name from the file',
              value: _apply,
              onChanged: (v) => setState(() => _apply = v),
            ),
          ),
          const SizedBox(height: Lc.s5),
          FilledButton(
            onPressed: _busy ? null : _import,
            child: _busy
                ? const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      LcLoader(size: 18),
                      SizedBox(width: Lc.s2),
                      Text('Importing…'),
                    ],
                  )
                : const Text('Import'),
          ),
        ],
      ),
    );
  }
}
