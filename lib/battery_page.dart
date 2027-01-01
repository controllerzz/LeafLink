import 'package:flutter/material.dart';

import 'glass.dart';
import 'battery_trends.dart';
import 'lbc_counters.dart';
import 'trends_page.dart';
import 'lbc_archive.dart';
import 'lbc_date.dart';
import 'lbc_histograms.dart';
import 'battery_dashboard.dart';
import 'vehicle_statistics.dart';
import 'vehicle_view.dart' show VehicleFrame;
import 'battery_run.dart';
import 'histograms.dart';
import 'isolation_scale.dart';
import 'manual_reading.dart';
import 'run_details.dart';
import 'session.dart';
import 'settings.dart' show IsolationPicker;
import 'temperature_sensors.dart';
import 'theme.dart';
import 'trip_panel.dart' show hasSensorReadings;
import 'i18n.dart';

part 'battery_readings.dart';

String _day(DateTime d) => '${_pad(d.day)}.${_pad(d.month)}.${d.year}';
String _pad(int n) => n.toString().padLeft(2, '0');
String _clock(DateTime d) => '${_pad(d.hour)}:${_pad(d.minute)}';
String _number(num? n, [int digits = 1, String suffix = '']) {
  if (n == null) return '—';
  final parts = n.toStringAsFixed(digits).split('.');
  var whole = parts.first.replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+$)'),
    (m) => '${m[1]} ',
  );
  if (parts.length == 2) whole += ',${parts[1]}';
  return '$whole$suffix';
}

String _duration(double seconds) {
  final time = Duration(seconds: seconds.floor());
  return '${time.inHours} ч ${_pad(time.inMinutes % 60)} мин ${_pad(time.inSeconds % 60)} с';
}

class BatteryPage extends StatefulWidget {
  const BatteryPage({super.key, required this.session, this.charts});
  final VoidCallback? charts;
  final LeafSession session;
  @override
  State<BatteryPage> createState() => BatteryPageState();
}

