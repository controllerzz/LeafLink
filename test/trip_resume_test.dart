import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/elm327.dart';
import 'package:leaf_link/trip_panel.dart';
import 'package:leaf_link/ze1.dart';

final start = DateTime.utc(2026, 12, 31, 23, 59, 58);

DateTime at(int seconds) => start.add(Duration(seconds: seconds));

BatteryRun trip() =>
    BatteryRun(kind: RunKind.trip, start: start, vin: 'ZE1-123456');

BatteryRun reload(BatteryRun run) =>
    BatteryRun.fromJson(jsonDecode(jsonEncode(run.toJson())));

Map<String, num> packet(int amps, {int volts = 360, int temp = 16}) => {
  'volts': volts,
  'amps': amps,
  'soc': 68,
  'temp': temp,
  'tempMin': temp - 1,
  'tempMax': temp + 1,
  'resistance': amps > 0 ? 3100 : 5100,
  'contactors': 1,
};

void main() {
  test(
    'a short reconnect splits all samples and excludes unobserved energy',
    () {
      final run = trip()
        ..add(at(0), {...packet(-100), 'odo': 12345})
        ..add(at(1), packet(-100, temp: 20))
        ..pauseForReconnect(at(2))
        ..add(at(2), packet(-500))
        ..pauseForReconnect(at(3));
      expect(run.pausedForReconnect, isTrue);
      expect(run.end, at(1));
      expect(run.complete, isFalse);
      expect(run.isolationMohm, isNull);
      expect(run.isolationTrace.length, 3);
      expect(run.isolationTrace.last.mohm, isNull);
      expect(run.loadTrace.points.last.volts, isNull);
      expect(run.values['volts'], isNull);
      expect(run.values['soc'], isNull);
      expect(run.values['temp'], isNull);
      expect(run.values['startOdo'], 12345);
      expect(run.observedSeconds, 1);
      expect(run.values['outKwh'], .01);

      run
        ..resumeAfterReconnect(at(4))
        ..add(at(3), packet(500))
        ..add(at(4), {...packet(100), 'odo': 12346})
        ..add(at(5), packet(100));
      expect(run.pausedForReconnect, isFalse);
      expect(run.end, at(5));
      expect(run.observedSeconds, 2);
      expect(run.values['outKwh'], .01);
      expect(run.values['inKwh'], .01);
      expect(run.values['regenKwh'], .01);
      expect(run.values['peakDrawKw'], 36);
      expect(run.values['peakRegenKw'], 36);
      expect(run.values['tripMaxTemp'], 21);
      expect(run.values['startTemp'], 16);
      expect(run.values['startOdo'], 12345);
      expect(run.values['odo'], 12346);
      expect(run.minIsolation?.mohm, 3.1);
      expect(run.maxIsolation?.mohm, 5.1);
      expect(run.isolationMohm, 3.1);
      for (final record in [run, reload(run)]) {
        expect(record.hasPauseBetween(at(0), at(1)), isFalse);
        expect(record.hasPauseBetween(at(1), at(4)), isTrue);
        expect(record.hasPauseBetween(at(4), at(5)), isFalse);
        for (final points in [
          record.socTrace,
          record.tempTrace,
          record.voltageTrace,
          record.powerTrace,
        ]) {
          expect(points.map((p) => p.time), [at(0), at(1), at(4), at(5)]);
        }
        final samples = record.loadTrace.points;
        expect(samples.length, 5);
        expect(samples[3].joins(samples[1]), isFalse);
        expect(samples[4].joins(samples[3]), isTrue);
        expect(record.isolationTrace.map((p) => p.mohm), [
          5.1,
          5.1,
          null,
          3.1,
          3.1,
        ]);
      }
    },
  );

  test('the same VIN and key update one file after process restart', () async {
    final dir = await Directory.systemTemp.createTemp('trip_resume_');
    addTearDown(() => dir.delete(recursive: true));
    final store = RunStore(dir);
    final bytes =
        (ByteData(53)
              ..setUint16(0, 0x6101)
              ..setInt32(8, 0)
              ..setUint16(20, 38100)
              ..setUint16(24, 907)
              ..setUint32(32, 800000))
            .buffer
            .asUint8List();
    final hex = bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
    final first = trip();
    first.pages.addAll({
      'start_2101': hex,
      '2101': hex,
      '221103': '621103A3',
      '22114E': '62114E02',
    });
    first
      ..add(at(0), packet(-100))
      ..add(at(1), Ze1.decode(LeafQuery.pack, bytes))
      ..add(at(2), {
        'battery12Volts': 13.04,
        'chargeMode': 2,
        't1': 15,
        'cell0': 3900,
        'delta': 12,
      })
      ..pauseForReconnect(at(3));
    await store.save(first);
    final restored = (await RunStore(dir).load()).single;
    expect(restored.pausedForReconnect, isTrue);
    expect(restored.pages, first.pages);
    expect(restored.vin, first.vin);
    expect(restored.key, first.key);
    expect(restored.isolationReadings, first.isolationReadings);
    expect(restored.maxIsolation, first.maxIsolation);
    expect(restored.values['startSoc'], 68);
    for (final key in [
      'volts',
      'amps',
      'soc',
      'resistance',
      'chargeMode',
      'battery12Volts',
      't1',
      'delta',
      'cell0',
    ]) {
      expect(restored.values, isNot(contains(key)), reason: key);
    }
    restored
      ..pauseForReconnect(at(4))
      ..resumeAfterReconnect(at(5))
      ..add(at(6), packet(-150, volts: 330))
      ..add(at(7), packet(0, volts: 370))
      ..add(at(8), packet(-50, volts: 350))
      ..finish(byUser: true, at: at(9));
    expect(restored.complete, isTrue);
    expect(restored.observedSeconds, 3);
    expect(restored.values['maxSagVolts'], 20);
    expect(restored.values['tripMaxVolts'], 381);
    expect(restored.values['tripMinVolts'], 330);
    await store.save(restored);
    final saved = (await store.load()).single;
    expect(saved.pausedForReconnect, isFalse);
    expect(saved.start, start);
    expect(saved.key, first.key);
    expect(saved.values['startSoc'], 68);
    expect(saved.values['volts'], 350);
    expect(saved.values['battery12Volts'], isNull);
    expect(saved.pages['start_2101'], hex);
    expect(saved.observedSeconds, 3);
    expect(saved.loadTrace.maximum?.sag, 20);
    expect(saved.hasPauseBetween(at(1), at(6)), isTrue);
    expect(saved.isolationTrace, restored.isolationTrace);
  });

  test('a failed pack and a subsequent link loss produce only one gap', () {
    final run = trip()
      ..add(at(0), packet(-100))
      ..add(at(1), packet(-100))
      ..gap(missingPackAt: at(2))
      ..pauseForReconnect(at(3))
      ..resumeAfterReconnect(at(4))
      ..pauseForReconnect(at(5));
    expect(run.loadTrace.points.length, 3);
    expect(run.isolationTrace.length, 3);
    expect(run.toJson()['tripBreaks'], [1000000]);
    final saved = reload(run)..finish(byUser: true, at: at(500));
    expect(saved.complete, isTrue);
    expect(saved.pausedForReconnect, isFalse);
    expect(saved.end, at(1));
    expect(saved.observedSeconds, 1);
    saved
      ..pauseForReconnect(at(501))
      ..resumeAfterReconnect(at(502))
      ..add(at(503), packet(-10));
    expect(saved.end, at(1));
    expect(saved.values['outKwh'], .01);
  });

  testWidgets('a paused trip shows peaks but no stale power or SOC', (t) async {
    final run = trip()
      ..add(at(0), packet(-100))
      ..add(at(1), packet(-50));
    Future<void> show() => t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: TripPanel(run: run)),
        ),
      ),
    );
    await show();
    expect(find.text('18,0 кВт'), findsOneWidget);
    run.pauseForReconnect(at(2));
    await show();
    expect(find.text('18,0 кВт'), findsNothing);
    expect(find.text('SOC  68,0 %'), findsNothing);
    expect(find.text('Пик  36,0 кВт'), findsOneWidget);
    run.resumeAfterReconnect(at(3));
    run.add(at(4), packet(25));
    await show();
    expect(find.text('9,0 кВт'), findsOneWidget);
    expect(find.text('Пик  36,0 кВт'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
