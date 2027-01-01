import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'battery_run.dart';
import 'glass.dart';
import 'lbc_histogram_data.dart';
import 'theme.dart';
import 'i18n.dart';

part 'thermal_charts.dart';

const _warm = Color(0xffbf4405);
const _navy = Color(0xff165e9b);
const _small = TextStyle(color: muted, fontSize: 13, height: 1.28);
const _digits = TextStyle(
  fontFeatures: [FontFeature.tabularFigures()],
  letterSpacing: -.35,
  fontSize: 15,
  fontWeight: FontWeight.w700,
  color: ink,
);

String _integer(int n) => n.toString().replaceAllMapped(
  RegExp(r'(\d)(?=(\d{3})+$)'),
  (m) => '${m[1]} ',
);
String _clock(ThermalDistribution d, ThermalCount n, {bool compact = false}) {
  final m = d.minutes(n);
  final hours = _integer(m ~/ 60);
  final minutes = (m % 60).toString().padLeft(2, '0');
  if (compact) return '${n.limited ? '≥' : ''}$hours:$minutes';
  final value = m == 0
      ? '0 ч'
      : m < 60
      ? '$m мин'
      : m % 60 == 0
      ? '$hours ч'
      : '$hours ч $minutes мин';
  return n.limited ? '≥ $value' : value;
}

String _percent(double? f) {
  if (f == null) return 'Доля неизвестна';
  if (f == 0 || f == 1) return f == 0 ? '0 %' : '100 %';
  final p = f * 100;
  if (p < .001) return '<0,001 %';
  if (p > 99.99) return '>99,99 %';
  final precision = p < .1
      ? 3
      : (p < 1 || p > 99.9)
      ? 2
      : 1;
  return '${p.toStringAsFixed(precision).replaceFirst('.', ',')} %';
}

Widget _fit(
  String text,
  TextStyle style, {
  Alignment align = Alignment.centerLeft,
  Key? key,
}) => FittedBox(
  fit: BoxFit.scaleDown,
  alignment: align,
  child: Text(tr(text), style: style, key: key),
);

