import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'battery_run.dart';
import 'i18n.dart';
import 'load_trace.dart';
import 'pack_layout.dart';
import 'pack_resistance.dart';
import 'trip_cells.dart';

enum TripFormat { html, csv }

/// Explicit allow-list. A report contains no diagnostic pages, vehicle or
/// adapter identifiers, file paths, user-entered text or connection log.
class TripExport {
  TripExport(this.run, {int? capacity})
    : layout = PackLayout.forCapacity(capacity ?? run.estimatedKwh);
  final BatteryRun run;
  final PackLayout? layout;

  int _ms(DateTime time) => time.difference(run.start).inMilliseconds;
  static List<List<int>> _modules(PackLayout layout) => [
    for (var i = 1; i <= layout.modules.length; i++)
      [i, layout.module(i).start, layout.module(i).count],
  ];

  // Use only validated addresses, service IDs and a numeric index. A
  // restored descriptor may contain arbitrary text in its title or unit.
  Map<String, String> get _channels => {
    for (final (index, channel) in run.channels.values.indexed)
      if (run.channelTraces[channel.id]?.isNotEmpty ?? false)
        channel.id: '${channel.tx} ${channel.command} #${index + 1}',
  };

  Map<String, Object?> data() {
    final points = run.loadTrace.points;
    final estimates = PackResistance.of(run);
    final indexes = {for (final (i, p) in points.indexed) p.time: i};
    return {
      'start': run.start.toLocal().toIso8601String(),
      'durationMs': _ms(run.end),
      'complete': run.complete,
      'kwh': layout?.kwh,
      'modules': {
        '40': _modules(PackLayout.standard),
        '62': _modules(PackLayout.large),
      },
      'loads': [
        for (final (i, p) in points.indexed)
          [
            _ms(p.time),
            p.volts,
            p.drawAmps,
            p.kw,
            p.sag,
            p.split || (i > 0 && !p.joins(points[i - 1])) ? 1 : 0,
            p.reference?.volts,
          ],
      ],
      'cells': [
        for (final p in run.tripCells.points)
          [_ms(p.time), indexes[p.load?.time], p.split ? 1 : 0, p.cells],
      ],
      'isolation': [
        for (final p in run.isolationTrace) [_ms(p.time), p.mohm, p.kw],
      ],
      // Discrete load steps, in milliohms. Insulation uses megaohms.
      'packResistanceMean': estimates.mean,
      'packResistanceMedian': estimates.median,
      'packResistance': [
        for (final p in estimates.points)
          [
            _ms(p.after.time),
            p.milliohms,
            p.deltaAmps,
            p.dropVolts,
            p.interval.inMicroseconds / 1000,
            indexes[p.after.time],
            PackResistance.contextAt(run, run.socTrace, p.after.time),
            PackResistance.contextAt(run, run.tempTrace, p.after.time),
          ],
      ],
      'soc': [
        for (final p in run.socTrace) [_ms(p.time), p.value],
      ],
      'temp': [
        for (final p in run.tempTrace) [_ms(p.time), p.value],
      ],
      if (run.speedTrace.isNotEmpty)
        'speed': [
          for (final (i, p) in run.speedTrace.indexed)
            [
              _ms(p.time),
              p.value,
              i > 0 && run.speedGap(run.speedTrace[i - 1].time, p.time) ? 1 : 0,
            ],
        ],
      if (run.channels.isNotEmpty)
        'channels': {
          for (final c in _channels.entries)
            c.value: [
              for (final (i, p) in run.channelTraces[c.key]!.indexed)
                [
                  _ms(p.time),
                  p.value,
                  i > 0 &&
                          run.channelGap(
                            c.key,
                            run.channelTraces[c.key]![i - 1].time,
                            p.time,
                          )
                      ? 1
                      : 0,
                ],
            ],
        },
      'gaps': [for (final time in run.tripBreaks) _ms(time)],
      'outKwh': run.values['outKwh'],
      'regenKwh': run.values['regenKwh'],
    };
  }

