part of 'lbc_archive.dart';

const _teal = Color(0xff007e7b);
const _navy = Color(0xff394b73);
const _tabs = ['Состояние', 'Пробег', 'Зарядки', 'Время'];
const _years = Ze1.lbcYears;
const _previous = [0, ..._years];
const _figure = TextStyle(
  fontWeight: FontWeight.w700,
  fontSize: 23,
  height: 1.13,
  letterSpacing: -.6,
  fontFeatures: [FontFeature.tabularFigures()],
);

String _age(int age) =>
    '$age ${age == 1
        ? 'год'
        : age < 5
        ? 'года'
        : 'лет'}';

enum _Metric { health, distance, charges, time }

/// A series is made only from a single 61 67 reply. Missing readings stay
/// null, including the zero-initialised counters of a future interval.
typedef _Series = ({String name, Color color, List<double?> data});

class LbcTimeline extends StatefulWidget {
  const LbcTimeline(this.run, {super.key});
  final BatteryRun run;

  @override
  State<LbcTimeline> createState() => _LbcTimelineState();
}

class _LbcTimelineState extends State<LbcTimeline> {
  int? _year;
  _Metric _chartMode = _Metric.health;

  @override
  void didUpdateWidget(LbcTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.run.key != oldWidget.run.key ||
        widget.run.vin != oldWidget.run.vin) {
      _year = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final run = widget.run;
    final years = run.archiveYears;
    final v = run.values;
    if (years.isEmpty) return const ArchiveNotice(received: true);
    final year = years.contains(_year) ? _year! : years.last;
    final i = _years.indexOf(year);
    final mode = _chartMode;
    final health = mode == _Metric.health;
    num? value(String name) => v['${name}Y$year'];
    _Series series(String key, String name, Color color, {int divisor = 1}) => (
      name: name,
      color: color,
      data: [
        for (final age in _years)
          if (years.contains(age) && v['${key}Y$age'] != null)
            v['${key}Y$age']! / divisor
          else
            null,
      ],
    );
    final rows = switch (mode) {
      _Metric.health => [
        series('soh', 'SOH', orange),
        series('hx', 'Hx', _teal),
      ],
      _Metric.distance => [series('km', 'За период', orange)],
      _Metric.charges => [series('dc', 'Подключения DC', orange)],
      _Metric.time => [
        series('driveMin', 'Вне зарядки', _navy, divisor: 60),
        series('acMin', 'AC', _teal, divisor: 60),
        series('dcMin', 'DC', orange, divisor: 60),
      ],
    };
    void choose(int index) {
      final next = _years[index];
      if (!years.contains(next) || next == year) return;
      HapticFeedback.selectionClick();
      setState(() => _year = next);
    }

    final caption = switch (mode) {
      _Metric.health => 'Возраст LBC, лет',
      _Metric.distance => 'Пробег за период, км',
      _Metric.charges => 'Подключения DC за период',
      _Metric.time => 'Время за период, ч',
    };
    Widget metric(String name, String result, Color color) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(tr(name), style: smallText),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(tr(result), style: _figure),
          ),
        ],
      ),
    );
    String reading(_Series row) {
      final n = row.data[i];
      if (n == null) return 'Нет данных';
      return switch (mode) {
        _Metric.health => '${_format(n, 2)} %',
        _Metric.distance => '${_format(n, 1)} км',
        _Metric.charges => _format(n),
        _Metric.time => '${_format(n, 1)} ч',
      };
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(tr('Архив LBC'), style: section)),
            Text(tr(_date(run)), style: smallText),
          ],
        ),
        const SizedBox(height: 12),
        DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xffeeebe6),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Row(
              children: [
                for (final m in _Metric.values)
                  Expanded(
                    flex: const [13, 10, 11, 9][m.index],
                    child: Semantics(
                      button: true,
                      selected: mode == m,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => setState(() => _chartMode = m),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 170),
                          height: 38,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          decoration: BoxDecoration(
                            color: mode == m
                                ? Colors.white
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(20),
                            boxShadow: mode == m
                                ? const [
                                    BoxShadow(
                                      color: Color(0x14000000),
                                      offset: Offset(0, 1),
                                      blurRadius: 4,
                                    ),
                                  ]
                                : null,
                          ),
                          child: Center(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                tr(_tabs[m.index]),
                                style: TextStyle(
                                  color: mode == m ? ink : muted,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.fromLTRB(13, 14, 13, 9),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(23),
            border: Border.all(color: const Color(0xffede8e2)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  for (final r in rows) ...[
                    if (r != rows.first) const SizedBox(width: 10),
                    metric(r.name, reading(r), r.color),
                  ],
                  if (mode == _Metric.distance) ...[
                    const SizedBox(width: 10),
                    metric(
                      'Всего',
                      value('sumKm') == null
                          ? 'Нет данных'
                          : '${_format(value('sumKm'), 1)} км',
                      _navy,
                    ),
                  ],
                  if (mode == _Metric.charges)
                    metric(
                      'Длительность',
                      value('dcMin') == null
                          ? 'Нет данных'
                          : _time(value('dcMin')),
                      _navy,
                    ),
                ],
              ),
              const SizedBox(height: 12),
              _HistoryPlot(
                metric: mode,
                rows: rows,
                selected: i,
                years: years,
                choose: choose,
              ),
              Text(
                tr(caption),
                textAlign: TextAlign.center,
                style: smallText.copyWith(fontSize: 12),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Text(
                tr('Период ${_previous[i]}–$year г.'),
                style: section,
              ),
            ),
            Text(tr('${i + 1} из 5'), style: smallText),
          ],
        ),
        const SizedBox(height: 6),
        if (!health) ...[
          if (value('soh') != null)
            _metricRow('SOH на конец периода', '${_format(value('soh'), 2)} %'),
          if (value('hx') != null)
            _metricRow('Hx на конец периода', '${_format(value('hx'), 2)} %'),
        ],
        if (value('km') != null)
          _metricRow('Пробег за период', '≈ ${_format(value('km'), 1)} км'),
        if (value('sumKm') != null)
          _metricRow(
            'Пробег с начала учёта',
            '≈ ${_format(value('sumKm'), 1)} км',
          ),
        if (value('dc') != null)
          _metricRow('Подключения DC', _format(value('dc'))),
        if (value('driveMin') != null)
          _metricRow('Вне зарядки', _time(value('driveMin'))),
        if (value('acMin') != null)
          _metricRow('Зарядка AC', _time(value('acMin'))),
        if (value('dcMin') != null)
          _metricRow('Зарядка DC', _time(value('dcMin'))),
        if (value('driveNetAh') != null && (value('driveMin') ?? 0) > 0) ...[
          _metricRow(
            'Расход за вычетом возврата',
            '≈ ${_format(value('driveNetAh'))} А·ч',
          ),
          Text(tr('Вне зарядки, шаг 200 А·ч.'), style: smallText),
        ],
        if (value('specialAh') != null && (value('specialMin') ?? 0) > 0)
          _metricRow(
            'Баланс в режимах 4–5',
            '≈ ${_format(value('specialAh'))} А·ч',
          ),
        if ((value('specialMin') ?? 0) > 0)
          _metricRow('Режимы 4–5', _time(value('specialMin'))),
        const SizedBox(height: 8),
        if (mode == _Metric.distance)
          Text(tr('Шаг пробега 6,4 км.'), style: smallText),
        if (mode == _Metric.charges)
          Text(
            tr('Число зарядок AC по периодам недоступно.'),
            style: smallText,
          ),
        if (mode == _Metric.time)
          Text(tr('Вне зарядки возможен простой.'), style: smallText),
        const SizedBox(height: 10),
      ],
    );
  }

  Widget _metricRow(String title, String number) => Column(
    children: [
      line,
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: _metric(title, number),
      ),
    ],
  );
}

