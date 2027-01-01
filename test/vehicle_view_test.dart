import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/elm327.dart';
import 'package:leaf_link/lbc_archive.dart';
import 'package:leaf_link/pack_layout.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/vehicle_view.dart';
import 'package:leaf_link/ze1.dart';

void main() {
  final start = DateTime(2026, 1);
  test(
    'Every diagnostic group belongs to one module, including the two decks',
    () {
      for (final l in [PackLayout.large, PackLayout.standard]) {
        for (int n = 1; n <= 96; n++) {
          final md = l.moduleFor(n);
          expect(l.hit(md.stripe(n - md.start).center), n);
        }
      }
      expect(PackLayout.forCapacity(60), isNull);
      expect(PackLayout.large.moduleFor(96).id, 16);
      expect(PackLayout.large.moduleFor(49).id, 9);
      expect(PackLayout.large.moduleFor(31).id, 7);
      expect(PackLayout.large.sensors, {1: 7, 2: 9, 3: 3, 4: 8});
      expect(PackLayout.standard.moduleFor(96).id, 24);
      expect(PackLayout.standard.moduleFor(71).deck, 'верх');
      expect(PackLayout.standard.sensors, {1: 6, 2: 14, 4: 18});
    },
  );

  test('2103 reads coherent relay indicators, rejects transition and invalid payload', () {
    final b = Uint8List.fromList([
      97,
      3,
      255,
      255,
      2,
      148,
      1,
      214,
      0,
      6,
      14,
      214,
      16,
      28,
      16,
      6,
      0,
      2,
      164,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      11,
    ]);
    num? state() => Ze1.decode(LeafQuery.contactors, b)['relayState'];
    expect(state(), 1);
    b[27] = 1;
    expect(state(), 0);
    for (final bits in [2, 8, 255, 16]) {
      b[27] = bits;
      expect(state(), isNull);
    }
    expect(Ze1.decode(LeafQuery.contactors, b.sublist(1)), isEmpty);
    b.fillRange(2, 28, 0);
    expect(state(), isNull);
  });

  test(
    'isolation source and contactor state survive switching and save/restore',
    () {
      final run = BatteryRun(kind: RunKind.scan, start: start);
      run.add(start, {'resistance': 4300, 'contactors': 0});
      run.isolationSource = IsolationSource.vcm;
      run.add(start.add(const Duration(seconds: 1)), {
        'resistance': 2100,
        'contactors': 1,
      });
      run.add(start.add(const Duration(seconds: 2)), {'resistance': 3200});
      expect(run.values['contactors'], isNull);
      run.pages['22124F'] = '62124F0385';
      run.add(start.add(const Duration(seconds: 3)), {
        ...Ze1.decode(LeafQuery.vcmIsolation, [0x62, 0x12, 0x4f, 3, 0x85]),
        'contactors': 0,
      });
      final restored = BatteryRun.fromJson(
        jsonDecode(jsonEncode(run.toJson())),
      );
      expect(restored.isolationReadings, run.isolationReadings);
      expect(restored.isolationReadings.map((e) => e.contactors), [
        0,
        1,
        null,
        0,
      ]);
      expect(restored.isolationReadings.first.source, IsolationSource.lbc);
      expect(restored.isolationReadings.last.source, IsolationSource.vcm);
      expect(restored.values['contactors'], 0);
      expect(
        restored.receivedAt['resistance'],
        start.add(const Duration(seconds: 3)),
      );
    },
  );

  test('charging requires a VCM mode, stale telemetry is neither animated nor labelled', () {
    final run = BatteryRun(kind: RunKind.scan, start: start);
    run.add(start, {
      'amps': 12,
      'volts': 391,
      'motorWatts': 0,
      'acWatts': 1100,
    });
    VehicleFrame frame(int sec) => VehicleFrame(
      run,
      live: true,
      stale: false,
      now: start.add(Duration(seconds: sec)),
    );
    expect(frame(1).charging, isFalse);
    expect(frame(1).intoBattery, 4692);
    run.add(start, {'chargeMode': 2});
    expect(frame(1).charger, 'Зарядка AC');
    run.add(start, {'chargeMode': 3});
    expect(frame(1).charger, 'Зарядка DC');
    run.add(start.add(const Duration(seconds: 1)), {'volts': 395});
    expect(frame(1).intoBattery, isNull);
    expect(frame(9).mode, isNull);
    expect(frame(9).ac, isNull);
  });

  test('100/100 placeholders are not age snapshots even in pre-0.8 logs', () {
    final b = ByteData(622)..setUint16(0, 0x6167);
    for (var i = 0; i < 5; i++) {
      b
        ..setUint16(612 + i * 2, 10000)
        ..setUint16(462 + i * 2, 10000);
    }
    final raw = b.buffer.asUint8List();
    expect(Ze1.decode(LeafQuery.milestones, raw), isEmpty);
    b
      ..setUint16(42, 1)
      ..setUint16(616, 9721);
    final run = BatteryRun(
      kind: RunKind.scan,
      start: start,
      values: {'sohY8': 100, 'kmY8': 10000},
      pages: {
        '2167': raw.map((v) => v.toRadixString(16).padLeft(2, '0')).join(),
      },
    );
    final converted = BatteryRun.fromJson(run.toJson());
    expect(converted.archiveYears, [1, 3]);
    expect(converted.values.containsKey('kmY8'), isFalse);
    converted.values['elapsedMin'] = 2 * 365 * 1440;
    expect(converted.archiveYears, [1]);
  });

  testWidgets(
    'all four 2167 charts on a narrow phone and selection of the 3–5 year period',
    (t) async {
      t.view.physicalSize = const Size(320, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final run = BatteryRun(
        kind: RunKind.scan,
        start: start,
        values: {
          for (final n in Ze1.lbcYears) ...{
            'sohY$n': 100 - n,
            'hxY$n': 110 - n,
            'kmY$n': 6400 * n,
            'sumKmY$n': 22100 * n,
            'dcY$n': n,
            'acMinY$n': 300 * n,
            'dcMinY$n': 100 * n,
            'driveMinY$n': 600 * n,
          },
        },
      );
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: LbcTimeline(run))),
        ),
      );
      await t.tap(find.byKey(const ValueKey('checkpoint-5')));
      await t.pumpAndSettle();
      for (final text in ['Пробег', 'Зарядки', 'Время', 'Состояние']) {
        await t.tap(find.text(text).first);
        await t.pumpAndSettle();
        expect(find.text('Период 3–5 г.'), findsOneWidget);
        expect(t.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'vehicle layers, extremes and absence of an assumed capacity at 320 pt',
    (t) async {
      t.view.physicalSize = const Size(320, 820);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final s = LeafSession();
      final run = BatteryRun(
        kind: RunKind.scan,
        start: start,
        values: {
          for (int i = 0; i < 96; i++) 'cell$i': 3890 + i,
          'delta': 95,
          'chargeMode': 2,
          't1': 30,
          't2': 27,
          't3': 23,
          't4': 26,
          'volts': 380,
          'amps': 11,
        },
      );
      await t.pumpWidget(
        MaterialApp(
          home: VehicleView(session: s, snapshot: run),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Зарядка AC'), findsOneWidget);
      await t.tap(find.text('Ячейки'));
      await t.pumpAndSettle();
      expect(find.text('Выберите схему батареи'), findsOneWidget);
      await t.tap(find.text('62 кВт·ч'));
      await t.pumpAndSettle();
      expect(find.textContaining('№1   MD1'), findsOneWidget);
      await t.tap(find.byTooltip('Предыдущая группа'));
      await t.pumpAndSettle();
      expect(find.textContaining('№96   MD16'), findsOneWidget);
      await t.tap(find.text('Температура'));
      await t.pumpAndSettle();
      expect(find.textContaining('MD9'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
}
