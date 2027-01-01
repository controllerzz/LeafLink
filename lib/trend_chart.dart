import 'dart:math' as math;
import 'dart:ui' show PointMode;

import 'package:flutter/material.dart';

import 'theme.dart';
import 'i18n.dart';

const _height = 200.0;

/// One point per observation, sorted by timestamp or odometer.
/// Distances are proportional to the actual differences on the X axis.
class TrendChart extends StatelessWidget {
  const TrendChart({
    super.key,
    required this.points,
    required this.selected,
    required this.onSelect,
    required this.formatY,
    required this.formatX,
    required this.accent,
    required this.connect,
    this.reference,
    this.semanticsLabel = 'Динамика',
  });

  final List<({int x, num value})> points;
  final int selected;
  final ValueChanged<int> onSelect;
  final String Function(num) formatY;
  final String Function(int) formatX;
  final Color accent;
  final bool connect;
  final ({double value, Color color})? reference;
  final String semanticsLabel;

  @override
  Widget build(BuildContext context) {
    if (points.isEmpty) return const SizedBox(height: _height);
    final first = points.first.x;
    final span = points.last.x - first;
    num low = points.first.value, high = low;
    for (final p in points) {
      low = math.min(low, p.value);
      high = math.max(high, p.value);
    }
    final minLabel = formatY(low), maxLabel = formatY(high);
    final midLabel = formatY((low + high) / 2);
    final begin = formatX(first), end = formatX(points.last.x);
    String describe(int i) =>
        '${formatX(points[i].x)}, ${formatY(points[i].value)}';

    return Semantics(
      excludeSemantics: true,
      label: tr(semanticsLabel),
      value: tr(describe(selected)),
      decreasedValue: selected > 0 ? describe(selected - 1) : null,
      increasedValue: selected + 1 < points.length
          ? describe(selected + 1)
          : null,
      onDecrease: selected > 0 ? () => onSelect(selected - 1) : null,
      onIncrease: selected + 1 < points.length
          ? () => onSelect(selected + 1)
          : null,
      child: LayoutBuilder(
        builder: (context, box) {
          final digits = math.max(minLabel.length, maxLabel.length);
          final axis = math.min(
            box.maxWidth * .25,
            math.max(28.0, digits * 7.5),
          );
          final rect = Rect.fromLTRB(
            axis + 12,
            14,
            box.maxWidth - 11,
            _height - 39,
          );
          double y(num value) => high == low
              ? rect.center.dy
              : rect.top + rect.height * ((high - value) / (high - low));
          final dots = [
            for (final point in points)
              Offset(
                span == 0
                    ? rect.center.dx
                    : rect.left + rect.width * ((point.x - first) / span),
                y(point.value),
              ),
          ];

          // Several sessions can share the same mileage. Only use height
          // to distinguish points at the closest horizontal position.
          void pick(Offset at) {
            var best = 0;
            var dx = double.infinity, dy = double.infinity;
            for (var i = 0; i < dots.length; i++) {
              final x = (dots[i].dx - at.dx).abs();
              if (x > dx) break;
              final y = (dots[i].dy - at.dy).abs();
              if (x < dx || y <= dy) {
                best = i;
                dx = x;
                dy = y;
              }
            }
            if (best != selected) onSelect(best);
          }

          Widget tick(String label, double y) => Positioned(
            left: 0,
            top: y - 10,
            height: 20,
            width: axis,
            child: _label(label, Alignment.centerRight),
          );
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => pick(d.localPosition),
            onHorizontalDragStart: (d) => pick(d.localPosition),
            onHorizontalDragUpdate: (d) => pick(d.localPosition),
            child: SizedBox(
              width: box.maxWidth,
              height: _height,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _TrendPainter(
                        rect,
                        dots,
                        selected,
                        accent,
                        connect,
                        reference == null
                            ? null
                            : (y: y(reference!.value), color: reference!.color),
                      ),
                    ),
                  ),
                  if (low == high)
                    tick(minLabel, rect.center.dy)
                  else ...[
                    tick(maxLabel, rect.top),
                    if (midLabel != maxLabel && midLabel != minLabel)
                      tick(midLabel, rect.center.dy),
                    tick(minLabel, rect.bottom),
                  ],
                  Positioned(
                    left: rect.left - 4,
                    right: 7,
                    bottom: 0,
                    height: 22,
                    child: begin == end
                        ? _label(begin, Alignment.center)
                        : Row(
                            children: [
                              Expanded(
                                child: _label(begin, Alignment.centerLeft),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _label(end, Alignment.centerRight),
                              ),
                            ],
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _label(String text, Alignment alignment) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: alignment,
    child: Text(
      tr(text),
      style: smallText.copyWith(
        fontSize: 12,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    ),
  );
}

class _TrendPainter extends CustomPainter {
  const _TrendPainter(
    this.rect,
    this.dots,
    this.selected,
    this.accent,
    this.connect,
    this.reference,
  );
  final Rect rect;
  final List<Offset> dots;
  final int selected;
  final Color accent;
  final bool connect;
  final ({double y, Color color})? reference;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = rule.withValues(alpha: .75)
      ..strokeWidth = .8;
    for (final y in [rect.top, rect.center.dy, rect.bottom]) {
      canvas.drawLine(Offset(rect.left, y), Offset(rect.right, y), grid);
    }

    if (connect && dots.length > 1) {
      final line = Path(), area = Path();
      final floor = rect.bottom + 5;
      for (final (i, p) in dots.indexed) {
        if (i == 0 || p.dx == dots[i - 1].dx) {
          line.moveTo(p.dx, p.dy);
          area.moveTo(p.dx, floor);
        } else {
          line.lineTo(p.dx, p.dy);
        }
        area.lineTo(p.dx, p.dy);
        if (i == dots.length - 1 || p.dx == dots[i + 1].dx) {
          area
            ..lineTo(p.dx, floor)
            ..close();
        }
      }
      canvas.drawPath(
        area,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              accent.withValues(alpha: .21),
              accent.withValues(alpha: .015),
            ],
          ).createShader(rect),
      );
      canvas.drawPath(
        line,
        Paint()
          ..color = accent
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = 2.2,
      );
    }

    if (reference case final ref?) {
      final dashed = Paint()
        ..color = ref.color
        ..strokeWidth = 1.5;
      for (double x = rect.left; x < rect.right; x += 8) {
        canvas.drawLine(
          Offset(x, ref.y),
          Offset(math.min(x + 4, rect.right), ref.y),
          dashed,
        );
      }
    }
    final at = dots[selected];
    canvas.drawLine(
      Offset(at.dx, rect.top - 5),
      Offset(at.dx, rect.bottom + 6),
      Paint()
        ..color = accent.withValues(alpha: .48)
        ..strokeWidth = 1.4,
    );
    final pen = Paint()..strokeCap = StrokeCap.round;
    if (dots.length < rect.width / 8) {
      canvas.drawPoints(
        PointMode.points,
        dots,
        pen
          ..color = Colors.white
          ..strokeWidth = 9,
      );
    }
    canvas.drawPoints(
      PointMode.points,
      dots,
      pen
        ..color = accent
        ..strokeWidth = dots.length > rect.width / 3 ? 3 : 6,
    );
    canvas.drawCircle(at, 11, Paint()..color = accent.withValues(alpha: .18));
    canvas.drawCircle(at, 7.5, Paint()..color = Colors.white);
    canvas.drawCircle(at, 5, Paint()..color = accent);
  }

  @override
  bool shouldRepaint(_TrendPainter old) =>
      old.dots != dots ||
      old.rect != rect ||
      old.selected != selected ||
      old.reference != reference ||
      old.accent != accent ||
      old.connect != connect;
}
