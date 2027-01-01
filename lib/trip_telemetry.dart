part of 'battery_run.dart';

/// Telemetry has its own clocks. A delayed speed reading is not a second
/// battery sample and must not enter the power, resistance or energy reducers.
mixin _TripTelemetry {
  DateTime get start;
  DateTime get end;
  set end(DateTime at);
  RunKind get kind;
  bool get complete;
  bool get pausedForReconnect;
  bool hasPauseBetween(DateTime earlier, DateTime later);
  List<List<num>> _series(List<TracePoint> trace);
  void _restore(List<TracePoint> trace, List<dynamic>? items);
  Map<String, num> get values;
  Map<String, DateTime> get receivedAt;

  final speedTrace = <TracePoint>[];
  final channels = <String, TripChannel>{};
  final channelTraces = <String, List<TracePoint>>{};
  final _gaps = <String, List<DateTime>>{};

  bool speedGap(DateTime a, DateTime b) =>
      b.difference(a) > const Duration(seconds: 8) || channelGap('speed', a, b);

  bool channelGap(String id, DateTime a, DateTime b) {
    if (hasPauseBetween(a, b)) return true;
    final times = _gaps[id];
    if (times == null || times.isEmpty || a.isAfter(times.last)) return false;
    int lo = 0, hi = times.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (times[mid].isBefore(a)) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo < times.length && times[lo].isBefore(b);
  }

  /// Nearest independent measurement, never extrapolate over a gap.
  double? speedAt(DateTime time) {
    int lo = 0, hi = speedTrace.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (speedTrace[mid].time.isBefore(time)) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    if (lo > 0 &&
        lo < speedTrace.length &&
        speedTrace[lo].time != time &&
        speedGap(speedTrace[lo - 1].time, speedTrace[lo].time)) {
      return null;
    }
    TracePoint? best;
    var age = const Duration(seconds: 5);
    for (final i in [lo - 1, lo]) {
      if (i < 0 || i >= speedTrace.length) continue;
      final p = speedTrace[i];
      final dt = p.time.difference(time).abs();
      if (dt > age) continue;
      if (p.time.isBefore(time)
          ? speedGap(p.time, time)
          : speedGap(time, p.time)) {
        continue;
      }
      best = p;
      age = dt;
    }
    return best?.value;
  }

  void _separate(String id, List<TracePoint>? series) {
    if (series == null || series.isEmpty) return;
    final gaps = _gaps.putIfAbsent(id, () => []);
    final at = series.last.time;
    if (gaps.isEmpty || at.isAfter(gaps.last)) gaps.add(at);
  }

  void missSpeed() {
    if (complete || kind != RunKind.trip) return;
    _separate('speed', speedTrace);
    values.remove('speed');
    receivedAt.remove('speed');
  }

  void separateChannel(String id) => _separate(id, channelTraces[id]);

  void addChannel(TripChannel channel, DateTime at, double? value) {
    if (complete ||
        pausedForReconnect ||
        kind != RunKind.trip ||
        at.isBefore(end)) {
      return;
    }
    if (value == null || !value.isFinite) {
      separateChannel(channel.id);
      return;
    }
    end = at;
    channels[channel.id] = channel;
    final points = channelTraces.putIfAbsent(channel.id, () => []);
    if (points.isNotEmpty && points.last.time == at) points.removeLast();
    points.add((time: at, value: value));
  }

  Map<String, Object> _telemetryJson() => {
    if (speedTrace.isNotEmpty) 'speedSeries': _series(speedTrace),
    if (channels.isNotEmpty)
      'channelSeries': [
        for (final entry in channels.entries)
          [entry.value.toJson(), _series(channelTraces[entry.key]!)],
      ],
    if (_gaps.isNotEmpty)
      'channelBreaks': {
        for (final entry in _gaps.entries)
          entry.key: [
            for (final t in entry.value) t.difference(start).inMicroseconds,
          ],
      },
  };

  void _loadTelemetry(Map<String, dynamic> json) {
    if (json['speedSeries'] case final List rows) {
      _restore(speedTrace, rows);
      speedTrace.removeWhere((p) => p.value < 0 || p.value >= 255);
    }
    if (json['channelSeries'] case final List rows) {
      for (final row in rows) {
        if (row case [final descriptor, final List samples]) {
          final c = TripChannel.archived(descriptor);
          if (c == null || channels.containsKey(c.id)) continue;
          final trace = <TracePoint>[];
          _restore(trace, samples);
          if (trace.isNotEmpty) {
            channels[c.id] = c;
            channelTraces[c.id] = trace;
          }
        }
      }
    }
    if (json['channelBreaks'] case final Map breaks) {
      for (final entry in breaks.entries) {
        final id = entry.key;
        if (id is! String || (id != 'speed' && !channels.containsKey(id))) {
          continue;
        }
        final micros = entry.value;
        if (micros is! List) continue;
        int previous = -1;
        for (final v in micros) {
          if (v is! int ||
              v <= previous ||
              v > end.difference(start).inMicroseconds) {
            continue;
          }
          _gaps
              .putIfAbsent(id, () => [])
              .add(start.add(Duration(microseconds: v)));
          previous = v;
        }
      }
    }
  }
}
