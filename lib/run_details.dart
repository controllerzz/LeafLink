import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'battery_run.dart';
import 'graphs.dart';
import 'lbc_archive.dart';
import 'lbc_date.dart';
import 'lbc_counters.dart';
import 'histograms.dart' show HistogramMetric;
import 'isolation_scale.dart';
import 'session.dart';
import 'temperature_sensors.dart';
import 'vehicle_selector.dart' show VehicleLabel;
import 'vin_privacy.dart';
import 'theme.dart' as palette;
import 'trip_panel.dart';
import 'trip_share.dart';
import 'i18n.dart';

Future<void> showRun(
  BuildContext context,
  LeafSession session,
  BatteryRun run,
) => Navigator.of(context).push<void>(
  MaterialPageRoute<void>(
    builder: (_) => ListenableBuilder(
      listenable: session,
      builder: (_, _) => _RunDetails(session, run),
    ),
  ),
);

String _pad(int n) => n.toString().padLeft(2, '0');
String _stamp(DateTime value, {bool dayOnly = false}) {
  final date = value.toLocal();
  final day = '${_pad(date.day)}.${_pad(date.month)}.${date.year}';
  if (dayOnly) return day;
  return '$day, ${_pad(date.hour)}:${_pad(date.minute)}:${_pad(date.second)}';
}

String _duration(Duration value) => [
  if (value.inHours > 0) '${value.inHours} ч',
  if (value.inMinutes > 0) '${value.inMinutes % 60} мин',
  '${value.inSeconds % 60} с',
].join(' ');

String _number(num value, int digits) {
  final fixed = value.toStringAsFixed(digits);
  if (digits == 0) {
    return fixed.replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+$)'),
      (match) => '${match[1]} ',
    );
  }
  return fixed.replaceFirst(RegExp(r'\.?0+$'), '').replaceFirst('.', ',');
}

class _RunDetails extends StatelessWidget {
  const _RunDetails(this.session, this.run);
  final LeafSession session;
  final BatteryRun run;