class BatteryPageState extends State<BatteryPage> {
  int _tab = 0;
  bool _temperature = false;
  final _scroll = ScrollController();
  void select(int n, {bool temperature = false}) {
    _temperature = temperature;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() => _tab = n);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final manual = await manualReading(
      context,
      vin: widget.session.selectedVin,
    );
    if (manual == null || !mounted) return;
    await widget.session.addManual(manual);
    if (mounted) select(3);
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final runs = session.runs;
    const names = ['Сводка', 'По годам', 'Гистограммы', 'Сеансы'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: 48,
                child: Row(
                  children: [
                    Expanded(child: Text(tr('Батарея'), style: headline)),
                    IconButton(
                      onPressed: session.active || session.closing
                          ? null
                          : _add,
                      tooltip: tr('Добавить замер'),
                      icon: const Icon(
                        Icons.add_circle_outline,
                        color: orange,
                        size: 29,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              GlassTabs(
                labels: names,
                weights: const [18, 23, 33, 19],
                selected: _tab,
                changed: select,
              ),
              const SizedBox(height: 6),
            ],
          ),
        ),
        if (session.storageWarning != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: Text(tr(session.storageWarning!), style: smallText),
          ),
        Expanded(
          child: ListView.builder(
            key: ValueKey('battery-$_tab'),
            controller: _scroll,
            padding: EdgeInsets.fromLTRB(20, 20, 20, 24 + glassInset(context)),
            itemCount: _tab == 3 ? runs.length + 1 : 1,
            itemBuilder: (context, index) {
              final counters = session.selectedVin == null
                  ? null
                  : () => openTrends(
                      context,
                      session,
                      initial: TrendMetric.calendar,
                    );
              if (_tab == 0) {
                final current = session.reading;
                final live = current != null
                    ? current.vin == session.selectedVin
                    : session.phase == LinkPhase.connected;
                return _Summary(
                  session: session,
                  stats: BatteryStats(runs),
                  counters: counters,
                  charts: widget.charts,
                  observations: live ? [?current] : runs,
                  current: live ? current : null,
                  archive: () => select(3),
                  temperature: () => select(2, temperature: true),
                );
              }
              if (_tab == 1) {
                return _Years(stats: BatteryStats(runs), counters: counters);
              }
              if (_tab == 2) {
                return Histograms(runs: runs, showTemperature: _temperature);
              }
              if (index == 0) return runs.isEmpty ? const _Empty() : line;
              final run = runs[index - 1];
              final live = run == session.reading;
              final monitoring = live && run.kind == RunKind.scan;
              final v = run.values;
              final secondary = [
                if (run.kind != RunKind.manual) _clock(run.start),
                if (live && run.kind.recording)
                  'идёт запись'
                else if (!run.complete && run.kind.recording)
                  'прервано',
                if (!run.kind.recording && v['soh'] != null)
                  'SOH ${_number(v['soh'], 2, '%')}'
                else if (run.kind.recording)
                  '${run.end.difference(run.start).inMinutes} мин'
                else if (v['odo'] != null)
                  _number(v['odo'], 0, ' км'),
                if (run.kind != RunKind.manual && run.hasIsolationSource)
                  'Изоляция ${run.isolationSource.label}${run.isolationMohm == null ? ', нет замера' : ''}',
              ].join(', ');
              return Column(
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    minLeadingWidth: 20,
                    horizontalTitleGap: 12,
                    leading: Icon(switch (run.kind) {
                      RunKind.manual => Icons.edit_note_rounded,
                      RunKind.scan => Icons.monitor_heart_outlined,
                      RunKind.trip => Icons.directions_car_outlined,
                      RunKind.ac => Icons.electrical_services,
                      RunKind.dc => Icons.bolt,
                    }, color: orange),
                    title: Text(
                      tr(monitoring ? 'Подключено' : run.kind.label),
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 17,
                      ),
                    ),
                    subtitle: Text(
                      tr(
                        '${_day(run.start)}${secondary.isEmpty ? '' : ', $secondary'}',
                      ),
                      style: smallText,
                    ),
                    trailing: const Icon(Icons.chevron_right, size: 19),
                    onTap: () => showRun(context, session, run),
                  ),
                  line,
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(vertical: 28),
    child: Column(
      children: [
        SizedBox(width: 142, child: BatteryDrawing()),
        SizedBox(height: 10),
        Text(tr('Нет замеров'), style: section),
      ],
    ),
  );
}

Widget _heading(String name, {Widget? button}) => Padding(
  padding: const EdgeInsets.only(top: 21, bottom: 9),
  child: Row(
    children: [
      Expanded(child: Text(tr(name), style: section)),
      ?button,
    ],
  ),
);

Widget _readingLine(String text, TextStyle style, {bool right = false}) =>
    Builder(
      builder: (context) => SizedBox(
        height:
            MediaQuery.textScalerOf(context).scale(style.fontSize!) *
            (style.height ?? 1.25),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: right ? Alignment.centerRight : Alignment.centerLeft,
          child: Text(tr(text), style: style),
        ),
      ),
    );

Widget _row(
  String title,
  String value, {
  String? note,
  Color? valueColor,
  Widget? scale,
}) => Column(
  children: [
    Padding(
      padding: EdgeInsets.only(top: 11, bottom: scale == null ? 11 : 3),
      child: Row(
        children: [
          Expanded(
            flex: 6,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr(title),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (note != null)
                  Text(tr(note), style: smallText.copyWith(fontSize: 12)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 4,
            child: _readingLine(
              value,
              TextStyle(
                color: valueColor,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
              right: true,
            ),
          ),
        ],
      ),
    ),
    if (scale != null)
      Padding(padding: const EdgeInsets.only(bottom: 9), child: scale),
    line,
  ],
);

class _Summary extends StatelessWidget {
  const _Summary({
    required this.session,
    required this.stats,
    required this.observations,
    required this.current,
    required this.archive,
    required this.temperature,
    required this.counters,
    required this.charts,
  });
  final BatteryStats stats;
  final LeafSession session;
  final List<BatteryRun> observations;
  final BatteryRun? current;
  final VoidCallback archive, temperature;
  final VoidCallback? counters, charts;
  String? _source(String key) {
    final run = stats.latest(key);
    if (run == null) return null;
    return '${_day(run.start)}, ${run.kind == RunKind.manual
        ? 'вручную'
        : key == 'odo'
        ? 'приборная панель'
        : 'LBC'}';
  }

  @override
  Widget build(BuildContext context) {
    if (stats.runs.isEmpty) return const _Empty();
    final d = stats.distance;
    final snapshot = stats.runs
        .where(
          (r) =>
              r.kind == RunKind.scan &&
              (r.pages.containsKey('2169') ||
                  r.pages.containsKey('2165') ||
                  r.pages.containsKey('210C')),
        )
        .firstOrNull;
    final live = current;
    final sensors =
        live ??
        observations
            .where(
              (r) => r.values['temp'] != null || hasSensorReadings(r.values),
            )
            .firstOrNull;
    final model = stats.latest('sohBase');
    final losses = model == null ? null : LbcCounters.from(model);
    String? lossSource(String key, int? raw) {
      final label = _source(key);
      if (raw == null || stats.latest(key) != model) return label;
      return '$label, код $raw';
    }

    final relay = stats.latest('hvRelaySessions');
    final sessions = live?.relaySessions ?? relay?.relaySessions;
    final latestHealth =
        live ??
        stats.runs
            .where(
              (r) => ['soh', 'hx', 'ah', 'packAh'].any(r.values.containsKey),
            )
            .firstOrNull;
    final reading =
        live ??
        stats.runs
            .where(
              (r) =>
                  r.kind != RunKind.manual &&
                  [
                    'soc',
                    'volts',
                    'relayState',
                    'delta',
                  ].any(r.values.containsKey),
            )
            .firstOrNull ??
        latestHealth;
    final frame = VehicleFrame(
      reading,
      live: live != null,
      stale: live != null && session.cellsStale,
      now: DateTime.now(),
    );
    final commissioningDate = stats.runs
        .where((r) => r.kind == RunKind.scan)
        .map(LbcDate.commissioned)
        .nonNulls
        .firstOrNull;
    final commissioning = stats.runs
        .where((r) => r.kind == RunKind.scan)
        .map(LbcDate.estimate)
        .nonNulls
        .firstOrNull;
    final isolation =
        live ?? observations.where((r) => r.hasIsolationSource).firstOrNull;
    final controllerDistance = stats.latest('lbcKm');
    final decreases = stats.decreases;
    final observed = stats.runs.fold<double>(
      0,
      (n, r) => n + r.observedSeconds,
    );
    final hasPair =
        stats.runs.where((r) => r.values['odo'] != null).length >= 2 ||
        stats.runs.any(
          (r) =>
              r.values['startOdo'] != null &&
              r.values['startOdo'] != r.values['odo'],
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BatteryHero(
          frame,
          health: latestHealth,
          listenable: session,
          source: latestHealth == null || live == latestHealth
              ? ''
              : '${_day(latestHealth.start)}  ${_clock(latestHealth.start)}  ${latestHealth.kind == RunKind.manual ? 'вручную' : 'LBC'}',
        ),
        if (isolation != null || sensors != null) ...[
          const SizedBox(height: 12),
          _BatteryReadings(
            session: session,
            isolation: isolation,
            sensors: sensors,
            charts: charts,
          ),
        ],
        if (reading != null && (live != null || frame.cells.isNotEmpty)) ...[
          const SizedBox(height: 12),
          BatteryBalance(
            frame,
            manualLayoutKwh: session.manualLayoutKwh(reading),
            onLayoutChanged: (kwh) => session.setPackLayout(reading, kwh),
          ),
        ] else if (reading?.values['delta'] case final spread?)
          _row(
            'Разброс',
            _number(spread, 0, ' мВ'),
            note: 'Разница между наибольшим и наименьшим напряжениями 96 групп ячеек.',
          ),
        const SizedBox(height: 12),
        StatsCard([
          (
            'Контакторы',
            switch (frame.relayClosed) {
              true => 'Замкнуты',
              false => 'Разомкнуты',
              null => '—',
            },
          ),
          (
            'Сеансы реле LBC',
            sessions == null
                ? '—'
                : '${sessions.count == 65535 ? '≥ ' : ''}${_number(sessions.count, 0)}',
          ),
        ]),
        if (controllerDistance != null || d != null)
          _row(
            'Пробег батареи',
            controllerDistance != null
                ? _number(controllerDistance.values['lbcKm'], 0, ' км')
                : _number(d!.km, 0, ' км'),
            note: controllerDistance != null
                ? '${_day(controllerDistance.start)}, LBC'
                : '${_day(d!.at)}, ${d.estimated ? 'расчёт' : 'вручную'}',
          ),

        if (latestHealth?.estimatedKwh == 62 &&
            latestHealth?.values['lbcEnergyAtStart'] != null)
          _row(
            'Остаток по LBC при подключении',
            '≈ ${_number(latestHealth!.values['lbcEnergyAtStart'], 2, ' кВт·ч')}',
            note:
                '210B, ${_day(latestHealth.start)} ${_clock(latestHealth.start)}',
          ),
        ThermalShortcut(runs: stats.runs, open: temperature),
        if (commissioningDate != null)
          _row(
            'Дата ввода в эксплуатацию',
            commissioningDate.label,
            note: commissioningDate.source,
          ),
        if (commissioning != null)
          _row(
            'Начало учёта батареи',
            '≈ ${commissioning.label}',
            note: commissioning.source,
          ),
        if (stats.last('odo') != null)
          _row(
            'Одометр',
            _number(stats.last('odo'), 0, ' км'),
            note: _source('odo'),
          ),
        if (stats.last('calendar') != null ||
            stats.last('cycling') != null ||
            model != null)
          _heading('Деградация батареи'),
        if (stats.last('calendar') != null)
          _row(
            'Календарная',
            _number(stats.last('calendar'), 2, ' п. п.'),
            note: lossSource('calendar', losses?.calendar),
          ),
        if (stats.last('cycling') != null)
          _row(
            'Эксплуатационная',
            _number(stats.last('cycling'), 2, ' п. п.'),
            note: lossSource('cycling', losses?.cycling),
          ),
        if (model != null) ...[
          _row(
            'Базовый SOH',
            _number(model.values['sohBase'], 2, ' %'),
            note: _day(model.start),
          ),
          _row(
            'Поправка LBC',
            _number(model.values['sohCorrection'], 2, ' п. п.'),
          ),
          _row('SOH после поправки', _number(model.values['soh'], 2, ' %')),
          if (model.values['correctionDays'] != null)
            _row(
              'С обновления модели',
              _number(model.values['correctionDays'], 1, ' дн.'),
            ),
        ],
        const SizedBox(height: 14),
        ChargeStatistics(stats: stats),
        _heading('Энергия по записям'),
        StatsCard([
          ('Поступило', _number(stats.sum('inKwh'), 2, ' кВт ч')),
          ('Отдано', _number(stats.sum('outKwh'), 2, ' кВт ч')),
          ('Из них рекуперация', _number(stats.sum('regenKwh'), 2, ' кВт ч')),
          ('Время измерений', observed > 0 ? _duration(observed) : '—'),
        ]),
        if (stats.last('regenKwh') != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              tr(
                'Рекуперация оценочная. Старые поездки могут включать зарядку.',
              ),
              style: smallText,
            ),
          ),
        if (counters != null && (model != null || relay != null))
          _counterLink(counters!),
        if (snapshot != null &&
            (snapshot.values['dropCount'] != null ||
                snapshot.values['lbcCounter'] != null ||
                snapshot.values['lbcKm'] != null ||
                snapshot.values['elapsedMin'] != null))
          LbcTotals(snapshot),
        if (BatteryRun.chargeKinds.any(
          (kind) => stats.last('${kind}InputSeconds') != null,
        )) ...[
          _heading('Зарядка во время наблюдения'),
          for (final kind in BatteryRun.chargeKinds)
            if (stats.sum('${kind}InputSeconds') case final seconds?)
              _row(
                'В батарею ${kind.toUpperCase()}',
                _number(stats.sum('${kind}InputKwh'), 3, ' кВт·ч'),
                note: _duration(seconds),
              ),
          Text(
            tr('Только подтверждённые интервалы зарядки.'),
            style: smallText,
          ),
        ],
        if (hasPair) ...[
          _heading('Одометр по замерам'),
          _row('Число снижений', '${decreases.length}'),
          _row(
            'Суммарное снижение',
            _number(
              decreases.fold<int>(0, (n, d) => n + d.before - d.after),
              0,
              ' км',
            ),
          ),
          for (final drop in decreases)
            _row(
              '${_number(drop.before, 0)} → ${_number(drop.after, 0)}',
              _number(drop.after - drop.before, 0, ' км'),
              note: _day(drop.date),
            ),
          if (decreases.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(tr('Причина снижения неизвестна.'), style: smallText),
          ],
        ],
        const SizedBox(height: 22),
        action('Открыть сеансы', archive),
      ],
    );
  }
}

Widget _counterLink(VoidCallback open) => ListTile(
  contentPadding: EdgeInsets.zero,
  leading: const Icon(Icons.insights_rounded, color: orange),
  title: Text(
    tr('Счётчики LBC по годам'),
    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
  ),
  trailing: const Icon(Icons.chevron_right_rounded),
  onTap: open,
);

class _Years extends StatefulWidget {
  const _Years({required this.stats, required this.counters});
  final VoidCallback? counters;
  final BatteryStats stats;
  @override
  State<_Years> createState() => _YearsState();
}

class _YearsState extends State<_Years> {
  String metric = 'soh';
  static const labels = {
    'soh': 'SOH',
    'hx': 'Hx',
    'batteryKm': 'Пробег батареи',
    'odo': 'Одометр',
    'calendar': 'Календарные потери',
    'cycling': 'Потери от циклов',
    'resistance': 'Сопротивление изоляции',
  };
  @override
  Widget build(BuildContext context) {
    final scans = widget.stats.runs.where((r) => r.kind == RunKind.scan);
    final archive = scans
        .where((r) => r.pages.containsKey('2167') && r.archiveYears.isNotEmpty)
        .firstOrNull;
    // Keep each year's last successful measurement and its actual controller together.
    final measured = <int, BatteryRun>{
      if (metric == 'resistance')
        for (final run in widget.stats.runs.reversed)
          if (run.isolationMohm != null) run.start.year: run,
    };
    final data = metric == 'resistance'
        ? {for (final e in measured.entries) e.key: e.value.values}
        : widget.stats.years;
    final records = data.entries
        .where((e) => e.value.containsKey(metric))
        .toList();
    num display(num value) => metric == 'resistance' ? value / 1000 : value;
    final numbers = records.map((e) => display(e.value[metric]!)).toList();
    final maximum = numbers.fold<num>(0, (m, v) => m > v ? m : v);
    final unit = switch (metric) {
      'soh' || 'hx' => ' %',
      'batteryKm' || 'odo' => ' км',
      'resistance' => ' МОм',
      _ => ' п. п.',
    };
    final digits = metric == 'resistance'
        ? 3
        : unit == ' км'
        ? 0
        : 2;
    final diff = unit == ' %' ? ' п. п.' : unit;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (scans.isNotEmpty) ...[
          if (archive != null)
            LbcTimeline(archive)
          else
            ArchiveNotice(
              received: scans.any((r) => r.pages.containsKey('2167')),
            ),
          const SizedBox(height: 10),
          line,
          _heading('Замеры на телефоне'),
        ],
        if (widget.counters != null && scans.isNotEmpty)
          _counterLink(widget.counters!),
        DropdownButtonFormField<String>(
          initialValue: metric,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: tr('Показатель'),
            border: OutlineInputBorder(),
          ),
          items: [
            for (final e in labels.entries)
              DropdownMenuItem(value: e.key, child: Text(tr(e.value))),
          ],
          onChanged: (v) => setState(() => metric = v ?? metric),
        ),
        const SizedBox(height: 20),
        if (records.isEmpty)
          const _Empty()
        else ...[
          if (records.length > 1) ...[
            Text(
              tr('Изменение за ${records.first.key}–${records.last.key}'),
              style: smallText,
            ),
            Text(
              tr(
                '${numbers.last > numbers.first ? '+' : ''}${_number(numbers.last - numbers.first, digits, diff)}',
              ),
              style: headline,
            ),
            const SizedBox(height: 12),
          ],
          for (final entry in records.reversed) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Row(
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('${entry.key}'),
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 16,
                        ),
                      ),
                      if (measured[entry.key] case final run?)
                        Text(
                          tr(
                            run.kind == RunKind.manual
                                ? 'вручную'
                                : run.isolationSource.label,
                          ),
                          style: smallText.copyWith(fontSize: 12),
                        ),
                    ],
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: maximum == 0
                            ? 0
                            : display(entry.value[metric]!) / maximum,
                        color: orange,
                        backgroundColor: const Color(0xffeee9e4),
                        minHeight: 12,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 99,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        tr(
                          '${metric == 'batteryKm' && entry.value['estimated'] == 1 ? '≈ ' : ''}${_number(display(entry.value[metric]!), digits, unit)}',
                        ),
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            line,
          ],
        ],
        if (records.isNotEmpty) ...[
          const SizedBox(height: 15),
          Text(tr('Последние замеры каждого года'), style: smallText),
        ],
        if (metric == 'batteryKm' &&
            records.any((r) => r.value['estimated'] == 1))
          Padding(
            padding: EdgeInsets.only(top: 12),
            child: Text(
              tr('≈ Расчёт по одометру. После снижения нужна новая привязка.'),
              style: smallText,
            ),
          ),
      ],
    );
  }
}
