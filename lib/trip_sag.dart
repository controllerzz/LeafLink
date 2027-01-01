import 'dart:math' as math;
import 'dart:ui' show PointMode;

import 'package:flutter/material.dart';

import 'battery_run.dart';
import 'chart_gaps.dart';
import 'trip_speed.dart';
import 'glass.dart';
import 'load_trace.dart';
import 'trip_resistance.dart';
import 'theme.dart';
import 'i18n.dart';

const _amber = Color(0xffbb4600);
const _teal = Color(0xff007e75);
const _blue = Color(0xff2063c2);
const _digits = TextStyle(
  color: ink,
  fontWeight: FontWeight.w700,
  fontFeatures: [FontFeature.tabularFigures()],
);
const _height = 154.0;
const _help =
    'Для базы берём последний замер при токе от −5 до +5 А за 30 секунд. '
    'Просадку считаем при разряде свыше 5 А. Плюс означает разряд, минус означает заряд.';

String _value(num? n, String unit, {int decimals = 2, bool sign = false}) {
  if (n == null || !n.isFinite) return '—';
  final value = n
      .toStringAsFixed(decimals)
      .replaceFirst('.', ',')
      .replaceFirst('-', '−');
  return '${sign && n > 0 ? '+' : ''}$value $unit';
}

String _time(Duration elapsed) {
  String two(int n) => n.toString().padLeft(2, '0');
  final ms = elapsed.inMilliseconds % 1000;
  final fraction = ms == 0 ? '' : ',${ms.toString().padLeft(3, '0')}';
  return [
    if (elapsed.inHours != 0) two(elapsed.inHours),
    two(elapsed.inMinutes % 60),
    '${two(elapsed.inSeconds % 60)}$fraction',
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
    child: Text(tr(text), style: style, key: key),
  ),
);

/// Both views select a single pack reply. No interpolation between points,
/// no connecting lines between different loads in the scatter plot.
class TripSag extends StatefulWidget {
  const TripSag({super.key, required this.run, required this.live});
  final BatteryRun run;
  final bool live;

  @override
  State<TripSag> createState() => _TripSagState();
}

class _TripSagState extends State<TripSag> {
  LoadPoint? _picked;
  bool? _timeline;
  bool _resistance = false;
  _Plot? _plot;
  BatteryRun get run => widget.run;
  bool get live => widget.live && !run.complete;

