import 'dart:ui' show PointMode;

import 'package:flutter/material.dart';

import 'battery_run.dart';
import 'capacity.dart';
import 'isolation_history.dart';
import 'theme.dart';
import 'i18n.dart';

// Only values measured on a known date. The LBC age milestones on 2167
// have no calendar timestamp and belong to the separate archive view.
enum _Metric {
  soh('SOH', '%', 2),
  hx('Hx', '%', 2),
  soc('SOC', '%', 2),
  resistance('Изоляция', 'МОм', 3),
  temp('Температура батареи', '°C', 1),
  delta('Разброс ячеек', 'мВ', 0),
  volts('Напряжение батареи', 'В', 2),
  ah('Ёмкость', 'А·ч', 2),
  wear('Износ', '%', 2, '100 % минус SOH'),
  fullEnergy('При полном заряде', 'кВт·ч', 2, 'оценка по SOH'),
  leftEnergy('Остаток энергии', 'кВт·ч', 2, 'оценка по SOH и SOC'),
  lbcEnergyAtStart('Остаток по LBC', 'кВт·ч', 2, 'оценка LBC при подключении'),
  battery12Volts('АКБ 12 В', 'В', 2, 'VCM'),
  battery12Amps('Ток АКБ 12 В', 'А', 2, 'VCM'),
  auxVolts('Питание LBC', 'В', 2),
  odo('Одометр', 'км', 0, 'Панель'),
  lbcKm('Пробег по LBC', 'км', 0),
  batteryKm('Пробег батареи', 'км', 0),
  calendar('Календарные потери', 'п. п.', 2),
  cycling('Потери от циклов', 'п. п.', 2);

  const _Metric(this.label, this.unit, this.digits, [this.source = 'LBC']);
  final String label, unit, source;
  final int digits;
  String format(num value) =>
      value.toStringAsFixed(digits).replaceAll('.', ',');
}

class _Sample {
  const _Sample(
    this.run,
    this.time,
    this.value, {
    this.circuit,
    this.sessionTime = false,
  });
  final BatteryRun run;
  final DateTime time;
  final num value;
  final IsolationCircuit? circuit;
  final bool sessionTime;
}

Iterable<_Sample> _samples(BatteryRun run, _Metric metric) sync* {
  if (metric == _Metric.wear) {
    final health = run.values['soh'];
    if (health != null && health > 0 && health <= 100) {
      final time = run.receivedAt['soh'];
      yield _Sample(
        run,
        time ?? run.end,
        100 - health,
        sessionTime:
            time == null && run.kind != RunKind.manual && run.start != run.end,
      );
    }
    return;
  }
  if (metric == _Metric.fullEnergy || metric == _Metric.leftEnergy) {
    final estimate = CapacityEstimate.from(run);
    final full = estimate?.fullEnergy;
    if (full == null) return;
    if (metric == _Metric.leftEnergy && run.socTrace.isNotEmpty) {
      for (final p in run.socTrace) {
        if (p.value >= 0 && p.value <= 100) {
          yield _Sample(run, p.time, full * p.value / 100);
        }
      }
      return;
    }
    final value = metric == _Metric.fullEnergy ? full : estimate?.leftEnergy;
    final time = run.receivedAt[metric == _Metric.fullEnergy ? 'soh' : 'soc'];
    if (value != null) {
      yield _Sample(
        run,
        time ?? run.end,
        value,
        sessionTime: time == null && run.start != run.end,
      );
    }
    return;
  }
  if (metric == _Metric.lbcEnergyAtStart && run.estimatedKwh != 62) return;
  final measuredAt = run.receivedAt[metric.name];
  final manual = run.kind == RunKind.manual;
  if (metric == _Metric.resistance) {
    for (final p in isolationSamples(run)) {
      yield _Sample(
        run,
        p.time,
        p.mohm,
        circuit: p.circuit,
        sessionTime: p.approximateTime,
      );
    }
    return;
  }
  final trace = switch (metric) {
    _Metric.soc => run.socTrace,
    _Metric.temp => run.tempTrace,
    _Metric.volts => run.voltageTrace,
    _ => const <TracePoint>[],
  };
  if (trace.isNotEmpty) {
    for (final p in trace) {
      yield _Sample(run, p.time, p.value);
    }
    return;
  }
  if (run.values[metric.name] case final value?) {
    yield _Sample(
      run,
      measuredAt ?? run.end,
      value,
      sessionTime: measuredAt == null && !manual && run.start != run.end,
    );
  }
}

