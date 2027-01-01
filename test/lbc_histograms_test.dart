import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/histograms.dart';
import 'package:leaf_link/lbc_histogram_data.dart';
import 'package:leaf_link/lbc_histograms.dart';

ByteData _totals(int age) => ByteData(380)
  ..setUint16(0, 0x6165)
  ..setUint32(374, age);
ByteData _archive() => ByteData(622)..setUint16(0, 0x6167);
String _hex(ByteData bytes) => bytes.buffer
    .asUint8List()
    .map((n) => n.toRadixString(16).padLeft(2, '0'))
    .join();

BatteryRun _run({
  ByteData? totals,
  ByteData? archive,
  int day = 1,
  String? vin,
}) => BatteryRun(
  start: DateTime(2026, 1, day),
  kind: RunKind.scan,
  vin: vin,
  pages: {
    if (totals != null) '2165': _hex(totals),
    if (archive != null) '2167': _hex(archive),
  },
);

void main() {
  const year = 365 * 1440;
  test('5SF1B four distinct minute tables and all five day periods, row-major SOC, no byte reversal', () {
    final totals = _totals(year * 8), archive = _archive();
    const offsets = [
      (22, 52, 30),
      (142, 202, 9),
      (178, 247, 30),
      (298, 397, 9),
    ];
    for (final (t, (minute, day, n)) in offsets.indexed) {
      for (int j = 0; j < n; j++) {
        totals.setUint32(minute + 4 * j, 65537 + 100 * t + j);
        for (int i = 0; i < 5; i++) {
          archive.setUint8(day + n * i + j, 1 + 40 * i + 10 * t + j);
        }
      }
    }
    final result = LbcTimePeriod.fromRuns([
      _run(totals: totals, archive: archive),
    ]);
    expect(result.length, 6);
    expect(result.map((p) => p.title), [
      'За всё время',
      '0–1 г.',
      '1–2 г.',
      '2–3 г.',
      '3–5 г.',
      '5–8 г.',
    ]);
    for (final (t, table) in LbcTimeTable.values.indexed) {
      final (_, _, n) = offsets[t];
      expect(
        result.first.values(table),
        List.generate(n, (j) => 65537 + 100 * t + j),
      );
      for (int i = 0; i < 5; i++) {
        expect(result[i + 1].status, LbcTimeStatus.closed);
        expect(
          result[i + 1].values(table),
          List.generate(n, (j) => 1 + 40 * i + 10 * t + j),
        );
      }
    }
    expect(LbcTimeTable.hotSoc.thresholds, [0, 11, 20, 27, 33, 38, 42, 46, 50]);
    expect(LbcTimeTable.cold.thresholds, [0, 12, 22, 30, 37, 42, 46, 50]);
    expect(LbcTimeTable.socLabels, ['<45', '45–84', '85+']);
    expect(LbcTimeTable.hotSoc.range(3), '20–26');
    expect(LbcTimeTable.cold.range(8), '50+');
  });

  test('Nonempty in-progress days survive default 100% health, future and empty slots hidden', () {
    final a = _archive()
      ..setUint8(52, 255)
      ..setUint8(82, 9)
      ..setUint8(112, 91)
      ..setUint16(464, 10000)
      ..setUint16(614, 10000);
    final partial = LbcTimePeriod.fromRuns([
      _run(totals: _totals(year + 23 * 1440), archive: a),
    ]);
    expect(partial.map((p) => p.status), [
      LbcTimeStatus.cumulative,
      LbcTimeStatus.closed,
      LbcTimeStatus.current,
    ]);
    expect(partial.last.earlierLimit(LbcTimeTable.hotSoc), isTrue);
    expect(partial.last.earlierLimit(LbcTimeTable.coldSoc), isFalse);
    expect(partial.last.values(LbcTimeTable.hotSoc).first, 9);
    final independent = LbcTimePeriod.fromRuns([
      _run(totals: _totals(1), day: 2),
      _run(archive: a),
    ]);
    expect(independent.length, 4);
    expect(independent.last.status, LbcTimeStatus.unknown);
    expect(independent.last.observation.day, 1);
    expect(independent.first.observation.day, 2);
  });

  test('Wrong, partial, missing, blank pages never create synthetic data', () {
    final r = _run();
    for (final raw in [
      '6167',
      '6100${'01' * 378}',
      '6165${'ff' * 378}',
      '6165${'00' * 378}',
      '6165${'zz' * 378}',
    ]) {
      r.pages['2165'] = raw;
      expect(LbcTimePeriod.fromRuns([r]), isEmpty);
    }
    expect(
      LbcTimePeriod.fromRuns([
        _run(archive: _archive()..setUint16(612, 10000)),
      ]),
      isEmpty,
    );
    expect(
      LbcTimePeriod.fromRuns([
        r,
        _run(totals: _totals(year)..setUint32(22, 512)),
      ]).single.values(LbcTimeTable.hotSoc).first,
      512,
    );
  });

  test('38 and 42 degrees select whole high-SOC rows, without mixing tables or VIN', () {
    const vin = 'ZE1-000001';
    final a = _totals(3 * year)
      ..setUint32(22, 1000)
      ..setUint32(22 + 4 * 17, 147) // 33 to 37, high SOC
      ..setUint32(22 + 4 * 18, 30) // 38 to 41, low SOC
      ..setUint32(22 + 4 * 19, 40) // 38 to 41, middle SOC
      ..setUint32(22 + 4 * 20, 67)
      ..setUint32(22 + 4 * 23, 24)
      ..setUint32(22 + 4 * 26, 5)
      ..setUint32(22 + 4 * 29, 1)
      ..setUint32(178 + 4 * 20, 71)
      ..setUint32(142 + 4 * 5, 600)
      ..setUint32(142 + 4 * 6, 300)
      ..setUint32(298, 20);
    final result = LbcTimePeriod.fromRuns([
      _run(
        day: 1,
        vin: vin,
        totals: _totals(year)..setUint32(22 + 4 * 20, 9999),
      ),
      _run(day: 2, vin: vin, totals: a),
      _run(
        day: 3,
        vin: 'ZE1-000002',
        totals: _totals(year)..setUint32(22, 777),
        archive: _archive()..setUint8(52, 1),
      ),
    ]).single;
    expect(result.observation.day, 2);
    ThermalDistribution read(LbcTimeTable table) =>
        ThermalDistribution(result, table);
    final storage = read(LbcTimeTable.hotSoc);
    expect(storage.days, isFalse);
    expect(storage.thresholds, [33, 38, 42, 46, 50]);
    expect(storage.rows, 10);
    expect(storage.columns, 3);
    expect(storage.total, (units: 1314, limited: false));
    expect(storage.row(6).units, 137);
    expect(
      [for (int i = 0; i < 3; i++) storage.column(i).units],
      [1030, 40, 244],
    );
    expect(() => storage.column(3), throwsRangeError);
    expect(storage.bin(20).units, 67);
    expect(storage.exposure(38)?.units, 167);
    expect(storage.exposure(42)?.units, 30);
    expect(storage.exposure(37), isNull);
    expect(storage.exposure(40, highSoc: true), isNull);
    final warm = storage.exposure(38, highSoc: true)!;
    expect(storage.minutes(warm), 97);
    expect(storage.fraction(warm), closeTo(97 / 1314, 1e-10));
    expect(
      [
        for (final t in storage.thresholds)
          storage.exposure(t, highSoc: true)?.units,
      ],
      [244, 97, 30, 6, 1],
    );
    expect(read(LbcTimeTable.coldSoc).exposure(38, highSoc: true)?.units, 71);
    final active = read(LbcTimeTable.hot);
    expect(active.thresholds, [30, 37, 42, 46, 50]);
    expect(active.rows, 9);
    expect(active.columns, 1);
    expect(active.total.units, 900);
    expect(active.exposure(37)?.units, 900);
    expect(active.exposure(42)?.units, 300);
    expect(active.exposure(37, highSoc: true), isNull);
    expect(active.exposure(38), isNull);
    expect(read(LbcTimeTable.cold).total.units, 20);
  });

  test('Whole days, current and prior saturation, and zero denominators are distinct', () {
    final totals = _totals(year + 5000)
      ..setUint32(22, 0xffffffff)
      ..setUint32(22 + 4 * 20, 2);
    final archive = _archive()
      ..setUint8(52 + 20, 255)
      ..setUint8(52 + 30 + 20, 3)
      ..setUint8(247 + 30 + 20, 2)
      ..setUint8(247 + 30 + 19, 6);
    final p = LbcTimePeriod.fromRuns([_run(totals: totals, archive: archive)]);
    final lifetime = ThermalDistribution(p.first, LbcTimeTable.hotSoc);
    expect(lifetime.total.limited, isTrue);
    final two = lifetime.exposure(38, highSoc: true)!;
    expect(two, (units: 2, limited: false));
    expect(lifetime.fraction(two), isNull);
    final clipped = ThermalDistribution(p[1], LbcTimeTable.hotSoc);
    final older = clipped.exposure(38, highSoc: true)!;
    expect(older, (units: 255, limited: true));
    expect(clipped.minutes(older), 255 * 1440);
    expect(clipped.fraction(older), isNull);
    final later = ThermalDistribution(p[2], LbcTimeTable.hotSoc);
    expect(later.earlierLimit, isTrue);
    expect(later.total.limited, isFalse);
    expect(later.total.units, 3);
    expect(later.fraction(later.total), isNull);
    final cold = ThermalDistribution(p[2], LbcTimeTable.coldSoc);
    expect(cold.earlierLimit, isFalse);
    expect(cold.minutes(cold.total), 8 * 1440);
    expect(cold.fraction(cold.exposure(38, highSoc: true)!), .25);
    final missing = ThermalDistribution(p.first, LbcTimeTable.cold);
    expect(missing.reliableShares, isFalse);
    expect(missing.fraction(missing.total), isNull);
  });

  Finder key(String id) => find.byKey(ValueKey(id));
  String label(WidgetTester t, String id) => t.widget<Text>(key(id)).data!;
  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  Future<void> open(
    WidgetTester t,
    List<BatteryRun> runs, {
    double width = 320,
    bool direct = false,
  }) async {
    await t.binding.setSurfaceSize(Size(width, 740));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(20),
            children: [Histograms(runs: runs, showTemperature: direct)],
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    if (!direct) await tap(t, find.text('Температура за срок службы'));
  }

  testWidgets('No invented duration when page or table is missing', (t) async {
    await open(t, [], direct: true);
    expect(find.text('Нет данных о времени'), findsOneWidget);
    expect(key('thermal-highlight'), findsNothing);
    await open(t, [
      _run(totals: _totals(year)..setUint32(142, 10)),
    ], direct: true);
    expect(find.text('В этой таблице нет учтённого времени.'), findsOneWidget);
    expect(key('thermal-share'), findsNothing);
    await tap(t, find.text('Работа батареи'));
    expect(label(t, 'thermal-highlight'), '0 ч');
    expect(label(t, 'thermal-share'), '0 %');
    expect(find.text('Всего учтено 10 мин'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'Archive with no high-SOC full days is not displayed as 0% of actual minutes',
    (t) async {
      await open(t, [_run(archive: _archive()..setUint8(52, 3))], direct: true);
      expect(find.textContaining('Возраст неизвестен'), findsOneWidget);
      expect(label(t, 'thermal-highlight'), '0 полных суток');
      expect(key('thermal-share'), findsNothing);
      expect(find.text('Всего учтено 72 ч'), findsOneWidget);
      expect(find.textContaining('Ноль возможен'), findsOneWidget);
      await tap(t, find.text('Самый холодный датчик'));
      expect(find.text('В этой таблице нет полных суток.'), findsOneWidget);
      expect(key('thermal-highlight'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Summary shortcut handles tiny nonzero shares and opens full details',
    (t) async {
      await t.binding.setSurfaceSize(const Size(320, 740));
      addTearDown(() => t.binding.setSurfaceSize(null));
      int opened = 0;
      final page = _totals(year)
        ..setUint32(22, 199999)
        ..setUint32(22 + 4 * 20, 1);
      Future<void> show(List<BatteryRun> runs) async {
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: ThermalShortcut(runs: runs, open: () => opened++),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
      }

      await show([]);
      expect(key('open-thermal'), findsNothing);
      await show([_run(totals: page)]);
      expect(find.text('1 мин'), findsOneWidget);
      expect(find.text('<0,001 %'), findsOneWidget);
      await tap(t, key('open-thermal'));
      expect(opened, 1);
      await show([_run(archive: _archive()..setUint8(52 + 20, 3))]);
      expect(key('open-thermal'), findsOneWidget);
      expect(find.text('От 38 °C при SOC от 85 %'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  for (final width in [320.0, 400.0]) {
    testWidgets(
      'Interactive temperature matrix, active duration bars and periods at $width pt',
      (tester) async {
        final run = _run(
          totals: _totals(year + 4000)
            ..setUint32(22, 1503)
            ..setUint32(30, 430)
            ..setUint32(22 + 4 * 17, 60)
            ..setUint32(22 + 4 * 19, 70)
            ..setUint32(22 + 4 * 20, 67)
            ..setUint32(22 + 4 * 23, 30)
            ..setUint32(178, 987)
            ..setUint32(178 + 4 * 23, 13)
            ..setUint32(298, 333)
            ..setUint32(298 + 4 * 5, 60)
            ..setUint32(142, 42),
          archive: _archive()
            ..setUint8(397, 255)
            ..setUint8(406, 2),
        );
        await open(tester, [run], width: width);
        Future<void> press(Finder f) => tap(tester, f);
        expect(label(tester, 'thermal-highlight'), '1 ч 37 мин');
        expect(label(tester, 'thermal-share'), '4,5 %');
        expect(find.text('Всего учтено 36 ч'), findsOneWidget);
        expect(find.text('36 ч'), findsNWidgets(2));
        for (final total in ['25:03', '1:10', '9:47']) {
          expect(
            find.descendant(of: key('soc-totals'), matching: find.text(total)),
            findsOneWidget,
          );
        }
        expect(find.text('2 ч 47 мин'), findsOneWidget);
        expect(find.text('От 38 °C'), findsOneWidget);
        await press(key('thermal-threshold'));
        await press(find.text('От 42 °C').last);
        expect(label(tester, 'thermal-highlight'), '30 мин');
        expect(label(tester, 'thermal-share'), '1,4 %');
        expect(find.text('1 503 мин'), findsOneWidget);
        expect(find.text('25 ч 03 мин'), findsOneWidget);
        await press(key('time-row-0'));
        expect(find.text('1 933 мин'), findsOneWidget);
        expect(find.text('SOC 85+ %'), findsOneWidget);
        await press(key('time-row-0'));
        expect(find.text('1 933 мин'), findsNothing);
        expect(find.text('7:10'), findsOneWidget);
        await press(key('time-bin-2'));
        expect(find.text('430 мин'), findsOneWidget);
        expect(find.text('<0 °C, SOC ≥85 %'), findsOneWidget);
        await press(key('toggle-grid-unit'));
        expect(
          find.descendant(of: key('time-bin-2'), matching: find.text('19,9 %')),
          findsOneWidget,
        );
        await press(key('toggle-grid-unit'));
        expect(find.text('7:10'), findsOneWidget);
        await press(find.text('Самый холодный датчик'));
        expect(find.text('987 мин'), findsOneWidget);
        expect(label(tester, 'thermal-highlight'), '13 мин');
        expect(label(tester, 'thermal-share'), '1,3 %');
        await press(find.text('Работа батареи'));
        expect(find.text('От 37 °C'), findsOneWidget);
        expect(label(tester, 'thermal-highlight'), '1 ч');
        expect(find.text('SOC от 85 %'), findsNothing);
        expect(key('time-bin-9'), findsNothing);
        await press(key('time-bin-0'));
        expect(find.text('333 мин'), findsOneWidget);
        await press(key('lbc-time-period'));
        await press(find.text('0–1 г.').last);
        expect(key('thermal-share'), findsNothing);
        expect(find.textContaining('предел счётчика'), findsOneWidget);
        await press(key('time-bin-0'));
        expect(find.text('≥255 сут'), findsOneWidget);
        expect(find.text('≥ 6 120 ч'), findsNWidgets(2));
        await press(key('lbc-time-period'));
        await press(find.text('1–2 г.').last);
        await press(key('time-bin-0'));
        expect(find.text('2 сут'), findsOneWidget);
        expect(find.text('48 ч'), findsNWidgets(2));
        expect(
          find.textContaining('Текущий период ещё не завершён.'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Часть времени могла перейти сюда.'),
          findsOneWidget,
        );
        expect(key('thermal-share'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
