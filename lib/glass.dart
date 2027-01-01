import 'dart:io';
import 'dart:ui' show ImageFilter;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme.dart';
import 'i18n.dart';

double _clearance(BuildContext context) =>
    math.max(10, MediaQuery.viewPaddingOf(context).bottom * .62);
double glassInset(BuildContext context) => _clearance(context) + 70;

/// One UIKit backdrop per control group on iOS. All labels, hit targets,
/// focus and navigation state are shared across both platforms.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.radius,
    required this.child,
    this.floating = false,
  });
  final double radius;
  final Widget child;
  final bool floating;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(radius);
    final native = Platform.isIOS;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        boxShadow: [
          BoxShadow(
            color: Color(floating ? 0x110f0b06 : 0x05382204),
            offset: Offset(0, floating ? 7 : 3),
            blurRadius: floating ? 21 : 10,
          ),
          const BoxShadow(
            color: Color(0x07402209),
            blurRadius: 2,
            offset: Offset(0, 1),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: native
                    ? const UiKitView(viewType: 'leaflink/glass')
                    : ClipRRect(
                        borderRadius: r,
                        child: BackdropFilter(
                          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                          child: ColoredBox(
                            color: Colors.white.withValues(alpha: .77),
                          ),
                        ),
                      ),
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: r,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Colors.white.withValues(alpha: native ? .33 : .47),
                  const Color(0x15fff6e8),
                  const Color(0x26ffffff),
                ],
              ),
              border: Border.all(
                color: Colors.white.withValues(alpha: .75),
                width: .8,
              ),
            ),
            child: Material(type: MaterialType.transparency, child: child),
          ),
        ],
      ),
    );
  }
}

enum AppTab {
  car('Авто', Icons.directions_car_filled_outlined),
  battery('Батарея', Icons.battery_charging_full_rounded),
  graphs('Графики', Icons.bar_chart_rounded),
  blocks('Блоки', Icons.memory_rounded),
  history('История', Icons.calendar_month_outlined);

  const AppTab(this.label, this.icon);
  final String label;
  final IconData icon;
}

class GlassNavigation extends StatelessWidget {
  const GlassNavigation({
    super.key,
    required this.index,
    required this.changed,
  });
  final int index;
  final ValueChanged<int> changed;
  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    bottom: false,
    child: Padding(
      padding: EdgeInsets.fromLTRB(17, 0, 17, _clearance(context)),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: tabletLandscape(context) ? 820 : 510,
          ),
          child: GlassTabs(
            labels: [for (final tab in AppTab.values) tab.label],
            icons: [for (final tab in AppTab.values) tab.icon],
            selected: index,
            changed: changed,
          ),
        ),
      ),
    ),
  );
}

/// The lens follows the finger. Release snaps to a tab, while a cancelled
/// drag leaves the current page unchanged.
class GlassTabs extends StatefulWidget {
  const GlassTabs({
    super.key,
    required this.labels,
    required this.selected,
    required this.changed,
    this.icons,
    this.weights,
    this.twoLines = false,
  });
  final bool twoLines;
  final List<String> labels;
  final List<IconData>? icons;
  final List<int>? weights;
  final int selected;
  final ValueChanged<int> changed;
  @override
  State<GlassTabs> createState() => _GlassTabsState();
}

class _GlassTabsState extends State<GlassTabs> {
  double? _finger;
  int? _candidate;
  void _pick(int i) {
    final different = widget.selected != i;
    if (different && _candidate == null) HapticFeedback.selectionClick();
    setState(() {
      _candidate = null;
      _finger = null;
    });
    if (different) widget.changed(i);
  }

