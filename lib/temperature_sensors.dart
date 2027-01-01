import 'package:flutter/material.dart';

import 'pack_layout.dart';
import 'theme.dart';
import 'i18n.dart';

/// Keep the LBC channel numbers even when the pack has no T3.
class TemperatureSensors extends StatelessWidget {
  const TemperatureSensors({
    super.key,
    required this.values,
    this.layoutKwh,
    this.reserveSpace = false,
  });
  final int? layoutKwh;
  final bool reserveSpace;

  final Map<String, num> values;

  // Only an identified three-sensor layout may omit the slot. A real T3
  // reading overrides the profile, including when a user selected it by hand.
  static Iterable<int> visibleIds(int? layoutKwh, {required bool hasT3}) =>
      layoutKwh == 40 && !hasT3
      ? PackLayout.standard.sensors.keys
      : const [1, 2, 3, 4];

  @override
  Widget build(BuildContext context) {
    final ids = visibleIds(layoutKwh, hasT3: values.containsKey('t3'));
    if (!reserveSpace && !ids.any((i) => values.containsKey('t$i'))) {
      return const SizedBox.shrink();
    }
    return Row(
      spacing: 4,
      children: [
        for (final i in ids) Expanded(child: _sensor(i, values['t$i'])),
      ],
    );
  }

  Widget _sensor(int number, num? degrees) {
    final present = degrees != null;
    final value = degrees?.toStringAsFixed(0);
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: tr('Датчик $number, ${present ? '$value °C' : 'нет показания'}'),
      child: Container(
        height: 34,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: present ? const Color(0xfffff2e7) : const Color(0xfff3f1ef),
          borderRadius: BorderRadius.circular(10),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                tr('Т$number'),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: present ? const Color(0xffa43e02) : muted,
                ),
              ),
              const SizedBox(width: 4),
              Text(
                tr(present ? '$value°' : '—'),
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: present ? ink : muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
