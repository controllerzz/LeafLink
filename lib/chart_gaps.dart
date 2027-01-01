import 'dart:ui';

/// Decorative strokes between runs of real samples. Keep them out of the
/// series path so they neither fill the area below nor become selectable.
class ChartGaps {
  Path? _strokes;

  void add(Offset from, Offset to) {
    final delta = to - from;
    final length = delta.distance;
    if (!length.isFinite || length == 0) return;
    // Measure along the slope. Fit whole dashes with even margins at both
    // ends, shortening the pattern when a dropout spans only a few pixels.
    final count = (length / 8).round().clamp(2, 512);
    final step = delta / count.toDouble();
    final path = _strokes ??= Path();
    for (var i = 0; i < count; i++) {
      final a = from + step * (i + .25);
      final b = from + step * (i + .75);
      path
        ..moveTo(a.dx, a.dy)
        ..lineTo(b.dx, b.dy);
    }
  }

  void paint(Canvas canvas, Paint line) {
    final path = _strokes;
    if (path == null) return;
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = line.strokeWidth * .8
        ..color = line.color.withValues(alpha: line.color.a * .62)
        ..shader = line.shader,
    );
  }
}
