import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'battery_run.dart';
import 'theme.dart';
import 'ze1.dart';
import 'i18n.dart';

part 'lbc_years.dart';

String _format(num? n, [int digits = 0]) {
  if (n == null) return '—';
  final parts = n.toStringAsFixed(digits).split('.');
  parts.first = parts.first.replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+$)'),
    (m) => '${m[1]} ',
  );
  return parts.join(',');
}

String _time(num? n) {
  if (n == null) return '—';
  final minutes = n.toInt();
  return '${_format(minutes ~/ 60)} ч ${minutes % 60} мин';
}

String _date(BatteryRun r) => [
  r.start.day,
  r.start.month,
  r.start.year,
].map((n) => n.toString().padLeft(2, '0')).join('.');

Widget _metric(
  String label,
  String value, {
  double? fraction,
  Color color = orange,
}) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 6),
  child: Column(
    children: [
      Row(
        children: [
          Expanded(flex: 5, child: Text(tr(label))),
          const SizedBox(width: 8),
          Flexible(
            flex: 4,
            child: Align(
              alignment: Alignment.centerRight,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  tr(value),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      if (fraction != null) ...[
        const SizedBox(height: 6),
        LinearProgressIndicator(
          value: fraction,
          color: color,
          backgroundColor: rule,
          minHeight: 6,
          borderRadius: BorderRadius.circular(4),
        ),
      ],
    ],
  ),
);

Widget _charges(Map<String, num> v, [String suffix = '']) {
  final ac = v['acMin$suffix'], dc = v['dcMin$suffix'];
  final total = ac == null || dc == null ? 0 : ac + dc;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (ac != null)
        _metric(
          'Зарядка AC',
          _time(ac),
          fraction: total > 0 ? ac / total : null,
        ),
      if (dc != null)
        _metric(
          'Зарядка DC',
          _time(dc),
          fraction: total > 0 ? dc / total : null,
          color: ink,
        ),
      if (total > 0) Text(tr('Доли времени AC и DC'), style: smallText),
      if (v['specialMin$suffix'] != null)
        _metric('Режимы 4–5', _time(v['specialMin$suffix'])),
      if (v['driveMin$suffix'] != null)
        _metric('Вне зарядки', _time(v['driveMin$suffix'])),
    ],
  );
}

/// Keep every comparison on the same scan, even if a more recent scan
/// has incomplete pages. Do not mix in values from manual observations.
class LbcTotals extends StatelessWidget {
  const LbcTotals(this.run, {super.key});
  final BatteryRun run;
  @override
  Widget build(BuildContext context) {
    final v = run.values;
    final age = v['elapsedMin'],
        km = v['lbcKm'],
        odo = v['odo'],
        counter = v['lbcCounter'];
    final drops = v['dropCount'], delta = v['dropKm'];
    final difference =
        odo != null && counter != null && delta != null && counter < 0xfffffe
        ? counter - odo - delta
        : null;
    final hasTime = v.containsKey('acMin') || v.containsKey('dcMin');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 22),
        Text(tr('Память контроллера'), style: section),
        Text(tr(_date(run)), style: smallText),
        if (km != null) ...[
          _metric('Пробег по LBC', '${_format(km)} км'),
          Text(tr('За время работы этого блока.'), style: smallText),
        ],
        if (age != null)
          _metric(
            'Время учёта LBC',
            '${_format(age ~/ 1440)} д ${(age ~/ 60) % 24} ч',
          ),
        if (v['hvRelaySessions'] case final count?) ...[
          _metric(
            'Сеансы с замыканием контактора ВВБ',
            "${count == 65535 ? '≥ ' : ''}${_format(count)}",
          ),
          Text(tr('Включая зарядку'), style: smallText),
        ],
        if (hasTime) ...[
          const SizedBox(height: 8),
          line,
          _charges(v),
          if (v['driveMin'] != null)
            Text(tr('Вне зарядки возможен простой.'), style: smallText),
          if (v['specialMin'] != null)
            Text(tr('Назначение режимов 4 и 5 неизвестно.'), style: smallText),
        ],
        if (drops != null || counter != null) ...[
          const SizedBox(height: 14),
          line,
          if (odo != null) _metric('Одометр панели', '${_format(odo)} км'),
          if (counter != null)
            _metric(
              'С учётом снижений',
              '${counter == 0xfffffe ? '≥ ' : ''}${_format(counter)} км',
            ),
          if (drops != null) ...[
            _metric(
              'Число снижений',
              '${drops == 255 ? '≥ ' : ''}${_format(drops)}',
            ),
            _metric(
              'Сумма снижений',
              delta == null
                  ? '—'
                  : '${delta == 999999 ? '≥ ' : ''}${_format(delta)} км',
            ),
            if (difference != null)
              _metric('Расхождение', '${_format(difference)} км'),
            if (drops > 0)
              Text(tr('Даты и причины неизвестны.'), style: smallText),
            if (delta == 999999 || drops == 255)
              Text(tr('Достигнут предел счётчика.'), style: smallText),
          ],
        ],
        if (v['driveMeanKw'] != null ||
            v['dcMeanKw'] != null ||
            v['specialMeanKw'] != null)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(tr('Оценка мощности')),
            children: [
              for (final (mode, label) in const [
                ('drive', 'Поездка'),
                ('dc', 'DC'),
                ('special', 'Режимы 4–5'),
              ])
                if (v['${mode}MeanKw'] != null)
                  _metric(label, '${_format(v['${mode}MeanKw'], 2)} кВт'),
              if (v['dcEstimateKwh'] != null)
                _metric(
                  'Энергия DC',
                  '≈ ${_format(v['dcEstimateKwh'], 1)} кВт ч',
                ),
              Text(
                tr('Шкала требует проверки. Направление тока неизвестно.'),
                style: smallText,
              ),
            ],
          ),
        if (v['driveNetAh'] != null || v['specialAh'] != null)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(tr('Накопленный заряд, А ч')),
            children: [
              if (v['driveNetAh'] != null)
                _metric('Режим поездки', _format(v['driveNetAh'], 1)),
              if (v['specialAh'] != null)
                _metric('Режимы 4–5', _format(v['specialAh'], 1)),
              Text(tr('Шкала предварительная.'), style: smallText),
              if (v['driveNetAh'] != null)
                Text(tr('Учтён возврат заряда в поездках.'), style: smallText),
            ],
          ),
      ],
    );
  }
}