class ArchiveNotice extends StatelessWidget {
  const ArchiveNotice({super.key, required this.received});
  final bool received;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(tr('Архив LBC'), style: section),
      const SizedBox(height: 9),
      Text(
        tr(
          received
              ? 'В архиве пока нет отметок.'
              : 'Нет ответа на запрос 2167.',
        ),
        style: smallText,
      ),
      Text(tr('Возрастные отметки в 1, 2, 3, 5 и 8 лет.'), style: smallText),
    ],
  );
}

/// Health is plotted against elapsed years. Totals belong to intervals
/// of different lengths, so bars use category labels with BOTH endpoints.
class _HistoryPlot extends StatelessWidget {
  const _HistoryPlot({
    required this.metric,
    required this.rows,
    required this.selected,
    required this.years,
    required this.choose,
  });
  final _Metric metric;
  final List<_Series> rows;
  final int selected;
  final List<int> years;
  final ValueChanged<int> choose;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final health = metric == _Metric.health;
      final w = box.maxWidth;
      const inset = 44.0;
      final dx = (w - inset) / _years.length;
      final centers = [
        for (final (i, year) in _years.indexed)
          if (health)
            inset + 10 + (w - inset - 24) * (year - 1) / 7
          else
            inset + dx * (i + .5),
      ];
      double left(int i) => i == 0
          ? math.max(0, centers.first - 23)
          : (centers[i] + centers[i - 1]) / 2;
      double right(int i) => i == centers.length - 1 ? w : left(i + 1);
      void at(double x) {
        for (var i = 0; i < centers.length; i++) {
          if (x <= right(i)) {
            choose(i);
            return;
          }
        }
      }

