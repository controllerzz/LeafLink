import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/battery_trends.dart';
import 'package:leaf_link/isolation_history.dart';

const _vin = '1N4BZ1CP8LC300123';
const _frame = 'ZE1-123456';
const _open = (block: 'LBC', state: 0);
const _closed = (block: 'LBC', state: 1);

DateTime _at(int seconds) => DateTime(2024, 1, 1, 14, 30, seconds, 123, 456);

BatteryRun _scan(int second, Map<String, num> values, {String? vin = _vin}) =>
    BatteryRun(
      vin: vin,
      kind: RunKind.scan,
      start: _at(second),
      values: values,
    );

BatteryRun _trip(int second, {int? kwh}) => BatteryRun(
  vin: _vin,
  kind: RunKind.trip,
  start: _at(second),
  tripLayoutKwh: kwh,
);

Map<String, num> _cells(int first, int fifth) => {
  for (int i = 0; i < 96; i++) 'cell$i': 3800,
  'cell0': 3800 - first,
  'cell4': 3800 + fifth,
  'delta': first + fifth,
};

BatteryRun _reload(BatteryRun r) =>
    BatteryRun.fromJson(jsonDecode(jsonEncode(r.toJson())));

Future<RunStore> _store() async {
  final dir = await Directory.systemTemp.createTemp('battery-trends-');
  addTearDown(() => dir.delete(recursive: true));
  return RunStore(dir);
}

