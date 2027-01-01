import 'package:flutter/material.dart';

import 'battery_run.dart';
import 'trip_speed.dart';
import 'pack_resistance.dart';
import 'theme.dart';
import 'trend_chart.dart';
import 'i18n.dart';

const _teal = Color(0xff007e75);
const _blue = Color(0xff2063c2);
const _digits = TextStyle(
  color: ink,
  fontWeight: FontWeight.w700,
  fontFeatures: [FontFeature.tabularFigures()],
);

String _n(num? value, [int precision = 1]) =>
    value?.toStringAsFixed(precision).replaceFirst('.', ',') ?? '—';

String _elapsed(int micros, {bool precise = false}) {
  final t = Duration(microseconds: micros);
  String two(int v) => v.toString().padLeft(2, '0');
  final seconds = two(t.inSeconds % 60);
  final millis = (t.inMilliseconds % 1000).toString().padLeft(3, '0');
  return [
    if (t.inHours != 0) two(t.inHours),
    two(t.inMinutes % 60),
    precise ? '$seconds,$millis' : seconds,
  ].join(':');
}

Widget _line(
  String text,
  TextStyle style,
  double height, {
  bool right = false,
  Key? key,
}) => SizedBox(
  height: height,
  child: FittedBox(
    fit: BoxFit.scaleDown,
    alignment: right ? Alignment.centerRight : Alignment.centerLeft,
    child: Text(tr(text), style: style, key: key, maxLines: 1),
  ),
);

class TripResistance extends StatefulWidget {
  const TripResistance({super.key, required this.run, required this.live});
  final BatteryRun run;
  final bool live;

  @override
  State<TripResistance> createState() => _TripResistanceState();
}

class _TripResistanceState extends State<TripResistance> {
  int? _cursor;
  final _plot = <({int x, num value})>[];