  // The trusted asset pairs English and Russian labels inline, including
  // accessible names and JS strings. Select them before inserting trip data.
  static final _label = RegExp(r'\{\{([^{}|\r\n]+)\|([^{}|\r\n]+)\}\}');
  String html(String template) {
    const tag = '__TRIP_JSON__';
    if (tag.allMatches(template).length != 1) {
      throw const FormatException('Missing report template');
    }
    final locale = LeafLanguage.isEnglish ? 1 : 2;
    final report = template.replaceAllMapped(_label, (m) => m[locale]!);
    return report.replaceFirst(
      tag,
      jsonEncode(data()).replaceAll('<', r'\u003c'),
    );
  }

  /// Each load sample appears once. A paired cell scan has its own timestamp
  /// to avoid inventing simultaneity. Other sensors retain their own rows.
  String csv() {
    final rows = <DateTime, _Row>{};
    _Row row(DateTime at) => rows.putIfAbsent(at, _Row.new);
    for (final p in run.loadTrace.points) {
      row(p.time).load = p;
    }
    for (final p in PackResistance.of(run).points) {
      row(p.after.time).step = p;
    }
    for (final p in run.tripCells.points) {
      row(p.load?.time ?? p.time).cells = p;
    }
    for (final p in run.isolationTrace) {
      row(p.time).isolation = p.mohm;
    }
    for (final p in run.tempTrace) {
      row(p.time).temperature = p.value;
    }
    for (final p in run.socTrace) {
      row(p.time).soc = p.value;
    }
    for (final p in run.speedTrace) {
      row(p.time).speed = p.value;
    }
    final channels = _channels;
    for (final id in channels.keys) {
      for (final p in run.channelTraces[id]!) {
        (row(p.time).channels ??= {})[id] = p.value;
      }
    }
    final modules = layout == null ? const <List<int>>[] : _modules(layout!);
    final buffer = StringBuffer('\ufeff');
    void write(List<String> values) => buffer.write('${values.join(';')}\r\n');
    write(
      [
        'Дата и время',
        'От старта мс',
        'Напряжение В',
        'Нагрузка А (+ разряд)',
        'Мощность кВт (+ разряд)',
        'Просадка В',
        'Опорное В',
        'Время опоры',
        'SOC %',
        'Температура °C',
        'Изоляция МОм',
        'Разрыв нагрузки',
        'Время ячеек',
        'Задержка ячеек мс',
        'Разрыв ячеек',
        'Схема кВт·ч',
        'Разбаланс мВ',
        'Мин мВ',
        'Мин №',
        'Макс мВ',
        'Макс №',
        for (final m in modules) 'MD${m[0]} разброс мВ',
        for (var i = 1; i <= 96; i++) 'Группа $i мВ',
        // Append derived columns so all original CSV indices remain stable.
        'Внутреннее сопротивление батареи (оценка) мОм',
        'Рост тока разряда А',
        'Падение напряжения В',
        'Интервал пары мс',
        if (run.speedTrace.isNotEmpty) 'Скорость км/ч',
        ...channels.values,
      ].map(tr).toList(),
    );
    final decimal = LeafLanguage.isEnglish ? '.' : ',';
    String numText(num? n, [int decimals = 4]) => n == null
        ? ''
        : n
              .toStringAsFixed(decimals)
              .replaceFirst(RegExp(r'\.?0+$'), '')
              .replaceFirst('.', decimal);
    String stamp(DateTime? t) =>
        t?.toLocal().toIso8601String().replaceFirst('T', ' ') ?? '';
    final times = rows.keys.toList()..sort();
    LoadPoint? previous;
    for (final time in times) {
      final r = rows[time]!, p = r.load, c = r.cells;
      final step = r.step;
      write([
        stamp(time),
        '${_ms(time)}',
        numText(p?.volts),
        numText(p?.drawAmps),
        numText(p?.kw, 6),
        numText(p?.sag),
        numText(p?.reference?.volts),
        stamp(p?.reference?.time),
        numText(r.soc),
        numText(r.temperature),
        numText(r.isolation, 6),
        if (p == null)
          ''
        else if (p.split || previous != null && !p.joins(previous))
          '1'
        else
          '0',
        stamp(c?.time),
        if (c?.load == null)
          ''
        else
          '${c!.time.difference(c.load!.time).inMilliseconds}',
        c == null
            ? ''
            : c.split
            ? '1'
            : '0',
        layout?.kwh.toString() ?? '',
        if (c == null)
          ...List.filled(101 + modules.length, '')
        else ...[
          '${c.spread}',
          '${c.min}',
          '${c.cells.indexOf(c.min) + 1}',
          '${c.max}',
          '${c.cells.indexOf(c.max) + 1}',
          for (final m in modules) _spread(c, m),
          for (final mv in c.cells) '$mv',
        ],
        numText(step?.milliohms),
        numText(step?.deltaAmps),
        numText(step?.dropVolts),
        numText(step == null ? null : step.interval.inMicroseconds / 1000),
        if (run.speedTrace.isNotEmpty) numText(r.speed),
        for (final id in channels.keys) numText(r.channels?[id], 8),
      ]);
      if (p != null) previous = p;
    }
    return buffer.toString();
  }

