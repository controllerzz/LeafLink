import 'battery_run.dart';
import 'pack_layout.dart';
import 'trip_cells.dart';

/// One measured difference in mV. Old files may only give the session end.
final class SpreadValue {
  const SpreadValue(this.time, this.mv, {this.approximateTime = false});

  final DateTime time;
  final int mv;
  final bool approximateTime;
}

/// A point for a historical chart. "Latest" means the last usable reply,
/// even if a disconnect followed. It is not a live adapter status.
final class RunSpread {
  const RunSpread._({
    this.latest,
    this.peak,
    this.count = 0,
    this.average,
    this.moduleAverages = const {},
    this.moduleLatest = const {},
    this.modulePeaks = const {},
  });

  final SpreadValue? latest, peak;
  final Map<int, SpreadValue> moduleLatest, modulePeaks;
  // Every full frame contributes one spread per module and one pack spread.
  // A legacy scalar alone can supply the pack value but no module values.
  final int count;
  final double? average;
  final Map<int, double> moduleAverages;

  // TripCells is append-only. Cache per object and layout, never by VIN or
  // filename. Dropping a trip also frees all its cached summaries.
  static final _cache = Expando<Map<int?, _Series>>();

  factory RunSpread.from(BatteryRun run, {int? layoutKwh}) {
    final layout = PackLayout.forCapacity(layoutKwh ?? run.estimatedKwh);
    final trace = run.tripCells;
    if (trace.points.isNotEmpty) {
      final layouts = _cache[trace] ??= {};
      final series = layouts[layout?.kwh] ??= _Series();
      return series.update(trace.points, layout);
    }

    // BatteryRun.fromJson already decodes old 2102 pages, including logs
    // without timeByField. Never re-read a stale page after a reconnect.
    final delta = _validSpread(run.values['delta']);
    final time = run.receivedAt['delta'];
    final last = delta == null
        ? null
        : SpreadValue(time ?? run.end, delta, approximateTime: time == null);
    final modules = <int, SpreadValue>{};
    var valid = last != null;
    if (last != null && run.values.keys.any(_cellKey.hasMatch)) {
      // Apply the same 96-group validity and extrema checks as trip capture.
      final snapshot = TripCells()..add(last.time, run.values);
      final point = snapshot.latest;
      valid = point != null && _sameFrame(run, time);
      if (valid && layout != null) {
        for (final m in layout.modules) {
          modules[m.id] = SpreadValue(
            last.time,
            _spread(point.cells, m),
            approximateTime: last.approximateTime,
          );
        }
      }
    }

    // A snapshot alone says nothing about a trip maximum. A separately
    // recorded maximum can survive even if no series was recovered.
    final max = run.kind == RunKind.trip
        ? _validSpread(run.values['tripMaxSpread'])
        : null;
    return RunSpread._(
      latest: last,
      count: valid ? 1 : 0,
      average: valid ? last?.mv.toDouble() : null,
      moduleAverages: Map.unmodifiable({
        for (final m in modules.entries) m.key: m.value.mv.toDouble(),
      }),
      moduleLatest: Map.unmodifiable(modules),
      peak: max == null || max < (delta ?? 0)
          ? null
          : max == delta
          ? last
          : SpreadValue(run.end, max, approximateTime: true),
    );
  }
}

final _cellKey = RegExp(r'^cell\d+$');

int? _validSpread(num? value) =>
    value is int && value >= 0 && value <= 4000 ? value : null;

bool _sameFrame(BatteryRun run, DateTime? time) {
  // Live scans retain individual timestamps. Saved 2102 snapshots have
  // only the shared 'delta' timestamp, or none in older files.
  for (var i = 0; i < 96; i++) {
    final at = run.receivedAt['cell$i'];
    if (at != null && at != time) return false;
  }
  return true;
}

int _spread(List<int> cells, PackModule m) {
  var low = cells[m.start - 1], high = low;
  for (var i = m.start; i < m.end; i++) {
    final v = cells[i];
    if (v < low) low = v;
    if (v > high) high = v;
  }
  return high - low;
}

class _Series {
  int _count = 0;
  int _sum = 0;
  final _moduleSums = <int, int>{};
  RunSpread _result = const RunSpread._();

  RunSpread update(List<TripCellPoint> points, PackLayout? layout) {
    if (points.length == _count) return _result;
    var peak = _result.peak;
    final peaks = {..._result.modulePeaks};
    final latest = <int, SpreadValue>{};
    for (var i = _count; i < points.length; i++) {
      final point = points[i];
      _sum += point.spread;
      if (peak == null || point.spread > peak.mv) {
        peak = SpreadValue(point.time, point.spread);
      }
      if (layout == null) continue;
      for (final m in layout.modules) {
        final mv = _spread(point.cells, m);
        _moduleSums[m.id] = (_moduleSums[m.id] ?? 0) + mv;
        if (mv > (peaks[m.id]?.mv ?? -1)) {
          peaks[m.id] = SpreadValue(point.time, mv);
        }
        if (i == points.length - 1) {
          latest[m.id] = SpreadValue(point.time, mv);
        }
      }
    }
    _count = points.length;
    return _result = RunSpread._(
      latest: SpreadValue(points.last.time, points.last.spread),
      count: _count,
      average: _sum / _count,
      moduleAverages: Map.unmodifiable({
        for (final m in _moduleSums.entries) m.key: m.value / _count,
      }),
      peak: peak,
      moduleLatest: Map.unmodifiable(latest),
      modulePeaks: Map.unmodifiable(peaks),
    );
  }
}