void main() {
  test(
    'averages are per session, per circuit and incremental on reconnect',
    () {
      final old = _scan(0, {'resistance': 500, 'contactors': 0});
      final run = _trip(1, kwh: 40)
        ..add(_at(2), {'resistance': 250, 'contactors': 0})
        ..add(_at(3), {'resistance': 300, 'contactors': 1})
        ..add(_at(4), _cells(17, 7))
        ..pauseForReconnect(_at(5));
      final model = BatteryTrends(_vin)..update([run, old], live: run);
      List<TrendPoint> means(IsolationCircuit circuit) => model
          .series(TrendMetric.resistance, circuit: circuit, average: true)
          .points;
      expect(means(_open).last.count, 1);
      expect(means(_open).last.time, _at(2));
      expect(
        model.series(TrendMetric.spread, average: true).points.single.value,
        24,
      );
      run
        ..resumeAfterReconnect(_at(25))
        ..add(_at(26), _cells(3, 10))
        ..add(_at(27), {'resistance': 1000, 'contactors': 0})
        ..add(_at(28), {'resistance': 850})
        ..isolationSource = IsolationSource.vcm
        ..add(_at(29), {'resistance': 1300, 'contactors': 0})
        ..add(_at(30), {'odo': 5040})
        ..clearIsolation();
      for (final record in [run, run, _reload(run)]) {
        model.update([old, record], live: identical(record, run) ? run : null);
        expect(model.circuits, hasLength(4));
        expect(means(_open).map((p) => p.value), [.5, .625]);
        expect(means(_open).map((p) => p.count), [1, 2]);
        expect(means(_open).last.time, _at(27));
        expect(means(_closed).single.value, .3);
        expect(means((block: 'LBC', state: null)).single.value, .85);
        expect(means((block: 'VCM', state: 0)).single.value, 1.3);
        final pack = model
            .series(TrendMetric.spread, average: true)
            .points
            .single;
        expect(pack.value, 18.5);
        expect(pack.count, 2);
        expect(pack.time, _at(26));
        final md = model
            .series(
              TrendMetric.spread,
              average: true,
              module: (kwh: 40, id: 2),
              byKm: true,
            )
            .points
            .single;
        expect(md.value, 8.5);
        expect(md.time, _at(26));
        expect(md.count, 2);
        expect(md.km, 5040);
        expect(
          model
              .series(
                TrendMetric.spread,
                average: true,
                module: (kwh: 62, id: 2),
              )
              .points,
          isEmpty,
        );
        expect(model.series(TrendMetric.spread).points.single.count, 1);
      }
    },
  );

  test('legacy isolation means skip gaps, missing and invalid samples', () {
    final old = _trip(0)
      ..isolationTrace.addAll([
        (time: _at(1), mohm: .25, kw: 1.0),
        (time: _at(2), mohm: null, kw: null),
        (time: _at(8), mohm: .75, kw: 2.0),
        (time: _at(9), mohm: double.nan, kw: null),
        (time: _at(10), mohm: -1.0, kw: null),
      ]);
    final snapshot = _scan(11, {'resistance': 525, 'delta': 9})..end = _at(12);
    final model = BatteryTrends(_vin)..update([old, snapshot]);
    final points = model.series(TrendMetric.resistance, average: true).points;
    expect(points.map((p) => p.value), [.5, .525]);
    expect(points.map((p) => p.count), [2, 1]);
    expect(points.first.time, _at(8));
    expect(points.last.approximateTime, true);
    final spread = model
        .series(TrendMetric.spread, average: true)
        .points
        .single;
    expect(spread.value, 9);
    expect(spread.time, _at(12));
    expect(spread.approximateTime, true);
    expect(spread.count, 1);
    model.update([]);
    expect(model.series(TrendMetric.resistance, average: true).points, isEmpty);
  });

  test(
    'VIN and domestic chassis are separate even for identical file keys',
    () async {
      final store = await _store();
      for (final (vin, health) in [(_vin, 81), (_frame, 92), (null, 44)]) {
        await store.save(_scan(0, {'soh': health}, vin: vin));
      }
      final records = await store.load();
      expect(records, hasLength(3));
      final live = _scan(10, {'soh': 91}, vin: _frame);
      for (final (id, expected) in [
        ('  ${_vin.toLowerCase()} ', [81]),
        (_frame.toLowerCase(), [92, 91]),
        (null, <int>[]),
        ('ZE1-000000', <int>[]),
      ]) {
        final model = BatteryTrends(id)..update([...records, live], live: live);
        expect(
          model.series(TrendMetric.soh).points.map((p) => p.value),
          expected,
        );
      }
    },
  );

  test('UTC file stamps preserve keys, presentation zone, field times and relay time', () async {
    final store = await _store();
    for (final start in [_at(0), DateTime.utc(2024, 7, 2, 9, 3, 5, 654, 321)]) {
      final relay = start.subtract(const Duration(seconds: 2));
      final at = start.add(const Duration(microseconds: 400002));
      final end = start.add(const Duration(seconds: 3));
      final trip =
          BatteryRun(
              kind: RunKind.trip,
              vin: _vin,
              start: start,
              relaySessionsAtStart: (count: 55, at: relay),
            )
            ..add(at, {'hx': 91.25, 'resistance': 615, 'contactors': 0})
            ..add(end, {'odo': 55555});
      await store.save(trip);
      final file = File('${store.directory.path}/$_vin/${trip.key}.json');
      final data = jsonDecode(await file.readAsString());
      expect(data['start'], start.toUtc().toIso8601String());
      expect(data['end'], end.toUtc().toIso8601String());
      expect(data['relaySessionsAtStart'], [
        55,
        relay.toUtc().toIso8601String(),
      ]);
      final run = (await store.load()).singleWhere((r) => r.key == trip.key);
      expect(run.start, start);
      expect(run.end, end);
      expect(run.relaySessions, trip.relaySessions);
      final trends = BatteryTrends(_vin)..update([run]);
      for (final m in [TrendMetric.hx, TrendMetric.resistance]) {
        final p = trends.series(m).points.single;
        expect(p.time, at);
        expect(p.approximateTime, isFalse);
        expect(p.km, 55555);
      }
    }
  });

  test(
    'an offset file from another zone still resolves to its exact filename',
    () async {
      final store = await _store();
      final start = DateTime.utc(2024, 12, 31, 15, 5, 0, 0, 123);
      final scan = BatteryRun(start: start, vin: _vin, kind: RunKind.scan)
        ..add(start.add(const Duration(seconds: 1)), {'hx': 93.25});
      await store.save(scan);
      final file = File('${store.directory.path}/$_vin/${scan.key}.json');
      final json = scan.toJson()
        ..['localTime'] = true
        ..['start'] = '2025-01-01T00:05:00.000123+09:00'
        ..['end'] = '2025-01-01T00:05:01.000123+09:00';
      await file.writeAsString(jsonEncode(json));
      final restored = (await store.load()).single;
      expect(restored.key, scan.key);
      expect(restored.start, start.toLocal());
      expect(restored.receivedAt['hx'], scan.end.toLocal());
    },
  );

  test('legacy local scan restores 2161, 2102 and odometer without inventing timestamps', () async {
    final store = await _store();
    final health = ByteData(331)
      ..setUint16(0, 0x6161)
      ..setUint16(2, 7531)
      ..setUint16(4, 9000)
      ..setUint32(14, 1587600);
    final cells = ByteData(198)..setUint16(0, 0x6102);
    for (int i = 0; i < 96; i++) {
      cells.setUint16(2 + 2 * i, i == 4 ? 3817 : 3800);
    }
    String hex(ByteData data) => data.buffer
        .asUint8List()
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    final folder = await Directory('${store.directory.path}/$_vin')
        .create(recursive: true);
    final file = File(
      '${folder.path}/${_at(0).microsecondsSinceEpoch}-scan.json',
    );
    await file.writeAsString(
      jsonEncode({
        'schema': 1,
        'vin': _vin,
        'kind': 'scan',
        'seconds': 0,
        'start': _at(0).toIso8601String(),
        'end': _at(20).toIso8601String(),
        'complete': true,
        'values': {},
        'pages': {
          '2161': hex(health),
          '2102': hex(cells),
          '220E01': '620E01009C40',
        },
      }),
    );
    final old = (await store.load()).single;
    for (final run in [old, _reload(old)]) {
      final model = BatteryTrends(_vin)..update([run]);
      expect(model.layouts, [62]);
      expect(model.series(TrendMetric.soh).points.single.value, 90);
      expect(model.series(TrendMetric.hx).points.single.value, 75.31);
      final module = model.series(TrendMetric.spread, module: (kwh: 62, id: 1));
      final point = module.points.single;
      expect(point.km, 40000);
      expect(point.value, 17);
      expect(point.time, _at(20));
      expect(point.approximateTime, isTrue);
      expect(model.series(TrendMetric.spread, extreme: true).points, isEmpty);
    }
  });

  test('odometer rolls back and repeats without reordering chronological navigation', () {
    final model = BatteryTrends(_vin)
      ..update([
        _scan(4, {'odo': 200, 'soh': 88}),
        _scan(2, {'startOdo': 144, 'batteryKm': 155, 'lbcKm': 188, 'soh': 90}),
        _scan(3, {'odo': 150, 'soh': 89}),
        _scan(0, {'odo': 200, 'soh': 92}),
        _scan(1, {'odo': 200, 'soh': 91}),
      ]);
    final time = model.series(TrendMetric.soh);
    expect(time.points.map((p) => p.km), [200, 200, null, 150, 200]);
    expect(time.continuous, isTrue);
    final km = model.series(TrendMetric.soh, byKm: true);
    expect(km.skipped, 1);
    expect(km.points.map((p) => p.value), [92, 91, 89, 88]);
    expect(km.order, [2, 0, 1, 3]);
    expect(km.plot.map((p) => p.x), [150, 200, 200, 200]);
    expect(km.plot.map((p) => p.value), [89, 92, 91, 88]);
    expect(km.continuous, isFalse);
    final odo = model.series(TrendMetric.odo, byKm: true);
    expect(odo.byKm, isFalse);
    expect(odo.points.map((p) => p.value), [200, 200, 150, 200]);
  });

  test(
    'invalid counters and archived milestones never become measurements',
    () {
      final model = BatteryTrends(_vin)
        ..update([
          _scan(0, {'odo': 0, 'soh': 100, 'hx': 200}),
          _scan(1, {'odo': 999999, 'sohY1': 92, 'hxY1': 105}),
          _scan(2, {'odo': -1, 'soh': 101, 'hx': -1}),
          _scan(3, {'odo': 10.1, 'soh': 0, 'hx': 0}),
          _scan(4, {'odo': 1000000, 'soh': double.nan, 'hx': 201}),
          _scan(5, {'odo': double.infinity, 'soh': -5, 'hx': double.nan}),
        ]);
      expect(model.series(TrendMetric.odo).points.map((p) => p.value), [
        0,
        999999,
      ]);
      expect(model.series(TrendMetric.soh).points.single.value, 100);
      expect(model.series(TrendMetric.hx).points.single.value, 200);
    },
  );

  test('period counts local calendar dates ending at the last value of that metric', () {
    BatteryRun day(int day, int hour) => BatteryRun(
      kind: RunKind.scan,
      vin: _vin,
      start: DateTime(2024, 3, day, hour).toUtc(),
      values: {'soh': 88 + day, 'odo': 200 + day},
    );
    final latest = day(1, 23);
    final leapDay = day(0, 0);
    final model = BatteryTrends(_vin)
      ..update([
        day(-1, 23),
        latest,
        leapDay,
        BatteryRun(
          kind: RunKind.scan,
          vin: _vin,
          start: DateTime(2025),
          values: {'hx': 110},
        ),
      ]);
    final both = model.series(TrendMetric.soh, days: 2, byKm: true);
    expect(both.points.map((p) => p.run), [leapDay, latest]);
    expect(model.series(TrendMetric.soh, days: 1).points.single.run, latest);
    expect(model.series(TrendMetric.soh).points, hasLength(3));
  });

  test(
    'spread peaks, latest values and capacity stay specific to each trip',
    () {
      final small = _trip(1, kwh: 40)
        ..add(_at(2), _cells(17, 7))
        ..add(_at(3), _cells(3, 10));
      final large = _trip(4, kwh: 62)
        ..add(_at(5), _cells(17, 7))
        ..add(_at(6), _cells(3, 10))
        ..pauseForReconnect(_at(7));
      final unknown = _trip(8)..add(_at(9), _cells(1, 1));
      final model = BatteryTrends(_vin)
        ..update([
          _reload(large),
          _reload(small),
          unknown,
          _scan(10, {'delta': 7}),
        ]);
      expect(model.layouts, unorderedEquals([62, 40]));
      expect(model.series(TrendMetric.spread).points.map((p) => p.value), [
        13,
        13,
        2,
        7,
      ]);
      expect(
        model
            .series(TrendMetric.spread, extreme: true)
            .points
            .map((p) => p.value),
        [24, 24, 2],
      );
      for (final (kwh, id, latest, peak, second) in [
        (40, 1, 3, 17, 2),
        (40, 2, 10, 10, 3),
        (62, 1, 13, 24, 5),
        (62, 2, 0, 0, 5),
      ]) {
        final key = (kwh: kwh, id: id);
        expect(
          model.series(TrendMetric.spread, module: key).points.single.value,
          latest,
        );
        final high = model
            .series(TrendMetric.spread, module: key, extreme: true)
            .points
            .single;
        expect(high.value, peak);
        expect(high.time, _at(second));
      }
      expect(
        model.series(TrendMetric.spread, module: (kwh: 62, id: 24)).points,
        isEmpty,
      );
    },
  );

  test(
    'isolation keeps the last and minimum per source and contactor state',
    () {
      final run = _scan(0, {})
        ..add(_at(1), {'resistance': 245, 'contactors': 0})
        ..add(_at(2), {'resistance': 303, 'contactors': 0})
        ..add(_at(3), {'resistance': 180, 'contactors': 1})
        ..isolationSource = IsolationSource.vcm
        ..add(_at(4), {'resistance': 230, 'contactors': 1})
        ..add(_at(5), {'resistance': 208})
        ..add(_at(6), {'resistance': 270, 'contactors': 1})
        ..clearIsolation();
      final model = BatteryTrends(_vin)..update([_reload(run)]);
      const vcm = (block: 'VCM', state: 1);
      const unknown = (block: 'VCM', state: null);
      expect(model.circuits, [vcm, unknown, _closed, _open]);
      expect(model.series(TrendMetric.resistance).points.single.value, .270);
      for (final (circuit, last, min, second) in [
        (_open, .303, .245, 1),
        (_closed, .180, .180, 3),
        (unknown, .208, .208, 5),
        (vcm, .270, .230, 4),
      ]) {
        final latest = model.series(TrendMetric.resistance, circuit: circuit);
        expect(latest.points.single.value, last);
        final low = model
            .series(TrendMetric.resistance, circuit: circuit, extreme: true)
            .points
            .single;
        expect(low.value, min);
        expect(low.time, _at(second));
      }
    },
  );

  test(
    'legacy isolation series never inherits a final state or a manual entry',
    () {
      final old = _trip(0)
        ..add(_at(4), {'odo': 5500})
        ..values.addAll({'resistance': 905, 'contactors': 1})
        ..isolationTrace.addAll([
          (time: _at(1), mohm: .21, kw: 1.0),
          (time: _at(2), mohm: .72, kw: 2.0),
          (time: _at(3), mohm: null, kw: null),
        ]);
      final manual = BatteryRun(
        start: _at(8),
        kind: RunKind.manual,
        vin: _vin,
        values: {'resistance': 615, 'soh': 0, 'odo': 5550},
        complete: true,
      );
      final model = BatteryTrends(_vin)..update([old, _reload(manual)]);
      const IsolationCircuit unknown = (block: 'LBC', state: null);
      expect(model.circuits, [(block: 'Вручную', state: null), unknown]);
      final entry = model.series(TrendMetric.resistance).points.single;
      expect(entry.value, .615);
      expect(entry.approximateTime, isFalse);
      expect(model.series(TrendMetric.soh, byKm: true).points.single.value, 0);
      expect(
        model
            .series(TrendMetric.resistance, circuit: unknown)
            .points
            .single
            .value,
        .72,
      );
      expect(
        model
            .series(TrendMetric.resistance, circuit: unknown, extreme: true)
            .points
            .single
            .value,
        .21,
      );
      expect(
        model.series(TrendMetric.resistance, circuit: _closed).points,
        isEmpty,
      );
    },
  );

  test('live updates replace the session point but retain earlier extremes after interruption', () {
    final run = _trip(0, kwh: 62)
      ..add(_at(1), {'hx': 92, 'resistance': 222, 'contactors': 1})
      ..add(_at(2), _cells(10, 10));
    final model = BatteryTrends(_vin)..update([run], live: run);
    expect(model.series(TrendMetric.spread).points.single.value, 20);
    expect(model.series(TrendMetric.hx, byKm: true).skipped, 1);
    expect(model.series(TrendMetric.resistance).points.single.value, .222);
    run
      ..add(_at(3), {'hx': 91, 'resistance': 422, 'contactors': 1})
      ..add(_at(4), _cells(3, 2))
      ..add(_at(5), {'odo': 100})
      ..pauseForReconnect(_at(6));
    for (final live in [run, null]) {
      model.update([run], live: live);
      expect(model.series(TrendMetric.spread).points.single.value, 5);
      expect(
        model.series(TrendMetric.spread, extreme: true).points.single.value,
        20,
      );
      expect(model.series(TrendMetric.resistance).points.single.value, .422);
      expect(
        model.series(TrendMetric.resistance, extreme: true).points.single.value,
        .222,
      );
      final latest = model.series(TrendMetric.hx, byKm: true).points.single;
      expect(latest.time, _at(3));
      expect(latest.km, 100);
      expect(latest.value, 91);
      expect(model.series(TrendMetric.soh).points, isEmpty);
    }
  });

  test('deletion removes the point, circuit and layout but leaves other vehicles intact', () async {
    final store = await _store();
    final trip = _trip(0, kwh: 40)
      ..add(_at(1), _cells(9, 8))
      ..add(_at(2), {'resistance': 400, 'contactors': 1});
    await store.save(trip);
    await store.save(_scan(3, {'soh': 95}));
    await store.save(_scan(4, {'hx': 99}, vin: _frame));
    final records = await store.load();
    final model = BatteryTrends(_vin)..update(records);
    expect(model.circuits, [_closed]);
    expect(model.layouts, [40]);
    final removed = records.singleWhere((r) => r.kind == RunKind.trip);
    await store.delete(removed);
    records.remove(removed);
    for (final remaining in [records, await store.load()]) {
      model.update(remaining);
      expect(model.layouts, isEmpty);
      expect(model.circuits, isEmpty);
      expect(model.series(TrendMetric.spread).points, isEmpty);
      expect(model.series(TrendMetric.resistance).points, isEmpty);
      expect(model.series(TrendMetric.soh).points.single.value, 95);
      final other = BatteryTrends(_frame)..update(remaining);
      expect(other.series(TrendMetric.hx).points.single.value, 99);
    }
  });
}
