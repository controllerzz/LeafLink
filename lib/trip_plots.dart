import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'battery_run.dart';
import 'chart_gaps.dart';
import 'ecu_catalogue.dart';
import 'ecu_parameter_data.dart';
import 'glass.dart';
import 'pack_resistance.dart';
import 'session.dart';
import 'theme.dart';
import 'trip_channels.dart';
import 'trip_speed.dart';
import 'i18n.dart';

part 'trip_picker.dart';

const _blue = Color(0xff195cb7);
const _digits = TextStyle(
  color: ink,
  fontWeight: FontWeight.w700,
  fontFeatures: [FontFeature.tabularFigures()],
);
const _colors = [
  Color(0xffb33e62),
  Color(0xff00729d),
  Color(0xff596214),
  Color(0xff984abb),
  Color(0xff8b530f),
  Color(0xff115bbc),
  Color(0xffc63538),
  Color(0xff07755a),
];
String _fmt(double v) => v
    .toStringAsFixed(3)
    .replaceFirst(RegExp(r'\.?0+$'), '')
    .replaceFirst('.', LeafLanguage.isEnglish ? '.' : ',');
String _clock(DateTime t) {
  String pad(int n) => n.toString().padLeft(2, '0');
  final d = t.toLocal();
  return '${pad(d.hour)}:${pad(d.minute)}:${pad(d.second)}';
}

class TripPlotButton extends StatelessWidget {
  const TripPlotButton({super.key, required this.run, this.session});
  final LeafSession? session;
  final BatteryRun run;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 2),
    child: Material(
      color: const Color(0xffedf4ff),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        key: const ValueKey('trip-plots-open'),
        borderRadius: BorderRadius.circular(18),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => TripPlots(run: run, session: session),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: [
              const Icon(Icons.multiline_chart_rounded, color: _blue),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  tr('Графики поездки'),
                  style: _digits.copyWith(color: _blue, fontSize: 16),
                ),
              ),
              const Icon(Icons.tune_rounded, color: _blue, size: 20),
              const SizedBox(width: 6),
              const Icon(Icons.chevron_right_rounded, color: _blue, size: 19),
            ],
          ),
        ),
      ),
    ),
  );
}

enum _Metric {
  speed('Скорость', 'км/ч', speedColor),
  volts('Напряжение', 'В', Color(0xffd84f00)),
  amps('Ток нагрузки', 'А', Color(0xff007d70)),
  power('Мощность', 'кВт', _blue),
  sag('Просадка', 'В', Color(0xffb55342)),
  soc('SOC', '%', Color(0xff518119)),
  temp('Температура батареи', '°C', Color(0xffd23659)),
  isolation('Изоляция', 'МОм', Color(0xff357994)),
  spread('Разбаланс', 'мВ', Color(0xff8438a8)),
  resistance('Сопротивление батареи', 'мОм', Color(0xff805821));

  const _Metric(this.label, this.unit, this.color);
  final String label, unit;
  final Color color;
}

typedef _Gap = bool Function(DateTime a, DateTime b);

class _Series {
  _Series(
    this.id,
    this.label,
    this.unit,
    this.color,
    this.points,
    this.gap, {
    this.dots = false,
    this.sagRestarts,
  });
  final String id, label, unit;
  final Color color;
  final List<TracePoint> points;
  final _Gap gap;
  final bool dots;
  final Set<DateTime>? sagRestarts;

  // The cursor uses a real sample on either side, with its own timestamp.
  // Suppress readings across a drop-out and never interpolate missing data.
  TracePoint? nearest(DateTime t) {
    var lo = 0, hi = points.length;
    while (lo < hi) {
      final m = (lo + hi) ~/ 2;
      if (points[m].time.isBefore(t)) {
        lo = m + 1;
      } else {
        hi = m;
      }
    }
    if (lo > 0 &&
        lo < points.length &&
        points[lo].time != t &&
        gap(points[lo - 1].time, points[lo].time)) {
      return null;
    }
    TracePoint? best;
    var d = dots ? 0 : 5000000;
    for (final i in [lo - 1, lo]) {
      if (i < 0 || i >= points.length) continue;
      final p = points[i];
      final dt = p.time.difference(t).inMicroseconds;
      if (dt.abs() > d) continue;
      if (dt != 0 && (dt < 0 ? gap(p.time, t) : gap(t, p.time))) continue;
      best = p;
      d = dt.abs();
    }
    return best;
  }
}

