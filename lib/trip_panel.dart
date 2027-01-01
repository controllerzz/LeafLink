import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'battery_run.dart';
import 'chart_gaps.dart';
import 'trip_speed.dart';
import 'trip_plots.dart';
import 'session.dart';
import 'electrical.dart';
import 'electrical_panel.dart';
import 'temperature_sensors.dart';
import 'theme.dart';
import 'glass.dart';
import 'isolation_scale.dart';
import 'trip_balance.dart';
import 'trip_sag.dart';
import 'pack_balance.dart';
import 'pack_layout.dart';
import 'i18n.dart';

part 'trip_isolation.dart';

const _accent = Color(0xffbf4800);
const _digits = TextStyle(
  color: ink,
  fontWeight: FontWeight.w700,
  letterSpacing: -.4,
  fontFeatures: [FontFeature.tabularFigures()],
);

String _value(num? n, String unit, [int precision = 2]) {
  if (n == null || !n.isFinite) return '—';
  return '${n.toStringAsFixed(precision).replaceFirst('.', ',')} $unit';
}

String _elapsed(num seconds) {
  final time = Duration(seconds: seconds.round());
  String pad(int n) => n.toString().padLeft(2, '0');
  return [
    if (time.inHours > 0) time.inHours,
    pad(time.inMinutes % 60),
    pad(time.inSeconds % 60),
  ].join(':');
}

bool hasSensorReadings(Map<String, num> values) =>
    const ['t1', 't2', 't3', 't4'].any(values.containsKey);

bool hasElectricalReadings(Map<String, num> values) =>
    values.containsKey('auxVolts') ||
    values.containsKey('amps') ||
    Electrical.keys.any((key) => key != 'vcmVolts' && values.containsKey(key));

Widget? electricalReadings(
  Map<String, num> values, {
  bool reserveSpace = false,
}) => reserveSpace || hasElectricalReadings(values)
    ? Padding(
        padding: const EdgeInsets.only(top: 12),
        child: ElectricalPanel(values: values),
      )
    : null;

// Reserve a complete line independently of FittedBox's horizontal
// scaling. Both trip tabs use this for numbers and missing responses.
Widget _fit(String text, TextStyle style, {bool right = false}) => Builder(
  builder: (context) => SizedBox(
    height:
        MediaQuery.textScalerOf(context).scale(style.fontSize!) *
        (style.height ?? 1.2),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      alignment: right ? Alignment.centerRight : Alignment.centerLeft,
      child: Text(tr(text), style: style),
    ),
  ),
);

/// The same trip summary is shown during recording and in the saved session.
class TripPanel extends StatefulWidget {
  const TripPanel({
    super.key,
    required this.run,
    this.live = true,
    this.session,
  });

  final LeafSession? session;

  final BatteryRun run;
  final bool live;
  @override
  State<TripPanel> createState() => _TripPanelState();
}

class _TripPanelState extends State<TripPanel> {
  int _tab = 0;
  TripSelection _selection = TripSelection();
  BatteryRun get run => widget.run;
  bool get _live => widget.live && !run.complete;

  void _syncLayout() {
    final session = widget.session;
    if (!_live || session == null) return;
    final choice = session.manualLayoutKwh(run);
    if (choice != _selection.capacity) {
      _selection
        ..capacity = choice
        ..grid = false;
    }
  }

  @override
  void initState() {
    super.initState();
    _syncLayout();
  }

