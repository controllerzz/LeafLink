part of 'trip_panel.dart';

const _loadColor = Color(0xff2671b2);

enum _Selection { latest, sample, minimum, maximum }

/// Both series are drawn against one time coordinate. The cursor always
/// points at an actual sample, including samples with a missing field.
class _IsolationPlot extends StatefulWidget {
  const _IsolationPlot({super.key, required this.run, required this.live});
  final BatteryRun run;
  final bool live;

  @override
  State<_IsolationPlot> createState() => _IsolationPlotState();
}

class _IsolationPlotState extends State<_IsolationPlot> {
  _Selection _mode = _Selection.latest;
  int _index = 0;
  BatteryRun get run => widget.run;
  List<IsolationPoint> get points => run.isolationTrace;
  IsolationPoint get focus => switch (_mode) {
    _Selection.minimum => run.minIsolation!,
    _Selection.maximum => run.maxIsolation!,
    _Selection.sample => points[_index],
    _Selection.latest => points.last,
  };

  void _seek(double x, double width) {
    final t = _TimeAxis(run.start, points.last.time, width).fraction(x);
    final target = t * points.last.time.difference(run.start).inMicroseconds;
    int offset(int i) => points[i].time.difference(run.start).inMicroseconds;
    int lo = 0, hi = points.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (offset(mid) < target) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    if (lo > 0 && target - offset(lo - 1) < offset(lo) - target) lo--;
    if (_mode == _Selection.sample && _index == lo) return;
    setState(() {
      _index = lo;
      _mode = _Selection.sample;
    });
  }

  String _stamp(IsolationPoint point) {
    final duration = point.time.difference(run.start);
    final tenth = duration.inMilliseconds ~/ 100 % 10;
    return '${_elapsed(duration.inSeconds)}${tenth == 0 ? "" : ",$tenth"}';
  }

