import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'glass.dart';
import 'theme.dart';
import 'i18n.dart';

const _low = Color(0xff1466c3);
const _middle = Color(0xff849199);
const _high = Color(0xffd55109);
const _figures = TextStyle(
  color: ink,
  fontSize: 16,
  fontWeight: FontWeight.w700,
  fontFeatures: [FontFeature.tabularFigures()],
);

String _decimal(num value) => value
    .toStringAsFixed(2)
    .replaceFirst(RegExp(r'\.?0+$'), '')
    .replaceFirst('.', ',');

String _signed(num value) {
  if (value == 0) return '0';
  return '${value > 0 ? '+' : '−'}${_decimal(value.abs())}';
}

class CellChart extends StatefulWidget {
  const CellChart({super.key, required this.height, required this.millivolts})
    : assert(millivolts.length == 0 || millivolts.length == 96);
  final double height;
  final List<int> millivolts;
  @override
  State<CellChart> createState() => _CellChartState();
}

class _CellChartState extends State<CellChart> {
  int _index = 0;
  bool _relative = false;
  bool? _lastExtreme;

  void _select(int index, {bool? low, bool feedback = true}) {
    if (_index == index && _lastExtreme == low) return;
    if (feedback && _index != index) HapticFeedback.selectionClick();
    setState(() {
      _index = index;
      _lastExtreme = low;
    });
  }

  void _step(int delta) => _select((_index + delta) % widget.millivolts.length);

