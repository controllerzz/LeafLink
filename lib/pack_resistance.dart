import 'dart:collection';

import 'battery_run.dart';
import 'load_trace.dart';

/// Apparent discharge resistance at a change in load. Times refer to the
/// two replies, not the (unknown) start and duration of the load pulse.
final class ResistancePoint {
  const ResistancePoint._(this.before, this.after);
  final LoadPoint before, after;
  double get deltaAmps => after.drawAmps! - before.drawAmps!;
  double get dropVolts => before.volts! - after.volts!;
  double get milliohms => 1000 * dropVolts / deltaAmps;
  Duration get interval => after.time.difference(before.time);
}

/// A view over the original paired pack samples, shared by live view, saved
/// trips and export. These are selection rules for this app, not Nissan
/// thresholds. No interpolation, OCV estimate, stale values or charge steps.
final class PackResistance {
  PackResistance._();
  static const minDeltaAmps = 20;
  static const minSpacing = Duration(milliseconds: 200);
  static const maxSpacing = Duration(milliseconds: 1500);
  static final _cache = Expando<PackResistance>();

  static PackResistance of(BatteryRun run) {
    final result = _cache[run] ??= PackResistance._();
    if (run.kind == RunKind.trip) result._extend(run);
    return result;
  }

  final _events = <ResistancePoint>[];
  late final List<ResistancePoint> points = UnmodifiableListView(_events);
  final _sorted = <double>[];
  int _next = 1;
  double _sum = 0;

  double? get mean => _events.isEmpty ? null : _sum / _events.length;

  double? get median {
    if (_sorted.isEmpty) return null;
    final mid = _sorted.length ~/ 2;
    return _sorted.length.isOdd
        ? _sorted[mid]
        : (_sorted[mid - 1] + _sorted[mid]) / 2;
  }

  static bool _valid(LoadPoint p) {
    final u = p.volts;
    final i = p.drawAmps;
    return u != null && u >= 100 && u <= 450 && i != null && i >= 0 && i <= 600;
  }

  void _extend(BatteryRun run) {
    final source = run.loadTrace.points;
    for (; _next < source.length; _next++) {
      final a = source[_next - 1], b = source[_next];
      if (b.split || !_valid(a) || !_valid(b)) continue;
      final p = ResistancePoint._(a, b);
      if (p.interval < minSpacing ||
          p.interval > maxSpacing ||
          p.dropVolts <= 0 ||
          // 21 01 encodes milliamps. Compare at the sensor resolution.
          (p.deltaAmps * 1000).round() < minDeltaAmps * 1000 ||
          run.hasPauseBetween(a.time, b.time)) {
        continue;
      }
      _events.add(p);
      final value = p.milliohms;
      _sum += value;
      int lo = 0, hi = _sorted.length;
      while (lo < hi) {
        final mid = (lo + hi) ~/ 2;
        if (_sorted[mid] < value) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      _sorted.insert(lo, value);
    }
  }

  /// SOC and temperature are sampled on their own schedules. Do not use
  /// values from the future or reuse the last known value across a reconnect.
  static double? contextAt(
    BatteryRun run,
    List<TracePoint> trace,
    DateTime at,
  ) {
    int lo = 0, hi = trace.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (trace[mid].time.isAfter(at)) {
        hi = mid;
      } else {
        lo = mid + 1;
      }
    }
    if (lo == 0) return null;
    final p = trace[lo - 1];
    if (at.difference(p.time) > const Duration(seconds: 15) ||
        run.hasPauseBetween(p.time, at) ||
        !p.value.isFinite) {
      return null;
    }
    return p.value;
  }
}
