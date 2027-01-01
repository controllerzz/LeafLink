import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'battery_run.dart';
import 'chart_gaps.dart';
import 'theme.dart';
import 'i18n.dart';

const speedColor = Color(0xff7748bb);

/// The strip shares the x axis and cursor of the chart above it. Points
/// retain their own VCM timestamps, including the first reply after a gap.
class SpeedStrip extends StatelessWidget {
  const SpeedStrip({
    super.key,
    required this.run,
    required this.at,
    this.start,
    this.end,
    this.left = 39,
    this.right = 7,
    this.live = false,
    this.compact = false,
  });
  final BatteryRun run;
  final DateTime? at, start, end;
  final double left, right;
  final bool live, compact;

  @override
  Widget build(BuildContext context) {
    if (run.kind != RunKind.trip || run.complete && run.speedTrace.isEmpty) {
      return const SizedBox.shrink();
    }
    final sample = at;
    final value = sample == null || live && run.pausedForReconnect
        ? null
        : run.speedAt(sample);
    final label = value == null
        ? '—'
        : '${value.toStringAsFixed(1).replaceFirst('.', ',')} км/ч';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.speed_rounded, color: speedColor, size: 19),
              const SizedBox(width: 5),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    tr('Скорость'),
                    style: TextStyle(
                      color: ink,
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    tr(label),
                    key: const ValueKey('trip-speed'),
                    style: const TextStyle(
                      color: speedColor,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (!compact)
            SizedBox(
              height: 65,
              child: CustomPaint(
                painter: _SpeedPaint(
                  run,
                  start ?? run.start,
                  end ?? run.end,
                  sample,
                  left,
                  right,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SpeedPaint extends CustomPainter {
  _SpeedPaint(this.run, this.start, this.end, this.at, this.left, this.right);
  final BatteryRun run;
  final DateTime start, end;
  final DateTime? at;
  final double left, right;

  @override
  void paint(Canvas canvas, Size size) {
    final area = Rect.fromLTRB(left, 10, size.width - right, size.height - 10);
    if (area.width <= 0 || end.isBefore(start)) return;
    final points = run.speedTrace;
    int lower(DateTime t) {
      int a = 0, b = points.length;
      while (a < b) {
        final m = (a + b) ~/ 2;
        if (points[m].time.isBefore(t)) {
          a = m + 1;
        } else {
          b = m;
        }
      }
      return a;
    }

    final first = lower(start),
        stop = lower(end.add(const Duration(microseconds: 1)));
    double peak = 0;
    for (int i = first; i < stop; i++) {
      peak = math.max(peak, points[i].value);
    }
    final high = math.max(10, (peak / 10).ceil() * 10);
    final span = end.difference(start).inMicroseconds;
    double x(DateTime t) => span == 0
        ? area.center.dx
        : area.left + area.width * t.difference(start).inMicroseconds / span;
    double y(double v) => area.bottom - area.height * v / high;
    final grid = Paint()..color = rule.withValues(alpha: .58);
    for (final n in [0, high]) {
      final yy = y(n.toDouble());
      canvas.drawLine(Offset(left, yy), Offset(area.right, yy), grid);
      final text = TextPainter(
        text: TextSpan(
          text: tr('$n'),
          style: const TextStyle(color: muted, fontSize: 11),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      text.paint(canvas, Offset(left - text.width - 5, yy - text.height / 2));
      text.dispose();
    }
    final stroke = Paint()
      ..strokeWidth = 2.1
      ..color = speedColor
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    final path = Path();
    final gaps = ChartGaps();
    for (var i = first; i < stop; i++) {
      final p = points[i], xx = x(p.time), yy = y(p.value);
      if (i == first || run.speedGap(points[i - 1].time, p.time)) {
        if (i > first) {
          final prev = points[i - 1];
          gaps.add(Offset(x(prev.time), y(prev.value)), Offset(xx, yy));
        }
        path.moveTo(xx, yy);
        canvas.drawCircle(Offset(xx, yy), 1.6, Paint()..color = speedColor);
      } else {
        path.lineTo(xx, yy);
      }
    }
    gaps.paint(canvas, stroke);
    canvas.drawPath(path, stroke);
    if (at case final t?) {
      if (t.isBefore(start) || t.isAfter(end)) return;
      final xx = x(t);
      canvas.drawLine(
        Offset(xx, area.top - 3),
        Offset(xx, area.bottom + 3),
        Paint()..color = speedColor.withValues(alpha: .45),
      );
    }
  }

  @override
  bool shouldRepaint(_SpeedPaint oldDelegate) => true;
}