  @override
  Widget build(BuildContext context) {
    // Capture one immutable frame. An adapter may reuse the list on refresh.
    final values = List<int>.unmodifiable(widget.millivolts);
    final mode = GlassTabs(
      labels: const ['мВ', '± от среднего'],
      weights: const [36, 64],
      selected: _relative ? 1 : 0,
      changed: (mode) => setState(() => _relative = mode == 1),
    );
    // A missing frame has no synthetic bars. Preserve selection, mode and
    // the space taken by the controls, plot, axis, legend and footer.
    const controlHeight = 48.0, axisHeight = 17.0, legendHeight = 18.0;
    const summaryHeight = 22.0, extremaHeight = 62.0;
    if (values.isEmpty) {
      return Column(
        children: [
          mode,
          SizedBox(
            height:
                4 +
                controlHeight +
                widget.height +
                axisHeight +
                6 +
                legendHeight +
                9 +
                summaryHeight +
                10 +
                extremaHeight,
            child: Center(
              child: Text(tr('Нет показаний ячеек'), style: smallText),
            ),
          ),
        ],
      );
    }
    final min = values.reduce(math.min);
    final max = values.reduce(math.max);
    final mean = values.reduce((a, b) => a + b) / values.length;
    final value = values[_index];
    final delta = value - mean;
    final scale = _Scale(min, max, mean, _relative);

    Widget extreme(bool low) {
      final voltage = low ? min : max;
      final matches = [
        for (final (i, v) in values.indexed)
          if (v == voltage) i,
      ];
      final position = matches.indexOf(_index);
      final displayed = math.max(0, position);
      final label = low ? 'Минимум' : 'Максимум';
      final color = low ? _low : _high;
      final selected = position >= 0;
      final group = matches[displayed] + 1;
      final count = matches.length > 1
          ? '${displayed + 1}/${matches.length}'
          : '';
      return Expanded(
        child: Semantics(
          button: true,
          selected: selected,
          label: tr('$label, группа №$group, $voltage мВ'),
          hint: trOptional(count.isEmpty ? null : 'Показать следующую группу, $count'),
          child: Material(
            color: color.withValues(alpha: selected ? .105 : .05),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(15),
              side: BorderSide(
                color: color.withValues(alpha: selected ? .4 : .12),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: ValueKey(low ? 'cell-min' : 'cell-max'),
              onTap: () {
                final next = _lastExtreme == low && selected
                    ? (position + 1) % matches.length
                    : 0;
                _select(matches[next], low: low);
              },
              child: ExcludeSemantics(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 8,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Row(
                            children: [
                              Icon(
                                low ? Icons.south_rounded : Icons.north_rounded,
                                color: color,
                                size: 15,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                tr('$label №$group'),
                                style: _figures.copyWith(
                                  fontSize: 13,
                                  color: color,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Row(
                            children: [
                              Text(tr('$voltage мВ'), style: _figures),
                              if (count.isNotEmpty) ...[
                                const SizedBox(width: 8),
                                Text(
                                  tr(count),
                                  style: smallText.copyWith(fontSize: 12),
                                ),
                              ],
                            ],
                          ),
                        ),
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        mode,
        const SizedBox(height: 4),
        SizedBox(
          height: controlHeight,
          child: Row(
            children: [
              IconButton(
                tooltip: tr('Предыдущая группа'),
                onPressed: () => _step(-1),
                icon: const Icon(Icons.chevron_left_rounded),
                color: ink,
              ),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    children: [
                      Text(
                        tr('Группа №${_index + 1}'),
                        style: _figures.copyWith(fontSize: 15),
                      ),
                      const SizedBox(width: 13),
                      Column(
                        children: [
                          Text(tr('$value мВ'), style: _figures),
                          Text(
                            tr('${_signed(delta)} мВ'),
                            style: _figures.copyWith(
                              fontSize: 13,
                              color: delta < 0
                                  ? _low
                                  : delta > 0
                                  ? _high
                                  : muted,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: tr('Следующая группа'),
                onPressed: () => _step(1),
                icon: const Icon(Icons.chevron_right_rounded),
                color: ink,
              ),
            ],
          ),
        ),
        Row(
          children: [
            SizedBox(
              width: 38,
              height: widget.height,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final tick in scale.ticks)
                    SizedBox(
                      height: 16,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          tr(_relative ? _signed(tick) : _decimal(tick)),
                          style: _figures.copyWith(
                            color: tick == 0 ? ink : muted,
                            fontSize: 11,
                            fontWeight: tick == 0
                                ? FontWeight.w800
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 7),
            Expanded(
              child: LayoutBuilder(
                builder: (_, box) {
                  void pick(double x, {bool feedback = false}) {
                    final index = (x / box.maxWidth * values.length).floor();
                    _select(
                      index.clamp(0, values.length - 1),
                      feedback: feedback,
                    );
                  }

                  String description(int index) {
                    final reading = values[index];
                    return '№${index + 1}, $reading мВ, ${_signed(reading - mean)} мВ от среднего';
                  }

                  return Semantics(
                    label: tr(
                      _relative
                          ? 'Отклонение от среднего'
                          : 'Напряжение группы',
                    ),
                    value: tr(description(_index)),
                    increasedValue: description((_index + 1) % values.length),
                    decreasedValue: description((_index - 1) % values.length),
                    onIncrease: () => _step(1),
                    onDecrease: () => _step(-1),
                    child: GestureDetector(
                      key: const ValueKey('cell-bars'),
                      behavior: HitTestBehavior.opaque,
                      onTapUp: (e) => pick(e.localPosition.dx, feedback: true),
                      onHorizontalDragStart: (e) => pick(e.localPosition.dx),
                      onHorizontalDragUpdate: (e) => pick(e.localPosition.dx),
                      child: SizedBox(
                        height: widget.height,
                        width: double.infinity,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: CustomPaint(
                            painter: _Bars(values, _index, scale),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(width: 5),
          ],
        ),
        SizedBox(
          height: axisHeight,
          child: Padding(
            padding: const EdgeInsets.only(left: 45, right: 5),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (final group in const [1, 24, 48, 72, 96])
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      tr('$group'),
                      style: smallText.copyWith(fontSize: 11),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: legendHeight,
          child: min == max ? null : const _VoltageLegend(),
        ),
        const SizedBox(height: 9),
        SizedBox(
          height: summaryHeight,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _summary('Среднее', '${_decimal(mean)} мВ'),
              const SizedBox(width: 8),
              _summary('Разброс', '${max - min} мВ'),
            ],
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: extremaHeight,
          child: min == max
              ? Center(
                  child: Text(
                    tr('Все группы по $min мВ'),
                    textAlign: TextAlign.center,
                    style: smallText,
                  ),
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    extreme(true),
                    const SizedBox(width: 8),
                    extreme(false),
                  ],
                ),
        ),
      ],
    );
  }
}

class _VoltageLegend extends StatelessWidget {
  const _VoltageLegend();

  @override
  Widget build(BuildContext context) {
    Widget end(String text, Color color, Alignment alignment) => Expanded(
      flex: 4,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: alignment,
        child: Text(
          tr(text),
          style: TextStyle(
            color: color,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );

    return Semantics(
      container: true,
      excludeSemantics: true,
      label: tr(
        'Синий цвет означает напряжение ниже среднего, серый соответствует среднему, оранжевый выше среднего.',
      ),
      child: Row(
        children: [
          end('Ниже среднего', _low, Alignment.centerLeft),
          const Expanded(
            flex: 3,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 6),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.all(Radius.circular(3)),
                  gradient: LinearGradient(colors: [_low, _middle, _high]),
                ),
                child: SizedBox(height: 5),
              ),
            ),
          ),
          end('Выше среднего', _high, Alignment.centerRight),
        ],
      ),
    );
  }
}

Widget _summary(String label, String value) => Flexible(
  child: FittedBox(
    fit: BoxFit.scaleDown,
    child: Row(
      children: [
        Text(tr(label), style: smallText.copyWith(fontSize: 13)),
        const SizedBox(width: 5),
        Text(tr(value), style: _figures.copyWith(fontSize: 14)),
      ],
    ),
  ),
);

class _Scale {
  _Scale(this.min, this.max, this.mean, this.relative) {
    // Five evenly spaced grid lines. Relative mode stays symmetric, even
    // with an outlier or 96 identical readings.
    if (relative) {
      final limit = math.max(mean - min, max - mean);
      final half = math.max(1, (limit * 2).ceil() / 2);
      top = half.toDouble();
      bottom = -top;
    } else {
      final step = ((max - min + 2) / 4).ceil();
      bottom = ((min + max) / 2).floorToDouble() - step * 2;
      top = bottom + step * 4;
    }
  }
  final int min, max;
  final double mean;
  final bool relative;
  late final double bottom, top;
  List<double> get ticks => [
    for (var i = 0; i <= 4; i++) top - (top - bottom) * i / 4,
  ];
  double y(double value, double h) => h * (top - value) / (top - bottom);

  Color color(int value) {
    if (value == mean) return _middle;
    final below = value < mean;
    final distance = below ? mean - min : max - mean;
    final ratio = (value - mean).abs() / distance;
    return Color.lerp(_middle, below ? _low : _high, ratio)!;
  }
}

class _Bars extends CustomPainter {
  _Bars(this.data, this.selected, this.scale);
  final List<int> data;
  final int selected;
  final _Scale scale;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = const Color(0x22483421)
      ..strokeWidth = .65;
    for (final tick in scale.ticks) {
      final y = scale.y(tick, size.height);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    final dx = size.width / data.length;
    final x = dx * (selected + .5);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(x - 5, -3, 10, size.height + 6),
        const Radius.circular(5),
      ),
      Paint()..color = ink.withValues(alpha: .065),
    );
    final anchor = scale.relative ? scale.y(0, size.height) : size.height;
    final bar = Paint()
      ..strokeWidth = math.max(dx * .75, 1)
      ..strokeCap = StrokeCap.round;
    double yAt(int v) =>
        scale.y(scale.relative ? v - scale.mean : v.toDouble(), size.height);
    for (final (i, value) in data.indexed) {
      final center = dx * (i + .5);
      final y = yAt(value);
      bar.color = scale.color(value);
      canvas.drawLine(Offset(center, anchor), Offset(center, y), bar);
    }
    final baseline = scale.y(scale.relative ? 0 : scale.mean, size.height);
    if (scale.relative) {
      canvas.drawLine(
        Offset(0, baseline),
        Offset(size.width, baseline),
        Paint()
          ..color = ink.withValues(alpha: .65)
          ..strokeWidth = 1.1,
      );
    } else {
      final guide = Paint()
        ..color = ink.withValues(alpha: .55)
        ..strokeWidth = .85;
      for (double i = 0; i < size.width; i += 6) {
        canvas.drawLine(Offset(i, baseline), Offset(i + 3, baseline), guide);
      }
    }
    final spot = Offset(x, yAt(data[selected]));
    final color = scale.color(data[selected]);
    canvas.drawCircle(spot, 7, Paint()..color = color.withValues(alpha: .22));
    canvas.drawCircle(spot, 4.7, Paint()..color = Colors.white);
    canvas.drawCircle(spot, 3.2, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_Bars old) =>
      old.selected != selected ||
      old.scale.relative != scale.relative ||
      !listEquals(old.data, data);
}