  @override
  void didUpdateWidget(TripPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.run != run) {
      _tab = 0;
      _selection = TripSelection();
    }
    _syncLayout();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TripPlotButton(run: run, session: widget.session),
      const SizedBox(height: 8),
      _readings(),
      ?electricalReadings(run.values, reserveSpace: _live),
    ],
  );

  Widget _readings() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: Colors.white),
        gradient: const LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [Color(0xfffff1e4), Colors.white, Colors.white],
          stops: [0, .39, 1],
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0b291a10),
            blurRadius: 16,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GlassTabs(
            labels: const ['Батарея', 'Нагрузка', 'Ячейки', 'Изоляция'],
            weights: const [25, 27, 21, 27],
            selected: _tab,
            changed: (index) => setState(() => _tab = index),
          ),
          const SizedBox(height: 14),
          if (_tab == 1)
            TripSag(key: ValueKey(run.key), run: run, live: _live)
          else if (_tab == 2)
            if (!_live && run.tripCells.points.isEmpty)
              Text(
                tr('В этой поездке нет сохранённых замеров 96 групп.'),
                style: smallText,
              )
            else
              TripBalance(
                key: ValueKey(run.key),
                run: run,
                live: _live,
                selection: _selection,
                onLayout: _live && widget.session != null
                    ? (choice) => widget.session!.setPackLayout(run, choice)
                    : null,
              )
          else if (_tab == 3)
            _IsolationPlot(
              key: ValueKey(run.key),
              run: run,
              live: widget.live && !run.complete,
            )
          else
            ..._battery(),
        ],
      ),
    );
  }

  Widget _links() {
    final last = lastTripCells(run, live: _live);
    final layout = PackLayout.forCapacity(
      _selection.capacity ?? run.estimatedKwh,
    );
    final b = last == null || layout == null
        ? null
        : PackBalance(layout, last.cells);
    final worst = b?.worst.firstOrNull;
    final amps = run.values['amps'];
    Widget link(
      String title,
      String value,
      int tab,
      Color color, {
      bool module = false,
    }) => Expanded(
      child: Material(
        color: color.withValues(alpha: .07),
        borderRadius: BorderRadius.circular(13),
        child: InkWell(
          key: ValueKey(module ? 'trip-worst-module' : 'trip-shortcut-$tab'),
          borderRadius: BorderRadius.circular(13),
          onTap: () => setState(() {
            if (tab == 2) {
              _selection.frame = null;
              _selection.group = null;
              _selection.grid = !module;
            }
            _tab = tab;
          }),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(9, 8, 7, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _fit(title, smallText.copyWith(fontSize: 13)),
                    ),
                    Icon(Icons.chevron_right_rounded, size: 15, color: color),
                  ],
                ),
                _fit(value, _digits.copyWith(fontSize: 16, color: color)),
              ],
            ),
          ),
        ),
      ),
    );
    return Row(
      children: [
        link(
          'Ток нагрузки',
          amps == null ? '—' : _value(amps == 0 ? 0 : -amps, 'А', 1),
          1,
          _accent,
        ),
        const SizedBox(width: 8),
        link(
          'Разбаланс 96',
          _value(last?.spread, 'мВ', 0),
          2,
          const Color(0xff1466c3),
        ),
        if (worst != null || _live || layout != null) ...[
          const SizedBox(width: 8),
          link(
            worst == null ? 'Модуль' : 'Макс. MD$worst',
            _value(b?.peak, 'мВ', 0),
            2,
            const Color(0xff007660),
            module: true,
          ),
        ],
      ],
    );
  }

  List<Widget> _battery() {
    final v = run.values;
    final lastPower = run.powerTrace.lastOrNull;
    final power =
        v['amps'] != null &&
            v['volts'] != null &&
            lastPower?.time == run.voltageTrace.lastOrNull?.time
        ? lastPower?.value
        : null;
    final peakAt = v['sagPeakAt'];
    final peak = v['maxSagVolts'];
    final marker = peak != null && peak > 0 && peakAt != null
        ? peakAt.toDouble()
        : null;

    return [
      _pair(
        _metric('Напряжение', _value(v['volts'], 'В')),
        run.complete
            ? _metric(
                'Время',
                _elapsed(run.end.difference(run.start).inSeconds),
                color: _accent,
              )
            : _metric('Просадка', _value(v['sagVolts'], 'В'), color: _accent),
      ),
      const SizedBox(height: 8),
      if (_live || run.tripCells.points.isNotEmpty) ...[
        _links(),
        const SizedBox(height: 8),
      ],
      _pair(
        _fit(
          'SOC  ${_value(v['soc'], '%', 1)}',
          _digits.copyWith(fontSize: 16),
        ),
        _fit(
          'Батарея  ${_value(v['temp'], '°C', 1)}',
          _digits.copyWith(fontSize: 16),
        ),
      ),
      if (_live || hasSensorReadings(v)) ...[
        const SizedBox(height: 8),
        TemperatureSensors(
          values: v,
          layoutKwh: _selection.capacity ?? run.estimatedKwh,
          reserveSpace: _live,
        ),
      ],
      const SizedBox(height: 12),
      if (run.voltageTrace.isNotEmpty)
        Semantics(
          label: tr('Напряжение за поездку, вольты. Время от начала поездки.'),
          child: SizedBox(
            height: 144,
            child: CustomPaint(
              painter: _VoltageChart(run, marker, v['sagLowVolts']?.toDouble()),
            ),
          ),
        )
      else
        SizedBox(
          height: _live ? 144 : 52,
          child: Center(
            child: Text(
              tr('Нет замеров напряжения'),
              textAlign: TextAlign.center,
              style: smallText,
            ),
          ),
        ),
      SpeedStrip(
        run: run,
        at: _live ? run.end : run.speedTrace.lastOrNull?.time,
        end: run.voltageTrace.lastOrNull?.time,
        left: 44,
        right: 6,
        live: _live,
      ),
      const SizedBox(height: 10),
      Tooltip(
        triggerMode: TooltipTriggerMode.tap,
        showDuration: const Duration(seconds: 6),
        message: tr(
          'При разряде свыше 5 А сравниваем напряжение с последним замером при токе от −5 до +5 А за предыдущие 30 секунд.',
        ),
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xfffff2e7),
            borderRadius: BorderRadius.circular(16),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      tr('Максимальная просадка'),
                      style: TextStyle(
                        color: _accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 5),
                  const Icon(
                    Icons.info_outline_rounded,
                    size: 16,
                    color: _accent,
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Row(
                children: [
                  Expanded(
                    child: _fit(
                      _value(peak, 'В'),
                      _digits.copyWith(fontSize: 24),
                    ),
                  ),
                  if (marker != null) ...[
                    const Icon(Icons.timer_outlined, size: 16, color: muted),
                    const SizedBox(width: 4),
                    Text(
                      tr(_elapsed(marker)),
                      style: _digits.copyWith(fontSize: 15),
                    ),
                  ],
                ],
              ),
              if (peak != null &&
                  v['sagBaseVolts'] != null &&
                  v['sagLowVolts'] != null)
                _fit(
                  [
                    _value(v['sagBaseVolts'], 'В'),
                    '→',
                    _value(v['sagLowVolts'], 'В'),
                    if (v['sagPeakAmps'] != null)
                      'при ${_value(v['sagPeakAmps']?.abs(), 'А', 1)}',
                  ].join(' '),
                  smallText,
                )
              else if (_live)
                _fit('—', smallText),
            ],
          ),
        ),
      ),
      const SizedBox(height: 14),
      _range('', 'Минимум', 'Максимум', heading: true),
      _range(
        'Напряжение',
        _value(v['tripMinVolts'], 'В'),
        _value(v['tripMaxVolts'], 'В'),
      ),
      _range(
        'Температура',
        _value(v['tripMinTemp'], '°C', 1),
        _value(v['tripMaxTemp'], '°C', 1),
      ),

      if (_live || v['tripMaxTempDelta'] != null)
        _line(
          'Макс. разброс температур',
          _value(v['tripMaxTempDelta'], '°C', 1),
        ),
      if (_live || run.hasIsolationSource || run.isolationTrace.isNotEmpty) ...[
        const SizedBox(height: 8),
        _line(
          'Сопротивление',
          run.isolationMohm == null
              ? 'Нет замера'
              : _value(run.isolationMohm, 'МОм', 3),
        ),
        IsolationScale.forRun(run),
      ],
      const Padding(padding: EdgeInsets.symmetric(vertical: 10), child: line),
      _line(
        power == null || power == 0
            ? 'Мощность'
            : power < 0
            ? 'В батарею'
            : 'Мощность разряда',
        _value(power?.abs(), 'кВт', 1),
      ),
      const SizedBox(height: 10),
      _pair(
        _metric(
          'Расход',
          _value(v['outKwh'], 'кВт ч', 3),
          peak: _value(v['peakDrawKw'], 'кВт', 1),
        ),
        _metric(
          'Рекуперация',
          _value(v['regenKwh'], 'кВт ч', 3),
          peak: _value(v['peakRegenKw'], 'кВт', 1),
        ),
      ),
    ];
  }

  Widget _pair(Widget a, Widget b) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(child: a),
      const SizedBox(width: 12),
      Expanded(child: b),
    ],
  );

  Widget _metric(
    String label,
    String value, {
    Color color = ink,
    String? peak,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _fit(label, smallText),
      _fit(
        value,
        _digits.copyWith(fontSize: peak == null ? 31 : 21, color: color),
      ),
      if (peak != null) _fit('Пик  $peak', smallText),
    ],
  );

  Widget _line(String label, String value) => Row(
    children: [
      Expanded(flex: 62, child: _fit(label, smallText)),
      const SizedBox(width: 8),
      Expanded(
        flex: 38,
        child: _fit(value, _digits.copyWith(fontSize: 16), right: true),
      ),
    ],
  );

  Widget _range(String label, String low, String high, {bool heading = false}) {
    final style = heading ? smallText : _digits.copyWith(fontSize: 16);
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(
        children: [
          Expanded(child: _fit(label, smallText)),
          Expanded(child: _fit(low, style, right: true)),
          const SizedBox(width: 8),
          Expanded(child: _fit(high, style, right: true)),
        ],
      ),
    );
  }
}

