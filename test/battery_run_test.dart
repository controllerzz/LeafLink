import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';

final _epoch = DateTime.utc(2026, 1, 1);
DateTime _at(int seconds) => _epoch.add(Duration(seconds: seconds));
Map<String, num> _power(num amps) => {'volts': 360, 'amps': amps};
BatteryRun _record(int year, Map<String, num> values, {int month = 1}) =>
    BatteryRun(
      start: DateTime.utc(year, month),
      kind: RunKind.manual,
      values: values,
    );

void main() {
  group('Energy and coverage', () {
    for (final mode in [1, 2, 3]) {
      test(
        'External charging mode $mode does not inflate road regeneration',
        () {
          final run = BatteryRun(start: _epoch, kind: RunKind.trip)
            ..add(_at(0), _power(20))
            ..add(_at(1), {'chargeMode': mode})
            ..add(_at(3), _power(20))
            ..add(_at(4), _power(20));
          expect(run.values['inKwh'], closeTo(.008, 1e-10));
          expect(run.values['regenKwh'], 0);
          expect(run.values['peakRegenKw'], 0);
          expect(run.values['peakInputKw'], 7.2);
          run
            ..add(_at(5), {'chargeMode': 0, 'speed': 32})
            ..add(_at(6), _power(0))
            ..add(_at(7), _power(10));
          expect(run.values['regenKwh'], closeTo(.0005, 1e-10));
          expect(run.values['peakRegenKw'], 3.6);
          expect(BatteryRun.fromJson(run.toJson()).values, run.values);
        },
      );
    }
    test('Stationary inflow is not labelled as regenerative braking', () {
      final run = BatteryRun(start: _epoch, kind: RunKind.trip)
        ..add(_at(0), _power(10))
        ..add(_at(1), {'speed': 0})
        ..add(_at(2), _power(10));
      expect(run.values['regenKwh'], 0);
      expect(run.values['inKwh'], closeTo(.002, 1e-10));
    });

    test('a sign change splits input and output at the zero crossing', () {
      // -3.6 to +10.8 kW in four seconds crosses zero after one second.
      final run = BatteryRun(start: _epoch, kind: RunKind.trip)
        ..add(_at(0), _power(-10))
        ..add(_at(4), _power(30));
      expect(run.values['inKwh'], closeTo(.0045, 1e-10));
      expect(run.values['outKwh'], closeTo(.0005, 1e-10));
      expect(run.values['regenKwh'], run.values['inKwh']);
      run.add(_at(8), _power(-10));
      expect(run.values['inKwh'], closeTo(.009, 1e-10));
      expect(run.values['outKwh'], closeTo(.001, 1e-10));
      expect(run.observedSeconds, 8);
    });

    test('integrates up to eight seconds and skips missing time or power', () {
      final run = BatteryRun(start: _epoch, kind: RunKind.ac)
        ..add(_at(0), _power(10))
        ..add(_at(0), _power(10))
        ..add(_at(4), {'temp': 20})
        ..add(_at(8), _power(20))
        ..add(_at(7), _power(-70))
        ..add(_at(17), _power(10))
        ..gap()
        ..add(_at(18), _power(10))
        ..add(_at(19), {'volts': 360})
        ..add(_at(19).add(const Duration(milliseconds: 500)), _power(10));
      expect(run.observedSeconds, 9.5);
      expect(run.values['inKwh'], closeTo(.0135, 1e-10));
      expect(run.values['outKwh'], 0);
      expect(run.values['regenKwh'], isNull);
    });

    test('scan keeps both live traces without counting energy', () {
      final run = BatteryRun(start: _epoch, kind: RunKind.scan)
        ..add(_at(0), {..._power(12), 'soc': 37, 'temp': 22})
        ..add(_at(4), {..._power(-11), 'soc': 37.2})
        ..add(_at(8), {'temp': 22.5});
      expect(run.socTrace, [
        (time: _at(0), value: 37.0),
        (time: _at(4), value: 37.2),
      ]);
      expect(run.tempTrace, [
        (time: _at(0), value: 22.0),
        (time: _at(8), value: 22.5),
      ]);
      expect(run.observedSeconds, 0);
      expect(run.values.keys, isNot(contains('inKwh')));
      expect(run.values.keys, isNot(contains('outKwh')));
      expect(run.values.keys, isNot(contains('regenKwh')));
      final saved = BatteryRun.fromJson(run.toJson());
      expect(saved.socTrace, run.socTrace);
      expect(saved.tempTrace, run.tempTrace);
      expect(saved.kind, RunKind.scan);
    });

    test('no energy from a single point, manual record or diagnostic scan', () {
      for (final kind in RunKind.values) {
        final run = BatteryRun(start: _epoch, kind: kind)
          ..add(_epoch, _power(10));
        if (!kind.recording) run.add(_at(2), _power(10));
        expect(run.observedSeconds, 0);
        expect(run.values['inKwh'], isNull);
        expect(run.values['outKwh'], isNull);
      }
    });
  });

  group('Start and end measurements', () {
    test('takes each first valid measurement within 35 seconds only', () {
      final charge = BatteryRun(start: _epoch, kind: RunKind.dc)
        ..add(_at(8), {'temp': -3})
        ..add(_at(35), {'soc': 30, 'temp': 2})
        ..add(_at(41), {'soc': 32, 'temp': 4})
        ..add(_at(46), {'soc': 33})
        ..finish(byUser: true, at: _at(61));
      expect(charge.complete, isTrue);
      expect(charge.values['startTemp'], -3);
      expect(charge.values['startSoc'], 30);
      expect(charge.values['endTemp'], 4);
      expect(charge.end, _at(46));
      charge.add(_at(62), {'temp': 9});
      expect(charge.values['temp'], 4);
      final late = BatteryRun(start: _epoch, kind: RunKind.trip)
        ..add(_at(36), {'temp': 0, 'soc': 18})
        ..finish(byUser: true, at: _at(36));
      expect(late.values['startTemp'], isNull);
      expect(late.values['startSoc'], isNull);
      expect(late.values['endTemp'], isNull);
    });

    test('old temperature is excluded even when the last voltage is fresh', () {
      final charge = BatteryRun(start: _epoch, kind: RunKind.ac)
        ..add(_epoch, {'temp': 17})
        ..add(_at(20), _power(10))
        ..finish(byUser: true, at: _at(21));
      expect(charge.complete, isTrue);
      expect(charge.values['endTemp'], isNull);
    });

    test('disconnection, stale data and empty sessions stay incomplete', () {
      final empty = BatteryRun(start: _epoch, kind: RunKind.ac)
        ..finish(byUser: true, at: _epoch);
      expect(empty.complete, isFalse);
      for (final (manual, second) in [(false, 5), (true, 20), (true, 3)]) {
        final run = BatteryRun(start: _epoch, kind: RunKind.dc)
          ..add(_epoch, _power(10))
          ..add(_at(4), {..._power(10), 'temp': 31})
          ..finish(byUser: manual, at: _at(second));
        expect(run.complete, isFalse);
        expect(run.values['endTemp'], isNull);
        expect(run.values['inKwh'], closeTo(.004, 1e-10));
      }
    });
  });

  group('Chronological battery statistics', () {
    test(
      'missing fields stay unknown and a car odometer alone is insufficient',
      () {
        final stats = BatteryStats([
          _record(2025, {'odo': 5000}),
        ]);
        expect(stats.distance, isNull);
        expect(stats.years[2025], {'odo': 5000});
        expect(stats.last('soh'), isNull);
        expect(stats.sum('regenKwh'), isNull);
        final external = _record(2024, {'batteryKm': 1200});
        final withRef = BatteryStats([...stats.runs, external]);
        expect(withRef.distance, (
          km: 1200,
          estimated: false,
          at: external.start,
        ));
        expect(withRef.years[2025]!['batteryKm'], isNull);
      },
    );

    test(
      'annual summaries keep latest available fields and estimate distance',
      () {
        final first = _record(2024, {'odo': 5000, 'batteryKm': 700, 'soh': 95});
        final middle = _record(2025, {
          'odo': 5400,
          'hx': 104,
          'soh': 94,
          'calendar': 4.2,
          'cycling': 1.8,
          'resistance': 935,
          'outKwh': 3.5,
        });
        final last = _record(2025, {
          'odo': 6500,
          'soh': 93,
          'outKwh': 1.25,
        }, month: 12);
        final stats = BatteryStats([middle, first, last]);
        expect(stats.runs, [last, middle, first]);
        expect(stats.latest('hx'), same(middle));
        expect(stats.last('soh'), 93);
        expect(stats.sum('outKwh'), 4.75);
        expect(stats.decreases, isEmpty);
        expect(stats.distance, (km: 2200, estimated: true, at: last.end));
        expect(stats.years[2024]!['estimated'], 0);
        expect(stats.years[2025], {
          'odo': 6500,
          'batteryKm': 2200,
          'estimated': 1,
          'soh': 93,
          'hx': 104,
          'calendar': 4.2,
          'cycling': 1.8,
          'resistance': 935,
        });
      },
    );

    test('decreases within and between sessions suspend mileage estimates', () {
      final base = _record(2023, {'odo': 5000, 'batteryKm': 1800});
      final trip = BatteryRun(start: DateTime.utc(2024), kind: RunKind.trip)
        ..add(DateTime.utc(2024), {'odo': 4900})
        ..add(DateTime.utc(2024, 1, 1, 1), {'odo': 4500});
      final later = _record(2025, {'odo': 6100});
      final stats = BatteryStats([trip, later, base]);
      expect(stats.decreases, [
        (date: trip.end, before: 4900, after: 4500),
        (date: trip.start, before: 5000, after: 4900),
      ]);
      expect(stats.distance, (km: 1800, estimated: false, at: base.start));
      expect(stats.years[2024]!['batteryKm'], isNull);
      expect(stats.years[2025]!['batteryKm'], isNull);
      final reference = _record(2025, {
        'odo': 6200,
        'batteryKm': 3100,
      }, month: 6);
      final next = _record(2026, {'odo': 6400});
      final updated = BatteryStats([...stats.runs, reference, next]);
      expect(updated.distance, (km: 3300, estimated: true, at: next.end));
      expect(updated.years[2026]!['batteryKm'], 3300);
    });

    test('an empty database never has inferred measurements', () {
      final stats = BatteryStats([]);
      expect(stats.years, isEmpty);
      expect(stats.last('soh'), isNull);
      expect(stats.distance, isNull);
      expect(stats.sum('inKwh'), isNull);
      expect(stats.decreases, isEmpty);
    });
  });

  group('Local run storage', () {
    late Directory parent;
    late RunStore store;
    setUp(() async {
      parent = await Directory.systemTemp.createTemp('battery_runs_');
      store = RunStore(parent);
    });
    tearDown(() async {
      await parent.delete(recursive: true);
    });

    test(
      'queued saves replace a snapshot and restore raw pages, energy and order',
      () async {
        expect(await store.load(), isEmpty);
        final run = BatteryRun(
          start: _epoch,
          kind: RunKind.trip,
          pages: {'2101': '61 01'},
        )..add(_epoch, _power(-20));
        final pending = store.save(run);
        run.add(_at(3), _power(-10));
        run.finish(byUser: true, at: _at(4));
        final note = _record(2024, {'batteryKm': 90});
        await Future.wait([pending, store.save(run), store.save(note)]);
        final restored = await RunStore(parent).load();
        expect(restored.map((r) => r.toJson()), [run.toJson(), note.toJson()]);
        expect(
          jsonDecode(restored.first.diagnostics())['session'],
          run.toJson(),
        );
        await store.delete(run);
        expect((await RunStore(parent).load()).single.key, note.key);
      },
    );

    test(
      'interrupted sessions persist without bridging to their last power point',
      () async {
        final run = BatteryRun(start: _epoch, kind: RunKind.ac)
          ..add(_epoch, _power(10))
          ..add(_at(2), _power(10))
          ..finish(byUser: false, at: _at(2));
        await store.save(run);
        final restored = (await RunStore(parent).load()).single;
        expect(restored.complete, isFalse);
        restored.add(_at(4), _power(10));
        expect(restored.observedSeconds, 2);
        expect(restored.values['inKwh'], closeTo(.002, 1e-10));
      },
    );

    test(
      'ignores corrupt, empty, misplaced and temporary files on restart',
      () async {
        final valid = _record(2024, {'soh': 96});
        await store.save(valid);
        await store.save(_record(2023, {}));
        final dir = store.directory.path;
        await File('$dir/broken.json').writeAsString('{"schema":');
        await File('$dir/unknown.json').writeAsString('{"schema":2}');
        await File('$dir/misplaced.json')
            .writeAsString(jsonEncode(valid.toJson()));
        await File('$dir/other.json.tmp').writeAsString('partial');
        expect((await RunStore(parent).load()).single.toJson(), valid.toJson());
      },
    );
  });
}