      const plotHeight = 172.0;
      return SizedBox(
        height: plotHeight + 40,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTapUp: (d) => at(d.localPosition.dx),
          onHorizontalDragUpdate: (d) => at(d.localPosition.dx),
          child: Stack(
            children: [
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: plotHeight,
                child: CustomPaint(
                  painter: _YearsPainter(health, rows, selected, centers),
                ),
              ),
              for (final (i, year) in _years.indexed)
                Positioned(
                  left: left(i),
                  width: right(i) - left(i),
                  bottom: 0,
                  height: 40,
                  child: Semantics(
                    key: ValueKey('checkpoint-$year'),
                    label: tr(
                      years.contains(year)
                          ? _age(year)
                          : '${_age(year)}, нет отметки',
                    ),
                    button: true,
                    enabled: years.contains(year),
                    selected: i == selected,
                    onTap: years.contains(year) ? () => choose(i) : null,
                    excludeSemantics: true,
                    child: Stack(
                      children: [
                        Positioned(
                          left: centers[i] - left(i) - (health ? 13 : dx * .45),
                          width: health ? 26 : dx * .90,
                          top: 4,
                          height: 29,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: selected == i ? ink : Colors.transparent,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 3,
                              ),
                              child: Center(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    tr(
                                      health
                                          ? '$year'
                                          : '${_previous[i]}–$year',
                                    ),
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: selected == i
                                          ? Colors.white
                                          : years.contains(year)
                                          ? ink
                                          : const Color(0xffaaa7a2),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

class _YearsPainter extends CustomPainter {
  _YearsPainter(this.health, this.series, this.selected, this.xs);
  final bool health;
  final List<_Series> series;
  final int selected;
  final List<double> xs;
  @override
  void paint(Canvas canvas, Size size) {
    final all = series.expand((s) => s.data.nonNulls).toList();
    const top = 10.0;
    final bottom = size.height - 5;
    final max = all.isEmpty ? 1.0 : all.reduce(math.max);
    final min = health && all.isNotEmpty ? all.reduce(math.min) : 0.0;
    final range = math.max(max - min, health ? 4.0 : 1.0);
    final tick = const [
      1,
      2,
      4,
      5,
      10,
      20,
      25,
      50,
      100,
      200,
      250,
      500,
      1000,
      2000,
      2500,
      5000,
      10000,
      20000,
      25000,
      50000,
      100000,
    ].firstWhere((s) => s * 4 >= range, orElse: () => (range / 4).ceil());
    final low = health ? math.max(0, (min / tick).floor() * tick) : 0;
    final divisions = math.max(4, ((max - low) / tick).ceil());
    final high = low + tick * divisions;
    double y(double value) =>
        bottom - (bottom - top) * (value - low) / (high - low);
    final grid = Paint()
      ..color = const Color(0xffeae8e5)
      ..strokeWidth = .85;
    for (var k = 0; k <= divisions; k++) {
      final n = low + tick * k;
      final yy = y(n.toDouble());
      final text = n >= 1000000
          ? '${_format(n / 1000000, 1)}м'
          : n >= 10000 && n % 1000 == 0
          ? '${n ~/ 1000}к'
          : _format(n);
      final label = TextPainter(
        text: TextSpan(
          text: tr(text),
          style: const TextStyle(
            color: muted,
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: 42);
      label.paint(canvas, Offset(39 - label.width, yy - label.height / 2));
      canvas.drawLine(Offset(45, yy), Offset(size.width, yy), grid);
    }
    if (!health) {
      final band = (xs[1] - xs[0]) * .68;
      final dx = band / series.length;
      final bar = Paint();
      for (final (i, x) in xs.indexed) {
        for (final (j, row) in series.indexed) {
          final number = row.data[i];
          if (number == null) continue;
          final cx = x - band / 2 + dx * (j + .5);
          final width = math.min(24.0, dx * .83);
          bar.color = row.color.withValues(alpha: i == selected ? 1 : .66);
          if (number == 0) {
            canvas.drawLine(
              Offset(cx - width / 2, bottom),
              Offset(cx + width / 2, bottom),
              bar..strokeWidth = 1.5,
            );
            continue;
          }
          final rect = Rect.fromLTRB(
            cx - width / 2,
            y(number),
            cx + width / 2,
            bottom,
          );
          canvas.drawRRect(
            RRect.fromRectAndCorners(
              rect,
              topLeft: Radius.circular(width / 3),
              topRight: Radius.circular(width / 3),
            ),
            bar,
          );
        }
      }
      return;
    }
    canvas.drawLine(
      Offset(xs[selected], top),
      Offset(xs[selected], bottom),
      Paint()
        ..color = ink.withValues(alpha: .28)
        ..strokeWidth = 1,
    );
    final pen = Paint()
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    for (final row in series) {
      Offset? last;
      for (final (i, n) in row.data.indexed) {
        if (n == null) {
          last = null;
          continue;
        }
        final pos = Offset(xs[i], y(n));
        if (last != null) {
          canvas.drawLine(last, pos, pen..color = row.color);
        }
        last = pos;
      }
    }
    for (final (j, row) in series.indexed) {
      for (final (i, n) in row.data.indexed) {
        if (n == null) continue;
        final pos = Offset(xs[i], y(n));
        final r = (i == selected ? 6.0 : 4.5) - j * .8;
        if (i == selected) {
          canvas.drawCircle(
            pos,
            11,
            pen..color = row.color.withValues(alpha: .14),
          );
        }
        canvas.drawCircle(pos, r + 1.5, pen..color = Colors.white);
        canvas.drawCircle(pos, r, pen..color = row.color);
        if (i != selected) {
          canvas.drawCircle(pos, 1.8, pen..color = Colors.white);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_YearsPainter old) =>
      old.selected != selected || old.series != series || old.health != health;
}