String _two(int n) => n.toString().padLeft(2, '0');
String _date(DateTime t) => '${_two(t.day)}.${_two(t.month)}.${t.year}';
String _clock(DateTime t) =>
    '${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}';

class MeasurementHistory extends StatefulWidget {
  const MeasurementHistory({super.key, required this.runs, this.live});

  /// The session already limits this list to the selected VIN, including
  /// its live run when present. Never append a different vehicle's live run.
  final List<BatteryRun> runs;
  final BatteryRun? live;

  @override
  State<MeasurementHistory> createState() => _MeasurementHistoryState();
}

class _MeasurementHistoryState extends State<MeasurementHistory> {
  _Metric _metric = _Metric.soh;
  IsolationCircuit? _selected;

  @override
  void didUpdateWidget(MeasurementHistory oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.runs.firstOrNull?.vin != widget.runs.firstOrNull?.vin) {
      _selected = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final vin = widget.runs.firstOrNull?.vin;
    final runs = widget.runs.where((r) => r.vin == vin);
    final choices = [
      for (final m in _Metric.values)
        if (m.index <= _Metric.resistance.index ||
            m == _metric ||
            runs.any(
              (r) =>
                  m == _Metric.wear && r.values.containsKey('soh') ||
                  m == _Metric.fullEnergy &&
                      CapacityEstimate.from(r)?.fullEnergy != null ||
                  m == _Metric.leftEnergy &&
                      CapacityEstimate.from(r)?.leftEnergy != null ||
                  r.values.containsKey(m.name) ||
                  m == _Metric.temp && r.tempTrace.isNotEmpty ||
                  m == _Metric.volts && r.voltageTrace.isNotEmpty,
            ))
          m,
    ];
    final groups = <IsolationCircuit?, List<_Sample>>{};
    _Sample? latest;
    for (final run in runs) {
      for (final p in _samples(run, _metric)) {
        if (!p.value.isFinite || _metric == _Metric.resistance && p.value < 0) {
          continue;
        }
        (groups[p.circuit] ??= []).add(p);
        if (latest == null || p.time.isAfter(latest.time)) latest = p;
      }
    }
    final group = groups.containsKey(_selected) ? _selected : latest?.circuit;
    final points = groups[group] ?? [];
    points.sort((a, b) {
      final time = a.time.compareTo(b.time);
      return time != 0 ? time : a.run.key.compareTo(b.run.key);
    });
    final accent = switch (group?.state) {
      1 => const Color(0xff216dbc),
      0 => const Color(0xff7954b2),
      _ => orange,
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(26),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _menu<_Metric>(
              key: const ValueKey('history-metric'),
              title: 'Показатель',
              value: _metric,
              options: choices,
              label: (m) => m.label,
              style: section.copyWith(color: ink),
              select: (m) => setState(() {
                _metric = m;
                _selected = null;
              }),
            ),
            if (group != null)
              _menu<IsolationCircuit>(
                key: const ValueKey('history-circuit'),
                title: 'Источник и контакторы',
                value: group,
                options: groups.keys.whereType<IsolationCircuit>(),
                label: circuitLabel,
                style: smallText.copyWith(
                  color: accent,
                  fontWeight: FontWeight.w600,
                ),
                select: (g) => setState(() => _selected = g),
              ),
            if (points.isEmpty)
              Padding(
                padding: EdgeInsets.symmetric(vertical: 30),
                child: Text(
                  tr('Нет замеров с датой'),
                  style: smallText,
                  textAlign: TextAlign.center,
                ),
              )
            else
              _Plot(
                key: ValueKey((vin, _metric, group)),
                metric: _metric,
                points: points,
                // Remember the displayed circuit for subsequent live updates.
                // A changing relay must not move the cursor to another series.
                pinCircuit: () => _selected = group,
                live: widget.live,
                accent: accent,
              ),
          ],
        ),
      ),
    );
  }

  Widget _menu<T extends Object>({
    required Key key,
    required String title,
    required T value,
    required Iterable<T> options,
    required String Function(T) label,
    required TextStyle style,
    required ValueChanged<T> select,
  }) {
    final active = options.length > 1;
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Row(
        children: [
          Expanded(child: Text(tr(label(value)), style: style)),
          if (active) const Icon(Icons.expand_more_rounded, color: muted),
        ],
      ),
    );
    if (!active) return row;
    return PopupMenuButton<T>(
      key: key,
      tooltip: tr(title),
      initialValue: value,
      onSelected: select,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      itemBuilder: (_) => [
        for (final item in options)
          PopupMenuItem(
            value: item,
            child: Text(
              tr(label(item)),
              style: TextStyle(color: item == value ? orange : ink),
            ),
          ),
      ],
      child: row,
    );
  }
}