class ThermalShortcut extends StatelessWidget {
  const ThermalShortcut({super.key, required this.runs, required this.open});
  final List<BatteryRun> runs;
  final VoidCallback open;
  @override
  Widget build(BuildContext context) {
    final period = LbcTimePeriod.fromRuns(runs).firstOrNull;
    if (period == null) return const SizedBox.shrink();
    final d = ThermalDistribution(period, LbcTimeTable.hotSoc);
    final hot = d.exposure(38, highSoc: true)!;
    final show = !d.days && d.total.units > 0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Material(
        color: const Color(0xfffeecdd),
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          key: const ValueKey('open-thermal'),
          onTap: open,
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
            child: Row(
              children: [
                const Icon(Icons.thermostat_outlined, color: _warm),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _fit(
                        'Температура за срок службы',
                        _digits.copyWith(fontSize: 17),
                      ),
                      if (show) ...[
                        const SizedBox(height: 6),
                        Text(tr('От 38 °C при SOC от 85 %'), style: _small),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Expanded(
                              child: _fit(
                                _clock(d, hot),
                                _digits.copyWith(fontSize: 20, color: _warm),
                              ),
                            ),
                            if (d.reliableShares)
                              Text(
                                tr(_percent(d.fraction(hot))),
                                style: _digits.copyWith(color: _warm),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                const Icon(Icons.chevron_right_rounded, color: _warm, size: 19),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class LbcTimeHistograms extends StatefulWidget {
  const LbcTimeHistograms({super.key, required this.runs});
  final List<BatteryRun> runs;
  @override
  State<LbcTimeHistograms> createState() => _LbcTimeHistogramsState();
}

class _LbcTimeHistogramsState extends State<LbcTimeHistograms> {
  int? _period;
  bool _hot = true, _soc = true;
  int _storageThreshold = 38, _activeThreshold = 37;

  @override
  void didUpdateWidget(LbcTimeHistograms oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.runs.firstOrNull?.vin != oldWidget.runs.firstOrNull?.vin) {
      _period = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final periods = LbcTimePeriod.fromRuns(widget.runs);
    if (periods.isEmpty) {
      return Column(
        children: [
          SizedBox(height: 18),
          Icon(Icons.hourglass_empty_rounded, color: orange, size: 38),
          SizedBox(height: 12),
          Text(
            tr('Нет данных о времени'),
            style: section,
            textAlign: TextAlign.center,
          ),
          SizedBox(height: 8),
          Text(
            tr('Нужен ответ LBC 2165 или 2167.'),
            style: smallText,
            textAlign: TextAlign.center,
          ),
        ],
      );
    }
    final period =
        periods.where((p) => p.period == _period).firstOrNull ?? periods.first;
    final table = _hot
        ? (_soc ? LbcTimeTable.hotSoc : LbcTimeTable.hot)
        : (_soc ? LbcTimeTable.coldSoc : LbcTimeTable.cold);
    final d = ThermalDistribution(period, table);
    final stamp = period.observation.toLocal();
    final when =
        '${stamp.day.toString().padLeft(2, '0')}.${stamp.month.toString().padLeft(2, '0')}.${stamp.year}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: DropdownButtonHideUnderline(
                child: DropdownButton<LbcTimePeriod>(
                  key: const ValueKey('lbc-time-period'),
                  value: period,
                  isExpanded: true,
                  borderRadius: BorderRadius.circular(19),
                  icon: const Icon(Icons.expand_more_rounded, color: ink),
                  items: [
                    for (final p in periods)
                      DropdownMenuItem(
                        value: p,
                        child: _fit(
                          p.title,
                          section.copyWith(fontSize: 19, color: ink),
                        ),
                      ),
                  ],
                  onChanged: periods.length < 2
                      ? null
                      : (p) => setState(() => _period = p?.period),
                ),
              ),
            ),
            const SizedBox(width: 16),
            Text(tr(when), style: _small),
            IconButton(
              onPressed: () => _explain(context),
              tooltip: tr('Как читать температуру'),
              icon: const Icon(
                Icons.info_outline_rounded,
                color: muted,
                size: 21,
              ),
            ),
          ],
        ),
        if (d.days)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              tr(switch (period.status) {
                LbcTimeStatus.current =>
                  'Текущий период ещё не завершён. Учтены целые сутки.',
                LbcTimeStatus.unknown =>
                  'Возраст неизвестен. Учтены целые сутки.',
                _ => 'Часы пересчитаны из полных суток.',
              }),
              style: _small,
            ),
          ),
        GlassTabs(
          labels: const ['Самый горячий датчик', 'Самый холодный датчик'],
          twoLines: true,
          selected: _hot ? 0 : 1,
          changed: (i) => setState(() => _hot = i == 0),
        ),
        const SizedBox(height: 10),
        GlassTabs(
          labels: const ['Эксплуатация и хранение', 'Работа батареи'],
          twoLines: true,
          selected: _soc ? 0 : 1,
          changed: (i) => setState(() => _soc = i == 0),
        ),
        const SizedBox(height: 14),
        if (d.total.units == 0)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Text(
              tr(
                d.days
                    ? 'В этой таблице нет полных суток.'
                    : 'В этой таблице нет учтённого времени.',
              ),
              style: smallText,
              textAlign: TextAlign.center,
            ),
          )
        else ...[
          _ExposureCard(
            d: d,
            degrees: _soc ? _storageThreshold : _activeThreshold,
            choose: (t) => setState(() {
              if (_soc) {
                _storageThreshold = t;
              } else {
                _activeThreshold = t;
              }
            }),
          ),
          if (d.days || d.total.limited || d.earlierLimit)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                tr(
                  [
                    if (d.days) 'Ноль возможен при неполных сутках.',
                    if (d.total.limited) 'Знак ≥ указывает на предел счётчика.',
                    if (d.earlierLimit) 'В прошлом периоде достигнут предел 255 суток. Часть времени могла перейти сюда.',
                    if (!d.reliableShares) 'Доли недоступны.',
                  ].join(' '),
                ),
                style: _small,
              ),
            ),
          const SizedBox(height: 14),
          _ThermalCharts(
            key: ValueKey((period.period, table, widget.runs.firstOrNull?.vin)),
            d: d,
          ),
        ],
        const SizedBox(height: 12),
        Text(
          tr(
            _soc ? 'Учтены и перерывы между включениями.' : 'Включены поездки, зарядка и простой с работающим контроллером.',
          ),
          style: _small,
        ),
        Text(
          tr('LBC ${period.request} усредняет начало и конец интервала.'),
          style: _small,
        ),
      ],
    );
  }

  void _explain(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 4, 22, 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('Как читать температуру'), style: section),
              for (final (title, description) in const [
                (
                  'Датчики',
                  'В начале и конце интервала LBC берёт самый горячий и самый холодный датчики. Для каждого берёт среднее двух показаний. Краткий пик внутри интервала может не отразиться.',
                ),
                (
                  'Эксплуатация и хранение',
                  'Учитывает и стоянку между включениями. Например, при 40 °C и 36 °C на концах интервала в архив попадёт 38 °C. Заряд также усредняется.',
                ),
                (
                  'Работа батареи',
                  'Время работы контроллера, включая поездки, зарядку и простой. Заряд в этой таблице неизвестен.',
                ),
                (
                  'Доли времени',
                  'За 100 % принято всё учтённое время выбранной таблицы. Время в таблицах пересекается. Складывать их нельзя.',
                ),
                (
                  'Выбор температуры',
                  'Пороги соответствуют границам диапазонов LBC. Они служат для сравнения и не указывают на неисправность.',
                ),
                (
                  'Периоды',
                  'Общий итог LBC записывает в минутах. За периоды сохраняются только целые сутки по каждой ячейке. Остатки могут перейти в следующий период.',
                ),
              ]) ...[
                const SizedBox(height: 16),
                Text(tr(title), style: _digits),
                const SizedBox(height: 3),
                Text(tr(description), style: smallText),
              ],
              const SizedBox(height: 20),
              action('Готово', () => Navigator.of(ctx).pop()),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExposureCard extends StatelessWidget {
  const _ExposureCard({
    required this.d,
    required this.degrees,
    required this.choose,
  });
  final ThermalDistribution d;
  final int degrees;
  final ValueChanged<int> choose;
  @override
  Widget build(BuildContext context) {
    final all = d.exposure(degrees)!;
    final high = d.exposure(degrees, highSoc: true);
    final main = high ?? all;
    final share = d.fraction(main);
    final zeroDays = d.days && main.units == 0;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(
          colors: [Color(0xffffe1c8), Color(0xfffff2e7), Colors.white],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border.all(color: const Color(0xfff9dfcb)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.thermostat_rounded, size: 22, color: _warm),
                const SizedBox(width: 4),
                Expanded(
                  child: _fit(
                    d.withSoc ? 'SOC от 85 %' : 'Время работы',
                    _digits.copyWith(fontSize: 17),
                  ),
                ),
                const SizedBox(width: 8),
                PopupMenuButton<int>(
                  key: const ValueKey('thermal-threshold'),
                  tooltip: tr('Выбрать температуру'),
                  initialValue: degrees,
                  onSelected: choose,
                  itemBuilder: (_) => [
                    for (final t in d.thresholds)
                      PopupMenuItem(value: t, child: Text(tr('От $t °C'))),
                  ],
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      children: [
                        Text(
                          tr('От $degrees °C'),
                          style: _digits.copyWith(color: _warm),
                        ),
                        const Icon(
                          Icons.expand_more_rounded,
                          size: 18,
                          color: _warm,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _fit(
                    zeroDays ? '0 полных суток' : _clock(d, main),
                    headline.copyWith(fontSize: 30),
                    key: const ValueKey('thermal-highlight'),
                  ),
                ),
                if (share != null && !zeroDays) ...[
                  const SizedBox(width: 10),
                  Text(
                    tr(_percent(share)),
                    style: _digits.copyWith(fontSize: 17, color: _warm),
                    key: const ValueKey('thermal-share'),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 4),
            _fit('Всего учтено ${_clock(d, d.total)}', _small),
            if (high != null) ...[
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 11),
                child: Divider(height: 1, color: Color(0x20bb4b02)),
              ),
              Row(
                children: [
                  Expanded(
                    child: _fit(
                      'Всего от $degrees °C',
                      _small.copyWith(color: ink),
                    ),
                  ),
                  const SizedBox(width: 7),
                  Flexible(
                    child: _fit(
                      _clock(d, all),
                      _digits,
                      align: Alignment.centerRight,
                    ),
                  ),
                  if (d.reliableShares) ...[
                    const SizedBox(width: 9),
                    Text(
                      tr(_percent(d.fraction(all))),
                      style: _digits.copyWith(color: _warm, fontSize: 13),
                    ),
                  ],
                ],
              ),
            ] else ...[
              const SizedBox(height: 6),
              Text(
                tr('Поездки, зарядка и простой с активным контроллером.'),
                style: _small,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
