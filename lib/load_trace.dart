/// One pack reply. Keep the LBC sign convention on disk. On the chart
/// both current and power point up on discharge and down on charge.
class LoadPoint {
  const LoadPoint(
    this.time,
    this.volts,
    this.amps, {
    this.split = false,
    this.reference,
  });
  final DateTime time;
  final double? volts, amps;
  final bool split;
  final LoadPoint? reference;

  double? get drawAmps => amps == null
      ? null
      : amps == 0
      ? 0
      : -amps!;
  double? get kw =>
      volts == null || amps == null ? null : volts! * drawAmps! / 1000;
  double? get sag => reference == null ? null : reference!.volts! - volts!;
  bool joins(LoadPoint previous) =>
      !split && time.difference(previous.time) <= const Duration(seconds: 8);
}

/// Samples are never assembled from the session's last known values. A
/// separate stream retains subsecond peaks and explicit breaks on reconnect.
class LoadTrace {
  final points = <LoadPoint>[];
  LoadPoint? maximum;
  LoadPoint? _base;
  bool _split = false;
  bool paired = false;

  void expire(DateTime at) {
    if (_base != null &&
        at.difference(_base!.time) > const Duration(seconds: 30)) {
      _base = null;
    }
  }

  bool get hasReference => _base != null;

  void gap([DateTime? at]) {
    _base = null;
    _split = true;
    if (at != null && points.isNotEmpty && at.isAfter(points.last.time)) {
      points.add(LoadPoint(at, null, null, split: true));
    }
  }

  void add(DateTime at, num? voltage, num? current) {
    if (points.isNotEmpty && !at.isAfter(points.last.time)) return;
    final volts = voltage != null && voltage.isFinite && voltage > 0
        ? voltage.toDouble()
        : null;
    final amps = current != null && current.isFinite
        ? current.toDouble()
        : null;
    if (volts == null && amps == null) {
      gap(at);
      return;
    }
    expire(at);
    final valid = volts != null && amps != null;
    final baseline = _base;
    final point = LoadPoint(
      at,
      volts,
      amps,
      split: _split,
      reference:
          valid && amps < -5 && baseline != null && baseline.volts! > volts
          ? baseline
          : null,
    );
    points.add(point);
    _split = !valid;
    if (!valid || amps > 5) {
      _base = null;
    } else if (amps.abs() <= 5) {
      _base = point;
    }
    if (valid) paired = true;
    if ((point.sag ?? 0) > (maximum?.sag ?? 0)) maximum = point;
  }

  List<List<num?>> encode(DateTime start) => [
    for (final p in points)
      [
        p.time.difference(start).inMicroseconds,
        p.volts,
        p.amps,
        if (p.split) 1,
      ],
  ];

  void restore(DateTime start, DateTime end, List rows) {
    final elapsed = end.difference(start).inMicroseconds;
    for (final row in rows) {
      if (row case [int delta, num? volts, num? amps, ...]) {
        if (delta < 0 ||
            delta > elapsed && (volts != null || amps != null) ||
            delta > 8640000000000000000 - start.microsecondsSinceEpoch) {
          continue;
        }
        final at = start.add(Duration(microseconds: delta));
        if (points.isNotEmpty && !at.isAfter(points.last.time)) continue;
        if (row.length > 3 && row[3] == 1) gap();
        add(at, volts, amps);
      }
    }
  }

  // Older trips recorded voltage, power and missed replies independently.
  // Never interpolate current between timestamps or across a missing reply.
  void restoreLegacy(
    List<({DateTime time, double value})> voltage,
    List<({DateTime time, double value})> power,
    Iterable<DateTime> missing,
  ) {
    if (voltage.isEmpty) return;
    final watts = {for (final p in power) p.time: p.value * 1000};
    final gaps = missing.iterator;
    var more = gaps.moveNext();
    for (final p in voltage) {
      while (more && gaps.current.isBefore(p.time)) {
        gap(gaps.current);
        more = gaps.moveNext();
      }
      final w = watts[p.time];
      // Round off U * I / U floating-point noise around the 5 A threshold.
      final current = w == null || p.value <= 0
          ? null
          : (-w / p.value * 1e6).roundToDouble() / 1e6;
      add(p.time, p.value, current);
    }
    while (more) {
      gap(gaps.current);
      more = gaps.moveNext();
    }
  }
}