  static String _spread(TripCellPoint p, List<int> md) {
    final first = md[1] - 1;
    final groups = p.cells.getRange(first, first + md[2]);
    return '${groups.reduce(math.max) - groups.reduce(math.min)}';
  }
}

class _Row {
  LoadPoint? load;
  ResistancePoint? step;
  TripCellPoint? cells;
  double? soc, temperature, isolation, speed;
  Map<String, double>? channels;
}

typedef _Job = ({
  BatteryRun run,
  String? template,
  int? capacity,
  String path,
  bool english,
});

Future<void> _write(_Job job) async {
  LeafLanguage.current.value = job.english
      ? LeafLanguage.locales.first
      : LeafLanguage.locales.last;
  final export = TripExport(job.run, capacity: job.capacity);
  final body = job.template == null ? export.csv() : export.html(job.template!);
  await File(job.path).writeAsString(body, flush: true);
}

Future<File> prepareTripFile(
  BatteryRun run,
  TripFormat format,
  Directory cache, {
  int? capacity,
}) async {
  final folder = await Directory('${cache.path}/leaflink-share')
      .create(recursive: true);
  // Android may read the URI after the chooser returns. Leave exports in
  // the app cache and retire only our old files on a subsequent export.
  final now = DateTime.now();
  await for (final entity in folder.list(followLinks: false)) {
    if (entity is! File ||
        !RegExp(r'^LeafLink-[0-9_-]+\.(html|csv)$')
            .hasMatch(entity.uri.pathSegments.last)) {
      continue;
    }
    try {
      if (now.difference(await entity.lastModified()) >
          const Duration(days: 1)) {
        await entity.delete();
      }
    } on FileSystemException {
      // The OS may have purged the cache already.
    }
  }
  final stamp = run.start
      .toLocal()
      .toIso8601String()
      .substring(0, 19)
      .replaceAll(':', '')
      .replaceFirst('T', '_');
  final file = File(
    '${folder.path}/LeafLink-${stamp}_${now.microsecondsSinceEpoch % 1000000}.${format.name}',
  );
  final template = format == TripFormat.html
      ? await rootBundle.loadString('assets/trip.html')
      : null;
  await compute(_write, (
    run: run,
    template: template,
    capacity: capacity,
    path: file.path,
    english: LeafLanguage.isEnglish,
  ));
  return file;
}

Future<void> shareTrip(
  BatteryRun run,
  TripFormat format, {
  int? capacity,
}) async {
  final file = await prepareTripFile(
    run,
    format,
    await getTemporaryDirectory(),
    capacity: capacity,
  );
  await const MethodChannel('leaflink/share')
      .invokeMethod<void>('file', file.path);
}