  @override
  Widget build(BuildContext context) {
    final nav = widget.icons != null;
    final h = nav ? 70.0 : 46.0;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 295);
    final count = widget.labels.length;
    final weights = widget.weights ?? List<int>.filled(count, 1);
    final total = weights.reduce((a, b) => a + b);
    final lifted = _finger != null;
    final chosen = _candidate ?? widget.selected;
    return GlassSurface(
      radius: h / 2,
      floating: nav,
      child: SizedBox(
        height: h,
        child: Padding(
          padding: EdgeInsets.all(nav ? 5 : 3.5),
          child: LayoutBuilder(
            builder: (context, area) {
              final width = area.maxWidth;
              final unit = width / total;
              final lens = unit * weights[chosen];
              double start(int index) =>
                  weights.take(index).fold<int>(0, (a, b) => a + b) * unit;
              final x = lifted
                  ? (_finger! - lens / 2)
                        .clamp(0.0, math.max(0, width - lens))
                        .toDouble()
                  : start(chosen);
              void drag(Offset offset) {
                final dx = offset.dx.clamp(0.0, width);
                int target = 0;
                while (target < count - 1 && dx >= start(target + 1)) {
                  target++;
                }
                if (target != (_candidate ?? widget.selected)) {
                  HapticFeedback.selectionClick();
                }
                setState(() {
                  _finger = dx;
                  _candidate = target;
                });
              }

              return Listener(
                onPointerCancel: (_) => _pick(widget.selected),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragStart: (d) => drag(d.localPosition),
                  onHorizontalDragUpdate: (d) => drag(d.localPosition),
                  onHorizontalDragCancel: () => _pick(widget.selected),
                  onHorizontalDragEnd: (_) =>
                      _pick(_candidate ?? widget.selected),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      AnimatedPositioned(
                        duration: lifted ? Duration.zero : duration,
                        curve: Curves.easeOutCubic,
                        left: x,
                        width: lens,
                        top: 0,
                        bottom: 0,
                        child: AnimatedScale(
                          duration: duration,
                          curve: Curves.easeOutBack,
                          scale: lifted ? 1.075 : 1,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(h / 2),
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: lifted
                                    ? const [
                                        Color(0xfffff3e5),
                                        Color(0xffffce9c),
                                      ]
                                    : const [
                                        Color(0xfffff2e5),
                                        Color(0xffffdfc4),
                                      ],
                              ),
                              border: Border.all(
                                color: const Color(0xafffffff),
                                width: 1.1,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Color(
                                    lifted ? 0x29b35413 : 0x0fba5111,
                                  ),
                                  blurRadius: lifted ? 12 : 5,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          for (final (i, label) in widget.labels.indexed)
                            Expanded(
                              flex: weights[i],
                              child: Semantics(
                                selected: i == widget.selected,
                                button: true,
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(h / 2),
                                  splashFactory: NoSplash.splashFactory,
                                  highlightColor: Colors.transparent,
                                  onTap: () => _pick(i),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                    ),
                                    child: Center(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (nav) ...[
                                            Icon(
                                              widget.icons![i],
                                              size: 26,
                                              color: chosen == i
                                                  ? const Color(0xffe95500)
                                                  : ink,
                                            ),
                                            const SizedBox(height: 2),
                                          ],
                                          if (widget.twoLines &&
                                              label.contains(' '))
                                            FittedBox(
                                              fit: BoxFit.scaleDown,
                                              child: SizedBox(
                                                width: MediaQuery.textScalerOf(
                                                  context,
                                                ).scale(146),
                                                child: Text(
                                                  tr(label),
                                                  maxLines: 2,
                                                  textAlign: TextAlign.center,
                                                  style: TextStyle(
                                                    height: 1.04,
                                                    fontSize: 14,
                                                    color: i == chosen
                                                        ? const Color(
                                                            0xffbc4300,
                                                          )
                                                        : ink,
                                                    fontWeight: i == chosen
                                                        ? FontWeight.w700
                                                        : FontWeight.w600,
                                                  ),
                                                ),
                                              ),
                                            )
                                          else
                                            FittedBox(
                                              fit: BoxFit.scaleDown,
                                              child: Text(
                                                tr(label),
                                                maxLines: 1,
                                                style: TextStyle(
                                                  height: 1.16,
                                                  letterSpacing: -.2,
                                                  fontWeight: i == chosen
                                                      ? FontWeight.w700
                                                      : FontWeight.w600,
                                                  fontSize: nav ? 12 : 15,
                                                  color: i == chosen
                                                      ? const Color(0xffbc4300)
                                                      : ink,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