_Series _builtIn(BatteryRun run, _Metric m) {
  var points = <TracePoint>[];
  final breaks = <DateTime>{};
  Set<DateTime>? sagRestarts;
  void add(DateTime at, num? value, {bool split = false}) {
    if (split || value == null) breaks.add(at);
    if (value != null) points.add((time: at, value: value.toDouble()));
  }

  switch (m) {
    case _Metric.speed:
      points = run.speedTrace;
    case _Metric.soc:
      points = run.socTrace;
    case _Metric.temp:
      points = run.tempTrace;
    case _Metric.isolation:
      for (final p in run.isolationTrace) {
        add(p.time, p.mohm);
      }
    case _Metric.spread:
      for (final p in run.tripCells.points) {
        add(p.time, p.spread, split: p.split);
      }
    case _Metric.resistance:
      for (final p in PackResistance.of(run).points) {
        add(p.after.time, p.milliohms);
      }
    case _Metric.sag:
      // Sag is normally absent between accelerations. Only show dashes
      // when acquisition itself was interrupted between two estimates.
      sagRestarts = {};
      var interrupted = false;
      final loads = run.loadTrace.points;
      for (final (i, p) in loads.indexed) {
        if (p.volts == null ||
            p.amps == null ||
            i > 0 && !p.joins(loads[i - 1])) {
          interrupted = true;
        }
        final value = p.sag;
        if (value != null) {
          if (interrupted) sagRestarts.add(p.time);
          interrupted = false;
        }
        add(p.time, value, split: p.split);
      }
    default:
      for (final p in run.loadTrace.points) {
        add(p.time, switch (m) {
          _Metric.volts => p.volts,
          _Metric.amps => p.drawAmps,
          _Metric.power => p.kw,
          _ => null,
        }, split: p.split);
      }
  }
  final gaps = breaks.toList();
  bool gap(DateTime a, DateTime b) {
    if (m == _Metric.speed) return run.speedGap(a, b);
    if (run.hasPauseBetween(a, b)) return true;
    final long = m == _Metric.soc || m == _Metric.temp;
    if (b.difference(a) > Duration(seconds: long ? 22 : 8)) return true;
    var lo = 0, hi = gaps.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (gaps[mid].isAfter(a)) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    return lo < gaps.length && !gaps[lo].isAfter(b);
  }

  return _Series(
    m.name,
    m.label,
    m.unit,
    m.color,
    points,
    gap,
    dots: m == _Metric.resistance,
    sagRestarts: sagRestarts,
  );
}

class _Window {
  _Window(
    this.series,
    DateTime start,
    DateTime end,
    DateTime? cursor,
    bool live,
    bool paused,
  ) {
    var lo = 0, hi = series.points.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (series.points[mid].time.isBefore(start)) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    for (var i = lo; i < series.points.length; i++) {
      final p = series.points[i];
      if (p.time.isAfter(end)) break;
      samples.add(p);
      low = math.min(low, p.value);
      high = math.max(high, p.value);
    }
    // A held cursor selects a real measurement. In follow mode don't
    // show a stale speed or ECU reading as current after a dropout.
    if (samples.isEmpty || cursor == null && live && paused) return;
    final p = cursor != null
        ? series.nearest(cursor)
        : live && !series.dots
        ? series.nearest(end)
        : samples.last;
    if (p != null && !p.time.isBefore(start) && !p.time.isAfter(end)) {
      selected = p;
    }
  }
  TracePoint? selected;
  final _Series series;
  final samples = <TracePoint>[];
  double low = double.infinity, high = double.negativeInfinity;
}

class TripPlots extends StatefulWidget {
  const TripPlots({super.key, required this.run, this.session});
  final BatteryRun run;
  final LeafSession? session;
  @override
  State<TripPlots> createState() => _TripPlotsState();
}