// Isolate gesture rebuilds from the collection and sorting of stored runs.
class _Plot extends StatefulWidget {
  const _Plot({
    super.key,
    required this.points,
    required this.metric,
    required this.live,
    required this.accent,
    required this.pinCircuit,
  });
  final List<_Sample> points;
  final _Metric metric;
  final BatteryRun? live;
  final Color accent;
  final VoidCallback pinCircuit;
  @override
  State<_Plot> createState() => _PlotState();
}

class _PlotState extends State<_Plot> {
  int? _cursor;
  int get _index => _cursor ?? widget.points.length - 1;

  @override
  void didUpdateWidget(_Plot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_cursor == null) return;
    final selected = oldWidget.points[_cursor!];
    final index = widget.points.indexWhere(
      (p) => p.time == selected.time && p.run.key == selected.run.key,
    );
    _cursor = index < 0 ? null : index;
  }

  void _pick(int i) {
    if (i != _index) {
      widget.pinCircuit();
      setState(() => _cursor = i == widget.points.length - 1 ? null : i);
    }
  }

  void _seek(double x, double width) {
    final points = widget.points;
    final begin = points.first.time.microsecondsSinceEpoch;
    final span = points.last.time.microsecondsSinceEpoch - begin;
    if (span == 0) return;
    final target =
        begin + (span * ((x - _pad) / (width - 2 * _pad)).clamp(0, 1)).round();
    int lo = 0, hi = points.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (points[mid].time.microsecondsSinceEpoch < target) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    if (lo > 0 &&
        target - points[lo - 1].time.microsecondsSinceEpoch <
            points[lo].time.microsecondsSinceEpoch - target) {
      lo--;
    }
    _pick(lo);
  }

  @override
  Widget build(BuildContext context) {
    final points = widget.points;
    final i = _index;
    final p = points[i];
    final metric = widget.metric;
    final time = p.time.toLocal();
    final manual = p.run.kind == RunKind.manual;
    final source = p.circuit?.block ?? metric.source;
    final active = identical(p.run, widget.live);
    final detail = [
      if (active) 'Текущий сеанс',
      p.run.kind.label,
      if (!manual) source,
      if (p.sessionTime) 'время конца сеанса',
    ].join(', ');
    final first = points.first.time.toLocal(),
        last = points.last.time.toLocal();
    bool sameSecond(int j) =>
        j >= 0 &&
        j < points.length &&
        points[j].time.millisecondsSinceEpoch ~/ 1000 ==
            time.millisecondsSinceEpoch ~/ 1000;
    final fraction = sameSecond(i - 1) || sameSecond(i + 1)
        ? ',${time.millisecond.toString().padLeft(3, '0')}'
        : '';
    final stamp = manual
        ? _date(time)
        : '${_date(time)}  ${_clock(time)}$fraction';
    final label = '${metric.format(p.value)} ${metric.unit}';
    String adjacent(_Sample other) {
      final at = other.time.toLocal();
      return '${metric.format(other.value)} ${metric.unit}, ${_date(at)}'
          '${other.run.kind == RunKind.manual ? '' : ', ${_clock(at)}'}';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              tr(label),
              style: headline.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          tr(stamp),
          style: smallText.copyWith(
            color: ink,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        Text(tr(detail), style: smallText),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (context, box) => Semantics(
            label: tr(metric.label),
            value: tr('$label, $stamp, $detail'),
            increasedValue: i < points.length - 1
                ? adjacent(points[i + 1])
                : null,
            decreasedValue: i > 0 ? adjacent(points[i - 1]) : null,
            onIncrease: i < points.length - 1 ? () => _pick(i + 1) : null,
            onDecrease: i > 0 ? () => _pick(i - 1) : null,
            child: GestureDetector(
              key: const ValueKey('history-plot'),
              behavior: HitTestBehavior.opaque,
              onTapUp: (d) => _seek(d.localPosition.dx, box.maxWidth),
              onHorizontalDragStart: (d) =>
                  _seek(d.localPosition.dx, box.maxWidth),
              onHorizontalDragUpdate: (d) =>
                  _seek(d.localPosition.dx, box.maxWidth),
              child: CustomPaint(
                size: Size(box.maxWidth, 154),
                painter: _HistoryPainter(points, i, metric, widget.accent),
              ),
            ),
          ),
        ),
        if (first != last)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final t in [first, last])
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      tr(_date(first) == _date(last) ? _clock(t) : _date(t)),
                      style: smallText.copyWith(fontSize: 12),
                    ),
                  ),
                ),
            ],
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            IconButton(
              tooltip: tr('Предыдущий замер'),
              onPressed: i > 0 ? () => _pick(i - 1) : null,
              icon: const Icon(Icons.chevron_left_rounded),
            ),
            Expanded(
              child: Center(
                child: Text(
                  tr('${i + 1} из ${points.length}'),
                  style: smallText,
                  textAlign: TextAlign.center,
                ),
              ),
            ),
            IconButton(
              tooltip: tr('Следующий замер'),
              onPressed: i < points.length - 1 ? () => _pick(i + 1) : null,
              icon: const Icon(Icons.chevron_right_rounded),
            ),
            IconButton(
              tooltip: tr('К последнему замеру'),
              onPressed: i < points.length - 1
                  ? () => _pick(points.length - 1)
                  : null,
              icon: const Icon(Icons.last_page_rounded),
            ),
          ],
        ),
      ],
    );
  }
}

