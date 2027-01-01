import 'dart:async';

import 'package:flutter/material.dart';

import 'battery_run.dart';
import 'charge_forecast.dart';
import 'theme.dart';
import 'i18n.dart';

const _teal = Color(0xff00786c);

String _time(Duration d) {
  if (d == Duration.zero) return 'Достигнуто';
  if (d.inMinutes < 60) return '≈ ${d.inMinutes} мин';
  if (d.inMinutes % 60 == 0) return '≈ ${d.inHours} ч';
  return '≈ ${d.inHours} ч ${d.inMinutes % 60} мин';
}

String _number(num value, int digits) =>
    value.toStringAsFixed(digits).replaceFirst('.', ',');
String _two(int i) => i.toString().padLeft(2, '0');
String _finish(ChargeForecast c, int target) {
  if (c.to(target) == Duration.zero) return '';
  final end = c.finish(target).toLocal(), ref = c.measuredAt.toLocal();
  final time = '${_two(end.hour)}:${_two(end.minute)}';
  final days = DateTime.utc(
    end.year,
    end.month,
    end.day,
  ).difference(DateTime.utc(ref.year, ref.month, ref.day)).inDays;
  if (days == 0) return 'к $time';
  if (days == 1) return 'завтра $time';
  return '${_two(end.day)}.${_two(end.month)} $time';
}

class ChargeForecastCard extends StatefulWidget {
  const ChargeForecastCard({
    super.key,
    required this.run,
    this.reserveSpace = false,
    this.modeActive = true,
    this.showPower = false,
  });
  final BatteryRun run;
  final bool reserveSpace;
  final bool modeActive;
  final bool showPower;
  @override
  State<ChargeForecastCard> createState() => _ChargeForecastCardState();
}

class _ChargeForecastCardState extends State<ChargeForecastCard> {
  bool expanded = false;
  Timer? expire;
  DateTime? deadline;
  @override
  void dispose() {
    expire?.cancel();
    super.dispose();
  }

  void _expireAt(DateTime? at, DateTime now) {
    if (deadline == at) return;
    deadline = at;
    expire?.cancel();
    if (at != null) {
      expire = Timer(at.difference(now) + const Duration(milliseconds: 1), () {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final run = widget.run;
    final now = DateTime.now();
    final reading = widget.modeActive
        ? ChargeForecast.calculate(run, now)
        : null;
    final at = run.receivedAt['amps'];
    final frame = at?.add(ChargeForecast.frameFreshness);
    final fresh = frame != null && !at!.isAfter(now) && !frame.isBefore(now);
    final amps = fresh ? run.values['amps'] : null;
    final volts = fresh && at == run.receivedAt['volts']
        ? run.values['volts']
        : null;
    // Keep both states the same height. A missing VCM reply must remove
    // the forecast immediately, even when its details are already open.
    if (reading == null) {
      _expireAt(fresh && widget.reserveSpace ? frame : null, now);
      if (!widget.reserveSpace) return const SizedBox.shrink();
    } else {
      final mode = run.receivedAt['chargeMode']!.add(
        ChargeForecast.modeFreshness,
      );
      _expireAt(frame!.isBefore(mode) ? frame : mode, now);
    }
    final channel = reading?.dc == true ? 'dc' : 'ac';
    final type = channel.toUpperCase();
    final energy = run.values['${channel}InputKwh'],
        duration = run.values['${channel}InputSeconds'];
    final measured =
        reading != null && energy != null && duration != null && duration >= 10;
    final color = reading == null ? muted : _teal;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Material(
        color: reading == null
            ? const Color(0xffeff2f5)
            : const Color(0xffe6f6f1),
        borderRadius: BorderRadius.circular(21),
        child: InkWell(
          key: ValueKey(reading == null ? 'pack-current' : 'charge-forecast'),
          borderRadius: BorderRadius.circular(21),
          onTap: reading == null && !expanded
              ? null
              : () => setState(() => expanded = !expanded),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(15, 12, 15, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.bolt_rounded, size: 19, color: color),
                    const SizedBox(width: 2),
                    Expanded(
                      child: _fit(
                        reading == null ? 'Ток батареи' : 'Зарядка $type',
                        14,
                        color,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _fit(
                        reading != null
                            ? '${_number(reading.kw, 2)} кВт'
                            : amps == null
                            ? '—'
                            : '${_number(amps, 2)} А',
                        14,
                        reading == null ? ink : _teal,
                        right: true,
                      ),
                    ),
                    if (reading != null || expanded) ...[
                      const SizedBox(width: 5),
                      Icon(
                        expanded ? Icons.expand_less : Icons.expand_more,
                        color: color,
                        size: 19,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                if (!expanded)
                  if (reading == null)
                    Row(
                      children: [
                        Expanded(
                          child: _fit(
                            widget.showPower ? 'Мощность' : 'Напряжение',
                            14,
                            muted,
                          ),
                        ),
                        Expanded(
                          child: _fit(
                            volts == null || amps == null
                                ? '—'
                                : widget.showPower
                                ? '${_number(volts * amps / 1000, 2)} кВт'
                                : '${_number(volts, 2)} В',
                            19,
                            ink,
                            right: true,
                          ),
                        ),
                      ],
                    )
                  else if (reading.soc >= 100)
                    _fit('Цель 100 % достигнута', 19, ink)
                  else
                    _line(reading, 100, large: true),
                if (expanded) ...[
                  const SizedBox(height: 4),
                  for (final target in [80, 90, 100]) ...[
                    const Divider(color: Color(0x2000786c), height: 12),
                    _line(reading, target),
                  ],
                  const SizedBox(height: 10),
                  _fit(
                    reading == null
                        ? 'Прогноз недоступен'
                        : 'Ток ${_number(reading.amps, 2)} А    Ёмкость ${_number(reading.ah, 2)} А·ч',
                    14,
                    color,
                  ),
                  const SizedBox(height: 6),
                  _fit(
                    measured
                        ? 'За замер $type   ${_number(energy, 3)} кВт·ч'
                        : 'За замер   —',
                    14,
                    color,
                  ),
                  const SizedBox(height: 4),
                  _fit(
                    reading != null && reading.seconds >= 1
                        ? 'За ${reading.seconds.round()} с в среднем ${_number(reading.averageAmps, 2)} А'
                        : 'Средний ток   —',
                    14,
                    muted,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    tr(
                      'Цели по SOC батареи. При снижении тока зарядка займёт больше времени.',
                    ),
                    style: smallText,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _line(ChargeForecast? c, int target, {bool large = false}) {
    final done = c != null && c.soc >= target;
    return Row(
      children: [
        Expanded(flex: 8, child: _fit('До $target %', 14, muted)),
        const SizedBox(width: 4),
        Expanded(
          flex: 13,
          child: _fit(
            c == null ? '—' : _time(c.to(target)),
            large ? 19 : 16,
            done ? _teal : ink,
          ),
        ),
        const SizedBox(width: 4),
        Expanded(
          flex: 11,
          child: _fit(
            c == null ? '' : _finish(c, target),
            14,
            _teal,
            right: true,
          ),
        ),
      ],
    );
  }

  Widget _fit(String label, double size, Color color, {bool right = false}) =>
      Builder(
        builder: (context) => SizedBox(
          height: MediaQuery.textScalerOf(context).scale(size) * 1.28,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: right ? Alignment.centerRight : Alignment.centerLeft,
            child: Text(
              tr(label),
              style: TextStyle(
                fontSize: size,
                color: color,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
                letterSpacing: -.25,
              ),
            ),
          ),
        ),
      );
}
