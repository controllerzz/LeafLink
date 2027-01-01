import 'package:flutter/material.dart';

import 'battery_run.dart';
import 'histograms.dart';
import 'theme.dart';
import 'i18n.dart';

String _count(num? n, [String unit = '']) {
  if (n == null) return '—';
  final value = n.toInt().toString().replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+$)'),
    (m) => '${m[1]} ',
  );
  return value + unit;
}

String _duration(num? minutes) => minutes == null
    ? '—'
    : "${_count(minutes ~/ 60)} ч ${(minutes.toInt() % 60).toString().padLeft(2, '0')} мин";

/// A trip produces both a SOC and a temperature entry. Use exactly one
/// complete start table from the newest usable scan, even if a newer
/// table only has SOC. Never combine bins from different snapshots.
int? tripStarts(Iterable<BatteryRun> runs) {
  for (final r in runs) {
    if (!r.values.containsKey('driveStart0') &&
        !r.values.containsKey('driveSoc0')) {
      continue;
    }
    final tables = RunHistograms.controller([r]).bins;
    final bins =
        tables[HistogramMetric.driveStart] ?? tables[HistogramMetric.driveSoc];
    if (bins != null) return bins.reduce((a, b) => a + b);
  }
  return null;
}

class VehicleStatistics extends StatelessWidget {
  const VehicleStatistics({
    super.key,
    required this.run,
    required this.records,
  });
  final BatteryRun run;
  final List<BatteryRun> records;

  @override
  Widget build(BuildContext context) {
    final stats = BatteryStats([
      run,
      if (run.vin != null)
        ...records.where(
          (r) =>
              r.key != run.key && r.vin == run.vin && r.kind != RunKind.manual,
        ),
    ]);
    final trips = stats.runs.where(
      (r) => r.kind == RunKind.trip && r.complete && r.hasData,
    );
    final seconds = trips.fold<double>(0, (n, r) => n + r.observedSeconds);
    final starts = tripStarts(stats.runs);
    final drops = stats.last('dropCount'), km = stats.last('dropKm');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 18),
        Text(tr('Пробег и поездки'), style: section),
        const SizedBox(height: 10),
        StatsCard([
          ('Приборная панель', _count(stats.last('odo'), ' км')),
          ('Батарея LBC', _count(stats.last('lbcKm'), ' км')),
          ('Пуски READY', _count(stats.last('readyCount'))),
          ('Зажигание SBW*', _count(stats.last('ignitionCount'))),
          ('Начала поездок LBC', _count(starts)),
          ('Вне зарядки LBC', _duration(stats.last('driveMin'))),
          ('Снижений пробега', '${drops == 255 ? '≥ ' : ''}${_count(drops)}'),
          ('Снижение всего', '${km == 999999 ? '≥ ' : ''}${_count(km, ' км')}'),
        ]),
        const SizedBox(height: 6),
        Text(
          tr(
            'Пуски поездок по гистограмме LBC. Время вне зарядки включает простой.',
          ),
          style: smallText,
        ),
        Text(
          tr('* Счётчик зажигания SBW 963 экспериментальный.'),
          style: smallText,
        ),
        const SizedBox(height: 14),
        ChargeStatistics(stats: stats),
        const SizedBox(height: 14),
        StatsCard([
          ('Сохранено поездок', _count(trips.length)),
          ('Время замеров', seconds > 0 ? _duration(seconds / 60) : '—'),
        ]),
      ],
    );
  }
}

class ChargeStatistics extends StatelessWidget {
  const ChargeStatistics({super.key, required this.stats});
  final BatteryStats stats;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(tr('Сеансы зарядки'), style: section),
      const SizedBox(height: 10),
      StatsCard([
        ('AC по VCM', _count(stats.last('vcmAc'))),
        ('DC по VCM', _count(stats.last('vcmDc'))),
        ('AC по LBC', _count(stats.last('ac'))),
        ('DC по LBC', _count(stats.last('dc'))),
        ('Время AC по LBC', _duration(stats.last('acMin'))),
        ('Время DC по LBC', _duration(stats.last('dcMin'))),
      ]),
    ],
  );
}

class StatsCard extends StatelessWidget {
  StatsCard(this.rows, {super.key}) : assert(rows.length.isEven);
  final List<(String, String)> rows;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(20),
      color: Colors.white,
      border: Border.all(color: rule, width: .75),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Column(
        children: [
          for (int i = 0; i < rows.length; i += 2) ...[
            if (i != 0) line,
            Row(
              children: [
                for (final (label, value) in rows.skip(i).take(2))
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(2, 10, 4, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                            height: 19,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(tr(label), style: smallText),
                            ),
                          ),
                          SizedBox(
                            height: 26,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                tr(value),
                                style: section.copyWith(fontSize: 19),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    ),
  );
}