  @override
  void didUpdateWidget(TripSag oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.run, run)) {
      _picked = null;
      _timeline = null;
      _resistance = false;
      _plot = null;
    }
  }

  LoadPoint? get _latest {
    final last = run.loadTrace.points.lastOrNull;
    if (last == null || (last.volts == null && last.amps == null)) return null;
    if (run.pausedForReconnect) return null;
    if (!live) return last;
    // A disconnect at the time of the last valid frame may not append a
    // separate gap. The trip explicitly invalidates its live readings.
    if ((last.volts != null && !run.values.containsKey('volts')) ||
        (last.amps != null && !run.values.containsKey('amps')) ||
        (last.sag != null && !run.values.containsKey('sagVolts'))) {
      return null;
    }
    return last;
  }

  void _select(LoadPoint? point) {
    if (point != _picked) setState(() => _picked = point);
  }

  // LoadTrace is append-only. A changed cursor or auxiliary reading should
  // not rescan or repaint the entire trip.
  _Plot _axes(bool timeline, double width) {
    final cache = _plot;
    if (cache != null &&
        cache.timeline == timeline &&
        cache.width == width &&
        cache.last == run.loadTrace.points.last) {
      return cache;
    }
    return _plot = _Plot(run, timeline, width);
  }

  @override
  Widget build(BuildContext context) {
    final peak = run.loadTrace.maximum;
    final latest = _latest;
    final selected = _picked ?? latest;
    final base = selected?.reference;
    final timeline =
        _timeline ??
        (peak == null || (_picked != null && _picked!.sag == null));
    final current = _picked == null;
    final paused = run.pausedForReconnect;
    final stamp = selected == null
        ? '—'
        : _time(selected.time.difference(run.start));
    final status = !current
        ? live && !paused && latest != null
              ? 'Сейчас'
              : 'К концу'
        : paused
        ? 'Пауза'
        : latest == null
        ? 'Нет замера'
        : live
        ? 'Сейчас'
        : 'Конец';
    final power = selected?.kw;
    final active = current && live && latest != null;
    Widget metric(String key, String label, String value, Color color) =>
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _line(label, smallText.copyWith(fontSize: 13), 18),
              _line(
                value,
                _digits.copyWith(fontSize: 21, color: color),
                26,
                key: ValueKey('sag-$key'),
              ),
            ],
          ),
        );

    return Column(
      key: const ValueKey('trip-sag'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassTabs(
          labels: const ['По току', 'По времени', 'Сопротивление'],
          weights: const [24, 33, 43],
          selected: _resistance
              ? 2
              : timeline
              ? 1
              : 0,
          changed: (index) => setState(() {
            _resistance = index == 2;
            if (_resistance) return;
            _timeline = index == 1;
            if (!_timeline! && _picked?.sag == null) _picked = null;
          }),
        ),
        const SizedBox(height: 6),
        if (_resistance)
          TripResistance(run: run, live: live)
        else ...[
          Row(
            children: [
              Expanded(
                child: Tooltip(
                  message: tr(_help),
                  triggerMode: TooltipTriggerMode.tap,
                  showDuration: const Duration(seconds: 6),
                  child: Row(
                    children: [
                      Flexible(
                        child: _line(
                          'Просадка под нагрузкой',
                          section.copyWith(fontSize: 17),
                          40,
                        ),
                      ),
                      const SizedBox(width: 4),
                      const Icon(
                        Icons.info_outline_rounded,
                        size: 16,
                        color: muted,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: 83,
                height: 36,
                child: TextButton(
                  key: const ValueKey('sag-follow'),
                  onPressed: current ? null : () => _select(null),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    foregroundColor: _amber,
                    disabledForegroundColor: active ? _teal : muted,
                    disabledBackgroundColor: active
                        ? const Color(0xffe6f8f2)
                        : const Color(0xfff3f3f3),
                    backgroundColor: const Color(0xffffefe4),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      children: [
                        if (!current)
                          const Icon(Icons.last_page_rounded, size: 16),
                        Text(
                          tr(status),
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              metric('drop', 'Просадка ΔV', _value(selected?.sag, 'В'), _amber),
              const SizedBox(width: 10),
              metric(
                'voltage',
                'Напряжение',
                _value(selected?.volts, 'В'),
                ink,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              metric(
                'current',
                'Ток',
                _value(selected?.drawAmps, 'А', decimals: 1, sign: true),
                _teal,
              ),
              const SizedBox(width: 10),
              metric(
                'power',
                power == null || power == 0
                    ? 'Мощность'
                    : power > 0
                    ? 'Разряд'
                    : 'В батарею',
                _value(power, 'кВт', decimals: 1, sign: true),
                _blue,
              ),
            ],
          ),
          const SizedBox(height: 5),
          Row(
            children: [
              const Icon(Icons.timer_outlined, size: 16, color: muted),
              const SizedBox(width: 4),
              Expanded(
                flex: 4,
                child: _line(
                  stamp,
                  _digits.copyWith(fontSize: 14),
                  26,
                  key: const ValueKey('sag-time'),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                flex: 7,
                child: _line(
                  base == null
                      ? 'База не определена'
                      : 'База ${_value(base.volts, 'В')} в ${_time(base.time.difference(run.start))}',
                  smallText.copyWith(fontSize: 13),
                  26,
                  right: true,
                  key: const ValueKey('sag-base'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Row(
            children: [
              Expanded(
                child: _line(
                  timeline ? 'Напряжение, В' : 'Просадка, В',
                  smallText.copyWith(color: _amber, fontSize: 13),
                  20,
                ),
              ),
              Expanded(
                child: _line(
                  timeline ? 'Ток, А' : 'Ток разряда, А',
                  smallText.copyWith(color: _teal, fontSize: 13),
                  20,
                  right: true,
                ),
              ),
            ],
          ),
          SizedBox(
            height: _height,
            child: !run.hasLoadTrace
                ? Center(
                    child: Text(tr('Нет замеров напряжения'), style: smallText),
                  )
                : !timeline && peak == null
                ? Center(
                    child: Text(tr('Нет замеров просадки'), style: smallText),
                  )
                : LayoutBuilder(
                    builder: (context, area) {
                      final plot = _axes(timeline, area.maxWidth);
                      void pick(Offset offset) {
                        _select(plot.nearest(offset));
                      }

                      return Semantics(
                        label: tr(
                          timeline
                              ? 'Напряжение и ток от начала поездки'
                              : 'Просадка напряжения при разряде',
                        ),
                        value: tr(
                          '$stamp, ${_value(selected?.sag, 'В')}, ${_value(selected?.drawAmps, 'А', decimals: 1)}',
                        ),
                        child: GestureDetector(
                          key: ValueKey(
                            timeline ? 'sag-timeline' : 'sag-chart',
                          ),
                          behavior: HitTestBehavior.opaque,
                          onTapUp: (e) => pick(e.localPosition),
                          onHorizontalDragStart: (e) => pick(e.localPosition),
                          onHorizontalDragUpdate: (e) => pick(e.localPosition),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              RepaintBoundary(
                                child: CustomPaint(painter: _PlotPainter(plot)),
                              ),
                              if (selected != null)
                                CustomPaint(painter: _Cursor(plot, selected)),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          SpeedStrip(
            run: run,
            at: selected?.time,
            end: run.loadTrace.points.lastOrNull?.time,
            left: 40,
            right: 40,
            live: live && current,
          ),
          const SizedBox(height: 6),
          _peak(peak),
        ],
      ],
    );
  }

  Widget _peak(LoadPoint? peak) {
    // Pre-series logs can have a summary without a matching chart sample.
    // Preserve that summary, but never turn it into a selectable point.
    final v = run.values;
    final stored = v['maxSagVolts'];
    final drop =
        peak?.sag ??
        (stored != null && stored.isFinite && stored > 0 ? stored : null);
    final at = v['sagPeakAt'];
    final elapsed =
        peak?.time.difference(run.start) ??
        (drop == null ||
                at == null ||
                !at.isFinite ||
                at < 0 ||
                at > run.end.difference(run.start).inMicroseconds / 1e6
            ? null
            : Duration(microseconds: (at * 1e6).round()));
    final amps = v['sagPeakAmps'];
    final volts = v['sagLowVolts'];
    final reading =
        peak ??
        (elapsed != null &&
                amps != null &&
                amps.isFinite &&
                amps < 0 &&
                volts != null &&
                volts.isFinite &&
                volts > 0
            ? LoadPoint(
                run.start.add(elapsed),
                volts.toDouble(),
                amps.toDouble(),
              )
            : null);
    final highlighted = peak != null && peak == _picked;
    return Material(
      color: const Color(0xfffff2e7),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: highlighted ? orange : Colors.transparent),
      ),
      child: InkWell(
        key: const ValueKey('sag-peak'),
        borderRadius: BorderRadius.circular(16),
        onTap: peak == null ? null : () => _select(highlighted ? null : peak),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    flex: 5,
                    child: _line(
                      'Максимальная просадка',
                      _digits.copyWith(fontSize: 14, color: _amber),
                      21,
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (elapsed != null)
                    Flexible(
                      flex: 2,
                      child: _line(
                        _time(elapsed),
                        _digits.copyWith(fontSize: 13),
                        21,
                        right: true,
                      ),
                    ),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: _line(
                      _value(drop, 'В'),
                      _digits.copyWith(fontSize: 21, color: _amber),
                      28,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    flex: 3,
                    child: _line(
                      reading == null
                          ? drop == null
                                ? 'Нет замера'
                                : 'Из архива'
                          : '${_value(reading.drawAmps, 'А', decimals: 1)}   ${_value(reading.kw, 'кВт', decimals: 1)}',
                      _digits.copyWith(fontSize: 14),
                      28,
                      right: true,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Plot {
  _Plot(BatteryRun run, this.timeline, this.width)
    : start = run.start,
      last = run.loadTrace.points.last,
      points = timeline
          ? List<LoadPoint>.unmodifiable(run.loadTrace.points)
          : [
              for (final p in run.loadTrace.points)
                if (p.sag != null) p,
            ],
      peak = run.loadTrace.maximum,
      rect = Rect.fromLTRB(40, 10, width - (timeline ? 40 : 10), _height - 24) {
    for (final p in points) {
      if (!timeline) {
        maxA = math.max(maxA, p.drawAmps!);
        continue;
      }
      if (p.volts case final v?) {
        minV = math.min(minV, v);
        maxV = math.max(maxV, v);
      }
      if (p.drawAmps case final a?) {
        hasAmps = true;
        minA = math.min(minA, a);
        maxA = math.max(maxA, a);
      }
    }
    if (!timeline) {
      minV = 0;
      maxV = peak!.sag!;
    }
  }

  final List<LoadPoint> points;
  final LoadPoint last;
  final double width;
  final LoadPoint? peak;
  late final dots = points.map(dot).toList(growable: false);
  final DateTime start;
  final bool timeline;
  final Rect rect;
  double minV = double.infinity, maxV = 0, minA = 0, maxA = 0;
  bool hasAmps = false;
  late final int duration = points.last.time.difference(start).inMicroseconds;

  double x(LoadPoint p) =>
      rect.left +
      rect.width *
          (timeline
              ? duration == 0
                    ? .5
                    : p.time.difference(start).inMicroseconds / duration
              : p.drawAmps! / maxA);
  double y(double value, double min, double max) =>
      rect.bottom -
      rect.height * (min == max ? .5 : (value - min) / (max - min));
  Offset dot(LoadPoint p) => Offset(x(p), y(p.sag!, minV, maxV));

  Offset? location(LoadPoint p, bool amps) {
    final value = amps ? p.drawAmps : p.volts;
    if (value == null) return null;
    return Offset(x(p), amps ? y(value, minA, maxA) : y(value, minV, maxV));
  }

  LoadPoint nearest(Offset position) {
    if (timeline) {
      var low = 0, high = points.length - 1;
      while (low < high) {
        final mid = (low + high) ~/ 2;
        if (x(points[mid]) < position.dx) {
          low = mid + 1;
        } else {
          high = mid;
        }
      }
      if (low > 0 &&
          position.dx - x(points[low - 1]) < x(points[low]) - position.dx) {
        low--;
      }
      return points[low];
    }
    var nearest = points.last;
    var best = double.infinity;
    for (var i = dots.length - 1; i >= 0; i--) {
      final dx = dots[i].dx - position.dx;
      final dy = dots[i].dy - position.dy;
      final distance = dx * dx + dy * dy;
      if (distance < best) {
        best = distance;
        nearest = points[i];
      }
    }
    return nearest;
  }
}

class _PlotPainter extends CustomPainter {
  _PlotPainter(this.plot);
  final _Plot plot;

  @override
  void paint(Canvas canvas, Size size) {
    final r = plot.rect;
    final grid = Paint()..color = const Color(0xffe8e5e1);
    void text(
      String label,
      double x,
      double y, {
      double align = .5,
      Color color = muted,
    }) {
      final painter = TextPainter(
        text: TextSpan(
          text: tr(label),
          style: TextStyle(
            fontSize: 11,
            color: color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(
        canvas,
        Offset(
          (x - painter.width * align).clamp(
            0,
            math.max(0, size.width - painter.width),
          ),
          y - painter.height * .5,
        ),
      );
      painter.dispose();
    }

    String tick(double n) => n
        .toStringAsFixed(2)
        .replaceFirst(RegExp(r'\.?0+$'), '')
        .replaceFirst('.', ',');
    void yLabels(double low, double high, bool right) {
      for (final v in [
        if (low != high) low,
        (low + high) / 2,
        if (low != high) high,
      ]) {
        text(
          tick(v),
          right ? r.right + 4 : r.left - 4,
          plot.y(v, low, high),
          align: right ? 0 : 1,
          color: right ? _teal : _amber,
        );
      }
    }

    canvas.drawRect(r, Paint()..color = const Color(0xfffffaf5));
    for (final t in [0.0, .5, 1.0]) {
      final y = r.top + t * r.height;
      final x = r.left + t * r.width;
      canvas.drawLine(Offset(r.left, y), Offset(r.right, y), grid);
      canvas.drawLine(Offset(x, r.top), Offset(x, r.bottom), grid);
      if (plot.timeline) {
        if (plot.duration != 0 || t == .5) {
          text(
            _time(Duration(microseconds: (plot.duration * t).round())),
            x,
            r.bottom + 14,
          );
        }
      } else {
        text(tick(t * plot.maxA), x, r.bottom + 14, color: _teal);
      }
    }
    if (plot.minV.isFinite) yLabels(plot.minV, plot.maxV, false);
    if (plot.hasAmps) yLabels(plot.minA, plot.maxA, true);

    if (!plot.timeline) {
      final dots = Paint()
        ..color = orange.withValues(alpha: .55)
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 5;
      canvas.drawPoints(PointMode.points, plot.dots, dots);
      final peak = plot.dot(plot.peak!);
      canvas.drawCircle(peak, 4, Paint()..color = _amber);
      return;
    }

    void lane(bool amps, Color color) {
      final path = Path();
      final gaps = ChartGaps();
      final paint = Paint()..color = color;
      LoadPoint? previous;
      Offset? lastValid;
      for (final p in plot.points) {
        final at = plot.location(p, amps);
        if (at == null) {
          previous = null;
          continue;
        }
        if (previous != null && p.joins(previous)) {
          path.lineTo(at.dx, at.dy);
        } else {
          if (lastValid != null) gaps.add(lastValid, at);
          canvas.drawCircle(at, 2, paint);
          path.moveTo(at.dx, at.dy);
        }
        lastValid = at;
        previous = p;
      }
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.9
        ..strokeJoin = StrokeJoin.round;
      gaps.paint(canvas, paint);
      canvas.drawPath(path, paint);
    }

    lane(false, _amber);
    lane(true, _teal);
  }

  @override
  bool shouldRepaint(_PlotPainter oldDelegate) => oldDelegate.plot != plot;
}

class _Cursor extends CustomPainter {
  _Cursor(this.plot, this.point);
  final _Plot plot;
  final LoadPoint point;

  @override
  void paint(Canvas canvas, Size size) {
    final r = plot.rect;
    void marker(Offset at, Color color) {
      canvas.drawCircle(at, 9, Paint()..color = color.withValues(alpha: .17));
      canvas.drawCircle(at, 6, Paint()..color = Colors.white);
      canvas.drawCircle(at, 4, Paint()..color = color);
    }

    if (!plot.timeline) {
      if (point.sag == null) return;
      final at = plot.dot(point);
      final guide = Paint()..color = _teal.withValues(alpha: .65);
      canvas.drawLine(Offset(at.dx, r.bottom), at, guide);
      canvas.drawLine(Offset(r.left, at.dy), at, guide);
      marker(at, _teal);
      return;
    }

    final x = plot.x(point);
    canvas.drawLine(
      Offset(x, r.top),
      Offset(x, r.bottom),
      Paint()..color = ink.withValues(alpha: .4),
    );
    if (plot.location(point, false) case final at?) marker(at, _amber);
    if (plot.location(point, true) case final at?) marker(at, _teal);
  }

  @override
  bool shouldRepaint(_Cursor oldDelegate) =>
      oldDelegate.plot != plot || oldDelegate.point != point;
}
