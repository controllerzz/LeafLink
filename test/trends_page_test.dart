import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/battery_trends.dart';
import 'package:leaf_link/history.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/trend_chart.dart';
import 'package:leaf_link/trends_page.dart';

const car = 'ZE1-123456';
const other = 'ZE1-654321';

String _hex(ByteData data) => data.buffer
    .asUint8List()
    .map((v) => v.toRadixString(16).padLeft(2, '0'))
    .join();

BatteryRun _reading(
  int year,
  int month,
  int losses,
  int relay, {
  int? odo,
  String vin = car,
}) {
  final start = DateTime(year, month, 2, 12);
  final base = 10000 - losses - 48;
  return BatteryRun.fromJson(
    BatteryRun(
      vin: vin,
      start: start,
      kind: RunKind.scan,
      complete: true,
      pages: {
        '2161': _hex(
          ByteData(331)
            ..setUint16(0, 0x6161)
            ..setUint16(4, base - 406)
            ..setUint16(148, base)
            ..setInt16(158, -406)
            ..setUint16(195, 48)
            ..setUint16(197, losses),
        ),
        '2165': _hex(
          ByteData(380)
            ..setUint16(0, 0x6165)
            ..setUint32(374, 1234)
            ..setUint16(378, relay),
        ),
      },
      values: {'hx': 91.1, 'odo': ?odo},
    ).toJson(),
  );
}

