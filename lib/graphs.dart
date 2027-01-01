import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'battery_run.dart';
import 'chart_gaps.dart';
import 'trip_speed.dart';
import 'trip_plots.dart';
import 'session.dart';
import 'glass.dart';
import 'load_chart.dart';
import 'measurement_history.dart';
import 'theme.dart' as palette;
import 'i18n.dart';

const _periods = ['1 ч', '6 ч', '24 ч', '7 д'];
const _hours = [1, 6, 24, 168];

typedef _Sample = ({DateTime time, double value});
typedef _Range = ({DateTime start, DateTime end});

enum _GraphView {
  load('Нагрузка'),
  battery('Батарея'),
  measurements('Замеры'),
  adapter('ELM327');

  const _GraphView(this.label);
  final String label;
}

class GraphsPage extends StatefulWidget {
  const GraphsPage({
    super.key,
    required this.voltage,
    this.sessionTitle,
    this.session,
    this.histograms,
    this.trends,
    this.battery,
    this.live,
    this.measurements = const [],
    this.recordings = const [],
  });

  final BatteryRun? battery, live;
  final LeafSession? session;
  final List<BatteryRun> measurements;
  final List<BatteryRun> recordings;
  final List<({DateTime time, double value})> voltage;
  final String? sessionTitle;
  final VoidCallback? histograms, trends;

  @override
  State<GraphsPage> createState() => _GraphsPageState();
}

class _GraphsPageState extends State<GraphsPage> {
  int _period = 0;
  String? _selectedKey;
  BatteryRun? _recording(GraphsPage page) =>
      page.battery ??
      page.recordings.where((r) => r.key == _selectedKey).firstOrNull ??
      page.recordings.firstOrNull;

  DateTime? _selection;
  bool _onTemperature = false;
  _GraphView? _view;