const _pad = 10.0;

class _HistoryPainter extends CustomPainter {
  const _HistoryPainter(this.points, this.selected, this.metric, this.accent);
  final List<_Sample> points;
  final int selected;
  final _Metric metric;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final begin = points.first.time;
    final span = points.last.time.difference(begin).inMicroseconds;
    num low = points.first.value, high = low;
    for (final p in points) {
      if (p.value < low) low = p.value;
      if (p.value > high) high = p.value;
    }
    const top = 25.0;
    final bottom = size.height - 25;
    Offset position(_Sample point) {
      final x = span == 0
          ? .5
          : point.time.difference(begin).inMicroseconds / span;
      final y = high == low ? .5 : (high - point.value) / (high - low);
      return Offset(
        _pad + x * (size.width - 2 * _pad),
        top + y * (bottom - top),
      );
    }

    final pen = Paint()
      ..color = rule
      ..strokeWidth = .75;
    for (final y in [top, (top + bottom) / 2, bottom]) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), pen);
    }
    void label(num value, double y) {
      final text = TextPainter(
        text: TextSpan(
          text: tr(metric.format(value)),
          style: smallText.copyWith(fontSize: 11),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: size.width);
      text.paint(canvas, Offset(0, y));
      text.dispose();
    }

    label(high, 0);
    if (high != low) label(low, bottom + 8);
    final at = position(points[selected]);
    canvas.drawLine(
      Offset(at.dx, top - 5),
      Offset(at.dx, bottom + 5),
      pen
        ..color = accent.withValues(alpha: .5)
        ..strokeWidth = 1.5,
    );
    // Discrete observations. Never connect gaps, different runs or modes.
    canvas.drawPoints(
      PointMode.points,
      points.map(position).toList(),
      pen
        ..color = accent.withValues(alpha: .72)
        ..strokeCap = StrokeCap.round
        ..strokeWidth = points.length > 200 ? 3 : 6,
    );
    canvas.drawCircle(at, 10, Paint()..color = accent.withValues(alpha: .16));
    canvas.drawCircle(at, 7, Paint()..color = Colors.white);
    canvas.drawCircle(at, 5, Paint()..color = accent);
  }

  @override
  bool shouldRepaint(_HistoryPainter old) =>
      points != old.points || selected != old.selected || accent != old.accent;
}
