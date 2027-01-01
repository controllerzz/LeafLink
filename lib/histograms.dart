import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'glass.dart';
import 'battery_run.dart';
import 'lbc_histograms.dart';
import 'theme.dart' as palette;
import 'i18n.dart';

enum HistogramMetric {
  chargeStart('Температура в начале', '°C'),
  chargePeak('Пиковая температура', '°C'),
  chargeEnd('Температура в конце', '°C'),
  driveStart('Температура в начале', '°C'),
  drivePeak('Пиковая температура в поездке', '°C'),
  chargeSoc('SOC в начале зарядки', '%'),
  driveSoc('SOC в начале поездки', '%'),
  signalSoc('SOC при полном заряде', '%'),
  acTime('Медленные зарядки AC', 'мин'),
  dcTime('Быстрые зарядки DC', 'мин');

  const HistogramMetric(this.title, this.unit);
  final String title;
  final String unit;

  // The LBC exposes fixed buckets. Local samples allow finer detail in
  // everyday temperatures, which otherwise all fall into the first bucket.
  List<int> edges(bool controller) => switch (this) {
    chargeSoc || driveSoc || signalSoc => const [20, 30, 40, 50, 60, 70, 85],
    acTime || dcTime => const [10, 20, 30, 45, 60, 90, 120, 240, 480],
    _ =>
      controller
          ? const [35, 40, 45, 50, 55, 60, 65]
          : const [0, 10, 15, 20, 25, 30, 35, 40, 45],
  };

  List<String> ranges(bool controller) {
    final limits = edges(controller);
    return [
      '< ${limits.first}',
      for (var i = 1; i < limits.length; i++) '${limits[i - 1]}–${limits[i]}',
      '${limits.last}+',
    ];
  }
}

/// Controller counters are cumulative. Session measurements are individual
/// observations. They are never added to one another.
class RunHistograms {
  final counts = <RunKind, int>{};
  final durations = <RunKind, Duration>{};
  final bins = <HistogramMetric, List<int>>{};

  static int? _counter(num? value) {
    if (value == null ||
        !value.isFinite ||
        value < 0 ||
        value >= 0xffff ||
        value != value.truncate()) {
      return null;
    }
    return value.toInt();
  }

  /// Input is newest first. Each table needs eight valid values from the
  /// same snapshot. A newer partial table must never overwrite individual bins.
  RunHistograms.controller(List<BatteryRun> runs) {
    // 5SF1B, 61 62 offsets 8, 24, 40, 56, 72, 88, 104 in this order.
    const tables = [
      HistogramMetric.driveStart,
      HistogramMetric.chargeStart,
      HistogramMetric.drivePeak,
      HistogramMetric.chargePeak,
      HistogramMetric.driveSoc,
      HistogramMetric.chargeSoc,
      HistogramMetric.signalSoc,
    ];
    for (final run in runs) {
      final values = run.values;
      for (final kind in [RunKind.ac, RunKind.dc]) {
        final count = _counter(values[kind.name]);
        if (count != null) counts.putIfAbsent(kind, () => count);
      }
      for (final metric in tables) {
        if (bins.containsKey(metric) ||
            !values.containsKey('${metric.name}0')) {
          continue;
        }
        final table = [
          for (int i = 0; i < 8; i++) _counter(values['${metric.name}$i']),
        ].whereType<int>().toList();
        if (table.length == 8) bins[metric] = table;
      }
      if (counts.length == 2 && bins.length == tables.length) break;
    }
  }

  RunHistograms.records(List<BatteryRun> runs) {
    void sample(HistogramMetric metric, num? value) {
      if (value == null || !value.isFinite) return;
      final edges = metric.edges(false);
      final table = bins.putIfAbsent(
        metric,
        () => List.filled(edges.length + 1, 0),
      );
      final index = edges.indexWhere((edge) => value < edge);
      table[index == -1 ? edges.length : index]++;
    }

    counts.addAll({RunKind.ac: 0, RunKind.dc: 0});
    for (final run in runs) {
      final kind = run.kind;
      if (!kind.recording || !run.hasData) continue;
      final charging = kind.charging;
      final values = run.values;
      sample(
        charging ? HistogramMetric.chargeStart : HistogramMetric.driveStart,
        values['startTemp'],
      );
      final soc = values['startSoc'];
      if (soc != null && soc >= 0 && soc <= 100) {
        sample(
          charging ? HistogramMetric.chargeSoc : HistogramMetric.driveSoc,
          soc,
        );
      }
      if (!charging) continue;
      counts[kind] = counts[kind]! + 1;
      if (!run.complete) continue;
      sample(HistogramMetric.chargeEnd, values['endTemp']);
      // observedSeconds only covers intervals usable for power integration.
      final elapsed = run.end.difference(run.start);
      if (elapsed <= Duration.zero) continue;
      durations[kind] = (durations[kind] ?? Duration.zero) + elapsed;
      sample(
        kind == RunKind.ac ? HistogramMetric.acTime : HistogramMetric.dcTime,
        elapsed.inMicroseconds / Duration.microsecondsPerMinute,
      );
    }
  }
}

class Histograms extends StatefulWidget {
  const Histograms({
    super.key,
    required this.runs,
    this.showTemperature = false,
  });
  final bool showTemperature;
  final List<BatteryRun> runs;

  @override
  State<Histograms> createState() => _HistogramsState();
}

class _HistogramsState extends State<Histograms> {
  late int _source = widget.showTemperature ? 1 : 0;
  bool get _controller => _source == 0;
  int _group = 0;

