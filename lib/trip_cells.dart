import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'load_trace.dart';

const _count = 96;
const _maxGap = Duration(seconds: 8);
const _maxLoadAge = Duration(milliseconds: 1500);

/// One complete LBC reply, in wire order and in millivolts.
final class TripCellPoint {
  TripCellPoint._(
    this.time,
    Uint16List values,
    this.min,
    this.max,
    this.split,
    this.load,
  ) : cells = values.asUnmodifiableView();

  final DateTime time;
  final List<int> cells;
  final int min, max;
  final bool split;
  final LoadPoint? load;
  int get spread => max - min;

  bool joins(TripCellPoint previous) =>
      !split &&
      time.isAfter(previous.time) &&
      time.difference(previous.time) <= _maxGap;
}

final class TripCells {
  final _points = <TripCellPoint>[];
  late final List<TripCellPoint> points = UnmodifiableListView(_points);
  bool _split = false;
  bool get interrupted => _split;
  TripCellPoint? get latest => interrupted ? null : _points.lastOrNull;

  void gap() => _split = true;

  void add(DateTime at, Map<String, num> data, {LoadPoint? load}) {
    if (_points.isNotEmpty && !at.isAfter(_points.last.time)) return;
    final delta = data['delta'];
    if (delta is! int || delta < 0 || delta > 4000) return gap();
    final values = Uint16List(_count);
    for (var i = 0; i < _count; i++) {
      final mv = data['cell$i'];
      // Validate before narrowing to uint16 so overflow cannot wrap.
      if (mv is! int || mv < 1000 || mv > 5000) return gap();
      values[i] = mv;
    }
    _append(at, values, delta, load);
  }

  void _append(DateTime at, Uint16List values, int delta, LoadPoint? load) {
    var min = values.first, max = min;
    for (final mv in values) {
      if (mv < min) min = mv;
      if (mv > max) max = mv;
    }
    if (min < 1000 || max > 5000 || max - min != delta) return gap();

    final previous = _points.lastOrNull;
    final split =
        _split || previous != null && at.difference(previous.time) > _maxGap;
    // The polling cycle supplies the candidate. Never carry the previous
    // cycle's load into a later frame, even when both were read very quickly.
    if (load != null &&
        (load.time.isAfter(at) ||
            at.difference(load.time) > _maxLoadAge ||
            previous != null && !load.time.isAfter(previous.time) ||
            load.volts == null ||
            !load.volts!.isFinite ||
            load.volts! <= 0 ||
            load.amps == null ||
            !load.amps!.isFinite)) {
      load = null;
    }
    _points.add(TripCellPoint._(at, values, min, max, split, load));
    _split = false;
  }

  // Version 1 stores a big-endian minimum followed by 96 one-byte offsets.
  // For wider spreads store all 96 big-endian uint16 readings losslessly.
  static String _pack(TripCellPoint point) {
    final compact = point.spread <= 255;
    final bytes = ByteData(compact ? _count + 2 : _count * 2);
    if (compact) bytes.setUint16(0, point.min);
    for (var i = 0; i < _count; i++) {
      if (compact) {
        bytes.setUint8(i + 2, point.cells[i] - point.min);
      } else {
        bytes.setUint16(i * 2, point.cells[i]);
      }
    }
    return base64Encode(bytes.buffer.asUint8List());
  }

  static Uint16List? _unpack(String encoded, int delta) {
    if (delta < 0 || delta > 4000) return null;
    final compact = delta <= 255;
    final size = compact ? _count + 2 : _count * 2;
    if (encoded.length != ((size + 2) ~/ 3) * 4) return null;
    try {
      final raw = base64Decode(encoded);
      if (raw.length != size) return null;
      final bytes = ByteData.sublistView(raw);
      final base = bytes.getUint16(0);
      if (base < 1000 || base > 5000) return null;
      final values = Uint16List(_count);
      for (var i = 0; i < _count; i++) {
        values[i] = compact ? base + raw[i + 2] : bytes.getUint16(i * 2);
      }
      if (compact && !values.contains(base)) return null;
      return values;
    } on FormatException {
      return null;
    }
  }

  DateTime? _origin;
  List<List<Object?>> _rows = const [];

  /// Freeze each snapshot and only pack new frames on periodic saves.
  /// Rows use the same microsecond offsets as LoadTrace, including the
  /// original pack timestamp so sag is read from the exact LoadPoint.
  Object encode(DateTime start) {
    if (start != _origin) {
      _origin = start;
      _rows = const [];
    }
    if (_rows.length < _points.length) {
      _rows = List.unmodifiable([
        ..._rows,
        for (final p in _points.skip(_rows.length))
          List<Object?>.unmodifiable([
            p.time.difference(start).inMicroseconds,
            _pack(p),
            p.spread,
            p.load?.time.difference(start).inMicroseconds,
            if (p.split) 1,
          ]),
      ]);
    }
    return {'v': 1, 'rows': _rows, if (interrupted) 'gap': true};
  }

  void restore(
    DateTime start,
    DateTime end,
    Object? rows,
    List<LoadPoint> loads,
  ) {
    if (rows is! Map || rows['v'] != 1 || rows['rows'] is! List) return;
    final elapsed = end.difference(start).inMicroseconds;
    var index = -1;
    for (final row in rows['rows'] as List) {
      if (row case [
        int offset,
        String encoded,
        int delta,
        int? loadOffset,
        ...,
      ]) {
        if (offset < 0 ||
            offset > elapsed ||
            row.length > 5 ||
            row.length == 5 && row[4] != 1) {
          gap();
          continue;
        }
        final at = start.add(Duration(microseconds: offset));
        if (_points.isNotEmpty && !at.isAfter(_points.last.time)) {
          gap();
          continue;
        }
        final values = _unpack(encoded, delta);
        if (values == null) {
          gap();
          continue;
        }
        // Both traces are chronological. A missing reply or a newer pack
        // reply invalidates a link, never replace it with a nearby sample.
        while (index + 1 < loads.length && !loads[index + 1].time.isAfter(at)) {
          index++;
        }
        final candidate = index < 0 ? null : loads[index];
        final load =
            loadOffset != null &&
                loadOffset >= 0 &&
                candidate?.time.difference(start).inMicroseconds == loadOffset
            ? candidate
            : null;
        if (row.length == 5) gap();
        _append(at, values, delta, load);
      } else {
        gap();
      }
    }
    if (rows['gap'] == true) gap();
  }
}
