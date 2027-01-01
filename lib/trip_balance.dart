import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'battery_run.dart';
import 'chart_gaps.dart';
import 'trip_speed.dart';
import 'glass.dart';
import 'pack_balance.dart';
import 'pack_layout.dart';
import 'theme.dart';
import 'trip_cells.dart';
import 'vehicle_view.dart' show VehicleFrame, GroupVoltageGrid;
import 'i18n.dart';

const _pack = Color(0xffbf4800);
const _module = Color(0xff1466c3);
const _ink = TextStyle(
  color: ink,
  fontFeatures: [FontFeature.tabularFigures()],
  fontSize: 15,
  fontWeight: FontWeight.w700,
);

String _n(num? value, String unit, [int decimals = 0]) => value == null
    ? '—'
    : '${value.toStringAsFixed(decimals).replaceFirst('.', ',')} $unit';

String _time(DateTime at) {
  final t = at.toLocal();
  String pad(int n) => n.toString().padLeft(2, '0');
  return '${pad(t.hour)}:${pad(t.minute)}:${pad(t.second)}';
}

Widget _text(
  String label, {
  TextStyle style = smallText,
  double height = 21,
  Alignment align = Alignment.centerLeft,
}) => SizedBox(
  height: height,
  child: FittedBox(
    fit: BoxFit.scaleDown,
    alignment: align,
    child: Text(tr(label), style: style),
  ),
);

TripCellPoint? lastTripCells(BatteryRun run, {required bool live}) {
  if (!live) return run.tripCells.points.lastOrNull;
  final point = run.tripCells.latest;
  if (point == null ||
      run.pausedForReconnect ||
      run.end.difference(point.time) > const Duration(seconds: 5)) {
    return null;
  }
  return point;
}

/// UI choices never change the VIN, the stored battery profile or a reading.
class TripSelection {
  int? capacity;
  int? group;
  int? frame;
  bool grid = false;
}

/// Keep an incremental series for the chosen module. Switching modules
/// rebuilds just one column, even on a trip with thousands of frames.
class ModuleSeries {
  List<int> spreads = <int>[];
  int? packPeak, modulePeak;
  PackModule? _module;
  List<TripCellPoint>? _source;
  void update(List<TripCellPoint> points, PackModule? module) {
    if (_source != points ||
        _module != module ||
        points.length < spreads.length) {
      _source = points;
      _module = module;
      spreads = <int>[];
      packPeak = modulePeak = null;
    }
    for (var i = spreads.length; i < points.length; i++) {
      final p = points[i];
      if (packPeak == null || p.spread > points[packPeak!].spread) packPeak = i;
      if (module == null) {
        spreads.add(0);
        continue;
      }
      var min = 5001, max = 0;
      for (var j = module.start - 1; j < module.end; j++) {
        min = math.min(min, p.cells[j]);
        max = math.max(max, p.cells[j]);
      }
      spreads.add(max - min);
      if (modulePeak == null || spreads[i] > spreads[modulePeak!]) {
        modulePeak = i;
      }
    }
  }
}

class TripBalance extends StatefulWidget {
  const TripBalance({
    super.key,
    required this.run,
    required this.live,
    required this.selection,
    this.onLayout,
  });
  final BatteryRun run;
  final bool live;
  final TripSelection selection;
  final ValueChanged<int?>? onLayout;
  @override
  State<TripBalance> createState() => _TripBalanceState();
}

class _TripBalanceState extends State<TripBalance> {
  final series = ModuleSeries();
  TripSelection get cursor => widget.selection;
  BatteryRun get run => widget.run;
  List<TripCellPoint> get points => run.tripCells.points;
  void _pick(int? index) => setState(() => cursor.frame = index);
  void _select(int group) => setState(() => cursor.group = group);

