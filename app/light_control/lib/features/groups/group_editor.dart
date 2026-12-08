import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../data/store.dart';
import '../../models/home_models.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';

/// Create or edit a group: a name and a checklist of lights.
/// Returns the saved group, or null.
Future<LightGroup?> showGroupEditor(BuildContext context, {LightGroup? group}) {
  return showModalBottomSheet<LightGroup>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _GroupEditor(group: group),
  );
}

class _GroupEditor extends StatefulWidget {
  final LightGroup? group;
  const _GroupEditor({this.group});

  @override
  State<_GroupEditor> createState() => _GroupEditorState();
}

class _GroupEditorState extends State<_GroupEditor> {
  late final _name = TextEditingController(text: widget.group?.name ?? '');
  late final Set<String> _members = {...?widget.group?.members};

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final store = AppScope.of(context).store;
    final editing = widget.group != null;
    return Padding(
      padding: EdgeInsets.fromLTRB(Lc.s5, 0, Lc.s5, MediaQuery.of(context).viewInsets.bottom + Lc.s5),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(editing ? 'Edit group' : 'New group', style: LcText.title.copyWith(color: p.textPrimary)),
          const SizedBox(height: Lc.s4),
          TextField(
            controller: _name,
            autofocus: !editing,
            maxLength: 24,
            style: LcText.body.copyWith(color: p.textPrimary),
            decoration: const InputDecoration(labelText: 'Group name, like Bedroom'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: Lc.s2),
          Text('Lights in this group', style: LcText.small.copyWith(color: p.textSecondary)),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.4),
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final l in store.lights)
                  CheckboxListTile(
                    value: _members.contains(l.mac),
                    onChanged: (v) => setState(() => v! ? _members.add(l.mac) : _members.remove(l.mac)),
                    title: Text(l.name, style: LcText.body.copyWith(color: p.textPrimary)),
                    secondary: CircleAvatar(radius: 10, backgroundColor: l.lastColor),
                    contentPadding: EdgeInsets.zero,
                    activeColor: p.brand,
                    checkColor: Colors.white,
                  ),
              ],
            ),
          ),
          const SizedBox(height: Lc.s4),
          Row(
            children: [
              if (editing)
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: p.danger),
                  onPressed: () async {
                    if (await confirm(context,
                        title: 'Delete "${widget.group!.name}"?',
                        body: 'The lights stay. Only the group goes.',
                        action: 'Delete group',
                        destructive: true)) {
                      store.removeGroup(widget.group!.id);
                      if (context.mounted) Navigator.pop(context);
                    }
                  },
                  child: const Text('Delete group'),
                ),
              const Spacer(),
              FilledButton(
                onPressed: _name.text.trim().isEmpty
                    ? null
                    : () {
                        final g = LightGroup(
                          id: widget.group?.id ?? newId(),
                          name: _name.text.trim(),
                          members: store.lights.map((l) => l.mac).where(_members.contains).toList(),
                        );
                        store.saveGroup(g);
                        Navigator.pop(context, g);
                      },
                child: Text(editing ? 'Save group' : 'Create group'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
