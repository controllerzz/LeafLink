import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/elm327.dart' show LeafQuery;
import 'package:leaf_link/pack_resistance.dart';
import 'package:leaf_link/ze1.dart';

final _start = DateTime.utc(2026, 8, 1, 23, 59, 59);
DateTime _at(int ms) => _start.add(Duration(milliseconds: ms));
BatteryRun _trip() => BatteryRun(start: _start, kind: RunKind.trip);
BatteryRun _restore(BatteryRun run) =>
    BatteryRun.fromJson(jsonDecode(jsonEncode(run.toJson())));

Map<String, num> _pack(int centivolts, int milliamps) {
  final frame = ByteData(Ze1.packLength)
    ..setUint16(0, 0x6101)
    ..setInt32(8, milliamps)
    ..setUint16(20, centivolts)
    // Keep SOC unavailable unless explicitly supplied by the test.
    ..setUint16(33, 0xffff)
    ..setUint8(35, 0xff);
  return Ze1.decode(LeafQuery.pack, frame.buffer.asUint8List());
}

PackResistance _pair({
  double u1 = 360,
  double u2 = 358,
  double i1 = 0,
  double i2 = -20,
  int us = 500000,
}) {
  final run = _trip()
    ..add(_start, {'volts': u1, 'amps': i1})
    ..add(_start.add(Duration(microseconds: us)), {'volts': u2, 'amps': i2});
  return PackResistance.of(run);
}

