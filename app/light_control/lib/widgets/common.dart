import 'package:material_ui/material_ui.dart';

import '../ble/light_connection.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import 'glass_card.dart';
import 'lc_logo.dart';
import 'light_orb.dart';

/// A frosted glass panel with an optional title.
class Panel extends StatelessWidget {
  final String? title;
  final Widget? trailing;
  final Widget child;
  final EdgeInsets padding;

  const Panel({super.key, this.title, this.trailing, required this.child, this.padding = const EdgeInsets.all(Lc.s4)});

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    return GlassCard(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null) ...[
            Row(children: [
              Expanded(child: Text(title!, style: LcText.heading.copyWith(color: p.textPrimary))),
              ?trailing,
            ]),
            const SizedBox(height: Lc.s3),
          ],
          child,
        ],
      ),
    );
  }
}

/// A row with a label, optional detail and a switch: the whole row is the target.
class SwitchRow extends StatelessWidget {
  final String label;
  final String? detail;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color? activeColor;

  const SwitchRow({super.key, required this.label, this.detail, required this.value, this.onChanged, this.activeColor});

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    return MergeSemantics(
      child: InkWell(
        borderRadius: BorderRadius.circular(Lc.rControl),
        onTap: onChanged == null ? null : () => onChanged!(!value),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: Lc.touch),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: LcText.body.copyWith(color: p.textPrimary)),
                    if (detail != null) Text(detail!, style: LcText.small.copyWith(color: p.textSecondary)),
                  ],
                ),
              ),
              Switch(
                value: value,
                onChanged: onChanged,
                activeTrackColor: activeColor,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A short status line for a link: shown on tiles and the detail header.
String statusText(LinkStatus s) => switch (s) {
      LinkStatus.offline => 'Out of reach',
      LinkStatus.connecting => 'Connecting…',
      LinkStatus.pairing => 'Pairing…',
      LinkStatus.online => 'Connected',
    };

void toast(BuildContext context, String msg) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));
}

/// Ask before something that can't be undone. The confirm button names the action.
Future<bool> confirm(BuildContext context, {required String title, required String body, required String action, bool destructive = false}) async {
  final p = Lc.of(context);
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(
          style: destructive ? FilledButton.styleFrom(backgroundColor: p.danger, foregroundColor: Colors.white) : null,
          onPressed: () => Navigator.pop(c, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return r ?? false;
}

/// Ask for a line of text (names). Returns null when cancelled.
Future<String?> askText(BuildContext context, {required String title, required String label, String initial = '', required String action, int maxLength = 20}) {
  return showDialog<String>(
    context: context,
    builder: (_) => WithTextController(
      initial: initial,
      builder: (c, ctl) {
        final p = Lc.of(c);
        return AlertDialog(
          title: Text(title),
          content: TextField(
            controller: ctl,
            autofocus: true,
            maxLength: maxLength,
            style: LcText.body.copyWith(color: p.textPrimary),
            decoration: InputDecoration(labelText: label),
            onSubmitted: (v) => Navigator.pop(c, v.trim()),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, ctl.text.trim()), child: Text(action)),
          ],
        );
      },
    ),
  );
}

/// Gives [builder] a text controller that lives as long as this widget, so a
/// dialog or sheet can use one and it is disposed when the route goes away
/// (after its closing animation, not before).
class WithTextController extends StatefulWidget {
  final String initial;
  final Widget Function(BuildContext context, TextEditingController controller) builder;
  const WithTextController({super.key, this.initial = '', required this.builder});

  @override
  State<WithTextController> createState() => _WithTextControllerState();
}

class _WithTextControllerState extends State<WithTextController> {
  late final TextEditingController _ctl = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _ctl);
}

/// Empty screens point to the next step with an atmospheric orb stage.
class EmptyState extends StatelessWidget {
  final String title;
  final String body;
  final String? action;
  final VoidCallback? onAction;
  final IconData? icon;
  final Color? orbColor;
  final bool showLogo;

  const EmptyState({
    super.key,
    required this.title,
    required this.body,
    this.action,
    this.onAction,
    this.icon,
    this.orbColor,
    this.showLogo = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final shortScreen = MediaQuery.sizeOf(context).height < 640;
    final c = orbColor ?? p.brand;
    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: Lc.s4,
          vertical: shortScreen ? Lc.s3 : Lc.s5,
        ),
        child: GlassCard(
          padding: EdgeInsets.all(shortScreen ? Lc.s4 : Lc.s6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (showLogo)
                LcLogo(size: shortScreen ? 68 : 88, showTile: true)
              else
                LightOrb(
                  color: c,
                  on: true,
                  brightness: 58,
                  glow: 0.65,
                  size: shortScreen ? 56 : 72,
                  child: icon == null
                      ? null
                      : Center(
                          child: Icon(icon, color: Lc.onColor(c), size: shortScreen ? 24 : 28),
                        ),
                ),
              SizedBox(height: shortScreen ? Lc.s3 : Lc.s5),
              Text(
                title,
                textAlign: TextAlign.center,
                style: LcText.title.copyWith(
                  color: p.textPrimary,
                  fontSize: shortScreen ? 20 : 23,
                ),
              ),
              const SizedBox(height: Lc.s2),
              Text(
                body,
                textAlign: TextAlign.center,
                style: LcText.body.copyWith(color: p.textSecondary),
              ),
              if (action != null) ...[
                SizedBox(height: shortScreen ? Lc.s4 : Lc.s5),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(onPressed: onAction, child: Text(action!)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