  @override
  void didUpdateWidget(GraphsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.voltage.isEmpty && oldWidget.voltage.isNotEmpty ||
        _recording(widget)?.key != _recording(oldWidget)?.key ||
        widget.sessionTitle != oldWidget.sessionTitle) {
      if (_view != _GraphView.measurements) _view = null;
      _reset(0);
    }
  }

  String _title(BatteryRun item) {
    final d = item.start.toLocal();
    String pad(int n) => n.toString().padLeft(2, '0');
    return '${item.kind.label}  ${pad(d.day)}.${pad(d.month)}.${d.year}  ${pad(d.hour)}:${pad(d.minute)}:${pad(d.second)}';
  }

  void _reset(int period) {
    _period = period;
    _selection = null;
    _onTemperature = false;
  }

  void _pick(DateTime? time, bool temperature) => setState(() {
    _selection = time;
    _onTemperature = temperature;
  });

  @override
  Widget build(BuildContext context) {
    final session = widget.sessionTitle;
    final hours = _hours[_period];
    final run = _recording(widget);
    final soc = run == null
        ? const <_Sample>[]
        : run.socTrace.where((p) => p.value >= 0 && p.value <= 100).toList();
    final temperatures = run?.tempTrace ?? const <_Sample>[];
    final hasBattery = soc.isNotEmpty || temperatures.isNotEmpty;
    final load = run?.hasLoadTrace == true;
    final views = [
      if (load) _GraphView.load,
      if (hasBattery) _GraphView.battery,
      if (widget.measurements.isNotEmpty) _GraphView.measurements,
      if (widget.voltage.isNotEmpty) _GraphView.adapter,
    ];
    final view = views.contains(_view)
        ? _view
        : hasBattery && !(run?.loadTrace.paired ?? false)
        ? _GraphView.battery
        : views.firstOrNull;
    final showingBattery = view == _GraphView.battery;
    final showingLoad = view == _GraphView.load;
    final both = views.length > 1;
    final onlyTemperature = showingBattery && soc.isEmpty;
    final primary = onlyTemperature ? temperatures : soc;
    // Use one end time for both recordings. If the SOC sensor stopped
    // altogether, show the last period which still contains an SOC sample.
    DateTime? end;
    if (showingBattery) {
      end = primary.last.time;
      if (temperatures.isNotEmpty &&
          temperatures.last.time.isAfter(end) &&
          temperatures.last.time.difference(end) <= Duration(hours: hours)) {
        end = temperatures.last.time;
      }
    }
    final data = showingLoad || view == _GraphView.measurements
        ? const <_Sample>[]
        : _window(showingBattery ? primary : widget.voltage, hours, end: end);
    final temp = showingBattery && !onlyTemperature
        ? _window(temperatures, hours, end: end)
        : const <_Sample>[];
    // Temperature can start later or end earlier than SOC. Keep the two
    // horizontal scales identical without making up samples at either end.
    final _Range? range = showingBattery
        ? (
            start: temp.isNotEmpty && temp.first.time.isBefore(data.first.time)
                ? temp.first.time
                : data.first.time,
            end: end!.toLocal(),
          )
        : null;
    final unit = onlyTemperature
        ? '°C'
        : showingBattery
        ? '%'
        : 'В';
    final sample = data.isEmpty ? null : _nearest(data, _selection);
    final thermal = temp.isEmpty ? null : _nearest(temp, _selection);

    return Material(
      color: palette.paper,
      child: ListView(
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          18 + (session == null ? glassInset(context) : 0),
        ),
        children: [
          if (session != null) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => Navigator.pop(context),
                style: TextButton.styleFrom(
                  foregroundColor: palette.orange,
                  padding: EdgeInsets.zero,
                ),
                icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
                label: Text(tr('Назад')),
              ),
            ),
            Text(
              tr(session),
              style: const TextStyle(fontSize: 15, color: Color(0xff65605c)),
            ),
            const SizedBox(height: 5),
          ],
          Row(
            children: [
              Expanded(
                child: FittedBox(
                  alignment: Alignment.centerLeft,
                  fit: BoxFit.scaleDown,
                  child: Text(tr('Графики'), style: palette.headline),
                ),
              ),
              if (widget.histograms != null)
                Tooltip(
                  message: tr('Гистограммы батареи'),
                  child: TextButton.icon(
                    onPressed: widget.histograms,
                    style: TextButton.styleFrom(
                      foregroundColor: palette.orange,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                    ),
                    icon: const Icon(Icons.bar_chart_rounded, size: 20),
                    label: Text(tr('Гистограммы')),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (both) ...[
            GlassTabs(
              labels: [for (final item in views) item.label],
              selected: views.indexOf(view!),
              changed: (index) => setState(() {
                _view = views[index];
                _reset(_period);
              }),
            ),
            const SizedBox(height: 12),
          ],
          if ((showingBattery || showingLoad) &&
              widget.battery == null &&
              widget.recordings.length > 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  key: const ValueKey('graph-recording'),
                  value: run!.key,
                  isDense: true,
                  isExpanded: true,
                  borderRadius: BorderRadius.circular(18),
                  icon: const Icon(Icons.expand_more_rounded),
                  items: [
                    for (final item in widget.recordings)
                      DropdownMenuItem(
                        value: item.key,
                        child: Text(
                          tr(_title(item)),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (key) => setState(() {
                    _selectedKey = key == widget.recordings.first.key
                        ? null
                        : key;
                    _reset(_period);
                  }),
                ),
              ),
            ),
          if ((showingLoad || showingBattery) && run?.kind == RunKind.trip) ...[
            TripPlotButton(run: run!, session: widget.session),
            const SizedBox(height: 10),
          ],
          if (showingLoad)
            LoadChart(
              key: ValueKey(run!.key),
              run: run,
              live: identical(widget.live, run),
            )
          else if (view == _GraphView.measurements) ...[
            if (!both) Text(tr('Замеры'), style: palette.section),
            if (widget.trends != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: widget.trends,
                  icon: const Icon(Icons.insights_rounded),
                  label: Text(tr('Динамика батареи')),
                ),
              ),
            MeasurementHistory(runs: widget.measurements, live: widget.live),
          ] else ...[
            _periodSelector(),
            if (range != null) ...[
              const SizedBox(height: 14),
              Text(
                tr(
                  session == null
                      ? '${run!.kind.label}, ${_interval(range)}'
                      : _interval(range),
                ),
                style: palette.smallText,
              ),
            ] else if (both && data.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(
                tr(_interval((start: data.first.time, end: data.last.time))),
                style: palette.smallText,
              ),
            ],
            const SizedBox(height: 18),
            palette.line,
            if (sample != null)
              _heading(
                icon: onlyTemperature
                    ? Icons.thermostat_outlined
                    : showingBattery
                    ? Icons.battery_std_rounded
                    : Icons.bolt_rounded,
                label: onlyTemperature
                    ? 'Температура батареи'
                    : showingBattery
                    ? 'Заряд батареи (SOC)'
                    : 'Питание адаптера',
                value: _fmt(
                  sample.value,
                  unit,
                  precision: onlyTemperature ? 1 : null,
                ),
              ),
            if (sample == null)
              Padding(
                padding: EdgeInsets.fromLTRB(10, 52, 10, 60),
                child: Column(
                  children: [
                    Icon(
                      Icons.show_chart_rounded,
                      size: 50,
                      color: palette.orange,
                    ),
                    SizedBox(height: 16),
                    Text(
                      tr('Нет измерений'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w700,
                        color: palette.ink,
                      ),
                    ),
                  ],
                ),
              )
            else ...[
              _plot(
                data,
                unit,
                _onTemperature && thermal != null ? null : sample,
                range: range,
                recording: showingBattery ? run : null,
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 17),
                child: Row(
                  children: [
                    _extreme(
                      'Мин.',
                      data.map((e) => e.value).reduce(math.min),
                      unit,
                    ),
                    Container(
                      height: 28,
                      width: 1,
                      color: const Color(0xffb7b3af),
                      margin: const EdgeInsets.symmetric(horizontal: 20),
                    ),
                    _extreme(
                      'Макс.',
                      data.map((e) => e.value).reduce(math.max),
                      unit,
                    ),
                  ],
                ),
              ),
              if (range != null && run != null)
                SpeedStrip(
                  run: run,
                  at: _onTemperature ? thermal?.time : sample.time,
                  start: range.start,
                  end: range.end,
                  left: 63,
                  right: 1,
                  live: identical(run, widget.live) && _selection == null,
                ),
              palette.line,
              if (thermal != null) ...[
                _heading(
                  icon: Icons.thermostat_outlined,
                  label: 'Температура батареи',
                  value: _fmt(
                    thermal.value,
                    '°C',
                    precision: showingBattery ? 1 : 0,
                  ),
                  small: true,
                ),
                _plot(
                  temp,
                  '°C',
                  _onTemperature ? thermal : null,
                  range: range,
                  recording: run,
                ),
              ],
            ],
          ],
        ],
      ),
    );
  }

  Widget _periodSelector() => GlassTabs(
    labels: _periods,
    selected: _period,
    changed: (i) => setState(() => _reset(i)),
  );

  Widget _heading({
    required IconData icon,
    required String label,
    required String value,
    bool small = false,
  }) => Padding(
    padding: EdgeInsets.only(top: small ? 13 : 11, bottom: 11),
    child: Row(
      children: [
        Icon(icon, size: 29, color: palette.ink),
        const SizedBox(width: 11),
        Expanded(
          flex: 64,
          child: Align(
            alignment: Alignment.centerLeft,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                tr(label),
                style: TextStyle(
                  color: palette.ink,
                  fontSize: small ? 17 : 18,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -.35,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 5),
        Flexible(
          flex: 36,
          fit: FlexFit.tight,
          child: Align(
            alignment: Alignment.centerRight,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                tr(value),
                style: TextStyle(
                  color: palette.ink,
                  fontSize: small ? 27 : 32,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -.7,
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _extreme(String label, double value, String unit) => Expanded(
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              tr(label),
              style: const TextStyle(fontSize: 16, color: palette.ink),
            ),
          ),
        ),
        const SizedBox(width: 7),
        Expanded(
          flex: 2,
          child: Align(
            alignment: Alignment.centerRight,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                tr(_fmt(value, unit)),
                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: palette.ink,
                  letterSpacing: -.5,
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _plot(
    List<_Sample> points,
    String unit,
    _Sample? focus, {
    _Range? range,
    BatteryRun? recording,
  }) {
    final temperature = unit == '°C';
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = temperature
            ? (width * .38).clamp(110.0, 170.0)
            : (width * .61).clamp(175.0, 290.0);
        final chart = _PlotPainter(
          points,
          focus,
          unit,
          range: range,
          recording: recording,
        );
        final size = Size(width, height + 32);
        void select(Offset p) {
          final time = chart.timeAt(size, p.dx);
          // Selecting the newest sample resumes automatic tracking.
          _pick(
            _nearest(points, time) == points.last ? null : time,
            temperature,
          );
        }

        return Semantics(
          label: tr(
            temperature
                ? 'Температура батареи'
                : range != null
                ? 'Заряд батареи (SOC)'
                : 'Напряжение питания адаптера',
          ),
          value: trOptional(
            focus == null
                ? null
                : '${_time(focus.time)}, ${_fmt(focus.value, unit, precision: range == null ? null : 1)}',
          ),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (details) => select(details.localPosition),
            onHorizontalDragStart: (details) => select(details.localPosition),
            onHorizontalDragUpdate: (details) => select(details.localPosition),
            child: CustomPaint(size: size, painter: chart),
          ),
        );
      },
    );
  }
}

String _two(int value) => value.toString().padLeft(2, '0');
String _time(DateTime time, {bool seconds = false}) =>
    '${_two(time.hour)}:${_two(time.minute)}${seconds ? ':${_two(time.second)}' : ''}';
String _date(DateTime time) => '${_two(time.day)}.${_two(time.month)}';
String _interval(_Range range) {
  final start = range.start, end = range.end;
  String stamp(DateTime t) =>
      '${_date(t)}.${t.year}, ${_time(t, seconds: true)}';
  if (start == end) return stamp(start);
  final sameDay = DateUtils.isSameDay(start, end);
  return '${stamp(start)}–${sameDay ? _time(end, seconds: true) : stamp(end)}';
}

String _fmt(double value, String unit, {int? precision}) =>
    '${value.toStringAsFixed(precision ?? (unit == 'В' || unit == '%' ? 1 : 0)).replaceAll('.', ',')} $unit';

_Sample _nearest(List<_Sample> data, DateTime? time) {
  if (time == null || !time.isBefore(data.last.time)) return data.last;
  int low = 0, high = data.length - 1;
  while (low < high) {
    final mid = (low + high) ~/ 2;
    if (data[mid].time.isBefore(time)) {
      low = mid + 1;
    } else {
      high = mid;
    }
  }
  if (low == 0) return data.first;
  final previous = data[low - 1], next = data[low];
  return time.difference(previous.time) < next.time.difference(time)
      ? previous
      : next;
}

List<_Sample> _window(List<_Sample> data, int hours, {DateTime? end}) {
  if (data.isEmpty) return const [];
  final start = (end ?? data.last.time).subtract(Duration(hours: hours));
  return [
    for (final p in data)
      if (!p.time.isBefore(start) &&
          (end == null || !p.time.isAfter(end)) &&
          p.value.isFinite)
        (time: p.time.toLocal(), value: p.value),
  ];
}

class _PlotPainter extends CustomPainter {
  _PlotPainter(
    this.points,
    this.focus,
    this.unit, {
    this.range,
    this.recording,
  });
  final BatteryRun? recording;
  final _Range? range;
  final List<_Sample> points;
  final _Sample? focus;
  final String unit;
  bool get _thermal => unit == '°C';
  DateTime get _start => range?.start ?? points.first.time;
  Duration get _span => (range?.end ?? points.last.time).difference(_start);

  Rect _area(Size size) => Rect.fromLTRB(
    range != null ? 63 : 49,
    8,
    size.width - 1,
    size.height - 24,
  );

  DateTime timeAt(Size size, double dx) {
    final area = _area(size);
    final fraction = ((dx - area.left) / area.width).clamp(0.0, 1.0);
    return _start.add(_span * fraction);
  }

  TextPainter _label(String text, {bool badge = false, double font = 12.5}) =>
      TextPainter(
        text: TextSpan(
          text: tr(text),
          style: TextStyle(
            color: badge ? Colors.white : palette.ink,
            fontSize: font,
            fontWeight: badge ? FontWeight.w600 : FontWeight.w400,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

  @override
  void paint(Canvas canvas, Size size) {
    final area = _area(size);
    final span = _span;
    final days = span.inHours > 24;
    final seconds = span.inMinutes < 5;
    final divisions = _thermal ? 4 : 5;
    final lo = points.map((e) => e.value).reduce(math.min);
    final hi = points.map((e) => e.value).reduce(math.max);
    var step = const [.1, .2, .5, 1.0, 2.0, 5.0, 10.0, 20.0, 25.0, 50.0, 100.0]
        .firstWhere(
          (v) => (hi - lo) <= v * (divisions - 1),
          orElse: () => ((hi - lo) / (divisions - 1)).ceilToDouble(),
        );
    if (unit == '%') step = math.min(step, 100 / divisions);
    var bottom = (((lo + hi) / step - divisions) / 2).round() * step;
    if (unit == '%') bottom = bottom.clamp(0, 100 - step * divisions);
    final top = bottom + step * divisions;
    double x(DateTime t) => span.inMicroseconds == 0
        ? area.center.dx
        : area.left +
              area.width *
                  t.difference(_start).inMicroseconds /
                  span.inMicroseconds;
    double y(double value) =>
        area.bottom - area.height * (value - bottom) / (top - bottom);
    final grid = Paint()
      ..strokeWidth = .75
      ..color = const Color(0xffc7c4c0);
    final minor = Paint()
      ..strokeWidth = .6
      ..color = const Color(0xffe0ddd9);
    final font = size.width < 330 ? 11.5 : 12.5;
    for (int i = 0; i <= divisions * 2; i++) {
      final value = bottom + i * step / 2;
      final dy = y(value);
      canvas.drawLine(
        Offset(area.left, dy),
        Offset(area.right, dy),
        i.isEven ? grid : minor,
      );
      if (i.isOdd) continue;
      final label = _label(
        _fmt(
          value,
          unit,
          precision: range == null
              ? null
              : step < 1
              ? 1
              : 0,
        ),
        font: font,
      );
      label.paint(
        canvas,
        Offset(area.left - label.width - 6, dy - label.height / 2),
      );
    }
    final ticks = span.inMicroseconds == 0
        ? 0
        : seconds || size.width < 298
        ? 2
        : 4;
    for (int i = 0; i <= 16; i++) {
      final dx = area.left + area.width * i / 16;
      canvas.drawLine(
        Offset(dx, area.top),
        Offset(dx, area.bottom),
        i % 4 == 0 ? grid : minor,
      );
      if (ticks == 0 ? i != 8 : i % (16 ~/ ticks) != 0) continue;
      final t = timeAt(size, dx);
      final label = _label(
        days ? _date(t) : _time(t, seconds: seconds),
        font: font,
      );
      final left = (dx - label.width / 2).clamp(0.0, size.width - label.width);
      label.paint(canvas, Offset(left, area.bottom + 5));
    }

    final line = Paint()
      ..color = palette.orange
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke;
    final path = Path();
    final gaps = ChartGaps();
    final maxGap = Duration(seconds: range == null ? 10 : 60);
    _Sample? previous;
    for (final point in points) {
      final dx = x(point.time), dy = y(point.value);
      if (previous == null ||
          point.time.difference(previous.time) > maxGap ||
          recording?.hasPauseBetween(previous.time, point.time) == true) {
        if (previous != null) {
          gaps.add(Offset(x(previous.time), y(previous.value)), Offset(dx, dy));
        }
        path.moveTo(dx, dy);
        canvas.drawCircle(Offset(dx, dy), 1.5, Paint()..color = palette.orange);
      } else {
        path.lineTo(dx, dy);
      }
      previous = point;
    }
    gaps.paint(canvas, line);
    canvas.drawPath(path, line);
    final point = focus;
    if (point == null) return;
    final dx = x(point.time), dy = y(point.value);
    final dash = Paint()
      ..color = palette.ink
      ..strokeWidth = 1;
    for (double h = area.top; h < area.bottom; h += 5) {
      canvas.drawLine(
        Offset(dx, h),
        Offset(dx, math.min(h + 2.5, area.bottom)),
        dash,
      );
    }
    canvas.drawCircle(Offset(dx, dy), 7, Paint()..color = palette.paper);
    canvas.drawCircle(Offset(dx, dy), 5.8, Paint()..color = palette.orange);
    final stamp =
        '${days ? '${_date(point.time)}, ' : ''}${_time(point.time, seconds: true)}';
    final label = _label(
      '$stamp, ${_fmt(point.value, unit, precision: range == null ? null : 1)}',
      badge: true,
      font: font,
    );
    final width = math.min(area.width, label.width + 16);
    final left = (dx - width / 2).clamp(area.left, area.right - width);
    final height = label.height + 8;
    final y0 = dy - area.top < height + 10
        ? area.bottom - height - 4
        : area.top + 4;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(left, y0, width, height),
        const Radius.circular(8),
      ),
      Paint()..color = palette.orange,
    );
    canvas.save();
    canvas.translate(left + 8, y0 + 4);
    if (label.width > width - 16) canvas.scale((width - 16) / label.width, 1);
    label.paint(canvas, Offset.zero);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PlotPainter oldDelegate) =>
      oldDelegate.points != points ||
      oldDelegate.focus != focus ||
      oldDelegate.range != range ||
      oldDelegate.unit != unit;
}
