import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/tokens.dart';

/// Frosted glass container with a subtle 1 px hairline border.
class GlassCard extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  final double radius;
  final Color? tint;
  final Border? border;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  const GlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(Lc.s4),
    this.radius = Lc.rPanel,
    this.tint,
    this.border,
    this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final br = BorderRadius.circular(radius);
    Widget box = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: tint ?? p.surface,
        borderRadius: br,
        border: border ?? Border.all(color: p.border, width: 1),
      ),
      child: child,
    );

    if (onTap != null || onLongPress != null) {
      box = TactilePress(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: br,
        child: box,
      );
    }
    return box;
  }
}

/// Tactile scale-down + light haptic feedback on press.
class TactilePress extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final BorderRadius? borderRadius;

  const TactilePress({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.borderRadius,
  });

  @override
  State<TactilePress> createState() => _TactilePressState();
}

class _TactilePressState extends State<TactilePress> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapUp: (_) => setState(() => _down = false),
      onTapCancel: () => setState(() => _down = false),
      onTap: widget.onTap == null
          ? null
          : () {
              HapticFeedback.selectionClick();
              widget.onTap!();
            },
      onLongPress: widget.onLongPress == null
          ? null
          : () {
              HapticFeedback.mediumImpact();
              widget.onLongPress!();
            },
      child: AnimatedScale(
        scale: _down ? 0.96 : 1.0,
        duration: Lc.quick,
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

/// Ambient radial glow behind the top of a screen, crossfading smoothly as
/// active light colors change.
class AmbientBleed extends StatelessWidget {
  final List<Color> colors;
  final double intensity;

  const AmbientBleed({super.key, required this.colors, this.intensity = 1.0});

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    final active = colors.where((c) => c.a > 0).toList();
    final primary = active.isNotEmpty ? active.first : p.brand;
    final secondary = active.length > 1 ? active[1] : primary;
    final alpha = (active.isEmpty ? 0.10 : (p.isDark ? 0.24 : 0.16)) * intensity;

    return IgnorePointer(
      child: TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: primary),
        duration: Lc.bleed,
        curve: Lc.curve,
        builder: (context, c1, _) => TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: secondary),
          duration: Lc.bleed,
          curve: Lc.curve,
          builder: (context, c2, _) {
            final col1 = (c1 ?? primary).withValues(alpha: alpha);
            final col2 = (c2 ?? secondary).withValues(alpha: alpha * 0.75);
            return Stack(
              fit: StackFit.expand,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(-0.35, -0.75),
                      radius: 1.15,
                      colors: [col1, col1.withValues(alpha: 0)],
                    ),
                  ),
                ),
                if (active.length > 1)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: const Alignment(0.6, -0.55),
                        radius: 1.0,
                        colors: [col2, col2.withValues(alpha: 0)],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Floating frosted-glass bottom navigation pill.
class FloatingNavPill extends StatelessWidget {
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final List<({IconData icon, IconData activeIcon, String label})> items;

  const FloatingNavPill({
    super.key,
    required this.selectedIndex,
    required this.onSelect,
    required this.items,
  });

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Lc.s4, 0, Lc.s4, Lc.s3),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(Lc.rPill),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: Container(
              height: 64,
              padding: const EdgeInsets.symmetric(horizontal: Lc.s2, vertical: 6),
              decoration: BoxDecoration(
                color: p.surfaceSolid.withValues(alpha: p.isDark ? 0.82 : 0.88),
                borderRadius: BorderRadius.circular(Lc.rPill),
                border: Border.all(color: p.border, width: 1),
              ),
              child: Row(
                children: [
                  for (var i = 0; i < items.length; i++)
                    Expanded(
                      child: _NavPillItem(
                        icon: items[i].icon,
                        activeIcon: items[i].activeIcon,
                        label: items[i].label,
                        selected: i == selectedIndex,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          onSelect(i);
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavPillItem extends StatelessWidget {
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _NavPillItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = Lc.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: Lc.quick,
        curve: Lc.curve,
        decoration: BoxDecoration(
          color: selected ? p.brand.withValues(alpha: p.isDark ? 0.22 : 0.14) : Colors.transparent,
          borderRadius: BorderRadius.circular(Lc.rPill),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              selected ? activeIcon : icon,
              size: 22,
              color: selected ? p.brand : p.textSecondary,
            ),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: Lc.body,
                fontSize: 11,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                color: selected ? p.textPrimary : p.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
