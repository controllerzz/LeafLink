import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'battery_run.dart';
import 'chart_gaps.dart';
import 'trip_speed.dart';
import 'glass.dart';
import 'load_trace.dart';
import 'theme.dart' as palette;
import 'i18n.dart';

const _left = 39.0, _right = 7.0;
const _windows = [1, 5, 15, 0];
const _digits = [FontFeature.tabularFigures()];
const _teal = Color(0xff008479);
const _sienna = Color(0xffbd4804);
const _sagHint =
    'Просадка при разряде свыше 5 А относительно последнего замера при токе от −5 до +5 А за предыдущие 30 секунд.';

String _number(double value, [int precision = 1]) => value
    .toStringAsFixed(precision)
    .replaceFirst('-', '−')
    .replaceFirst('.', ',');
String _pad(int value) => value.toString().padLeft(2, '0');
String _clock(DateTime time, {bool ms = false, bool date = false}) {
  final t = time.toLocal();
  final d = date ? '${_pad(t.day)}.${_pad(t.month)}.${t.year}   ' : '';
  final fraction = ms ? ',${t.millisecond.toString().padLeft(3, '0')}' : '';
  return '$d${_pad(t.hour)}:${_pad(t.minute)}:${_pad(t.second)}$fraction';
}

enum _Signal {
  voltage('Напряжение', 'В', Icons.bolt_rounded, palette.orange, _sienna),
  current(
    'Ток нагрузки',
    'А',
    Icons.electric_meter_outlined,
    Color(0xff00a99a),
    _teal,
  ),
  power(
    'Мощность',
    'кВт',
    Icons.speed_rounded,
    Color(0xff387df3),
    Color(0xff205dcc),
  );

  const _Signal(this.title, this.unit, this.icon, this.color, this.ink);
  final String title, unit;
  final IconData icon;
  final Color color, ink;

  double? read(LoadPoint p) => switch (this) {
    voltage => p.volts,
    current => p.drawAmps,
    power => p.kw,
  };
}