  Future<void> _copy(BuildContext context) async {
    String message;
    try {
      await Clipboard.setData(ClipboardData(text: run.diagnostics()));
      message = 'Данные скопированы';
    } on PlatformException {
      message = 'Не удалось скопировать данные';
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(tr(message))));
  }

  Future<void> _delete(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('Удалить запись?')),
        content: Text(
          tr(
            '${run.kind.label}, ${_stamp(run.start)}\n\nУдаление нельзя отменить.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(tr('Отмена')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(dialog).colorScheme.error,
            ),
            child: Text(tr('Удалить')),
          ),
        ],
      ),
    );
    if (!context.mounted || confirmed != true) return;
    await session.removeRun(run);
    if (!context.mounted) return;
    if (session.batteryRecords.contains(run)) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('Не удалось удалить запись.'))));
      return;
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final v = run.values;
    final recording = run.kind.recording;
    final live = session.reading == run;
    final manual = run.kind == RunKind.manual;
    final raw = run.pages.isNotEmpty;
    final pages = VinPrivacy.hidden(context)
        ? run.pages.entries.where(
            (e) => !VinPrivacy.isVinRequest(e.key.split('_').last),
          )
        : run.pages.entries;
    final counters = LbcCounters.from(run);
    final previous = raw
        ? session.batteryRecords
              .where(
                (r) =>
                    r.vin == run.vin &&
                    r.start.isBefore(run.start) &&
                    r.pages.isNotEmpty,
              )
              .firstOrNull
        : null;
    final cells = [
      for (var i = 0; i < 96; i++)
        if (v['cell$i'] != null) (i + 1, v['cell$i']!),
    ];
    final sensors = [
      for (var i = 1; i <= 4; i++)
        if (v['therm$i'] != null) (i, v['therm$i']!),
    ];
    String cellLabel(String label, String key) {
      final index = v[key]?.toInt();
      return index == null ? label : '$label №$index';
    }

    return Scaffold(
      backgroundColor: palette.paper,
      appBar: AppBar(
        backgroundColor: palette.paper,
        title: Text(
          tr(live && run.kind == RunKind.scan ? 'Подключено' : run.kind.label),
          style: palette.section,
        ),
        leading: BackButton(onPressed: () => Navigator.pop(context)),
        actions: [
          if (run.kind == RunKind.trip && !live && run.hasRecord)
            TripShareButton(run: run),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: palette.pageBounds(context),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 36),
              children: [
                Text(
                  tr(_stamp(run.start, dayOnly: manual)),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (run.vin case final vin?)
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: VehicleLabel(vin, style: palette.smallText),
                  ),
                if (run.estimatedKwh case final capacity?)
                  Text(
                    tr('Батарея ≈ $capacity кВт ч'),
                    style: palette.smallText,
                  ),
                if (run.hasLoadTrace ||
                    run.socTrace.isNotEmpty ||
                    run.tempTrace.isNotEmpty)
                  TextButton.icon(
                    icon: const Icon(Icons.show_chart_rounded),
                    label: Text(tr('График за сеанс')),
                    onPressed: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => Scaffold(
                          body: SafeArea(
                            child: ListenableBuilder(
                              listenable: session,
                              builder: (_, _) => GraphsPage(
                                voltage: const [],
                                session: session,
                                battery: run,
                                live: session.reading,
                                sessionTitle: run.kind.label,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (recording && !live && !run.complete)
                  const _Hint('Запись прервана'),
                if (run.kind == RunKind.trip) ...[
                  const SizedBox(height: 12),
                  TripPanel(run: run, live: live, session: session),
                ],
                if (raw) ...[
                  const SizedBox(height: 18),
                  palette.action('Скопировать данные', () => _copy(context)),
                  const _Hint('В данных могут быть пробег и время замера.'),
                ],
                if (run.kind == RunKind.scan)
                  for (final kind in BatteryRun.chargeKinds)
                    if (v['${kind}InputSeconds'] case final sec?) ...[
                      _Heading('Зарядка ${kind.toUpperCase()} за время замера'),
                      _Row(
                        'Время измерений',
                        _duration(Duration(milliseconds: (sec * 1000).round())),
                      ),
                      _Row(
                        'В батарею',
                        '${v['${kind}InputKwh']?.toStringAsFixed(3).replaceAll('.', ',') ?? 'Нет данных'} кВт·ч',
                      ),
                    ],
                if (recording) ...[
                  const _Heading('Время записи'),
                  _Row(
                    'До последнего замера',
                    _duration(run.end.difference(run.start)),
                  ),
                  if (run.observedSeconds > 0)
                    _Row(
                      'В расчёте энергии',
                      _duration(
                        Duration(
                          milliseconds: (run.observedSeconds * 1000).round(),
                        ),
                      ),
                    ),
                  if (run.kind != RunKind.trip)
                    ..._metrics('Оценка энергии', const [
                      ('inKwh', 'В батарею', 'кВт ч', 3),
                      ('regenKwh', 'Рекуперация', 'кВт ч', 3),
                      ('outKwh', 'Из батареи', 'кВт ч', 3),
                    ]),
                  if (v.containsKey('inKwh'))
                    _Hint(
                      run.kind == RunKind.trip
                          ? (v['regenFiltered'] == 1
                                ? 'При оценке рекуперации исключены зарядка по VCM и стоянка по скорости.'
                                : 'Весь приток в поездке учтён как рекуперация.')
                          : 'Пропуски свыше 8 с исключены.',
                    ),
                  ..._metrics('В начале записи', const [
                    ('startSoc', 'Заряд (SOC)', '%', 2),
                    ('startTemp', 'Температура батареи', '°C', 1),
                    ('startOdo', 'Одометр', 'км', 0),
                  ]),
                ],
                ..._metrics(recording ? 'Последние показания' : 'Батарея', [
                  ('soc', 'Заряд (SOC)', '%', 2),
                  ('soh', 'Состояние (SOH)', '%', 2),
                  ('hx', 'Hx', '%', 2),
                  if (v['ah'] != null) ('ah', 'Ёмкость', 'А ч', 4),
                  if (v['packAh'] != v['ah'])
                    (
                      'packAh',
                      v['ah'] == null ? 'Ёмкость' : 'Ёмкость по текущим данным',
                      'А ч',
                      4,
                    ),
                  if (run.kind != RunKind.trip)
                    ('volts', 'Напряжение батареи', 'В', 2),
                  ('odo', 'Одометр автомобиля', 'км', 0),
                  ('batteryKm', 'Пробег батареи', 'км', 0),
                ]),
                if (run.hasIsolationSource &&
                    (run.kind != RunKind.trip || run.isolationVpp != null)) ...[
                  const _Heading('Сопротивление изоляции'),
                  if (run.kind != RunKind.trip) ...[
                    _Row(
                      manual
                          ? 'Вручную'
                          : 'По данным ${run.isolationSource.label}',
                      run.isolationMohm == null
                          ? 'Нет замера'
                          : '${_number(run.isolationMohm!, 6)} МОм',
                      valueColor: isolationInk(run.isolationMohm),
                    ),
                    IsolationScale.forRun(run),
                  ],
                  if (run.isolationVpp case final volts?) ...[
                    _Row('Амплитуда Vpp', '${_number(volts, 6)} В'),
                    _Row(
                      'Код ${run.isolationSource.label}',
                      "${v['isolation']}",
                    ),
                  ],
                ],
                ..._metrics('Температура батареи', [
                  if (run.kind.charging &&
                      run.complete &&
                      v.containsKey('endTemp'))
                    ('endTemp', 'В конце записи', '°C', 1)
                  else
                    ('temp', 'Средняя', '°C', 1),
                  ('tempMin', 'Минимум', '°C', 0),
                  ('tempMax', 'Максимум', '°C', 0),
                  ('tempDelta', 'Разброс по датчикам', '°C', 0),
                ]),
                if (run.kind != RunKind.trip && hasSensorReadings(v)) ...[
                  const SizedBox(height: 10),
                  TemperatureSensors(values: v, layoutKwh: run.estimatedKwh),
                ],
                if (sensors.isNotEmpty)
                  ExpansionTile(
                    key: const PageStorageKey('thermistors'),
                    tilePadding: EdgeInsets.zero,
                    title: Text(tr('Коды термисторов')),

                    children: [
                      for (final (index, code) in sensors)
                        _Row('Датчик $index', code.toString()),
                    ],
                  ),
                if (run.kind != RunKind.trip) ?electricalReadings(v),
                ..._metrics('Ячейки и шина', [
                  ('cellSumVolts', 'Сумма напряжений ячеек', 'В', 2),
                  ('busVolts', 'Высоковольтная шина', 'В', 2),
                  ('cellMin', cellLabel('Минимум', 'cellMinNo'), 'мВ', 0),
                  ('cellMax', cellLabel('Максимум', 'cellMaxNo'), 'мВ', 0),
                  ('cellMean', 'Среднее по ячейкам', 'мВ', 1),
                  ('delta', 'Разброс ячеек', 'мВ', 0),
                ]),
                if (recording && cells.isNotEmpty)
                  const _Hint('Ячейки измерены в начале записи.'),
                if (cells.isNotEmpty)
                  ExpansionTile(
                    key: const PageStorageKey('cells'),
                    tilePadding: EdgeInsets.zero,
                    title: Text(tr('Напряжение ячеек, мВ')),
                    subtitle: Text(tr('${cells.length} из 96')),
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final (index, mv) in cells)
                            Container(
                              width: 96,
                              padding: const EdgeInsets.all(8),
                              color:
                                  index == v['cellMinNo'] ||
                                      index == v['cellMaxNo']
                                  ? const Color(0xffffe6d3)
                                  : const Color(0xfff1ede8),
                              child: Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(
                                      text: tr('№$index  '),
                                      style: palette.smallText,
                                    ),
                                    TextSpan(
                                      text: tr('$mv'),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 14),
                    ],
                  ),
                ..._metrics(
                  manual ? 'По внешнему отчёту' : 'Модель батареи',
                  const [
                    ('sohBase', 'Базовый SOH', '%', 2),
                    ('sohCorrection', 'Поправка SOH', 'п. п.', 2),
                    ('modelDays', 'Возраст модели', 'дн.', 1),
                    ('correctionDays', 'С обновления поправки', 'дн.', 1),
                    ('equivalentDays', 'Эквивалент старения', 'дн.', 1),
                    ('calendar', 'Календарные потери', 'п. п.', 2),
                    ('cycling', 'Потери от циклов', 'п. п.', 2),
                  ],
                ),
                if (counters.calendar != null || counters.relay != null)
                  ExpansionTile(
                    key: const PageStorageKey('lbc-counters'),
                    tilePadding: EdgeInsets.zero,
                    title: Text(tr('Исходные счётчики LBC')),
                    children: [
                      if (counters.calendar case final raw?)
                        _Row('Календарная  +197', '$raw'),
                      if (counters.cycling case final raw?)
                        _Row('Эксплуатационная  +195', '$raw'),
                      if (counters.equivalentSeconds case final seconds?)
                        _Row('Эквивалент старения  +179', '$seconds с'),
                      if (counters.inputs case final inputs?) ...[
                        const _Hint(
                          'Входные данные модели 21 61. Единицы не подтверждены.',
                        ),
                        for (final (i, input) in inputs.indexed)
                          _Row('21 61  +${183 + i * 4}', '$input'),
                      ],
                      if (counters.relay case final count?)
                        _Row(
                          'Реле  21 65  +378',
                          '${count == 65535 ? "≥ " : ""}$count',
                        ),
                    ],
                  ),
                if (LbcDate.commissioned(run) case final date?) ...[
                  const _Heading('Ввод в эксплуатацию'),
                  _Row('Дата по LBC', date.label),
                  _Hint(date.source),
                ],
                ..._metrics('Счётчики зарядок', const [
                  ('ac', 'AC по батарее', '', 0),
                  ('dc', 'DC по батарее', '', 0),
                  ('vcmAc', 'AC по автомобилю', '', 0),
                  ('vcmDc', 'DC по автомобилю', '', 0),
                ]),
                if (v['dcSubset'] != null) ...[
                  ..._metrics('Подгруппа DC', const [
                    ('dcSubset', 'Подключения', '', 0),
                  ]),
                  const _Hint('Уже включены в счётчик DC.'),
                ],
                if (v['lbcKm'] != null ||
                    v['dropCount'] != null ||
                    v['lbcCounter'] != null ||
                    v['elapsedMin'] != null)
                  LbcTotals(run),
                if (run.pages.containsKey('2167')) ...[
                  const SizedBox(height: 18),
                  LbcTimeline(run),
                ],
                ..._tables(),
                if (pages.isNotEmpty) ...[
                  const _Heading('Исходные ответы'),
                  if (previous != null)
                    _Hint('Сравнение с сеансом ${_stamp(previous.start)}'),
                  for (final entry in pages)
                    _HexPage(
                      entry.key,
                      entry.value,
                      previous?.pages[entry.key],
                    ),
                ],
                if (!live) ...[
                  const SizedBox(height: 28),
                  palette.line,
                  const SizedBox(height: 10),
                  TextButton.icon(
                    onPressed: () => _delete(context),
                    style: TextButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.error,
                    ),
                    icon: const Icon(Icons.delete_outline),
                    label: Text(tr('Удалить запись')),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Iterable<Widget> _metrics(
    String title,
    List<(String, String, String, int)> fields,
  ) sync* {
    if (!fields.any((f) => run.values.containsKey(f.$1))) return;
    yield _Heading(title);
    for (final (key, label, unit, digits) in fields) {
      final value = run.values[key];
      if (value != null) {
        yield _Row(label, '${_number(value, digits)} $unit'.trim());
      }
    }
  }

  Iterable<Widget> _tables() sync* {
    const labels = {
      HistogramMetric.chargeStart: 'Начало зарядки, °C',
      HistogramMetric.chargePeak: 'Пик при зарядке, °C',
      HistogramMetric.driveStart: 'Начало поездки, °C',
      HistogramMetric.drivePeak: 'Пик в поездке, °C',
      HistogramMetric.chargeSoc: 'SOC в начале зарядки, %',
      HistogramMetric.driveSoc: 'SOC в начале поездки, %',
      HistogramMetric.signalSoc: 'SOC при полном заряде, %',
    };
    for (final entry in labels.entries) {
      final ranges = entry.key.ranges(true);
      final bins = [
        for (int i = 0; i < ranges.length; i++)
          run.values['${entry.key.name}$i'],
      ];
      if (bins.every((n) => n == null)) continue;
      yield ExpansionTile(
        key: PageStorageKey(entry.key),
        tilePadding: EdgeInsets.zero,
        title: Text(tr(entry.value)),
        children: [
          for (final (i, n) in bins.indexed)
            _Row(ranges[i], n?.toString() ?? '—'),
        ],
      );
    }
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.title);
  final String title;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 25, bottom: 9),
    child: Text(tr(title), style: palette.section),
  );
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 4),
    child: Text(tr(text), style: palette.smallText),
  );
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value, {this.valueColor});
  final String label, value;
  final Color? valueColor;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      children: [
        Expanded(
          flex: 3,
          child: Text(
            tr(label),
            style: const TextStyle(color: palette.muted, fontSize: 16),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          flex: 2,
          fit: FlexFit.tight,
          child: Text(
            tr(value),
            textAlign: TextAlign.end,
            style: TextStyle(
              color: valueColor,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    ),
  );
}

class _HexPage extends StatelessWidget {
  const _HexPage(this.command, this.hex, this.previous);
  final String command, hex;
  final String? previous;

  static List<String>? _bytes(String? text) {
    final raw = text?.replaceAll(RegExp(r'\s+'), '').toUpperCase();
    if (raw == null ||
        raw.isEmpty ||
        raw.length.isOdd ||
        raw.contains(RegExp('[^A-F0-9]'))) {
      return null;
    }
    return [for (int i = 0; i < raw.length; i += 2) raw.substring(i, i + 2)];
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes(hex);
    final old = _bytes(previous);
    final changed = bytes != null && old != null && bytes.length == old.length
        ? {
            for (final (i, b) in bytes.indexed)
              if (b != old[i]) i,
          }
        : null;
    return ExpansionTile(
      key: PageStorageKey(command),
      tilePadding: EdgeInsets.zero,
      title: Text(
        tr(
          command.startsWith('start_')
              ? '${command.substring(6)} в начале'
              : command,
        ),
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      subtitle: Text(
        tr(
          [
            if (bytes != null) '${bytes.length} Б',
            if (changed != null)
              'Изменено ${changed.length} Б'
            else if (old != null && bytes != null)
              'Длины различаются',
          ].join('\n'),
        ),
      ),
      children: [
        Container(
          width: double.infinity,
          color: const Color(0xfff1ede8),
          padding: const EdgeInsets.all(12),
          child: SelectableText.rich(
            TextSpan(
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 14,
                height: 1.55,
                color: palette.ink,
              ),
              children: bytes == null
                  ? [TextSpan(text: tr(hex))]
                  : [
                      for (final (i, b) in bytes.indexed)
                        TextSpan(
                          text: tr(
                            '${i == 0
                                ? ""
                                : i % 8 == 0
                                ? "\n"
                                : " "}$b',
                          ),
                          style: changed?.contains(i) == true
                              ? const TextStyle(
                                  color: Color(0xffa93b00),
                                  fontWeight: FontWeight.bold,
                                )
                              : null,
                        ),
                    ],
            ),
          ),
        ),
      ],
    );
  }
}