class _Appearance {
  final hidden = {for (final m in _Metric.values.skip(4)) m.name};
  bool separate = false;
}

final _appearance = Expando<_Appearance>();

class _TripPlotsState extends State<TripPlots> {
  BatteryRun get run => widget.run;
  bool get live => !run.complete && widget.session?.reading == run;
  late final _Appearance config = _appearance[run] ??= _Appearance();
  late int period = live ? 0 : 2;
  DateTime? cursor, frozenEnd;
  List<TripChannel> get active =>
      live ? widget.session!.tripChannels : const [];
  Map<String, TripChannel> get channels {
    // Reply order can vary between polling cycles. Reserve a place for
    // every selected channel, even before its first successful reply.
    final selected = {for (final c in active) c.id: c};
    for (final c in run.channels.values) {
      selected.putIfAbsent(c.id, () => c);
    }
    return selected;
  }

  Future<void> _configure() async {
    final original = active;
    final recording = live;
    final choice = await Navigator.of(context).push<_Choice>(
      MaterialPageRoute(
        builder: (_) => _Picker(
          hidden: {...config.hidden},
          active: original,
          history: channels,
          live: recording,
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (recording && live) widget.session!.setTripChannels(choice.active);
    setState(() {
      config.hidden
        ..clear()
        ..addAll(choice.hidden);
      cursor = null;
      frozenEnd = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    return Scaffold(
      backgroundColor: paper,
      appBar: AppBar(
        title: Text(tr('Графики поездки'), style: section),
        actions: [
          IconButton(
            key: const ValueKey('plot-settings'),
            onPressed: _configure,
            tooltip: tr('Выбрать параметры'),
            icon: const Icon(Icons.tune_rounded, color: _blue),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: pageBounds(context, compact: 740),
            child: s == null
                ? _body()
                : ListenableBuilder(listenable: s, builder: (_, _) => _body()),
          ),
        ),
      ),
    );
  }

  // A cursor drag can generate dozens of frames between replies. Reuse
  // projections of the same trace until the source appends or replaces its
  // last sample. A bounded trace may keep the same length after a new point.
  final _projections = <_Metric, (int, Object?, _Series)>{};

  _Series _series(_Metric metric) {
    final List<Object?>? source = switch (metric) {
      _Metric.speed || _Metric.soc || _Metric.temp => null,
      _Metric.isolation => run.isolationTrace,
      _Metric.spread => run.tripCells.points,
      _ => run.loadTrace.points,
    };
    if (source == null) return _builtIn(run, metric);
    final cached = _projections[metric];
    if (cached != null &&
        cached.$1 == source.length &&
        cached.$2 == source.lastOrNull) {
      return cached.$3;
    }
    final result = _builtIn(run, metric);
    _projections[metric] = (source.length, source.lastOrNull, result);
    return result;
  }

  @override
  void didUpdateWidget(TripPlots oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.run != widget.run) _projections.clear();
  }

  Widget _body() {
    final all = channels;
    final custom = [
      for (final (i, c) in all.values.indexed)
        if (!config.hidden.contains(c.id))
          _Series(
            c.id,
            '${c.block}  ${c.title}',
            c.unit,
            _colors[i % _colors.length],
            run.channelTraces[c.id] ?? const [],
            (a, b) => run.channelGap(c.id, a, b),
          ),
    ];
    final defaults = [
      for (final m in _Metric.values)
        if (!config.hidden.contains(m.name)) _series(m),
    ];
    // Keep newly selected ECU readings visible under the combined plot,
    // instead of burying them below the four default readings.
    final shown = config.separate
        ? [...defaults, ...custom]
        : [...custom, ...defaults];
    final end = frozenEnd ?? run.end;
    final candidate = end.subtract(Duration(minutes: period == 0 ? 1 : 5));
    final start = period == 2 || candidate.isBefore(run.start)
        ? run.start
        : candidate;
    final span = end.difference(start).inMicroseconds;
    final windows = [
      for (final s in shown)
        _Window(s, start, end, cursor, live, run.pausedForReconnect),
    ];
    final at = cursor ?? end;
    void follow() => setState(() {
      cursor = null;
      frozenEnd = null;
    });
    void choose(double fraction, List<_Window> lanes) {
      final t = start.add(
        Duration(microseconds: (span * fraction.clamp(0, 1)).round()),
      );
      DateTime? nearest;
      for (final w in lanes) {
        if (w.samples.isEmpty) continue;
        int lo = 0, hi = w.samples.length;
        while (lo < hi) {
          final mid = (lo + hi) ~/ 2;
          if (w.samples[mid].time.isBefore(t)) {
            lo = mid + 1;
          } else {
            hi = mid;
          }
        }
        for (final i in [lo - 1, lo]) {
          if (i < 0 || i >= w.samples.length) continue;
          final time = w.samples[i].time;
          if (nearest == null ||
              time.difference(t).abs() < nearest.difference(t).abs()) {
            nearest = time;
          }
        }
      }
      if (nearest != null) {
        setState(() {
          cursor = nearest;
          frozenEnd = end;
        });
      }
    }

    Widget plot(List<_Window> lanes, double height) => LayoutBuilder(
      builder: (_, box) {
        void pick(Offset o) => choose(o.dx / box.maxWidth, lanes);
        final empty = lanes.every((w) => w.samples.isEmpty);
        return GestureDetector(
          key: ValueKey(
            lanes.length == 1
                ? 'chart-${lanes.first.series.id}'
                : 'chart-overlaid',
          ),
          behavior: HitTestBehavior.opaque,
          onTapUp: (e) => pick(e.localPosition),
          onHorizontalDragStart: (e) => pick(e.localPosition),
          onHorizontalDragUpdate: (e) => pick(e.localPosition),
          child: Column(
            children: [
              SizedBox(
                width: double.infinity,
                height: height,
                child: CustomPaint(
                  painter: _ComparePaint(lanes, start, end, at),
                  child: empty
                      ? Center(
                          child: Text(
                            tr(live ? 'Ожидание данных' : 'Нет замеров'),
                            style: smallText,
                          ),
                        )
                      : null,
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (final time in [start, end])
                    Text(
                      tr(_clock(time)),
                      style: smallText.copyWith(fontSize: 12),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
    Widget legend(_Window w) {
      final s = w.series;
      final p = w.selected;
      final available = p != null;
      final value = available ? '${_fmt(p.value)} ${s.unit}' : '—';
      final stamp = available ? _clock(p.time) : '';
      final range = w.samples.isEmpty
          ? ''
          : '${_fmt(w.low)} … ${_fmt(w.high)} ${s.unit}';
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Container(
              width: 4,
              height: 38,
              decoration: BoxDecoration(
                color: s.color,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 6,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr(s.label),
                    style: _digits.copyWith(fontSize: 14),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(tr(range), style: smallText.copyWith(fontSize: 12)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 4,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      tr(value),
                      key: ValueKey('plot-value-${s.id}'),
                      style: _digits.copyWith(fontSize: 20, color: s.color),
                    ),
                  ),
                  Text(tr(stamp), style: smallText.copyWith(fontSize: 12)),
                ],
              ),
            ),
          ],
        ),
      );
    }

    Widget card(List<Widget> children) => Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(15, 9, 15, 12),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xffeeeae6)),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
      children: [
        Row(
          children: [
            Expanded(
              child: GlassTabs(
                labels: const ['Общий', 'Отдельно'],
                selected: config.separate ? 1 : 0,
                changed: (v) => setState(() => config.separate = v == 1),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filledTonal(
              key: const ValueKey('plot-add'),
              tooltip: tr('Выбрать параметры'),
              onPressed: _configure,
              icon: const Icon(Icons.add_chart_rounded),
            ),
          ],
        ),
        const SizedBox(height: 8),
        GlassTabs(
          labels: const ['1 мин', '5 мин', 'Всё'],
          selected: period,
          changed: (v) {
            period = v;
            follow();
          },
        ),
        Row(
          children: [
            const Icon(Icons.schedule_rounded, size: 17, color: muted),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                tr(_clock(at)),
                key: const ValueKey('plot-time'),
                style: _digits.copyWith(fontSize: 16),
              ),
            ),
            TextButton.icon(
              onPressed: cursor == null ? null : follow,
              icon: const Icon(Icons.last_page_rounded),
              label: Text(
                tr(
                  live
                      ? run.pausedForReconnect
                            ? 'Пауза'
                            : 'Сейчас'
                      : 'К концу',
                ),
              ),
            ),
          ],
        ),
        if (windows.isEmpty)
          card([
            Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                tr('Выберите параметры'),
                textAlign: TextAlign.center,
                style: smallText,
              ),
            ),
          ])
        else if (config.separate)
          for (final w in windows)
            card([
              legend(w),
              plot([w], 124),
            ])
        else
          card([
            if (windows.length > 1)
              Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text(
                  LeafLanguage.isEnglish
                      ? 'Independent scales. Flat lines are offset.'
                      : 'Шкалы разные. Постоянные значения разнесены.',
                  style: smallText,
                ),
              ),
            plot(windows, 206),
            const SizedBox(height: 5),
            for (final w in windows) ...[line, legend(w)],
          ]),
        OutlinedButton.icon(
          onPressed: _configure,
          icon: const Icon(Icons.tune_rounded),
          label: Text(tr('Выбрать параметры')),
        ),
      ],
    );
  }
}

class _ComparePaint extends CustomPainter {
  _ComparePaint(this.lanes, this.start, this.end, this.cursor);
  final List<_Window> lanes;
  final DateTime start, end, cursor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0) return;
    final rect = Rect.fromLTRB(1, 14, size.width - 1, size.height - 10);
    final span = end.difference(start).inMicroseconds;
    double x(DateTime t) => span <= 0
        ? rect.center.dx
        : rect.left + rect.width * t.difference(start).inMicroseconds / span;
    final grid = Paint()..color = const Color(0xffebeef0);
    for (int i = 0; i < 5; i++) {
      final dx = rect.left + rect.width * i / 4,
          dy = rect.top + rect.height * i / 4;
      canvas.drawLine(Offset(dx, rect.top), Offset(dx, rect.bottom), grid);
      canvas.drawLine(Offset(rect.left, dy), Offset(rect.right, dy), grid);
    }
    final dx = x(cursor);
    canvas.drawLine(
      Offset(dx, rect.top - 5),
      Offset(dx, rect.bottom + 5),
      Paint()..color = muted.withValues(alpha: .55),
    );
    for (final (index, w) in lanes.indexed) {
      final s = w.series;
      // Use the series' fixed slot, never the number of flat traces.
      // Other sensors may begin varying, disappear or start reporting
      // while this value stays constant. A single series stays centred.
      final level = rect.top + rect.height * (index + .5) / lanes.length;
      final pen = Paint()
        ..color = s.color
        ..strokeWidth = 2.2
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round;
      final dot = Paint()..color = s.color;
      Offset position(TracePoint p) => Offset(
        x(p.time),
        w.low == w.high
            ? level
            : rect.bottom - rect.height * (p.value - w.low) / (w.high - w.low),
      );
      final path = Path();
      final gaps = ChartGaps();
      for (var i = 0; i < w.samples.length; i++) {
        final p = w.samples[i];
        final pos = position(p);
        if (s.dots || i == 0 || s.gap(w.samples[i - 1].time, p.time)) {
          if (!s.dots && i > 0 && (s.sagRestarts?.contains(p.time) ?? true)) {
            gaps.add(position(w.samples[i - 1]), pos);
          }
          path.moveTo(pos.dx, pos.dy);
          canvas.drawCircle(pos, s.dots ? 3 : 1.75, dot);
        } else {
          path.lineTo(pos.dx, pos.dy);
        }
      }
      gaps.paint(canvas, pen);
      canvas.drawPath(path, pen);
      final p = w.selected;
      if (p == null) continue;
      final pos = position(p);
      canvas.drawCircle(pos, 5.1, Paint()..color = Colors.white);
      canvas.drawCircle(pos, 3.8, dot);
    }
  }

  @override
  bool shouldRepaint(_ComparePaint oldDelegate) => true;
}
