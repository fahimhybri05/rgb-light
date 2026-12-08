import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/lc_slider.dart';

/// How long and how bright the feeding light is. Remembered for next time.
/// Returns (minutes, brightness), or null when cancelled.
Future<(int, int)?> pickFeed(BuildContext context, {String? title}) {
  final store = AppScope.of(context).store;
  var minutes = store.feedMinutes, bright = store.feedBright;
  return showModalBottomSheet<(int, int)>(
    context: context,
    showDragHandle: true,
    builder: (c) => StatefulBuilder(builder: (c, set) {
      final p = Lc.of(c);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Lc.s5, 0, Lc.s5, Lc.s4),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(title ?? 'Feeding light', style: LcText.heading.copyWith(color: p.textPrimary)),
            const SizedBox(height: Lc.s1),
            Text('The light holds this brightness while the fish eat, also if it is off, then goes back to its wave.',
                style: LcText.small.copyWith(color: p.textSecondary)),
            const SizedBox(height: Lc.s4),
            Text('For', style: LcText.small.copyWith(color: p.textSecondary)),
            const SizedBox(height: Lc.s2),
            Wrap(spacing: Lc.s2, children: [
              for (final m in const [5, 10, 15, 30, 60])
                ChoiceChip(label: Text('$m min'), selected: minutes == m, onSelected: (_) => set(() => minutes = m)),
            ]),
            const SizedBox(height: Lc.s4),
            LcSlider(
              label: 'Brightness',
              value: bright.toDouble(),
              colors: [p.surfaceHigh, p.brand],
              onChanged: (v) => set(() => bright = v.round()),
            ),
            const SizedBox(height: Lc.s4),
            FilledButton.icon(
              onPressed: () {
                store.setFeed(minutes, bright);
                Navigator.pop(c, (minutes, bright));
              },
              icon: const Icon(Icons.set_meal_rounded),
              label: Text('Start feeding light · $minutes min'),
            ),
          ]),
        ),
      );
    }),
  );
}