  @override
  Widget build(BuildContext context) {
    final now = _mode == _Selection.latest;
    final point = points.isEmpty ? null : focus;
    final r = point?.mohm;
    final p = point?.kw;
    final time = point == null ? '—' : _stamp(point);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: _reading(
                'Сопротивление',
                r == null ? 'Нет замера' : _value(r, 'МОм', 3),
                isolationInk(r),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: _reading(
                p == null || p == 0
                    ? 'Мощность'
                    : p < 0
                    ? 'В батарею'
                    : 'Разряд',
                _value(p == 0 ? 0 : p, 'кВт', 1),
                _loadColor,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        IsolationScale(
          r,
          source: run.isolationSource,
          raw: now ? run.values['isolation'] : null,
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            const Icon(Icons.schedule_rounded, size: 17, color: muted),
            const SizedBox(width: 5),
            Expanded(
              child: FittedBox(
                alignment: Alignment.centerLeft,
                fit: BoxFit.scaleDown,
                child: Text(tr(time), style: _digits.copyWith(fontSize: 16)),
              ),
            ),
            Expanded(
              flex: 2,
              child: Align(
                alignment: Alignment.centerRight,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: now
                      ? SizedBox(
                          height: 44,
                          child: Center(
                            child: Text(
                              tr(widget.live ? 'Сейчас' : 'Конец поездки'),
                              style: smallText,
                            ),
                          ),
                        )
                      : TextButton.icon(
                          key: const ValueKey('isolation-reset'),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(0, 44),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            foregroundColor: _accent,
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                          ),
                          onPressed: () =>
                              setState(() => _mode = _Selection.latest),
                          icon: const Icon(Icons.last_page_rounded, size: 20),
                          label: Text(tr(widget.live ? 'Сейчас' : 'К концу')),
                        ),
                ),
              ),
            ),
          ],
        ),
        if (run.minIsolation == null || point == null)
          SizedBox(
            height: widget.live ? 236 : 76,
            child: Center(
              child: Text(tr('Нет замеров изоляции'), style: smallText),
            ),
          )
        else
          LayoutBuilder(
            builder: (context, area) {
              void seek(Offset offset) => _seek(offset.dx, area.maxWidth);
              return Semantics(
                label: tr(
                  'Сопротивление изоляции ${run.isolationSource.label} в МОм и мощность батареи в кВт',
                ),
                value: tr(
                  '$time, ${_value(r, "МОм", 3)}, ${_value(p, "кВт", 1)}',
                ),
                child: GestureDetector(
                  key: const ValueKey('isolation-chart'),
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (d) => seek(d.localPosition),
                  onHorizontalDragStart: (d) => seek(d.localPosition),
                  onHorizontalDragUpdate: (d) => seek(d.localPosition),
                  child: RepaintBoundary(
                    child: CustomPaint(
                      size: Size(area.maxWidth, 236),
                      painter: _IsolationPainter(run, point),
                    ),
                  ),
                ),
              );
            },
          ),
        SpeedStrip(
          run: run,
          at: point?.time,
          end: points.lastOrNull?.time,
          left: 44,
          right: 8,
          live: widget.live && now,
        ),
        if (widget.live || run.minIsolation != null) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: _extreme(_Selection.minimum, run.minIsolation)),
              const SizedBox(width: 10),
              Expanded(child: _extreme(_Selection.maximum, run.maxIsolation)),
            ],
          ),
        ],
      ],
    );
  }

  Widget _reading(String label, String value, Color color) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _fit(label, smallText),
      _fit(value, _digits.copyWith(fontSize: 28, color: color)),
    ],
  );

  Widget _extreme(_Selection mode, IsolationPoint? point) {
    final active = _mode == mode;
    final minimum = mode == _Selection.minimum;
    final color = isolationInk(point?.mohm);
    final load = _value(point?.kw == 0 ? 0 : point?.kw, 'кВт', 1);
    return Semantics(
      selected: active,
      button: true,
      child: Material(
        color: color.withValues(alpha: active ? .12 : .055),
        shape: RoundedRectangleBorder(
          side: BorderSide(color: active ? color : Colors.transparent),
          borderRadius: BorderRadius.circular(16),
        ),
        child: InkWell(
          key: ValueKey(minimum ? 'isolation-min' : 'isolation-max'),
          borderRadius: BorderRadius.circular(16),
          onTap: point == null
              ? null
              : () => setState(() => _mode = active ? _Selection.latest : mode),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      minimum
                          ? Icons.south_east_rounded
                          : Icons.north_east_rounded,
                      size: 16,
                      color: color,
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          tr(minimum ? 'Минимум' : 'Максимум'),
                          style: smallText.copyWith(
                            color: ink,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                _fit(
                  _value(point?.mohm, 'МОм', 3),
                  _digits.copyWith(color: color, fontSize: 21),
                ),
                const SizedBox(height: 2),
                _fit(
                  point == null ? '—' : '${_stamp(point)}   $load',
                  smallText.copyWith(fontSize: 13),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TimeAxis {
  _TimeAxis(this.start, DateTime last, double width)
    : span = last.difference(start).inMicroseconds,
      right = width - 8;
  final DateTime start;
  final int span;
  final double right;
  final double left = 44;

  double fraction(double x) =>
      ((x - left) / (right - left)).clamp(0, 1).toDouble();
  double x(DateTime t) =>
      left +
      (span <= 0 ? 0 : t.difference(start).inMicroseconds / span) *
          (right - left);
}

class _IsolationPainter extends CustomPainter {
  _IsolationPainter(this.run, this.selection);
  final BatteryRun run;
  final IsolationPoint selection;

  @override
  void paint(Canvas canvas, Size size) {
    final samples = run.isolationTrace;
    if (samples.isEmpty || run.minIsolation == null || size.width < 105) return;
    final axis = _TimeAxis(run.start, samples.last.time, size.width);
    final upper = Rect.fromLTRB(axis.left, 13, axis.right, 111);
    final lower = Rect.fromLTRB(axis.left, 141, axis.right, size.height - 25);

    // Data-relative bounds also keep a constant reading visible. Include
    // zero in the power chart to distinguish discharge from regeneration.
    final minR = run.minIsolation!.mohm!, maxR = run.maxIsolation!.mohm!;
    final rPad = math.max(.005, (maxR - minR) * .09);
    final floor = math.max(0.0, minR - rPad);
    final ceiling = math.min(10.0, maxR + rPad);
    double ry(double r) =>
        upper.bottom - (r - floor) / (ceiling - floor) * upper.height;
    final draw = run.values['peakDrawKw']?.toDouble() ?? 0;
    final regen =
        (run.values['peakInputKw'] ?? run.values['peakRegenKw'])?.toDouble() ??
        0;
    final top = math.max(0.0, draw).ceilToDouble();
    final bottom = -math.max(0.0, regen).ceilToDouble();
    final kwTop = top == bottom ? 1.0 : top;
    double py(double p) =>
        lower.bottom - (p - bottom) / (kwTop - bottom) * lower.height;
    final grid = Paint()..color = const Color(0xffe6e3df);
    void text(
      String s,
      double x,
      double y, {
      double align = 1,
      Color color = muted,
    }) {
      final label = TextPainter(
        textDirection: TextDirection.ltr,
        text: TextSpan(
          text: tr(s),
          style: _digits.copyWith(
            color: color,
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
          ),
        ),
      )..layout();
      label.paint(
        canvas,
        Offset(x - align * label.width, y - label.height / 2),
      );
      label.dispose();
    }

    void tick(Rect rect, double y, String caption) {
      canvas.drawLine(Offset(rect.left, y), Offset(rect.right, y), grid);
      text(caption, rect.left - 6, y);
    }

    final rDigits = ceiling - floor < .15 ? 3 : 2;
    final mid = (floor + ceiling) / 2;
    for (final r in [ceiling, mid, floor]) {
      tick(upper, ry(r), r.toStringAsFixed(rDigits).replaceFirst('.', ','));
    }
    text('МОм', axis.left, upper.top - 1, align: 0, color: ink);
    tick(lower, lower.top, kwTop.toStringAsFixed(0));
    tick(lower, lower.bottom, bottom == 0 ? '0' : bottom.toStringAsFixed(0));
    if (py(0) - lower.top > 15 && lower.bottom - py(0) > 15) {
      tick(lower, py(0), '0');
    }
    canvas.drawLine(
      Offset(lower.left, py(0)),
      Offset(lower.right, py(0)),
      Paint()..color = const Color(0xffb5c3cc),
    );
    text('кВт', axis.left, lower.top - 1, align: 0, color: _loadColor);
    final seconds = axis.span / 1e6;
    final row = size.height - 8;
    text('00:00', axis.left, row, align: 0);
    if (seconds > 4 && lower.width >= (seconds >= 3600 ? 196 : 150)) {
      text(_elapsed(seconds / 2), lower.center.dx, row, align: .5);
    }
    if (seconds >= 1) text(_elapsed(seconds), axis.right, row);

    // Keep isolation and power gaps independent. A missing insulation
    // measurement can coincide with a valid power sample.
    final stroke = Paint()
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.25;
    final rLines = Path();
    final pLines = Path();
    final pArea = Path();
    final rGaps = ChartGaps(), pGaps = ChartGaps();
    final dots = <({Offset center, Color color})>[];
    void series({required bool resistance}) {
      final path = resistance ? rLines : pLines;
      final gaps = resistance ? rGaps : pGaps;
      Offset? last;
      Offset? previousEnd;
      int count = 0;
      Color singleColor = _loadColor;
      DateTime? lastTime;
      void finish() {
        if (last == null) return;
        if (count == 1) dots.add((center: last!, color: singleColor));
        if (!resistance) {
          pArea.lineTo(last!.dx, py(0));
          pArea.close();
        }
        previousEnd = last;
        count = 0;
        last = null;
      }

      for (final sample in samples) {
        final v = resistance ? sample.mohm : sample.kw;
        if (v == null ||
            (lastTime != null &&
                (sample.time.difference(lastTime) >
                        const Duration(seconds: 8) ||
                    run.hasPauseBetween(lastTime, sample.time)))) {
          finish();
        }
        if (v == null) continue;
        final x = axis.x(sample.time), y = resistance ? ry(v) : py(v);
        if (last == null) {
          if (previousEnd case final end?) gaps.add(end, Offset(x, y));
          path.moveTo(x, y);
          if (!resistance) pArea.moveTo(x, py(0));
          singleColor = resistance ? isolationInk(v) : _loadColor;
        } else {
          path.lineTo(x, y);
        }
        if (!resistance) pArea.lineTo(x, y);
        count++;
        last = Offset(x, y);
        lastTime = sample.time;
      }
      finish();
    }

    series(resistance: true);
    series(resistance: false);
    final first = (ry(IsolationZone.greenStart) - upper.top) / upper.height;
    final second = (ry(IsolationZone.redLimit) - upper.top) / upper.height;
    final green = IsolationZone.high.ink;
    const gold = Color(0xffca8a04);
    final red = IsolationZone.low.ink;
    final a = first.clamp(0.0, 1.0), b = second.clamp(0.0, 1.0);
    if (IsolationZone.of(minR) == IsolationZone.of(maxR)) {
      stroke.color = switch (IsolationZone.of(minR)) {
        IsolationZone.middle => gold,
        _ => isolationInk(minR),
      };
    } else {
      stroke.shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: [0, a, a, b, b, 1],
        colors: [green, green, gold, gold, red, red],
      ).createShader(upper);
    }
    rGaps.paint(canvas, stroke);
    canvas.drawPath(rLines, stroke);
    stroke
      ..shader = null
      ..color = _loadColor
      ..strokeWidth = 1.7;
    canvas.drawPath(pArea, Paint()..color = _loadColor.withValues(alpha: .12));
    pGaps.paint(canvas, stroke);
    canvas.drawPath(pLines, stroke);
    for (final dot in dots) {
      canvas.drawCircle(dot.center, 2.4, Paint()..color = dot.color);
    }
    final cursor = axis.x(selection.time);
    final guide = Paint()..color = const Color(0x70000000);
    for (double y = upper.top; y < lower.bottom; y += 6) {
      canvas.drawLine(Offset(cursor, y), Offset(cursor, y + 3), guide);
    }
    void marker(double y, Color color) {
      final center = Offset(cursor, y);
      canvas.drawCircle(
        center,
        8,
        Paint()..color = color.withValues(alpha: .15),
      );
      canvas.drawCircle(center, 5.5, Paint()..color = Colors.white);
      canvas.drawCircle(center, 4, Paint()..color = color);
    }

    if (selection.mohm case final r?) marker(ry(r), isolationInk(r));
    if (selection.kw case final p?) marker(py(p), _loadColor);
  }

  @override
  bool shouldRepaint(_IsolationPainter oldDelegate) => true;
}
