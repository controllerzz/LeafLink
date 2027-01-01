import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/session.dart';

const car = '1N4BZ1CP8LC300123';
const frame = 'ZE1-123456';

BatteryRun _run(String? id, int day, [RunKind kind = RunKind.scan]) =>
    BatteryRun(
      start: DateTime.utc(2025, 6, day),
      vin: id,
      kind: kind,
      values: {'hx': 92.4},
    );

LeafSession _session([Directory? directory]) {
  final session = LeafSession(
    log: directory == null ? null : LocalLog(directory),
  );
  addTearDown(session.dispose);
  return session;
}

Future<Directory> _folder() async {
  final folder = await Directory.systemTemp.createTemp(
    'leaf_trend_visibility_',
  );
  addTearDown(() => folder.delete(recursive: true));
  return folder;
}

void main() {
  test(
    'in-memory clear leaves the recording and old measurement history intact',
    () async {
      final run = _run(car, 3, RunKind.trip);
      final old = _run(car, 1);
      final other = _run(frame, 1);
      final session = _session()
        ..reading = run
        ..batteryRecords = [old, other]
        ..selectVehicle(car);
      var notices = 0;
      session.addListener(() => notices++);
      expect(session.trendRuns(car), [run, old]);
      expect(await session.clearTrends(' ${car.toLowerCase()} '), isTrue);
      expect(session.trendRuns(car), isEmpty);
      expect(session.hasClearedTrends(car), isTrue);
      expect(session.hasClearedTrends(frame), isFalse);
      expect(session.trendRuns(frame), [other]);
      expect(session.runs, [run, old]);
      expect(session.overviewRuns, [run, old]);
      expect(await session.clearTrends(car), isTrue);
      expect(notices, 1);
      run.add(run.start.add(const Duration(seconds: 1)), {'hx': 89.9});
      expect(session.trendRuns(car), isEmpty);
      expect(session.reading?.values['hx'], 89.9);
      final next = _run(car, 4);
      session.batteryRecords.insert(0, run);
      session.reading = next;
      expect(session.trendRuns(car), [next]);
      expect(await session.restoreTrends(car), isTrue);
      expect(await session.restoreTrends(car), isTrue);
      expect(notices, 2);
      expect(session.trendRuns(car), [next, run, old]);
      expect(session.hasClearedTrends(car), isFalse);
    },
  );

  test(
    'wrong IDs cannot hide or restore anonymous or known vehicles',
    () async {
      final anonymous = _run(null, 1);
      final session = _session()..batteryRecords = [anonymous, _run(car, 1)];
      await session.clearTrends(car);
      for (final invalid in [
        '',
        'unknown',
        'ZE1-000000',
        '../$frame',
        '00000000000000000',
      ]) {
        expect(await session.clearTrends(invalid), isFalse);
        expect(await session.restoreTrends(invalid), isFalse);
        expect(session.hasClearedTrends(invalid), isFalse);
        expect(session.trendRuns(invalid), isEmpty);
      }
      expect(session.hasClearedTrends(car), isTrue);
      expect(session.runs, [anonymous]);
      expect(session.trendRuns(car), isEmpty);
    },
  );

  test(
    'per-car keys survive restart, including same-day and backdated entries',
    () async {
      final dir = await _folder();
      final store = RunStore(dir);
      final old = _run(car, 10), other = _run(frame, 10);
      final trip = _run(car, 12, RunKind.trip)..complete = true;
      for (final r in [old, other, trip]) {
        await store.save(r);
      }
      final original = File('${store.directory.path}/$car/${trip.key}.json');
      final bytes = await original.readAsBytes();
      final first = _session(dir);
      await first.restore();
      first.selectVehicle(frame);
      await first.clearTrends(car);
      expect(first.trendRuns(frame).single.key, other.key);
      await first.clearTrends(frame);
      const manual = RunKind.manual;
      await first.addManual(_run(car, 10, manual));
      await first.addManual(_run(car, 4, manual));
      final next = _session(dir);
      await next.restore();
      expect(next.trendRuns(car).map((r) => r.start.day), [10, 4]);
      expect(next.trendRuns(car).every((r) => r.kind == manual), isTrue);
      expect(next.hasClearedTrends(frame), isTrue);
      expect(next.trendRuns(frame), isEmpty);
      expect(await next.clearTrends(car), isTrue);
      expect(next.trendRuns(car), isEmpty);
      expect(await next.restoreTrends(frame.toLowerCase()), isTrue);
      final last = _session(dir);
      await last.restore();
      expect(last.trendRuns(frame).single.key, other.key);
      expect(last.trendRuns(car), isEmpty);
      expect(await last.restoreTrends(car), isTrue);
      expect(last.trendRuns(car), hasLength(4));
      expect(await original.readAsBytes(), bytes);
      expect(await store.load(), hasLength(5));
    },
  );

  test(
    'a resumed trip with new samples and the same session key stays hidden',
    () async {
      final dir = await _folder();
      final trip = _run(car, 1, RunKind.trip)
        ..add(DateTime.utc(2025, 6, 1, 0, 0, 5), {
          'soc': 65,
          'volts': 360,
          'amps': -20,
        });
      final first = _session(dir)..reading = trip;
      await first.clearTrends(car);
      await RunStore(dir).save(trip);
      await File('${dir.path}/active-trip.json').writeAsString(
        jsonEncode([trip.key, 'wifi/${first.host}/${first.port}']),
      );
      final next = _session(dir);
      await next.restore();
      expect(next.tripPaused, isTrue);
      expect(next.reading?.key, trip.key);
      expect(next.runs, hasLength(1));
      expect(next.trendRuns(car), isEmpty);
      expect(next.hasClearedTrends(car), isTrue);
      expect(await next.restoreTrends(car), isTrue);
      expect(next.trendRuns(car).single.key, trip.key);
    },
  );

  test('an immediate undo and a new session during a queued write are deterministic', () async {
    final dir = await _folder();
    final old = _run(car, 6), earlier = _run(car, 1);
    final session = _session(dir)..batteryRecords = [old];
    final first = session.clearTrends(car);
    session.batteryRecords.add(earlier);
    expect(await first, isTrue);
    expect(session.trendRuns(car), [earlier]);
    final writes = await Future.wait([
      session.restoreTrends(car),
      session.clearTrends(car),
      session.restoreTrends(car),
    ]);
    expect(writes, everyElement(isTrue));
    expect(session.trendRuns(car), [old, earlier]);
    expect(session.hasClearedTrends(car), isFalse);
    expect(await dir.list().toList(), isEmpty);
  });

  test(
    'failed clear or restore keeps previous state, future retries work',
    () async {
      final dir = await _folder();
      final run = _run(car, 1);
      final session = _session(dir)..batteryRecords = [run];
      final blocker = Directory('${dir.path}/trend-hidden.$car.json');
      await blocker.create();
      expect(await session.clearTrends(car), isFalse);
      expect(session.trendRuns(car), [run]);
      expect(session.hasClearedTrends(car), isFalse);
      expect(session.storageWarning, isNotNull);
      await blocker.delete();
      expect(await session.clearTrends(car), isTrue);
      final file = File(blocker.path);
      final preserved = await file.rename('${file.path}.bak');
      await blocker.create();
      expect(await session.restoreTrends(car), isFalse);
      expect(session.trendRuns(car), isEmpty);
      expect(session.hasClearedTrends(car), isTrue);
      await blocker.delete();
      await preserved.rename(file.path);
      expect(await session.restoreTrends(car), isTrue);
      expect(session.trendRuns(car), [run]);
    },
  );

  test('a corrupt or misfiled filter cannot affect another vehicle or its measurements', () async {
    final dir = await _folder();
    final store = RunStore(dir);
    final run = _run(car, 1);
    await store.save(run);
    await store.save(_run(frame, 1));
    final s = _session(dir);
    await s.restore();
    await s.clearTrends(frame);
    final own = File('${dir.path}/trend-hidden.$car.json');
    for (final broken in [
      '{',
      jsonEncode({
        'schema': 1,
        'vin': frame,
        'hidden': [run.key],
      }),
    ]) {
      await own.writeAsString(broken);
      final next = _session(dir);
      await next.restore();
      expect(next.batteryRecords, hasLength(2));
      expect(next.trendRuns(car).single.key, run.key);
      expect(next.trendRuns(frame), isEmpty);
      expect(next.storageWarning, isNotNull);
    }
  });
}
