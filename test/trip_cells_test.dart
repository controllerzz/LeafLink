import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/load_trace.dart';
import 'package:leaf_link/trip_cells.dart';

final start = DateTime.utc(2026, 9, 13, 7, 42, 0, 0, 95);
DateTime at(int ms, [int us = 0]) =>
    start.add(Duration(milliseconds: ms, microseconds: us));

Map<String, num> frame({int min = 3700, int delta = 95}) => {
  for (int i = 0; i < 96; i++) 'cell$i': min + (i * delta ~/ 95),
  'delta': delta,
};

Map<String, dynamic> saved(TripCells series) =>
    jsonDecode(jsonEncode(series.encode(start))) as Map<String, dynamic>;

void main() {
  test('retains all groups in wire order and immutable per-frame extrema', () {
    final data = frame();
    final series = TripCells()..add(start, data);
    data['cell0'] = 3000;
    final p = series.points.single;
    expect(series.latest, same(p));
    expect(p.time, start);
    expect(p.cells, List.generate(96, (i) => 3700 + i));
    expect(p.min, 3700);
    expect(p.max, 3795);
    expect(p.spread, 95);
    expect(p.split, isFalse);
    expect(() => p.cells[0] = 3000, throwsUnsupportedError);
    expect(() => series.points.clear(), throwsUnsupportedError);
  });

  test('invalid replies never fill missing groups from a previous cycle', () {
    for (final bad in [
      frame()..remove('cell95'),
      frame()..remove('delta'),
      frame()..['delta'] = 94,
      frame()..['delta'] = 95.1,
      frame()..['cell12'] = 3700.1,
      frame()..['cell12'] = double.nan,
      frame()..['cell12'] = 65536 + 3700,
      frame(min: 999),
      frame(min: 5000, delta: 1),
    ]) {
      final series = TripCells()
        ..add(start, frame())
        ..add(at(300), bad);
      expect(series.latest, isNull);
      expect(series.interrupted, isTrue);
      expect(series.points, hasLength(1));
      series.add(at(950), frame());
      expect(series.points, hasLength(2));
      expect(series.latest!.split, isTrue);
      expect(series.latest!.joins(series.points.first), isFalse);
    }
  });

  test('gaps persist across saves without phantom points or bridges', () {
    final series = TripCells()
      ..add(start, frame())
      ..add(at(8000), frame())
      ..add(at(8000), frame())
      ..add(at(300), frame())
      ..add(at(16000, 1), frame())
      ..gap()
      ..gap();
    final loaded = TripCells()..restore(start, at(16000, 1), saved(series), []);
    expect(loaded.interrupted, isTrue);
    expect(loaded.latest, isNull);
    expect(loaded.points, hasLength(3));
    final points = loaded.points;
    expect(points[1].joins(points[0]), isTrue);
    expect(points[2].joins(points[1]), isFalse);
    expect(points[2].split, isTrue);
    loaded.add(at(16200), frame());
    expect(loaded.latest!.split, isTrue);
    expect(loaded.interrupted, isFalse);
    loaded.add(at(16400), frame());
    expect(loaded.latest!.joins(points[3]), isTrue);
  });

  test('admits only complete fresh load samples from this cycle', () {
    final valid = LoadPoint(start, 370, -4);
    final series = TripCells()
      ..add(at(100), frame(), load: valid)
      ..add(at(200), frame(), load: valid);
    expect(series.points.first.load, same(valid));
    expect(series.points.last.load, isNull);
    final boundary = TripCells()..add(at(1500), frame(), load: valid);
    expect(boundary.latest!.load, same(valid));
    for (final p in [
      valid, // 1500 ms + 1 µs
      LoadPoint(at(1500, 2), 370, 1),
      LoadPoint(at(500), null, 0),
      LoadPoint(at(500), 370, null),
      LoadPoint(at(500), 0, 1),
      LoadPoint(at(500), double.infinity, 1),
      LoadPoint(at(500), 370, double.nan),
    ]) {
      final rejected = TripCells()..add(at(1500, 1), frame(), load: p);
      expect(rejected.points.single.load, isNull);
    }
  });

  test('matches exact restored LoadPoint, preserving reference and sag', () {
    final trace = LoadTrace()
      ..add(start, 380, 0)
      ..add(at(999, 300), 358, -92)
      ..add(at(1500), 365, -26);
    final series = TripCells()
      ..add(at(1000, 2), frame(), load: trace.points[1])
      ..add(at(1600), frame());
    final restored = LoadTrace()..restore(start, at(2000), trace.encode(start));
    final data = saved(series);
    final loaded = TripCells()..restore(start, at(2000), data, restored.points);
    final matched = loaded.points.first.load!;
    expect(matched, same(restored.points[1]));
    expect(matched.reference, same(restored.points.first));
    expect(matched.sag, 22);
    expect(loaded.points.first.time, at(1000, 2));
    expect(loaded.latest!.load, isNull);
    for (final replaced in [
      <LoadPoint>[],
      [LoadPoint(at(999, 301), 358, -92)],
      [trace.points[1], LoadPoint(at(999, 301), null, null, split: true)],
    ]) {
      final missing = TripCells()..restore(start, at(2000), data, replaced);
      expect(missing.points.first.load, isNull);
    }
  });

  test('compact and wide encodings round-trip all 96 integer readings', () {
    final series = TripCells();
    for (final delta in [0, 1, 255, 256, 4000]) {
      series.add(at(delta), frame(min: 1000, delta: delta));
    }
    final loaded = TripCells()..restore(start, at(4000), saved(series), []);
    expect(loaded.points, hasLength(5));
    for (var i = 0; i < series.points.length; i++) {
      expect(loaded.points[i].cells, series.points[i].cells);
      expect(loaded.points[i].spread, series.points[i].spread);
    }
  });

  test('bad rows cause breaks without losing subsequent valid frames', () {
    final series = TripCells()
      ..add(start, frame())
      ..add(at(1), frame());
    final data = saved(series);
    final rows = data['rows'] as List;
    final payload = rows.first[1] as String;
    final noMinimum = base64Decode(payload);
    for (var i = 2; i < noMinimum.length; i++) {
      noMinimum[i]++;
    }
    for (final bad in [
      null,
      1,
      [],
      ['bad'],
      rows.first,
      [-1, payload, 95, null],
      [9223372036854775807, payload, 95, null],
      [100, payload, 94, null],
      [100, payload, 95, null, 2],
      [100, '!' * payload.length, 95, null],
      [100, base64Encode(noMinimum), 95, null],
      [100, base64Encode(List.filled(98, 0xff)), 95, null],
      [100, 'x' * 10000, 95, null],
    ]) {
      final loaded = TripCells()
        ..restore(start, at(1), {
          ...data,
          'rows': [rows.first, bad, rows.last],
        }, []);
      expect(loaded.points, hasLength(2));
      expect(loaded.latest!.time, at(1));
      expect(loaded.latest!.split, isTrue);
    }
    final legacy = TripCells()
      ..restore(start, at(1), null, [])
      ..restore(start, at(1), {...data, 'v': 2}, []);
    expect(legacy.points, isEmpty);
  });

  test('one hour stays compact and autosaves reuse previously packed rows', () {
    final series = TripCells();
    final data = frame(delta: 15);
    for (int i = 0; i < 3600; i++) {
      final t = at(i * 1000);
      series.add(at(i * 1000 + 80), data, load: LoadPoint(t, 370, -50));
    }
    final snapshot = series.encode(start) as Map;
    expect(jsonEncode(snapshot).length, lessThan(650000));
    final previous = snapshot['rows'] as List;
    series.add(at(3600000), data);
    final next = (series.encode(start) as Map)['rows'] as List;
    expect(previous, hasLength(3600));
    expect(next, hasLength(3601));
    expect(next[3599], same(previous[3599]));
  });
}
