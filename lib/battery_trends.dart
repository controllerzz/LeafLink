import 'battery_run.dart';
import 'isolation_history.dart';
import 'run_spread.dart';
import 'lbc_counters.dart';
import 'vehicle.dart';

enum TrendMetric {
  soh('SOH', '%', 2),
  hx('Hx', '%', 2),
  odo('Пробег', 'км', 0),
  spread('Разбаланс', 'мВ', 0),
  resistance('Изоляция', 'МОм', 3),
  calendar('Календарная', 'п. п.', 2),
  cycling('Эксплуатационная', 'п. п.', 2),
  relay('Контактор', 'сеанс.', 0);

  bool get counter => index >= calendar.index;

  const TrendMetric(this.title, this.unit, this.precision);
  final String title, unit;
  final int precision;
  String number(num n, {int? digits}) =>
      n.toStringAsFixed(digits ?? precision).replaceFirst('.', ',');
  String format(num n, {int? digits}) {
    if (this != relay) return '${number(n, digits: digits)} $unit';
    final count = n.toInt();
    final text = count % 100 >= 11 && count % 100 <= 14
        ? 'сеансов'
        : switch (count % 10) {
            1 => 'сеанс',
            2 || 3 || 4 => 'сеанса',
            _ => 'сеансов',
          };
    return '${count == 65535 ? "≥ " : ""}$count $text';
  }

  String change(num d, {int? digits}) {
    final absolute = number(d.abs(), digits: digits);
    final sign = absolute == number(0, digits: digits)
        ? ''
        : d < 0
        ? '−'
        : '+';
    return '$sign$absolute ${unit == '%' ? 'п. п.' : unit}';
  }
}

typedef ModuleKey = ({int kwh, int id});

final class TrendPoint {
  const TrendPoint(
    this.run,
    this.time,
    this.value,
    this.approximateTime, {
    this.raw,
    this.count = 1,
  });
  final int count;
  final int? raw;
  final BatteryRun run;
  final DateTime time;
  final num value;
  final bool approximateTime;

  // This is the instrument reading of the same session, not interpolated
  // mileage at the time of a voltage peak.
  int? get km => odometer(run);

  static int? odometer(BatteryRun run) {
    final km = run.values['odo'];
    if (km == null ||
        !km.isFinite ||
        km < 0 ||
        km > 999999 ||
        km != km.truncate()) {
      return null;
    }
    return km.toInt();
  }

  static int byTime(TrendPoint a, TrendPoint b) {
    final order = a.time.compareTo(b.time);
    return order != 0 ? order : a.run.key.compareTo(b.run.key);
  }
}

/// One value per session, reduced before sorting. Keep chronological navigation
/// even when the odometer repeats or falls. Distances are never synthesised.
class TrendSeries {
  TrendSeries._(this.points, this.byKm, this.skipped);
  final List<TrendPoint> points;
  final bool byKm;
  final int skipped;
  late final List<int> order = _order();
  List<int> _order() {
    final ids = List.generate(points.length, (i) => i);
    if (byKm) {
      ids.sort((a, b) {
        final d = points[a].km!.compareTo(points[b].km!);
        return d == 0 ? a.compareTo(b) : d;
      });
    }
    return ids;
  }

  late final plot = [
    for (final i in order)
      (
        x: byKm ? points[i].km! : points[i].time.microsecondsSinceEpoch,
        value: points[i].value,
      ),
  ];
  late final bool continuous =
      !byKm || order.indexed.every((pair) => pair.$1 == pair.$2);
}

class _Isolation {
  final last = <IsolationCircuit, IsolationSample>{};
  final minimum = <IsolationCircuit, IsolationSample>{};
  final totals = <IsolationCircuit, ({num sum, int count})>{};
  int _count = 0;
  void _append(IsolationSample p) {
    if (!p.mohm.isFinite || p.mohm < 0) return;
    if (p.mohm < (minimum[p.circuit]?.mohm ?? double.infinity)) {
      minimum[p.circuit] = p;
    }
    last[p.circuit] = p;
    final old = totals[p.circuit];
    totals[p.circuit] = (
      sum: (old?.sum ?? 0) + p.mohm,
      count: (old?.count ?? 0) + 1,
    );
  }

  void update(BatteryRun r) {
    final readings = r.isolationReadings;
    if (readings.isEmpty) {
      for (final p in isolationSamples(r)) {
        _append(p);
      }
    } else {
      // A long live session appends just one or two observations per update.
      for (; _count < readings.length; _count++) {
        final p = readings[_count];
        _append((
          time: p.time,
          mohm: p.mohm,
          circuit: (block: p.source.label, state: p.contactors),
          approximateTime: false,
        ));
      }
    }
  }
}

class _Record {
  _Record(this.run);
  final BatteryRun run;
  late final counters = LbcCounters.from(run);
  late final int? capacity = run.estimatedKwh;
  late final spread = RunSpread.from(run, layoutKwh: capacity);
  late final isolation = _Isolation()..update(run);
}