void main() {
  test('LBC 21 01 signed milliamps, centivolts and timestamps survive JSON', () {
    final run = _trip()
      ..add(_at(850), _pack(36250, -12032))
      ..add(_at(1375), _pack(36000, -32032))
      ..finish(byUser: true, at: _at(1400));
    // The true difference is exactly 20 A despite binary floating-point error.
    for (final trip in [run, _restore(run)]) {
      final point = PackResistance.of(trip).points.single;
      expect(point.before.time, _at(850));
      expect(point.after.time, _at(1375));
      expect(point.interval, const Duration(milliseconds: 525));
      expect(point.before.amps, -12.032);
      expect(point.after.drawAmps, 32.032);
      expect(point.deltaAmps, closeTo(20, 1e-10));
      expect(point.dropVolts, 2.5);
      expect(point.milliohms, closeTo(125, 1e-10));
    }
  });

  test('includes both interval limits and rejects a microsecond outside', () {
    for (final us in [200000, 1500000]) {
      expect(_pair(us: us).points.single.milliohms, 100);
    }
    for (final us in [0, 199999, 1500001]) {
      expect(_pair(us: us).points, isEmpty);
    }
  });

  test('requires an increasing discharge and a strictly positive drop', () {
    expect(_pair(i2: -19.999).points, isEmpty);
    expect(_pair(i1: -40, i2: -20).points, isEmpty);
    expect(_pair(i1: 10, i2: -30).points, isEmpty);
    expect(_pair(i1: -30, i2: 10).points, isEmpty);
    expect(_pair(i1: 50, i2: 20).points, isEmpty);
    expect(_pair(u2: 360).points, isEmpty);
    expect(_pair(u2: 361).points, isEmpty);
    expect(_pair(u2: 359.99).points.single.milliohms, closeTo(.5, 1e-9));
  });

  test('rejects invalid endpoints and accepts the decoder bounds', () {
    expect(_pair(u1: 450, u2: 100, i2: -600).points, hasLength(1));
    expect(_pair(u1: 450.01).points, isEmpty);
    expect(_pair(u2: 99.99).points, isEmpty);
    expect(_pair(i2: -600.001).points, isEmpty);
    expect(_pair(i1: double.nan).points, isEmpty);
    expect(_pair(u2: double.infinity).points, isEmpty);
  });

  test('does not combine partial replies or skip a missed UDS sample', () {
    for (final middle in <Map<String, num>?>[
      {'volts': 359},
      {'amps': -22},
      {},
      null,
    ]) {
      final run = _trip()..add(_at(0), _pack(36000, 0));
      if (middle == null) {
        run.gap(missingPackAt: _at(250));
      } else {
        run.add(_at(250), middle, packSample: true);
      }
      run
        ..add(_at(500), _pack(35600, -40000))
        ..add(_at(1000), _pack(35400, -60000));
      for (final trip in [run, _restore(run)]) {
        final point = PackResistance.of(trip).points.single;
        expect(point.before.time, _at(500));
        expect(point.after.time, _at(1000));
      }
    }
  });

  test('honors split markers even without a timestamped missing reply', () {
    final run = _trip()
      ..add(_at(0), _pack(36000, 0))
      ..gap()
      ..add(_at(400), _pack(35800, -20000));
    expect(PackResistance.of(run).points, isEmpty);
    expect(PackResistance.of(_restore(run)).points, isEmpty);
  });

  test('a reconnect preserves earlier events but starts a fresh segment', () {
    final run = _trip()
      ..add(_at(0), _pack(36000, 0))
      ..add(_at(300), _pack(35800, -20000));
    expect(PackResistance.of(run).points, hasLength(1));
    run
      ..pauseForReconnect(_at(300))
      ..resumeAfterReconnect(_at(600))
      ..add(_at(700), _pack(35600, -40000))
      ..add(_at(1000), _pack(35300, -60000));
    for (final trip in [run, _restore(run)]) {
      final series = PackResistance.of(trip);
      expect(series.points.map((p) => p.milliohms), [100, 150]);
    }
    // Older rows can lack the fourth column (split) but retain tripBreaks.
    final legacy = run.toJson();
    legacy['loadSeries'] = [
      for (final row in run.loadTrace.encode(run.start)) row.take(3).toList(),
    ];
    expect(PackResistance.of(BatteryRun.fromJson(legacy)).points, hasLength(2));
  });

  test('live statistics extend once, preserving order and trip isolation', () {
    final run = _trip();
    final live = PackResistance.of(run);
    expect(live.mean, isNull);
    expect(live.median, isNull);
    run
      ..add(_at(0), _pack(36000, 0))
      ..add(_at(300), _pack(35700, -20000))
      ..add(_at(600), _pack(35600, -40000));
    expect(PackResistance.of(run).median, 100);
    expect(PackResistance.of(run).mean, 100);
    run.add(_at(900), _pack(35100, -60000));
    expect(PackResistance.of(run).median, 150);
    expect(live.mean, 150);
    run.add(_at(1200), _pack(34900, -80000));
    for (final series in [
      PackResistance.of(run),
      PackResistance.of(_restore(run)),
    ]) {
      expect(series.points.map((p) => p.milliohms), [150, 50, 250, 100]);
      expect(series.median, 125);
      expect(series.mean, 137.5);
      expect(series.points.clear, throwsUnsupportedError);
    }
    expect(PackResistance.of(_trip()).points, isEmpty);
  });

  test('excludes scans and charging sessions', () {
    for (final kind in [RunKind.scan, RunKind.ac, RunKind.dc]) {
      final run = BatteryRun(kind: kind, start: _start)
        ..add(_at(0), _pack(36000, 0))
        ..add(_at(400), _pack(35800, -20000));
      expect(run.loadTrace.points, hasLength(2));
      expect(PackResistance.of(run).points, isEmpty);
    }
  });

  test(
    'SOC and temperature lookup is causal, independent and bounded to 15 s',
    () {
      final run = _trip()
        ..add(_at(0), {'soc': 62})
        ..add(_at(450), {'temp': 17.5})
        ..add(_at(11000), _pack(36000, 0))
        ..add(_at(11500), _pack(35800, -20000))
        ..add(_at(11600), {'soc': 61})
        ..add(_at(16000), {'temp': 18})
        ..finish(byUser: true, at: _at(16000));
      for (final trip in [run, _restore(run)]) {
        final at = PackResistance.of(trip).points.single.after.time;
        double? soc(DateTime t) =>
            PackResistance.contextAt(trip, trip.socTrace, t);
        double? temp(DateTime t) =>
            PackResistance.contextAt(trip, trip.tempTrace, t);
        expect(temp(_at(449)), isNull);
        expect(soc(at), 62);
        expect(temp(at), 17.5);
        expect(soc(_at(11600)), 61);
        expect(temp(_at(15450)), 17.5);
        expect(temp(_at(15451)), isNull);
        expect(temp(_at(16000)), 18);
      }
    },
  );

  test(
    'a reconnect invalidates previous SOC and temperature independently',
    () {
      final run = _trip()
        ..add(_at(0), {'soc': 65, 'temp': 21})
        ..pauseForReconnect(_at(100))
        ..resumeAfterReconnect(_at(200))
        ..add(_at(300), _pack(36000, 0))
        ..add(_at(700), _pack(35800, -20000))
        ..add(_at(800), {'temp': 22});
      for (final trip in [run, _restore(run)]) {
        final at = PackResistance.of(trip).points.single.after.time;
        expect(PackResistance.contextAt(trip, trip.socTrace, at), isNull);
        expect(PackResistance.contextAt(trip, trip.tempTrace, at), isNull);
        expect(PackResistance.contextAt(trip, trip.tempTrace, _at(800)), 22);
      }
    },
  );
}
