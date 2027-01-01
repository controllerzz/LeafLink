import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/elm327.dart';
import 'package:leaf_link/pack_balance.dart';
import 'package:leaf_link/pack_layout.dart';
import 'package:leaf_link/run_spread.dart';

final start = DateTime.utc(2026, 9, 9, 9, 15, 20, 2, 42);
DateTime at(int seconds) => start.add(Duration(seconds: seconds));

Map<String, num> frame(Map<int, int> offsets) {
  final cells = [for (var n = 1; n <= 96; n++) 3800 + (offsets[n] ?? 0)];
  return {
    'delta': cells.reduce(math.max) - cells.reduce(math.min),
    for (var i = 0; i < 96; i++) 'cell$i': cells[i],
  };
}

BatteryRun reload(BatteryRun run) =>
    BatteryRun.fromJson(jsonDecode(jsonEncode(run.toJson())));

void main() {
  test('mean uses each complete spread including zero across pauses', () {
    final trip = BatteryRun(start: start, kind: RunKind.trip, tripLayoutKwh: 40)
      ..add(at(1), frame({1: -10, 5: 9}))
      ..add(at(2), frame({1: 10, 5: -9}))
      ..add(at(3), frame({1: 90})..remove('cell95'))
      ..pauseForReconnect(at(4));
    final before = RunSpread.from(trip);
    expect(before.count, 2);
    expect(before.average, 19);
    expect(before.moduleAverages[1], 10);
    expect(before.moduleAverages[2], 9);
    expect(before.latest!.time, at(2));
    expect(before.moduleAverages.clear, throwsUnsupportedError);
    trip
      ..resumeAfterReconnect(at(14))
      ..add(at(15), frame({}))
      ..add(at(16), frame({5: 3})..['delta'] = 7);
    for (final r in [trip, reload(trip)]) {
      final result = RunSpread.from(r);
      expect(result.count, 3);
      expect(result.average, 38 / 3);
      expect(result.moduleAverages[1], 20 / 3);
      expect(result.moduleAverages[2], 6);
      expect(result.moduleAverages[3], 0);
      expect(result.latest!.time, at(15));
      final large = RunSpread.from(r, layoutKwh: 62);
      expect(large.moduleAverages[1], 38 / 3);
      expect(large.moduleAverages, hasLength(16));
    }
    expect(before.count, 2);
    expect(before.moduleAverages[1], 10);
  });

  test('fallback averages require an intact snapshot or a legacy scalar', () {
    final scan = BatteryRun(start: start, kind: RunKind.scan)
      ..add(at(1), frame({1: 10})..remove('cell95'));
    var summary = RunSpread.from(scan, layoutKwh: 40);
    expect(summary.count, 0);
    expect(summary.average, isNull);
    expect(summary.moduleAverages, isEmpty);
    scan.add(at(2), frame({1: 9}));
    summary = RunSpread.from(scan, layoutKwh: 40);
    expect(summary.count, 1);
    expect(summary.average, 9);
    expect(summary.moduleAverages[1], 9);
    expect(summary.moduleAverages[2], 0);
    final scalar = BatteryRun(
      start: start,
      kind: RunKind.trip,
      values: {'delta': 0, 'tripMaxSpread': 18},
    );
    summary = RunSpread.from(scalar, layoutKwh: 40);
    expect(summary.count, 1);
    expect(summary.average, 0);
    expect(summary.moduleAverages, isEmpty);
    scalar.values.remove('delta');
    summary = RunSpread.from(scalar);
    expect(summary.count, 0);
    expect(summary.average, isNull);
  });

  test('each peak has its own timestamp, even after a gap and reload', () {
    final trip = BatteryRun(start: start, kind: RunKind.trip, tripLayoutKwh: 62)
      ..add(at(1), frame({1: -24}))
      ..add(at(2), frame({8: 17, 7: -19}))
      ..add(at(3), frame({96: 26}))
      ..pauseForReconnect(at(4));
    for (final run in [trip, reload(trip)]) {
      final result = RunSpread.from(run);
      expect(result.latest!.mv, 26);
      expect(result.latest!.time, at(3));
      expect(result.latest!.approximateTime, isFalse);
      expect(result.peak!.mv, 36);
      expect(result.peak!.time, at(2));
      expect(result.modulePeaks, hasLength(16));
      expect(result.modulePeaks[1]!.mv, 24);
      expect(result.modulePeaks[1]!.time, at(1));
      expect(result.modulePeaks[2]!.mv, 17);
      expect(result.modulePeaks[2]!.time, at(2));
      expect(result.moduleLatest[1]!.mv, 0);
      expect(result.moduleLatest[16]!.mv, 26);
      expect(result.moduleLatest[16]!.time, at(3));
      expect(result.modulePeaks[16]!.time, at(3));
    }
  });

  test('no layout guess, both explicit layouts match the group viewer', () {
    final trip = BatteryRun(start: start, kind: RunKind.trip)
      ..add(at(1), frame({4: 8, 5: -7, 86: 12, 93: 8, 96: -4}));
    for (final capacity in [null, 24, 60]) {
      final result = RunSpread.from(trip, layoutKwh: capacity);
      expect(result.latest!.mv, 19);
      expect(result.peak!.mv, 19);
      expect(result.moduleLatest, isEmpty);
      expect(result.modulePeaks, isEmpty);
    }
    for (final layout in [PackLayout.standard, PackLayout.large]) {
      final result = RunSpread.from(trip, layoutKwh: layout.kwh);
      final reference = PackBalance(layout, trip.tripCells.latest!.cells);
      expect(result.moduleLatest, hasLength(layout.modules.length));
      for (final module in layout.modules) {
        final expected = reference.spread(module.id);
        expect(result.moduleLatest[module.id]!.mv, expected);
        expect(result.modulePeaks[module.id]!.mv, expected);
      }
    }
    expect(trip.estimatedKwh, isNull);
  });

  test('old 2102 snapshot recovers all modules with approximate time', () {
    final raw = [
      0x61,
      0x02,
      for (var i = 1; i <= 96; i++) ...[0x0e, i == 96 ? 0xf0 : 0xe7],
      0,
      0,
      0,
      0,
    ];
    final run = BatteryRun(
      start: start,
      end: at(65),
      kind: RunKind.trip,
      pages: {
        LeafQuery.cells.request: raw
            .map((v) => v.toRadixString(16).padLeft(2, '0'))
            .join(),
      },
    );
    final restored = reload(run);
    final result = RunSpread.from(restored, layoutKwh: 40);
    expect(result.latest!.mv, 9);
    expect(result.latest!.time, at(65));
    expect(result.latest!.approximateTime, isTrue);
    expect(result.moduleLatest[24]!.mv, 9);
    expect(result.moduleLatest[24]!.time, at(65));
    expect(result.moduleLatest[24]!.approximateTime, isTrue);
    expect(result.peak, isNull);
    expect(result.modulePeaks, isEmpty);
    expect(restored.tripCells.points, isEmpty);
  });

  test('scans use the actual 2102 time and preserve true zeroes', () {
    final scan = BatteryRun(start: start, kind: RunKind.scan)
      ..add(at(1), frame({1: -12}))
      ..add(at(2), frame({}))
      ..add(at(5), {'soh': 86.6});
    for (final source in [scan, reload(scan)]) {
      final result = RunSpread.from(source, layoutKwh: 40);
      expect(result.latest!.mv, 0);
      expect(result.latest!.time, at(2));
      expect(result.latest!.approximateTime, isFalse);
      expect(result.moduleLatest[1]!.mv, 0);
      expect(result.moduleLatest[1]!.time, at(2));
      expect(result.peak, isNull);
      expect(result.modulePeaks, isEmpty);
    }
  });

  test(
    'never mix snapshots, invalid or partial frames into module history',
    () {
      final scan = BatteryRun(start: start, kind: RunKind.scan);
      for (final data in [
        frame({2: 12})..remove('cell95'),
        frame({1: 1})..['delta'] = 999,
        frame({2: 12})..['cell95'] = 0,
        frame({1: 10})..remove('delta'),
        <String, num>{'delta': 7},
      ]) {
        scan.values.clear();
        scan.add(at(1), data);
        final result = RunSpread.from(scan, layoutKwh: 62);
        expect(result.moduleLatest, isEmpty);
        expect(result.modulePeaks, isEmpty);
      }
      scan.add(at(2), frame({1: 3}));
      scan.add(at(3), {'cell0': 3797, 'delta': 3});
      expect(RunSpread.from(scan, layoutKwh: 62).moduleLatest, isEmpty);
      for (final bad in [null, -1, 0.1, double.nan, 4001]) {
        final run = BatteryRun(
          start: start,
          kind: RunKind.trip,
          values: {'delta': ?bad},
        );
        final result = RunSpread.from(run);
        expect(result.latest, isNull);
        expect(result.peak, isNull);
      }
    },
  );

  test('old scalar measurements do not supply a module or exact peak time', () {
    final trip = BatteryRun(start: start, kind: RunKind.trip)
      ..add(at(1), {'delta': 7, 'tripMaxSpread': 20})
      ..add(at(2), {'odo': 42567});
    final result = RunSpread.from(reload(trip), layoutKwh: 40);
    expect(result.latest!.mv, 7);
    expect(result.latest!.time, at(1));
    expect(result.peak!.mv, 20);
    expect(result.peak!.approximateTime, isTrue);
    expect(result.moduleLatest, isEmpty);
    expect(result.modulePeaks, isEmpty);
  });

  test('cached reductions remain immutable, incremental and per trip', () {
    final a = BatteryRun(start: start, kind: RunKind.trip, tripLayoutKwh: 40);
    final b = BatteryRun(start: start, kind: RunKind.trip, tripLayoutKwh: 40);
    final groups = frame({1: 5});
    for (var i = 0; i < 3600; i++) {
      a.add(at(i), groups);
    }
    final first = RunSpread.from(a);
    expect(RunSpread.from(a), same(first));
    expect(first.peak!.time, start);
    expect(first.modulePeaks[1]!.time, start);
    expect(() => first.moduleLatest.clear(), throwsUnsupportedError);
    expect(() => first.modulePeaks.clear(), throwsUnsupportedError);
    b.add(start, frame({1: 89}));
    expect(RunSpread.from(b).peak!.mv, 89);
    a.add(at(3600), frame({5: 8}));
    final next = RunSpread.from(a);
    expect(next.peak!.time, at(3600));
    expect(next.modulePeaks[1]!.time, start);
    expect(next.modulePeaks[2]!.mv, 8);
    expect(first.modulePeaks[2]!.mv, 0);
    expect(first.latest!.time, at(3599));
    expect(next.latest!.time, at(3600));
  });
}