/// An on-demand view of the existing run files. Deleted records immediately
/// disappear. The view stays bound to the vehicle that opened it.
class BatteryTrends {
  BatteryTrends(String? vin) : vin = VehicleId.normalize(vin);
  final String? vin;
  final _saved = Expando<_Record>();
  final _stream = Expando<_Isolation>();
  List<_Record> _rows = [];
  BatteryRun? _live;

  void update(Iterable<BatteryRun> runs, {BatteryRun? live}) {
    _live = live;
    _rows = [
      for (final r in runs)
        if (vin != null && r.vin == vin)
          if (identical(r, live)) _Record(r) else _saved[r] ??= _Record(r),
    ];
  }

  _Isolation _isolation(_Record row) {
    final r = row.run;
    if (!identical(r, _live) || r.isolationReadings.isEmpty) {
      return row.isolation;
    }
    return (_stream[r] ??= _Isolation())..update(r);
  }

  /// Pick the most recently observed circuit initially. Explicit user
  /// choices remain pinned as new samples arrive.
  List<IsolationCircuit> get circuits {
    final latest = <IsolationCircuit, DateTime>{};
    for (final r in _rows) {
      for (final entry in _isolation(r).last.entries) {
        final time = entry.value.time;
        final old = latest[entry.key];
        if (old == null || time.isAfter(old)) latest[entry.key] = time;
      }
    }
    return latest.keys.toList()
      ..sort((a, b) => latest[b]!.compareTo(latest[a]!));
  }

  // Distinct module numbering for the two layouts. Never borrow a capacity
  // from a different session, including another session under the same VIN.
  List<int> get layouts => <int>{
    for (final row in _rows)
      if (row.spread.moduleLatest.isNotEmpty && row.capacity != null)
        row.capacity!,
  }.toList();

  TrendPoint? _point(
    _Record row,
    TrendMetric metric,
    ModuleKey? module,
    IsolationCircuit? circuit,
    bool extreme,
    bool average,
  ) {
    final r = row.run;
    if (metric.counter) {
      final raw = switch (metric) {
        TrendMetric.calendar => row.counters.calendar,
        TrendMetric.cycling => row.counters.cycling,
        TrendMetric.relay => row.counters.relay,
        _ => null,
      };
      if (raw == null) return null;
      final relay = metric == TrendMetric.relay;
      final at = r.receivedAt[relay ? 'hvRelaySessions' : metric.name];
      return TrendPoint(
        r,
        at ?? r.end,
        relay ? raw : raw / 100,
        at == null && r.start != r.end,
        raw: raw,
      );
    }
    if (metric == TrendMetric.spread) {
      if (module != null && module.kwh != row.capacity) return null;
      final data = row.spread;
      if (average) {
        final value = module == null
            ? data.average
            : data.moduleAverages[module.id];
        final last = data.latest;
        if (value == null || last == null) return null;
        return TrendPoint(
          r,
          last.time,
          value,
          last.approximateTime,
          count: data.count,
        );
      }
      final p = module == null
          ? (extreme ? data.peak : data.latest)
          : (extreme ? data.modulePeaks : data.moduleLatest)[module.id];
      return p == null ? null : TrendPoint(r, p.time, p.mv, p.approximateTime);
    }
    if (metric == TrendMetric.resistance) {
      final iso = _isolation(row);
      if (average) {
        final last = iso.last[circuit];
        final total = iso.totals[circuit];
        if (last == null || total == null) return null;
        return TrendPoint(
          r,
          last.time,
          total.sum / total.count,
          last.approximateTime,
          count: total.count,
        );
      }
      final p = (extreme ? iso.minimum : iso.last)[circuit];
      return p == null
          ? null
          : TrendPoint(r, p.time, p.mohm, p.approximateTime);
    }
    final value = metric == TrendMetric.odo
        ? TrendPoint.odometer(r)
        : r.values[metric.name];
    if (value == null ||
        !value.isFinite ||
        value < 0 ||
        metric == TrendMetric.soh && value > 100 ||
        metric == TrendMetric.hx && value > 200 ||
        value == 0 && r.kind != RunKind.manual && metric != TrendMetric.odo) {
      return null;
    }
    final at = r.receivedAt[metric.name];
    return TrendPoint(
      r,
      at ?? r.end,
      value,
      at == null && r.start != r.end && r.kind != RunKind.manual,
    );
  }

  TrendSeries series(
    TrendMetric metric, {
    ModuleKey? module,
    IsolationCircuit? circuit,
    bool extreme = false,
    bool average = false,
    int? days,
    bool byKm = false,
  }) {
    if (metric == TrendMetric.resistance) circuit ??= circuits.firstOrNull;
    final all = <TrendPoint>[
      for (final r in _rows)
        ?_point(r, metric, module, circuit, extreme, average),
    ]..sort(TrendPoint.byTime);
    if (days != null && all.isNotEmpty) {
      final last = all.last.time.toLocal();
      final from = DateTime(last.year, last.month, last.day - days + 1);
      all.removeWhere((p) => p.time.isBefore(from));
    }
    final n = all.length;
    final mileage = byKm && metric != TrendMetric.odo;
    if (mileage) all.removeWhere((p) => p.km == null);
    return TrendSeries._(all, mileage, n - all.length);
  }
}
