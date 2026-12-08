import 'package:material_ui/material_ui.dart';

import '../../ble/light_connection.dart';
import '../../ble/protocol.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import '../../widgets/lc_slider.dart';

/// Each LED channel on its own: a level and a switch. A switched-off channel
/// keeps its level, so switching it back on restores it.
class MixTab extends StatefulWidget {
  final LightConnection conn;
  const MixTab({super.key, required this.conn});

  @override
  State<MixTab> createState() => _MixTabState();
}

class _MixTabState extends State<MixTab> {
  List<int>? _pct;
  List<bool>? _on;

  static const _channels = [
    ('Red', Color(0xFFFF4D4D)),
    ('Green', Color(0xFF2EE66B)),
    ('Blue', Color(0xFF3B7BFF)),
  ];

  void _send() {
    final s = widget.conn.state;
    if (s == null) return;
    final pct = _pct ?? [Protocol.toPct(s.r), Protocol.toPct(s.g), Protocol.toPct(s.b)];
    final on = _on ?? [s.channelOn(0), s.channelOn(1), s.channelOn(2)];
    widget.conn.preview(s.copyWith(
      r: Protocol.fromPct(pct[0]),
      g: Protocol.fromPct(pct[1]),
      b: Protocol.fromPct(pct[2]),
      channels: (on[0] ? 1 : 0) | (on[1] ? 2 : 0) | (on[2] ? 4 : 0),
      on: true,
    ));
    widget.conn.send(Protocol.setMix(pct, on), key: 'mix').catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final s = widget.conn.state;
    if (s == null) return const SizedBox.shrink();
    final pct = _pct ?? [Protocol.toPct(s.r), Protocol.toPct(s.g), Protocol.toPct(s.b)];
    final on = _on ?? [s.channelOn(0), s.channelOn(1), s.channelOn(2)];
    return ListView(
      padding: const EdgeInsets.all(Lc.s4),
      children: [
        Panel(
          child: Column(children: [
            for (var i = 0; i < 3; i++) ...[
              if (i > 0) const SizedBox(height: Lc.s5),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: LcSlider(
                      label: _channels[i].$1,
                      value: pct[i].toDouble(),
                      enabled: on[i],
                      colors: [p.surfaceHigh, _channels[i].$2],
                      onChanged: (v) {
                        setState(() => _pct = [...pct]..[i] = v.round());
                        _send();
                      },
                      onChangeEnd: (_) => setState(() => _pct = null),
                    ),
                  ),
                  const SizedBox(width: Lc.s3),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Switch(
                      value: on[i],
                      activeTrackColor: _channels[i].$2,
                      onChanged: (v) {
                        _on = [...on]..[i] = v;
                        _send();
                        setState(() => _on = null);
                      },
                    ),
                  ),
                ],
              ),
            ],
          ]),
        ),
        const SizedBox(height: Lc.s3),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Lc.s2),
          child: Text('A channel switched off keeps its level for later.', style: LcText.small.copyWith(color: p.textSecondary)),
        ),
      ],
    );
  }
}