/// Index by timestamp, not sample number. Cadence varies when reading
/// auxiliary data and a slow adapter can miss an entire measurement.
int _lowerBound(List<LoadPoint> points, int micros) {
  var lo = 0, hi = points.length;
  while (lo < hi) {
    final mid = (lo + hi) ~/ 2;
    if (points[mid].time.microsecondsSinceEpoch < micros) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo;
}

class _Window {
  _Window(this.points, this.first, this.last);
  final List<LoadPoint> points;
  final int first, last;
  int get start => points[first].time.microsecondsSinceEpoch;
  int get span => points[last].time.microsecondsSinceEpoch - start;
  double fraction(LoadPoint point) =>
      span == 0 ? .5 : (point.time.microsecondsSinceEpoch - start) / span;

  factory _Window.around(
    List<LoadPoint> points,
    int minutes,
    LoadPoint? anchor,
  ) {
    final length = Duration(minutes: minutes).inMicroseconds;
    final start = points.first.time.microsecondsSinceEpoch;
    final end = points.last.time.microsecondsSinceEpoch;
    if (minutes == 0 || end - start <= length) {
      return _Window(points, 0, points.length - 1);
    }
    final right = anchor == null
        ? end
        : (anchor.time.microsecondsSinceEpoch + length ~/ 2).clamp(
            start + length,
            end,
          );
    return _Window(
      points,
      _lowerBound(points, right - length),
      _lowerBound(points, right + 1) - 1,
    );
  }

  LoadPoint nearest(double fraction) {
    final t = start + (span * fraction.clamp(0, 1)).round();
    final index = _lowerBound(points, t).clamp(first, last);
    if (index > first &&
        t - points[index - 1].time.microsecondsSinceEpoch <
            points[index].time.microsecondsSinceEpoch - t) {
      return points[index - 1];
    }
    return points[index];
  }
}

class LoadChart extends StatefulWidget {
  const LoadChart({super.key, required this.run, required this.live});
  final BatteryRun run;
  final bool live;

  @override
  State<LoadChart> createState() => _LoadChartState();
}

class _LoadChartState extends State<LoadChart> {
  late int _period = widget.live ? 0 : _windows.length - 1;
  LoadPoint? _selected;
  _Window? _pinned;

  @override
  void didUpdateWidget(LoadChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.run, oldWidget.run)) {
      _pinned = null;
      _selected = null;
      _period = widget.live ? 0 : _windows.length - 1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final trace = widget.run.loadTrace;
    if (trace.points.isEmpty) return const SizedBox.shrink();
    final selected = _selected ?? trace.points.last;
    final window =
        _pinned ?? _Window.around(trace.points, _windows[_period], null);
    final peak = trace.maximum;
    final atEnd = _selected == null;
    final active = widget.live && atEnd && selected.kw != null;
    void choose(LoadPoint point) => setState(() {
      _pinned = window;
      _selected = point;
    });
    void zoom(int period, LoadPoint? point) => setState(() {
      _period = period;
      _selected = point;
      _pinned = point == null
          ? null
          : _Window.around(trace.points, _windows[period], point);
    });
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        GlassTabs(
          labels: const ['1 мин', '5 мин', '15 мин', 'Всё'],
          selected: _period,
          changed: (period) => zoom(period, _selected),
        ),
        const SizedBox(height: 10),
        DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(26),
            boxShadow: const [
              BoxShadow(
                color: Color(0x0d62391c),
                blurRadius: 22,
                offset: Offset(0, 7),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          tr(_clock(selected.time, ms: !atEnd, date: true)),
                          key: const ValueKey('load-time'),
                          style: const TextStyle(
                            fontFeatures: _digits,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: palette.ink,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton.icon(
                      key: const ValueKey('load-follow'),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 9),
                        minimumSize: const Size(0, 32),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        foregroundColor: _sienna,
                        disabledForegroundColor: active ? _teal : palette.muted,
                        backgroundColor: atEnd
                            ? active
                                  ? const Color(0xffe6f8f2)
                                  : const Color(0xfff4f4f5)
                            : const Color(0xffffefe4),
                      ),
                      icon: Icon(
                        atEnd ? Icons.circle : Icons.last_page_rounded,
                        size: atEnd ? 7 : 16,
                      ),
                      onPressed: atEnd ? null : () => zoom(_period, null),
                      label: Text(
                        tr(
                          widget.live
                              ? atEnd && !active
                                    ? 'Пауза'
                                    : 'Сейчас'
                              : atEnd
                              ? 'Конец'
                              : 'К концу',
                        ),
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                _SagBar(
                  peak: peak,
                  selected: selected,
                  focus: peak == null ? null : () => zoom(0, peak),
                ),
                const SizedBox(height: 8),
                LayoutBuilder(
                  builder: (context, constraints) {
                    void pick(Offset location) {
                      final fraction =
                          (location.dx - _left) /
                          math.max(1, constraints.maxWidth - _left - _right);
                      final point = window.nearest(fraction);
                      if (point != _selected) choose(point);
                    }

                    final index = _lowerBound(
                      trace.points,
                      selected.time.microsecondsSinceEpoch,
                    );
                    return Semantics(
                      label: tr('Время замера'),
                      value: tr(_clock(selected.time, ms: true)),
                      increasedValue: index < window.last
                          ? _clock(trace.points[index + 1].time, ms: true)
                          : null,
                      decreasedValue: index > window.first
                          ? _clock(trace.points[index - 1].time, ms: true)
                          : null,
                      onIncrease: index < window.last
                          ? () => choose(trace.points[index + 1])
                          : null,
                      onDecrease: index > window.first
                          ? () => choose(trace.points[index - 1])
                          : null,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        key: const ValueKey('load-plots'),
                        onTapUp: (d) => pick(d.localPosition),
                        onHorizontalDragStart: (d) => pick(d.localPosition),
                        onHorizontalDragUpdate: (d) => pick(d.localPosition),
                        child: Column(
                          children: [
                            for (final signal in _Signal.values)
                              _Lane(
                                signal: signal,
                                window: window,
                                selected: selected,
                                peak: peak,
                              ),
                            SpeedStrip(
                              run: widget.run,
                              at: selected.time,
                              start: trace.points[window.first].time,
                              end: trace.points[window.last].time,
                              live: widget.live && atEnd,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 4),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    tr('+ Разряд      − Заряд и рекуперация'),
                    style: palette.smallText,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SagBar extends StatelessWidget {
  const _SagBar({
    required this.peak,
    required this.selected,
    required this.focus,
  });
  final LoadPoint? peak;
  final LoadPoint selected;
  final VoidCallback? focus;

  @override
  Widget build(BuildContext context) {
    final p = peak;
    final focused = p == selected;
    final detail = p == null
        ? 'Нужен замер при токе от −5 до +5 А'
        : '${_number(p.reference!.volts!)} → ${_number(p.volts!)} В   ·   ${_number(p.drawAmps!)} А';
    return Material(
      color: focused ? const Color(0xffffe8d2) : const Color(0xfffff4e9),
      borderRadius: BorderRadius.circular(16),
      child: Row(
        children: [
          Tooltip(
            message: tr(_sagHint),
            triggerMode: TooltipTriggerMode.tap,
            child: const Padding(
              padding: EdgeInsets.fromLTRB(10, 12, 7, 12),
              child: Icon(Icons.info_outline_rounded, color: _sienna, size: 18),
            ),
          ),
          Expanded(
            child: InkWell(
              key: const ValueKey('load-peak'),
              borderRadius: BorderRadius.circular(16),
              onTap: focus,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(1, 7, 6, 7),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              tr(
                                p == null
                                    ? 'Макс. просадка   —'
                                    : 'Макс. просадка   ${_number(p.sag!)} В',
                              ),
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 16,
                                color: _sienna,
                                fontFeatures: _digits,
                              ),
                            ),
                          ),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              tr(detail),
                              style: const TextStyle(
                                fontWeight: FontWeight.w500,
                                fontSize: 13,
                                color: Color(0xff89502c),
                                fontFeatures: _digits,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (p != null)
                      const Icon(
                        Icons.my_location_rounded,
                        size: 19,
                        color: _sienna,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Lane extends StatelessWidget {
  const _Lane({
    required this.signal,
    required this.window,
    required this.selected,
    required this.peak,
  });
  final _Signal signal;
  final _Window window;
  final LoadPoint selected;
  final LoadPoint? peak;

  @override
  Widget build(BuildContext context) {
    final value = signal.read(selected);
    final sag = selected.sag;
    final detailed = signal == _Signal.voltage && sag != null;
    return Column(
      children: [
        Row(
          children: [
            Icon(signal.icon, size: 19, color: signal.color),
            const SizedBox(width: 4),
            Expanded(
              flex: 5,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  tr(signal.title),
                  style: const TextStyle(
                    color: palette.ink,
                    fontWeight: FontWeight.w600,
                    fontSize: 16,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 3),
            if (detailed)
              Expanded(
                flex: 3,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    tr('↓ ${_number(sag)} В'),
                    style: const TextStyle(
                      color: _sienna,
                      fontSize: 13,
                      fontFeatures: _digits,
                    ),
                  ),
                ),
              ),
            const SizedBox(width: 6),
            Expanded(
              flex: 5,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(
                  tr(value == null ? '—' : '${_number(value)} ${signal.unit}'),
                  key: ValueKey('load-${signal.name}'),
                  style: TextStyle(
                    color: signal.ink,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.55,
                    fontFeatures: _digits,
                  ),
                ),
              ),
            ),
          ],
        ),
        RepaintBoundary(
          child: SizedBox(
            width: double.infinity,
            height:
                (MediaQuery.sizeOf(context).height * .094).clamp(62, 90) +
                (signal == _Signal.power ? 18 : 4),
            child: CustomPaint(painter: _Plot(signal, window, selected, peak)),
          ),
        ),
      ],
    );
  }
}

class _Plot extends CustomPainter {
  _Plot(this.signal, this.window, this.selected, this.peak);
  final _Signal signal;
  final _Window window;
  final LoadPoint selected;
  final LoadPoint? peak;

  void label(
    Canvas canvas,
    String text,
    double x,
    double y, [
    double align = 1,
  ]) {
    final tp = TextPainter(
      text: TextSpan(
        text: tr(text),
        style: const TextStyle(
          fontSize: 10,
          fontFeatures: _digits,
          color: palette.muted,
          fontWeight: FontWeight.w500,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(x - tp.width * align, y - tp.height / 2));
    tp.dispose();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final bottom = signal == _Signal.power;
    final rect = Rect.fromLTRB(
      _left,
      8,
      size.width - _right,
      size.height - (bottom ? 24 : 12),
    );
    final points = window.points;
    double x(LoadPoint p) => rect.left + rect.width * window.fraction(p);
    var low = double.infinity, high = double.negativeInfinity;
    for (var i = window.first; i <= window.last; i++) {
      final v = signal.read(points[i]);
      if (v == null) continue;
      low = math.min(low, v);
      high = math.max(high, v);
    }
    final horizontal = Paint()
      ..color = const Color(0xffe6e8ed)
      ..strokeWidth = .7;
    for (var i = 0; i <= 4; i++) {
      final at = rect.left + rect.width * i / 4;
      canvas.drawLine(
        Offset(at, rect.top),
        Offset(at, rect.bottom),
        horizontal,
      );
    }
    if (bottom) {
      final t0 = points[window.first].time;
      final span = Duration(microseconds: window.span);
      final short = span < const Duration(seconds: 2);
      for (final f
          in window.span == 0
              ? const [.5]
              : short
              ? const [0.0, 1.0]
              : const [0.0, .5, 1.0]) {
        label(
          canvas,
          _clock(t0.add(span * f), ms: short),
          rect.left + rect.width * f,
          rect.bottom + 13,
          f,
        );
      }
    }
    final cursor = x(selected);
    void guide() {
      canvas.drawRect(
        Rect.fromLTRB(cursor - 5, rect.top - 4, cursor + 5, rect.bottom + 4),
        Paint()..color = const Color(0x10f76108),
      );
      canvas.drawLine(
        Offset(cursor, rect.top - 4),
        Offset(cursor, rect.bottom + 4),
        Paint()
          ..color = const Color(0x99945c35)
          ..strokeWidth = 1,
      );
    }

    if (!low.isFinite) {
      guide();
      label(canvas, 'Нет замеров', rect.center.dx, rect.center.dy, .5);
      return;
    }
    final voltage = signal == _Signal.voltage;
    if (!voltage) {
      low = math.min(0, low);
      high = math.max(0, high);
    }
    // Use round axis bounds and keep zero visible on signed channels.
    final extent = high - low;
    final step = extent > 80
        ? 10.0
        : extent > 20
        ? 5.0
        : extent > 3
        ? 1.0
        : .5;
    low = (low / step).floorToDouble() * step;
    high = (high / step).ceilToDouble() * step;
    if (high == low) {
      high += step;
      low -= step;
    }
    double y(double value) =>
        rect.bottom - rect.height * (value - low) / (high - low);
    final zero = !voltage && low < 0 && high > 0;
    for (final v in [high, zero ? 0.0 : (high + low) / 2, low]) {
      final center = v == 0 && zero;
      final at = y(v);
      canvas.drawLine(
        Offset(rect.left, at),
        Offset(rect.right, at),
        center
            ? (Paint()
                ..color = const Color(0xffacb9cc)
                ..strokeWidth = 1)
            : horizontal,
      );
      if (center && math.min(at - rect.top, rect.bottom - at) < 11) continue;
      label(
        canvas,
        _number(
          v,
          v % 1 == 0
              ? 0
              : v * 10 % 1 == 0
              ? 1
              : 2,
        ),
        rect.left - 5,
        at,
      );
    }

    final color = signal.color;
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.15;
    final baseline = voltage ? rect.bottom : y(0);
    final fill = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          color.withValues(alpha: !voltage && high == 0 ? .02 : .23),
          if (zero) color.withValues(alpha: .03),
          color.withValues(alpha: !voltage && low < 0 ? .19 : .015),
        ],
        stops: zero ? [0, (baseline - rect.top) / rect.height, 1] : null,
      ).createShader(rect);
    // Keep each pixel column's earliest, lowest, highest and latest
    // samples, in time order. Narrow load peaks survive the full-trip view.
    final segment = <Offset>[];
    final gaps = ChartGaps();
    Offset? previousEnd;
    void flush() {
      if (segment.isEmpty) return;
      if (previousEnd case final end?) gaps.add(end, segment.first);
      previousEnd = segment.last;
      if (segment.length == 1) {
        canvas.drawCircle(segment.first, 2.35, Paint()..color = color);
      } else {
        final path = Path()..addPolygon(segment, false);
        canvas.drawPath(path, line);
        path
          ..lineTo(segment.last.dx, baseline)
          ..lineTo(segment.first.dx, baseline)
          ..close();
        canvas.drawPath(path, fill);
      }
      segment.clear();
    }

    int begin = -1, min = -1, max = -1, last = -1;
    var column = -1;
    void bucket() {
      if (begin < 0) return;
      void put(int i) {
        final p = points[i];
        segment.add(Offset(x(p), y(signal.read(p)!)));
      }

      put(begin);
      final a = math.min(min, max), b = math.max(min, max);
      if (a > begin && a < last) put(a);
      if (b > a && b < last) put(b);
      if (last > begin) put(last);
      begin = -1;
    }

    for (var i = window.first; i <= window.last; i++) {
      final p = points[i];
      final value = signal.read(p);
      if (value == null || i > window.first && !p.joins(points[i - 1])) {
        bucket();
        flush();
        if (value == null) continue;
      }
      final pixel = x(p).floor();
      if (begin < 0 || column != pixel) {
        bucket();
        column = pixel;
        begin = min = max = i;
      } else {
        if (value < signal.read(points[min])!) min = i;
        if (value > signal.read(points[max])!) max = i;
      }
      last = i;
    }
    bucket();
    flush();
    gaps.paint(canvas, line);

    final maxSag = peak;
    if (maxSag != null &&
        !maxSag.time.isBefore(points[window.first].time) &&
        !maxSag.time.isAfter(points[window.last].time)) {
      final px = x(maxSag);
      final py = y(signal.read(maxSag)!);
      final accent = Paint()
        ..color = palette.orange
        ..strokeWidth = 1.25;
      if (voltage &&
          !maxSag.reference!.time.isBefore(points[window.first].time)) {
        final base = maxSag.reference!;
        final height = y(base.volts!);
        for (var dx = math.max(rect.left, x(base)); dx < px; dx += 5) {
          canvas.drawLine(
            Offset(dx, height),
            Offset(math.min(dx + 2.5, px), height),
            accent,
          );
        }
        canvas.drawLine(Offset(px, height), Offset(px, py), accent);
      }
      if (maxSag != selected) {
        canvas.drawCircle(Offset(px, py), 4, Paint()..color = Colors.white);
        canvas.drawCircle(Offset(px, py), 2.8, accent);
      }
    }
    guide();
    final value = signal.read(selected);
    if (value != null) {
      final dot = Offset(cursor, y(value));
      canvas.drawCircle(
        dot,
        7.5,
        Paint()..color = color.withValues(alpha: .18),
      );
      canvas.drawCircle(dot, 5.1, Paint()..color = Colors.white);
      canvas.drawCircle(dot, 3.65, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_Plot oldDelegate) =>
      oldDelegate.window != window ||
      oldDelegate.selected != selected ||
      oldDelegate.peak != peak ||
      oldDelegate.signal != signal;
}