  @override
  void didUpdateWidget(TripResistance oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.run, widget.run)) {
      _plot.clear();
      _cursor = null;
    }
  }

  void _help() => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(tr('Сопротивление батареи')),
      content: Text(
        tr(
          'Оценка в мОм = 1000 × падение напряжения / рост тока разряда.\n\n'
          'Берём соседние ответы LBC через 0,2–1,5 с при росте нагрузки от 20 А. '
          'Исключаем зарядку, рекуперацию и разрывы связи.\n\n'
          'Пунктир показывает медиану за поездку. '
          'Сравнивайте при близких температуре, SOC и интервале замеров. '
          'Это оценка всей батареи под нагрузкой.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Понятно')),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final run = widget.run;
    final series = PackResistance.of(run);
    final events = series.points;
    for (var i = _plot.length; i < events.length; ++i) {
      final p = events[i];
      _plot.add((
        x: p.after.time.difference(run.start).inMicroseconds,
        value: p.milliohms,
      ));
    }
    final index = _cursor ?? events.length - 1;
    final p = index < 0 ? null : events[index];
    void pick(int n) => setState(() {
      _cursor = n == events.length - 1 ? null : n;
    });
    final paused = widget.live && run.pausedForReconnect;
    final held = _cursor != null;
    final soc = p == null
        ? null
        : PackResistance.contextAt(run, run.socTrace, p.after.time);
    final temp = p == null
        ? null
        : PackResistance.contextAt(run, run.tempTrace, p.after.time);
    final interval = p == null ? null : p.interval.inMicroseconds / 1e6;
    Widget metric(String name, String value, Color color, {Key? key}) =>
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _line(name, smallText.copyWith(fontSize: 13), 20),
              _line(
                value,
                _digits.copyWith(fontSize: 21, color: color),
                28,
                key: key,
              ),
            ],
          ),
        );
    Widget detail(String left, String right, {bool bold = false}) {
      final style = bold
          ? _digits.copyWith(fontSize: 14)
          : smallText.copyWith(fontSize: 13, color: ink);
      return Row(
        children: [
          Expanded(child: _line(left, style, 22)),
          const SizedBox(width: 8),
          Expanded(child: _line(right, style, 22, right: true)),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: _help,
                borderRadius: BorderRadius.circular(10),
                child: Row(
                  children: [
                    Flexible(
                      child: _line(
                        'Сопротивление батареи, мОм',
                        section.copyWith(fontSize: 17),
                        48,
                      ),
                    ),
                    const SizedBox(width: 5),
                    const Icon(
                      Icons.info_outline_rounded,
                      size: 17,
                      color: muted,
                    ),
                  ],
                ),
              ),
            ),
            if (paused) Text(tr('Пауза'), style: smallText),
            if (held)
              IconButton(
                tooltip: tr('К последнему скачку'),
                onPressed: () => pick(events.length - 1),
                icon: const Icon(Icons.last_page_rounded, color: _blue),
                constraints: const BoxConstraints.tightFor(
                  height: 44,
                  width: 44,
                ),
              ),
          ],
        ),
        Row(
          children: [
            metric(
              held ? 'Выбрано' : 'Последнее',
              _n(p?.milliohms),
              _blue,
              key: const ValueKey('resistance-readout'),
            ),
            const SizedBox(width: 6),
            metric(
              'Медиана',
              _n(series.median),
              _teal,
              key: const ValueKey('resistance-median'),
            ),
            const SizedBox(width: 6),
            metric('Среднее', _n(series.mean), ink),
          ],
        ),
        const SizedBox(height: 6),
        if (p == null)
          SizedBox(
            height: 200,
            child: Center(
              child: Text(
                tr(
                  widget.live ? 'Ждём роста тока разряда от 20 А за 0,2–1,5 с' : 'Нет подходящих скачков тока разряда от 20 А за 0,2–1,5 с',
                ),
                style: smallText,
                textAlign: TextAlign.center,
              ),
            ),
          )
        else
          TrendChart(
            key: const ValueKey('resistance-chart'),
            semanticsLabel: tr('Оценка сопротивления батареи, миллиомы'),
            points: _plot,
            selected: index,
            onSelect: pick,
            formatY: _n,
            formatX: (x) =>
                _elapsed(x, precise: _plot.last.x - _plot.first.x < 10000000),
            accent: _blue,
            reference: events.length > 1
                ? (value: series.median!, color: _teal)
                : null,
            connect: false,
          ),
        SpeedStrip(
          run: run,
          at: p?.after.time,
          start: events.firstOrNull?.after.time,
          end: events.lastOrNull?.after.time,
          compact: true,
          live: widget.live && !held,
        ),
        Row(
          children: [
            IconButton(
              tooltip: tr('Предыдущий скачок'),
              onPressed: index > 0 ? () => pick(index - 1) : null,
              icon: const Icon(Icons.chevron_left_rounded),
            ),
            Expanded(
              child: Center(
                child: _line(
                  p == null
                      ? 'Нет замеров'
                      : '${index + 1} из ${events.length}    ${_elapsed(_plot[index].x, precise: true)}',
                  _digits.copyWith(fontSize: 14),
                  24,
                ),
              ),
            ),
            IconButton(
              tooltip: tr('Следующий скачок'),
              onPressed: index < events.length - 1
                  ? () => pick(index + 1)
                  : null,
              icon: const Icon(Icons.chevron_right_rounded),
            ),
          ],
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xffeef5fe),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Column(
              children: [
                detail(
                  p == null ? 'Рост тока' : '+${_n(p.deltaAmps)} А',
                  p == null ? 'Падение' : '−${_n(p.dropVolts, 2)} В',
                  bold: true,
                ),
                detail(
                  p == null
                      ? '—'
                      : '${_n(p.before.drawAmps)} → ${_n(p.after.drawAmps)} А',
                  p == null
                      ? '—'
                      : '${_n(p.before.volts, 2)} → ${_n(p.after.volts, 2)} В',
                ),
                const Divider(height: 12, color: Color(0xffd5e5f9)),
                detail(
                  'SOC ${_n(soc)} %   ${_n(temp)} °C',
                  'Интервал ${_n(interval, 3)} с',
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