Future<void> _show(
  WidgetTester t,
  LeafSession s, {
  bool history = false,
  double scale = 1,
}) async {
  t.view.physicalSize = const Size(320, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  s.selectVehicle(car);
  await t.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: history
          ? Scaffold(
              body: HistoryPage(
                session: s,
                records: const [],
                onDelete: (_) {},
                sessions: () {},
              ),
            )
          : TrendsPage(session: s, vin: car),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, String label) async {
  final item = find.text(label).first;
  await t.ensureVisible(item);
  await t.tap(item);
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    'History opens the selected car, controls reach the original session',
    (t) async {
      final s = LeafSession()
        ..batteryRecords.addAll([
          _reading(2026, 1, 639, 9558, odo: 35000),
          _reading(2025, 12, 633, 9500),
          _reading(2025, 4, 621, 9200, odo: 32000),
          _reading(2024, 1, 411, 7000, vin: other),
        ]);
      await _show(t, s, history: true);
      await _tap(t, 'Динамика батареи');
      expect(find.text('3 из 3'), findsOneWidget);
      expect(find.text('−0,18 п. п.'), findsOneWidget);
      await _tap(t, 'По км');
      expect(find.text('Без пробега пропущено 1'), findsOneWidget);
      expect(
        t.widget<TrendChart>(find.byType(TrendChart)).points.first.x,
        32000,
      );
      await t.tap(find.byTooltip('Раньше'));
      await t.pumpAndSettle();
      expect(find.textContaining('02.04.2025'), findsWidgets);
      await _tap(t, 'Проверка');
      expect(find.text('02.04.2025, 12:00:00'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      s.selectVehicle(other);
      await t.pumpAndSettle();
      expect(find.text('Кузов $car'), findsOneWidget);
      await _tap(t, 'По дате');
      await _tap(t, 'Всё время');
      await _tap(t, '90 дней');
      expect(find.text('2 из 2'), findsOneWidget);
      await _tap(t, 'Пробег');
      expect(find.text('1 из 1'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'Raw LBC counters omit manual readings and carried relay totals',
    (t) async {
      final s = LeafSession()
        ..batteryRecords.addAll([
          BatteryRun(
            kind: RunKind.manual,
            vin: car,
            start: DateTime(2026, 3),
            values: {'calendar': 5},
          ),
          BatteryRun(
            kind: RunKind.trip,
            vin: car,
            start: DateTime(2026, 2),
            relaySessionsAtStart: (at: DateTime(2026, 1), count: 9558),
          ),
          _reading(2026, 1, 639, 9558),
          _reading(2025, 12, 633, 9500),
          _reading(2025, 4, 621, 9200),
        ]);
      await _show(t, s, scale: 1.28);
      await _tap(t, 'LBC');
      expect(find.text('3 из 3'), findsOneWidget);
      expect(find.textContaining('02 7F = 639'), findsOneWidget);
      expect(find.text('6,39 п. п.'), findsWidgets);
      expect(find.text('633'), findsOneWidget);
      expect(find.text('621'), findsNothing);
      await _tap(t, 'Эксплуатация');
      expect(find.textContaining('00 30 = 48'), findsOneWidget);
      await _tap(t, 'Контактор');
      expect(find.text('3 из 3'), findsOneWidget);
      expect(find.textContaining('25 56 = 9558'), findsOneWidget);
      expect(find.text('9558 сеансов'), findsWidgets);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'Module and isolation selectors preserve rows on a narrow phone',
    (t) async {
      final time = DateTime(2026, 1, 2);
      Map<String, num> cells(int high, int d) => {
        for (var i = 0; i < 96; i++) 'cell$i': 3700,
        'cell0': 3700 - d,
        'cell4': 3700 + high,
        'delta': d + high,
      };
      final trip =
          BatteryRun(
              kind: RunKind.trip,
              vin: car,
              start: time,
              tripLayoutKwh: 40,
            )
            ..add(time, {...cells(3, 8), 'resistance': 552, 'contactors': 0})
            ..add(time.add(const Duration(seconds: 1)), {
              ...cells(2, 5),
              'resistance': 250,
              'contactors': 1,
            })
            ..add(time.add(const Duration(seconds: 2)), {
              'resistance': 340,
              'contactors': 1,
            });
      final s = LeafSession()..reading = trip;
      await _show(t, s);
      await _tap(t, 'Разбаланс');
      expect(find.text('7 мВ'), findsOneWidget);
      await _tap(t, 'Среднее');
      expect(find.text('9,0 мВ'), findsOneWidget);
      expect(find.textContaining('Замеров  2'), findsOneWidget);
      await _tap(t, 'Вся батарея');
      expect(find.text('6,5'), findsOneWidget);
      await _tap(t, 'MD01');
      expect(find.text('6,5 мВ'), findsOneWidget);
      await _tap(t, 'Последний');
      expect(find.text('5 мВ'), findsOneWidget);
      await _tap(t, 'Пик за поездку');
      expect(find.text('8 мВ'), findsOneWidget);
      await _tap(t, 'Изоляция');
      expect(find.text('0,340 МОм'), findsOneWidget);
      await _tap(t, 'Минимум');
      expect(find.text('0,250 МОм'), findsOneWidget);
      await _tap(t, 'Среднее');
      expect(find.text('0,295 МОм'), findsOneWidget);
      expect(find.textContaining('Замеров  2'), findsOneWidget);
      await _tap(t, 'LBC, контакторы замкнуты');
      await _tap(t, 'LBC, контакторы разомкнуты');
      expect(find.text('0,552 МОм'), findsOneWidget);
      expect(find.textContaining('Замеров  1'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'Clear requires confirmation, keeps the original VIN and is reversible',
    (t) async {
      final s = LeafSession()
        ..batteryRecords.addAll([
          _reading(2026, 1, 639, 9558),
          _reading(2025, 1, 621, 9200),
          _reading(2024, 1, 411, 7000, vin: other),
        ]);
      await _show(t, s, scale: 1.28);
      final clear = find.byTooltip('Очистить динамику');
      await t.tap(clear);
      await t.pumpAndSettle();
      expect(find.text('Очистить динамику?'), findsOneWidget);
      await _tap(t, 'Отмена');
      expect(find.text('2 из 2'), findsOneWidget);
      s.selectVehicle(other);
      await t.pumpAndSettle();
      await t.tap(clear);
      await t.pumpAndSettle();
      expect(find.textContaining('Кузов $car'), findsWidgets);
      await _tap(t, 'Очистить');
      expect(find.text('Динамика очищена'), findsOneWidget);
      expect(find.byType(TrendChart), findsNothing);
      expect(s.batteryRecords, hasLength(3));
      expect(s.trendRuns(other), hasLength(1));
      expect(s.trendRuns(car), isEmpty);
      await s.addManual(
        BatteryRun(
          start: DateTime(2026, 2),
          kind: RunKind.manual,
          vin: car,
          values: {'soh': 86.3},
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('1 из 1'), findsOneWidget);
      expect(find.text('86,30 %'), findsWidgets);
      await _tap(t, 'Вернуть историю');
      expect(find.text('3 из 3'), findsOneWidget);
      expect(s.batteryRecords, hasLength(4));
      expect(find.text('Вернуть историю'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );
  test(
    'Counter can be zero and saturate without using an inferred off total',
    () {
      final book = BatteryTrends(car)
        ..update([_reading(2025, 5, 0, 0), _reading(2026, 1, 500, 65535)]);
      expect(book.series(TrendMetric.calendar).points.map((e) => e.raw), [
        0,
        500,
      ]);
      expect(book.series(TrendMetric.relay).points.map((e) => e.value), [
        0,
        65535,
      ]);
      expect(TrendMetric.relay.format(65535), '≥ 65535 сеансов');
    },
  );
}