class _VoltageChart extends CustomPainter {
  _VoltageChart(this.run, this.peakAt, this.peakVoltage);

  final BatteryRun run;
  final double? peakAt, peakVoltage;

  @override
  void paint(Canvas canvas, Size size) {
    final points = run.voltageTrace, start = run.start;
    if (points.isEmpty || size.width < 100) return;
    final area = Rect.fromLTRB(44, 9, size.width - 6, size.height - 25);
    final minimum = points.reduce((a, b) => a.value <= b.value ? a : b);
    final maximum = points.reduce((a, b) => a.value >= b.value ? a : b);
    final step = const [.1, .2, .5, 1.0, 2.0, 5.0, 10.0, 20.0, 50.0, 100.0]
        .firstWhere(
          (s) => maximum.value - minimum.value <= 3 * s,
          orElse: () => 200.0,
        );
    final bottom =
        ((minimum.value + maximum.value) / (2 * step)).round() * step -
        2 * step;
    double seconds(TracePoint p) =>
        p.time.difference(start).inMicroseconds / 1e6;
    final span = seconds(points.last);
    double x(double t) => area.left + (span > 0 ? t / span : 0) * area.width;
    double y(double v) => area.bottom - (v - bottom) / (4 * step) * area.height;
    Offset position(TracePoint p) => Offset(x(seconds(p)), y(p.value));

    void label(String text, double dx, double dy, double align) {
      final painter = TextPainter(
        textDirection: TextDirection.ltr,
        text: TextSpan(
          text: tr(text),
          style: _digits.copyWith(
            color: muted,
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
          ),
        ),
      )..layout();
      painter.paint(
        canvas,
        Offset(dx - painter.width * align, dy - painter.height / 2),
      );
      painter.dispose();
    }

    final grid = Paint()..color = const Color(0xffeeeae6);
    for (var i = 0; i <= 4; i++) {
      final value = bottom + step * i;
      final yy = y(value);
      canvas.drawLine(Offset(area.left, yy), Offset(area.right, yy), grid);
      label(
        value.toStringAsFixed(step < 1 ? 1 : 0).replaceFirst('.', ','),
        area.left - 7,
        yy,
        1,
      );
    }
    final row = area.bottom + 16;
    label('00:00', area.left, row, 0);
    if (span >= 4 && area.width >= 180) {
      label(_elapsed(span / 2), area.center.dx, row, .5);
    }
    if (span >= 1) label(_elapsed(span), area.right, row, 1);

    final stroke = Paint()
      ..color = orange
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.3
      ..style = PaintingStyle.stroke;
    final wash = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0x49ff8b38), Color(0x02ff8b38)],
      ).createShader(area);

    // Stop the area fill before each break, even for equal voltages.
    final gaps = ChartGaps();
    var first = 0;
    while (first < points.length) {
      var last = first;
      final a = position(points[first]);
      if (first > 0) gaps.add(position(points[first - 1]), a);
      final path = Path()..moveTo(a.dx, a.dy);
      while (last + 1 < points.length &&
          !run.hasPauseBetween(points[last].time, points[last + 1].time) &&
          points[last + 1].time.difference(points[last].time) <=
              const Duration(seconds: 8)) {
        final next = position(points[++last]);
        path.lineTo(next.dx, next.dy);
      }
      if (first == last) {
        canvas.drawCircle(a, 2, Paint()..color = orange);
      } else {
        final fill = Path.from(path)
          ..lineTo(position(points[last]).dx, area.bottom)
          ..lineTo(a.dx, area.bottom)
          ..close();
        canvas.drawPath(fill, wash);
        canvas.drawPath(path, stroke);
      }
      first = last + 1;
    }
    gaps.paint(canvas, stroke);

    // Largest drop and lowest absolute voltage need not be the same sample.
    final time = peakAt;
    final low = peakVoltage;
    final hasPeak =
        time != null &&
        low != null &&
        time >= 0 &&
        time <= span &&
        low >= bottom &&
        low <= bottom + step * 4;
    final focus = hasPeak ? Offset(x(time), y(low)) : position(minimum);
    if (hasPeak) {
      final guide = Paint()..color = const Color(0x90d44a00);
      for (double dy = area.top; dy < area.bottom; dy += 6) {
        canvas.drawLine(Offset(focus.dx, dy), Offset(focus.dx, dy + 3), guide);
      }
    }
    canvas.drawCircle(focus, 9, Paint()..color = const Color(0x27ef6200));
    canvas.drawCircle(focus, 5.5, Paint()..color = Colors.white);
    canvas.drawCircle(focus, 4, Paint()..color = _accent);
  }

  // The trip recorder appends samples to the same list during a live drive.
  @override
  bool shouldRepaint(_VoltageChart oldDelegate) => true;
}