  Widget _metric(
    String name,
    Color color,
    int? current,
    int? peak,
    int? peakIndex,
    String key,
  ) {
    return Material(
      color: color.withValues(alpha: .075),
      borderRadius: BorderRadius.circular(15),
      child: InkWell(
        key: ValueKey(key),
        borderRadius: BorderRadius.circular(15),
        onTap: peakIndex == null ? null : () => _pick(peakIndex),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _text(name, style: _ink.copyWith(color: color, fontSize: 14)),
              _text(
                _n(current, 'мВ'),
                style: _ink.copyWith(fontSize: 24),
                height: 31,
              ),
              Row(
                children: [
                  Expanded(
                    child: _text(
                      'Пик  ${_n(peak, 'мВ')}',
                      style: smallText.copyWith(fontSize: 13),
                    ),
                  ),
                  Icon(Icons.north_east_rounded, size: 14, color: color),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final at = cursor.frame;
    final pinned = at != null && at < points.length;
    final point = pinned ? points[at] : lastTripCells(run, live: widget.live);
    final load = point?.load;
    final layout = PackLayout.forCapacity(cursor.capacity ?? run.estimatedKwh);
    final groups = point?.cells ?? const <int>[];
    final frame = VehicleFrame.fromGroups(groups, point?.time ?? run.end);
    final balance = layout == null ? null : PackBalance(layout, groups);
    final worst = balance?.worst.firstOrNull;
    final first = worst == null
        ? (groups.isEmpty ? 1 : groups.indexOf(frame.min) + 1)
        : frame.lowestGroup(layout!.module(worst));
    // Keep the focus on one physical module as measurements change.
    if (point != null) cursor.group ??= first;
    final selected = cursor.group ?? first;
    final md = layout?.moduleFor(selected);
    series.update(points, md);
    final i = series.packPeak, j = series.modulePeak;
    final spread = md == null ? null : balance?.spread(md.id);
    final capture = point == null
        ? (run.pausedForReconnect ? 'На паузе' : 'Нет замера 96 групп')
        : _time(point.time);
    final layoutLabel = layout == null
        ? 'Выбрать батарею'
        : '${layout.kwh} кВт·ч';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: _text('Разбаланс', style: section, height: 30)),
            Expanded(
              child: PopupMenuButton<int>(
                key: const ValueKey('trip-layout'),
                tooltip: tr('Схема модулей'),
                onSelected: (value) {
                  setState(() {
                    cursor.capacity = value == 0 ? null : value;
                    cursor.grid = false;
                  });
                  widget.onLayout?.call(cursor.capacity);
                },
                initialValue: cursor.capacity ?? 0,
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 0,
                    child: Text(LeafLanguage.isEnglish ? 'Auto' : 'Авто'),
                  ),
                  for (final n in [40, 62])
                    PopupMenuItem(value: n, child: Text(tr('$n кВт·ч'))),
                ],
                child: SizedBox(
                  height: 40,
                  child: FittedBox(
                    alignment: Alignment.centerRight,
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          tr(layoutLabel),
                          style: _ink.copyWith(fontSize: 13, color: _module),
                        ),
                        const Icon(
                          Icons.expand_more_rounded,
                          size: 18,
                          color: _module,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: _metric(
                'Вся батарея',
                _pack,
                point?.spread,
                i == null ? null : points[i].spread,
                i,
                'peak-pack',
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _metric(
                md == null ? 'Модуль' : 'Внутри MD${md.id}',
                _module,
                spread,
                j == null ? null : series.spreads[j],
                j,
                'peak-module',
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(child: _text(capture, style: _ink)),
            Expanded(
              flex: 2,
              child: Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  key: const ValueKey('trip-follow'),
                  onPressed: pinned ? () => _pick(null) : null,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 39),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(tr(widget.live ? 'Сейчас' : 'Последний замер')),
                  ),
                ),
              ),
            ),
          ],
        ),
        _Timeline(
          points: points,
          spreads: md == null ? null : series.spreads,
          peak: i == null ? 0 : points[i].spread,
          selected: point == null ? null : (pinned ? at : points.length - 1),
          pick: _pick,
        ),
        SpeedStrip(
          run: run,
          at: point?.time,
          start: points.firstOrNull?.time,
          end: points.lastOrNull?.time,
          left: 29,
          live: widget.live && !pinned,
        ),
        const SizedBox(height: 10),
        Container(
          decoration: BoxDecoration(
            color: paper,
            borderRadius: BorderRadius.circular(13),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
          child: Row(
            children: [
              for (final (name, value) in [
                ('Нагрузка', _n(load?.drawAmps, 'А', 1)),
                ('Мощность', _n(load?.kw, 'кВт', 1)),
                ('Просадка', _n(load?.sag, 'В', 2)),
              ])
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _text(
                        name,
                        style: smallText.copyWith(fontSize: 12),
                        align: Alignment.center,
                      ),
                      _text(value, style: _ink, align: Alignment.center),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            for (final low in [true, false])
              Expanded(
                child: _text(
                  point == null
                      ? '—'
                      : low
                      ? 'Мин №${groups.indexOf(point.min) + 1}   ${point.min} мВ'
                      : 'Макс №${groups.indexOf(point.max) + 1}   ${point.max} мВ',
                  style: _ink.copyWith(
                    fontSize: 13,
                    color: low ? _module : _pack,
                  ),
                  align: low ? Alignment.centerLeft : Alignment.centerRight,
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (layout != null) ...[
          GlassTabs(
            labels: const ['Модули', 'Все 96'],
            selected: cursor.grid ? 1 : 0,
            changed: (i) => setState(() => cursor.grid = i == 1),
          ),
          const SizedBox(height: 12),
        ] else ...[
          Text(
            tr('Выберите 40 или 62 кВт·ч для разбивки по модулям.'),
            style: smallText,
          ),
          const SizedBox(height: 8),
        ],
        if (layout == null || cursor.grid)
          GroupVoltageGrid(frame, selected, _select, layout, relative: true)
        else
          _modules(layout, balance!, frame, md!, selected),
      ],
    );
  }

  Widget _modules(
    PackLayout layout,
    PackBalance b,
    VehicleFrame f,
    PackModule chosen,
    int selected,
  ) {
    final populated = f.cells.isNotEmpty;
    final peak = b.peak ?? 0;
    Widget tile(int id) {
      final value = b.spread(id);
      final active = chosen.id == id;
      final level = peak == 0 ? 0.0 : (value ?? 0) / peak;
      final color = Color.lerp(
        const Color(0xffeff3f7),
        const Color(0xffffc094),
        level,
      )!;
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: Material(
            color: color,
            shape: RoundedRectangleBorder(
              side: BorderSide(
                width: active ? 2 : 1,
                color: active ? _module : Colors.transparent,
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            child: InkWell(
              key: ValueKey('trip-md-$id'),
              borderRadius: BorderRadius.circular(12),
              onTap: () => _select(f.lowestGroup(layout.module(id))),
              child: Semantics(
                selected: active,
                button: true,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 3,
                    vertical: 5,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _text(
                        'MD$id',
                        style: _ink.copyWith(
                          fontSize: 12,
                          color: active ? _module : muted,
                        ),
                        align: Alignment.center,
                        height: 17,
                      ),
                      _text(
                        _n(value, 'мВ'),
                        style: _ink.copyWith(fontSize: 15),
                        height: 22,
                        align: Alignment.center,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final start = chosen.start;
    final end = chosen.end;
    final values = populated ? f.cells.sublist(start - 1, end) : const <int>[];
    final mean = populated
        ? values.reduce((a, b) => a + b) / values.length
        : null;
    Widget column(
      String value,
      int flex, {
      Color color = ink,
      bool title = false,
      Alignment align = Alignment.centerRight,
    }) => Expanded(
      flex: flex,
      child: _text(
        value,
        style: title
            ? smallText.copyWith(fontSize: 12)
            : _ink.copyWith(color: color, fontSize: 14),
        align: align,
        height: 29,
      ),
    );
    String signed(double? x) => x == null
        ? '—'
        : '${x >= .05 ? '+' : ''}${(x.abs() < .05 ? 0 : x).toStringAsFixed(1).replaceFirst('.', ',').replaceFirst('-', '−')}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _text(worstLabel(b), style: _ink.copyWith(color: _pack, fontSize: 14)),
        const SizedBox(height: 5),
        for (int i = 1; i <= layout.modules.length; i += 4)
          Row(children: [for (int j = i; j < i + 4; j++) tile(j)]),
        const SizedBox(height: 16),
        _text('MD${chosen.id}     №$start–$end', style: section, height: 28),
        _text('Разброс внутри модуля   ${_n(b.spread(chosen.id), 'мВ')}'),
        const SizedBox(height: 6),
        Row(
          children: [
            column('№', 3, title: true, align: Alignment.centerLeft),
            column('мВ', 5, title: true),
            column('Δ к MD, мВ', 7, title: true),
            column('Δ ко всем, мВ', 8, title: true),
          ],
        ),
        for (int n = start; n <= end; n++) ...[
          line,
          Material(
            color: n == selected ? const Color(0xffeaf3ff) : Colors.transparent,
            child: InkWell(
              key: ValueKey('trip-group-$n'),
              onTap: () => _select(n),
              child: Row(
                children: [
                  column('$n', 3, align: Alignment.centerLeft),
                  column(populated ? '${f.cells[n - 1]}' : '—', 5),
                  column(
                    signed(mean == null ? null : f.cells[n - 1] - mean),
                    7,
                  ),
                  column(
                    populated ? signed(f.cells[n - 1] - f.mean) : '—',
                    8,
                    color: !populated || f.cells[n - 1] == f.mean
                        ? ink
                        : f.cells[n - 1] < f.mean
                        ? _module
                        : _pack,
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

String worstLabel(PackBalance b) {
  if (b.peak == null) return 'Нет данных по модулям';
  if (b.worst.isEmpty) return 'Во всех модулях 0 мВ';
  final other = b.worst.length - 1;
  return 'Макс. MD${b.worst.first}${other > 0 ? ' и ещё $other' : ''}     ${b.peak} мВ';
}

class _Timeline extends StatelessWidget {
  const _Timeline({
    required this.points,
    required this.spreads,
    required this.peak,
    required this.selected,
    required this.pick,
  });
  final List<TripCellPoint> points;
  final List<int>? spreads;
  final int peak;
  final int? selected;
  final ValueChanged<int> pick;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 142,
    child: points.isEmpty
        ? Center(child: Text(tr('Пока нет полных замеров'), style: smallText))
        : LayoutBuilder(
            builder: (context, c) {
              final first = points.first.time;
              final span = points.last.time.difference(first).inMicroseconds;
              void seek(double x) {
                final target =
                    span * ((x - 29) / (c.maxWidth - 36)).clamp(0, 1);
                int delta(int i) =>
                    points[i].time.difference(first).inMicroseconds;
                int a = 0, b = points.length - 1;
                while (a < b) {
                  final m = (a + b) ~/ 2;
                  if (delta(m) < target) {
                    a = m + 1;
                  } else {
                    b = m;
                  }
                }
                pick(
                  a > 0 && (delta(a) - target) > (target - delta(a - 1))
                      ? a - 1
                      : a,
                );
              }

              return Semantics(
                label: tr('Разбаланс по времени, в милливольтах'),
                child: GestureDetector(
                  key: const ValueKey('trip-spread-chart'),
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (d) => seek(d.localPosition.dx),
                  onHorizontalDragUpdate: (d) => seek(d.localPosition.dx),
                  child: CustomPaint(
                    size: c.biggest,
                    painter: _TimelinePaint(points, spreads, peak, selected),
                  ),
                ),
              );
            },
          ),
  );
}

class _TimelinePaint extends CustomPainter {
  _TimelinePaint(this.points, this.spreads, int peak, this.selected)
    : count = points.length,
      ceiling = math.max(2, (peak / 2).ceil() * 2);
  final List<TripCellPoint> points;
  final List<int>? spreads;
  final int ceiling, count;
  final int? selected;
  @override
  void paint(Canvas canvas, Size size) {
    final first = points.first.time;
    final span = points[count - 1].time.difference(first).inMicroseconds;
    const left = 29.0, top = 9.0;
    final right = size.width - 7, bottom = size.height - 22;
    double x(int i) => span == 0
        ? (left + right) / 2
        : left +
              (right - left) *
                  points[i].time.difference(first).inMicroseconds /
                  span;
    double y(int v) => bottom - (bottom - top) * v / ceiling;
    void text(String label, double x, double y, {bool end = false}) {
      final t = TextPainter(
        text: TextSpan(
          text: tr(label),
          style: const TextStyle(
            color: muted,
            fontSize: 10.5,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      t.paint(canvas, Offset(end ? x - t.width : x, y - t.height / 2));
    }

    final grid = Paint()..color = rule;
    for (final v in [0, ceiling ~/ 2, ceiling]) {
      canvas.drawLine(Offset(left, y(v)), Offset(right, y(v)), grid);
      text('$v', left - 5, y(v), end: true);
    }
    text(_time(first), left, bottom + 15);
    if (count > 1) {
      text(_time(points[count - 1].time), right, bottom + 15, end: true);
    }
    final cursor = selected;
    if (cursor != null) {
      canvas.drawLine(
        Offset(x(cursor), top),
        Offset(x(cursor), bottom),
        Paint()..color = muted,
      );
    }
    void series(Color color, int Function(int) value, double width) {
      final paint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      final dot = Paint()..color = color;
      final path = Path();
      final gaps = ChartGaps();
      for (int i = 0; i < count; i++) {
        final join = i > 0 && points[i].joins(points[i - 1]);
        final dx = x(i), dy = y(value(i));
        if (join) {
          path.lineTo(dx, dy);
        } else {
          if (i > 0) {
            gaps.add(Offset(x(i - 1), y(value(i - 1))), Offset(dx, dy));
          }
          path.moveTo(dx, dy);
          if (i + 1 == count || !points[i + 1].joins(points[i])) {
            canvas.drawCircle(Offset(dx, dy), 2.6, dot);
          }
        }
      }
      gaps.paint(canvas, paint);
      canvas.drawPath(path, paint);
      if (cursor != null) {
        final p = Offset(x(cursor), y(value(cursor)));
        canvas.drawCircle(p, 5.4, Paint()..color = Colors.white);
        canvas.drawCircle(p, 4, dot);
      }
    }

    series(_pack, (i) => points[i].spread, 3.3);
    if (spreads != null) series(_module, (i) => spreads![i], 1.9);
  }

  @override
  bool shouldRepaint(_TimelinePaint old) =>
      old.count != count ||
      old.points != points ||
      old.selected != selected ||
      old.spreads != spreads ||
      old.ceiling != ceiling;
}