  @override
  Widget build(BuildContext context) {
    final selector = GlassTabs(
      labels: const ['Контроллер', 'Температура за срок службы', 'Записи'],
      weights: const [31, 45, 24],
      twoLines: true,
      selected: _source,
      changed: (index) => setState(() {
        _source = index;
        if (_group == 2) _group = 0;
      }),
    );
    if (_source == 1) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          selector,
          const SizedBox(height: 18),
          LbcTimeHistograms(runs: widget.runs),
        ],
      );
    }
    final data = _controller
        ? RunHistograms.controller(widget.runs)
        : RunHistograms.records(widget.runs);
    final metrics = switch (_group) {
      1 => [
        HistogramMetric.driveSoc,
        HistogramMetric.driveStart,
        if (_controller) HistogramMetric.drivePeak,
      ],
      2 when _controller => [HistogramMetric.signalSoc],
      2 => [HistogramMetric.acTime, HistogramMetric.dcTime],
      _ => [
        HistogramMetric.chargeSoc,
        HistogramMetric.chargeStart,
        _controller ? HistogramMetric.chargePeak : HistogramMetric.chargeEnd,
      ],
    };
    final available = metrics.where(data.bins.containsKey);
    final showCounters = _controller
        ? data.counts.isNotEmpty
        : data.counts.values.any((n) => n > 0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        selector,
        if (showCounters) ...[
          const SizedBox(height: 20),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final kind in [RunKind.ac, RunKind.dc])
                Expanded(child: _summary(kind, data)),
            ],
          ),
          if (_controller)
            _hint('Одна зарядка может включать несколько подключений.')
          else if (data.durations.isNotEmpty)
            _hint('Время учтено для завершённых зарядок.'),
        ],
        const SizedBox(height: 18),
        _selector(
          labels: [
            'Зарядка',
            'Поездка',
            _controller ? 'Полный заряд' : 'Время',
          ],
          selected: _group,
          changed: (index) => setState(() => _group = index),
        ),
        if (available.isEmpty) ...[
          const SizedBox(height: 34),
          const Icon(Icons.bar_chart_rounded, size: 44, color: palette.orange),
          const SizedBox(height: 10),
          Text(
            tr('Пока нет измерений'),
            textAlign: TextAlign.center,
            style: palette.section,
          ),
        ] else ...[
          for (final metric in available) ...[
            const SizedBox(height: 18),
            _chart(metric, data.bins[metric]!),
            const SizedBox(height: 16),
            palette.line,
          ],
          if (_controller && _group == 2) ...[
            _hint('SOC в момент флага полного заряда LBC.'),
            _fullChargeDetails(),
          ],
          _hint('Верхняя граница в интервал не входит.'),
        ],
      ],
    );
  }

  Widget _fullChargeDetails() {
    final raw = widget.runs
        .where((r) => r.kind != RunKind.manual)
        .firstOrNull
        ?.pages['2101'];
    final flags = raw != null && raw.length == 106 && raw.startsWith('6101')
        ? int.tryParse(raw.substring(84, 86), radix: 16)
        : null;
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: 10),
      title: Text(
        tr('Что считается событием?'),
        style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
      ),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr(
            'LBC определяет полный заряд по условиям зарядки и напряжению ячеек.',
          ),
          style: palette.smallText,
        ),
        _hint(
          'Один цикл работы блока даёт не более одного события. В диапазон 85+ попадают все значения от 85 % до 100 %.',
        ),
        if (flags != null && flags < 255)
          _hint(
            'Флаг в последнем замере ${flags & 2 == 0 ? 'снят' : 'установлен'}',
          ),
      ],
    );
  }

  Widget _hint(String text) => Padding(
    padding: const EdgeInsets.only(top: 14),
    child: Text(tr(text), style: palette.smallText),
  );

  Widget _selector({
    required List<String> labels,
    required int selected,
    required ValueChanged<int> changed,
  }) => GlassTabs(labels: labels, selected: selected, changed: changed);

  String _duration(Duration duration) {
    if (duration.inMinutes == 0) return '< 1 мин';
    if (duration.inHours == 0) return '${duration.inMinutes} мин';
    return '${duration.inHours} ч ${duration.inMinutes % 60} мин';
  }

  Widget _summary(RunKind kind, RunHistograms data) {
    final ac = kind == RunKind.ac;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              ac ? Icons.power_rounded : Icons.bolt_rounded,
              size: 20,
              color: palette.orange,
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                tr(ac ? 'Медленные AC' : 'Быстрые DC'),
                style: palette.smallText,
              ),
            ),
          ],
        ),
        Text(tr(data.counts[kind]?.toString() ?? '—'), style: palette.headline),
        if (data.durations[kind] case final duration?)
          Text(tr(_duration(duration)), style: palette.smallText),
      ],
    );
  }

  Widget _chart(HistogramMetric metric, List<int> table) {
    final ranges = metric.ranges(_controller);
    final total = table.fold<int>(0, (a, b) => a + b);
    final peak = table.reduce(math.max);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('${metric.title}, ${metric.unit}'), style: palette.section),
        const SizedBox(height: 6),
        Text(tr('Всего $total'), style: palette.smallText),
        const SizedBox(height: 10),
        for (final (index, count) in table.indexed)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                SizedBox(
                  width: 70,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(tr(ranges[index]), style: palette.smallText),
                  ),
                ),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: Container(
                      height: 14,
                      color: const Color(0xffece9e5),
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        heightFactor: 1,
                        widthFactor: peak == 0 ? 0 : count / peak,
                        child: const ColoredBox(color: palette.orange),
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: 56,
                  child: Text(
                    tr('$count'),
                    textAlign: TextAlign.end,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: count > 0 ? palette.ink : palette.muted,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
