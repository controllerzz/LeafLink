import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/trip_export.dart';
import 'package:leaf_link/run_details.dart';
import 'package:leaf_link/session.dart';

const id = 'ZE1-123456';
BatteryRun recorded() {
  final start = DateTime(2026, 12, 30, 11, 45);
  DateTime at(int ms) => start.add(Duration(milliseconds: ms));
  final run = BatteryRun(
    kind: RunKind.trip,
    start: start,
    vin: id,
    tripLayoutKwh: 62,
  );
  run.pages['2181'] = 'CONFIDENTIAL';
  run.pages['unknown'] = 'DO_NOT_SEND';
  run.add(start, {
    'volts': 380,
    'amps': 0,
    'temp': 20,
    'soc': 81,
    'resistance': 3210,
  });
  run.add(at(700), {'volts': 360, 'amps': -100, 'resistance': 2800});
  final cells = <String, num>{
    for (int i = 0; i < 96; i++)
      'cell$i': i == 72
          ? 3700
          : i == 75
          ? 3760
          : 3750,
    'delta': 60,
  };
  run.add(at(890), cells, cellLoad: run.loadTrace.points.last);
  run.pauseForReconnect(at(1100));
  run.resumeAfterReconnect(at(14000));
  run.add(at(14200), cells);
  run.add(at(14800), {'volts': 376, 'amps': 30});
  run.finish(byUser: true, at: at(15000));
  return run;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('disk round trip, HTML data allow-list, load mapping and gap', () async {
    final parent = await Directory.systemTemp.createTemp('trip-check-');
    addTearDown(() => parent.delete(recursive: true));
    final store = RunStore(parent);
    await store.save(recorded());
    final run = (await store.load()).single;
    expect(run.vin, id);
    expect(run.tripCells.points.length, 2);
    expect(run.values['tripMaxSpread'], 60);
    final export = TripExport(run);
    final data = export.data();
    expect(data['kwh'], 62);
    expect((data['cells'] as List).first.take(3), [890, 1, 0]);
    expect((data['cells'] as List).last.take(3), [14200, null, 1]);
    expect((data['loads'] as List)[1], [700, 360, 100, 36, 20, 0, 380]);
    expect(data['gaps'], [890]);
    final template = await rootBundle.loadString('assets/trip.html');
    final html = export.html(template);
    expect(html, isNot(contains('__TRIP_JSON__')));
    expect(html, contains('"durationMs":14800'));
    expect(jsonEncode(data), isNot(contains('2181')));
    for (final value in [id, 'CONFIDENTIAL', 'DO_NOT_SEND']) {
      expect(html, isNot(contains(value)));
      expect(export.csv(), isNot(contains(value)));
    }
    for (final format in TripFormat.values) {
      final file = await prepareTripFile(run, format, parent);
      expect(file.path, endsWith('.${format.name}'));
      expect(file.parent.path, endsWith('leaflink-share'));
      expect(file.path, isNot(contains(id)));
      if (format == TripFormat.html) expect(await file.readAsString(), html);
      expect(await file.length(), greaterThan(1000));
    }
  });

  test(
    'CSV has one row per observation, zeros, all groups and original times',
    () {
      final run = recorded();
      for (final (kwh, count) in [(0, 0), (40, 24), (62, 16)]) {
        final text = TripExport(run, capacity: kwh).csv();
        expect(text, startsWith('\ufeff'));
        final rows = text
            .trim()
            .split('\r\n')
            .map((s) => s.split(';'))
            .toList();
        final head = rows.first;
        final legacyLength = 21 + count + 96;
        expect(head.length, legacyLength + 4);
        for (final row in rows) {
          expect(row.length, head.length);
        }
        expect(head[legacyLength - 1], 'Группа 96 мВ');
        expect(rows[1][3], '0');
        expect(rows[1][10], '3,21');
        expect(rows[2].sublist(1, 7), ['700', '360', '100', '36', '20', '380']);
        expect(rows[2][13], '190');
        expect(rows[2][16], '60');
        expect(rows[2][head.indexOf('Группа 73 мВ')], '3700');
        if (kwh == 62) expect(rows[2][head.indexOf('MD12 разброс мВ')], '50');
        final lone = rows.singleWhere((r) => r[1] == '14200');
        expect(lone[3], isEmpty);
        expect(lone[13], isEmpty);
        expect(lone[14], '1');
        expect(rows.last[3], '-30');
        expect(rows.last.skip(legacyLength), everyElement(isEmpty));
      }
    },
  );

  test(
    'HTML and CSV attach milliohms only to the end of a load step',
    () async {
      final start = DateTime(2026, 12, 30, 11);
      DateTime at(int ms) => start.add(Duration(milliseconds: ms));
      final run = BatteryRun(kind: RunKind.trip, start: start, vin: id);
      run.add(start, {'volts': 370, 'amps': 0, 'soc': 62, 'temp': 24});
      run.add(at(700), {'volts': 366, 'amps': -80, 'resistance': 3210});
      run.add(at(1400), {'volts': 370, 'amps': 10});
      run.add(at(2100), {'volts': 365, 'amps': -90});
      run.add(at(2800), {'volts': 370, 'amps': 0});
      run.pauseForReconnect(at(3000));
      run.resumeAfterReconnect(at(3400));
      run.add(at(3500), {'volts': 366, 'amps': -80});
      run.finish(byUser: true, at: at(3500));
      final export = TripExport(BatteryRun.fromJson(run.toJson()));
      final data = export.data();
      expect(data['packResistanceMean'], 50);
      expect(data['packResistanceMedian'], 50);
      expect(data['packResistance'], [
        [700, 50, 80, 4, 700, 1, 62, 24],
      ]);
      final html = export.html(await rootBundle.loadString('assets/trip.html'));
      expect(html, contains('id="resistancePlot"'));
      expect(html, contains('мОм'));
      final rows = export.csv().trim().split('\r\n').map((s) => s.split(';'));
      final step = rows.first.indexWhere((s) => s.endsWith(' мОм'));
      expect(step, rows.first.indexOf('Группа 96 мВ') + 1);
      for (final row in rows.skip(1)) {
        expect(row.length, rows.first.length);
        if (row[1] == '700') {
          expect(row[10], '3,21'); // Insulation, in megaohms.
          expect(row.skip(step), ['50', '80', '4', '700']);
        } else {
          expect(row.skip(step), everyElement(isEmpty));
        }
      }
      expect(rows.where((r) => r[1] == '700'), hasLength(1));
    },
  );

  test('older trips without matching current never get a zero estimate', () {
    final data = recorded().toJson()
      ..remove('loadSeries')
      ..remove('powerSeries');
    final export = TripExport(BatteryRun.fromJson(data));
    expect(export.data()['packResistance'], isEmpty);
    for (final row in export.csv().trim().split('\r\n').skip(1)) {
      expect(row, endsWith(';;;;'));
    }
  });

  testWidgets('saved trip offers HTML and CSV, dismissing sends nothing', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 568);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final run = recorded();
    final s = LeafSession()..batteryRecords.add(run);
    addTearDown(s.dispose);
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: Text('go'))));
    final done = showRun(t.element(find.text('go')), s, run);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('share-trip')));
    await t.pumpAndSettle();
    expect(find.text('Отчёт с графиками'), findsOneWidget);
    expect(find.text('Таблица замеров'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.tapAt(const Offset(6, 6));
    await t.pumpAndSettle();
    await t.pageBack();
    await t.pumpAndSettle();
    await done;
  });
}
