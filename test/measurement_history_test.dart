import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/measurement_history.dart';

DateTime _at(int seconds) => DateTime(2026, 6, 10, 15, 30, seconds);

BatteryRun _scan(int seconds, Map<String, num> data, {String? vin}) =>
    BatteryRun(start: _at(seconds), kind: RunKind.scan, values: data, vin: vin);

Future<void> _show(
  WidgetTester tester,
  List<BatteryRun> runs, {
  BatteryRun? live,
  double scale = 1,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: SingleChildScrollView(
            child: SizedBox(
              width: 280,
              child: MeasurementHistory(runs: runs, live: live),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pick(
  WidgetTester tester,
  String item, {
  bool circuit = false,
}) async {
  await tester.tap(
    find.byKey(ValueKey(circuit ? 'history-circuit' : 'history-metric')),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(item).last);
  await tester.pumpAndSettle();
}

Future<void> _press(WidgetTester tester, String label) async {
  await tester.tap(find.byTooltip(label));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Browsing measurements pins the relay state during a live switch',
    (t) async {
      final live = _scan(0, {})
        ..add(_at(1), {'resistance': 254, 'contactors': 0})
        ..add(_at(1).add(const Duration(milliseconds: 450)), {
          'resistance': 259,
          'contactors': 0,
        });
      await _show(t, [live], live: live);
      await _pick(t, 'Изоляция');
      expect(find.text('10.06.2026  15:30:01,450'), findsOneWidget);
      await _press(t, 'Предыдущий замер');
      live.add(_at(2), {'resistance': 199, 'contactors': 1});
      await _show(t, [live], live: live);
      expect(find.text('LBC, контакторы разомкнуты'), findsOneWidget);
      expect(find.text('0,254 МОм'), findsOneWidget);
      expect(find.text('1 из 2'), findsOneWidget);
      await _pick(t, 'LBC, контакторы замкнуты', circuit: true);
      expect(find.text('0,199 МОм'), findsOneWidget);
      expect(find.text('1 из 1'), findsOneWidget);
    },
  );

  testWidgets(
    'No synthetic calendar points from LBC age milestones or invalid readings',
    (t) async {
      await _show(t, []);
      expect(find.text('Нет замеров с датой'), findsOneWidget);
      await _show(t, [
        _scan(10, {'sohY1': 96, 'hxY3': 88, 'soc': 0}),
        _scan(9, {'soh': double.nan}),
        _scan(1, {'soc': 24}),
      ]);
      expect(find.text('Нет замеров с датой'), findsOneWidget);
      await _pick(t, 'Hx');
      expect(find.text('Нет замеров с датой'), findsOneWidget);
      await _pick(t, 'SOC');
      expect(find.text('0,00 %'), findsOneWidget);
      expect(find.text('2 из 2'), findsOneWidget);
    },
  );

  testWidgets(
    'Time axis positions use dates, swipe and buttons reach clustered samples',
    (t) async {
      await _show(t, [
        _scan(100, {'soh': 85.92}),
        _scan(0, {'soh': 90}),
        _scan(1, {'soh': 89.67}),
        _scan(2, {'hx': 133}),
      ]);
      expect(find.text('85,92 %'), findsOneWidget);
      expect(find.text('3 из 3'), findsOneWidget);
      final plot = t.getRect(find.byKey(const ValueKey('history-plot')));
      // Index spacing would pick the second point at 60%. Time spacing picks the last.
      await t.tapAt(plot.center + Offset(plot.width * .1, 0));
      await t.pump();
      expect(find.text('85,92 %'), findsOneWidget);
      await t.tapAt(plot.center - Offset(plot.width * .24, 0));
      await t.pump();
      expect(find.text('89,67 %'), findsOneWidget);
      expect(find.text('10.06.2026  15:30:01'), findsOneWidget);
      expect(find.text('Проверка, LBC'), findsOneWidget);
      await _press(t, 'Предыдущий замер');
      expect(find.text('90,00 %'), findsOneWidget);
      await _press(t, 'Следующий замер');
      expect(find.text('89,67 %'), findsOneWidget);
      await t.dragFrom(
        plot.centerLeft + const Offset(10, 0),
        Offset(plot.width - 20, 0),
      );
      await t.pumpAndSettle();
      expect(find.text('3 из 3'), findsOneWidget);
    },
  );

  testWidgets(
    'Live update follows newest unless paused, stays scoped to selected vehicle',
    (t) async {
      const a = 'ZE1-123456', b = 'ZE1-654321';
      final live = _scan(10, {}, vin: a)
        ..add(_at(11), {'soh': 94.4})
        ..add(_at(12), {'temp': 33});
      final old = _scan(2, {'soh': 96}, vin: a);
      await _show(t, [live, old], live: live);
      expect(find.text('10.06.2026  15:30:11'), findsOneWidget);
      expect(find.text('Текущий сеанс, Проверка, LBC'), findsOneWidget);
      live.add(_at(13), {'soh': 94.38});
      await _show(t, [live, old], live: live);
      expect(find.text('94,38 %'), findsOneWidget);
      await _press(t, 'Предыдущий замер');
      live.add(_at(14), {'soh': 94.37});
      await _show(t, [live, old], live: live);
      expect(find.text('96,00 %'), findsOneWidget);
      await _press(t, 'К последнему замеру');
      expect(find.text('94,37 %'), findsOneWidget);
      await _show(t, [
        _scan(1, {'soh': 85}, vin: b),
      ], live: live);
      expect(find.text('1 из 1'), findsOneWidget);
      expect(find.text('85,00 %'), findsOneWidget);
      expect(find.textContaining('Текущий сеанс'), findsNothing);
    },
  );

  testWidgets(
    'Isolation keeps actual source and mode on each point, older traces stay unknown',
    (t) async {
      final run = BatteryRun(kind: RunKind.trip, start: _at(10))
        ..add(_at(11), {'resistance': 321, 'contactors': 0})
        ..add(_at(12), {'resistance': 195, 'contactors': 1})
        ..isolationSource = IsolationSource.vcm
        ..add(_at(13), {'resistance': 255, 'contactors': 1});
      final older =
          BatteryRun(
              kind: RunKind.trip,
              start: _at(0),
              end: _at(6),
              values: {'resistance': 812, 'contactors': 1},
            )
            ..isolationTrace.addAll([
              (time: _at(1), mohm: .812, kw: null),
              (time: _at(2), mohm: null, kw: 2.0),
            ]);
      final manual = BatteryRun(
        kind: RunKind.manual,
        start: _at(7),
        values: {'resistance': 820.3},
      );
      final snapshot = _scan(8, {'resistance': 196, 'contactors': 1});
      await _show(t, [run, manual, older, snapshot]);
      await _pick(t, 'Изоляция');
      expect(find.text('VCM, контакторы замкнуты'), findsOneWidget);
      expect(find.text('0,255 МОм'), findsOneWidget);
      expect(find.text('1 из 1'), findsOneWidget);
      await _pick(t, 'LBC, контакторы замкнуты', circuit: true);
      expect(find.text('2 из 2'), findsOneWidget);
      expect(find.text('0,195 МОм'), findsOneWidget);
      await _press(t, 'Предыдущий замер');
      expect(find.text('0,196 МОм'), findsOneWidget);
      await _pick(t, 'LBC, контакторы разомкнуты', circuit: true);
      expect(find.text('1 из 1'), findsOneWidget);
      expect(find.text('0,321 МОм'), findsOneWidget);
      await _pick(t, 'LBC, состояние неизвестно', circuit: true);
      expect(find.text('0,812 МОм'), findsOneWidget);
      expect(find.text('1 из 1'), findsOneWidget);
      expect(find.text('10.06.2026  15:30:01'), findsOneWidget);
      await _pick(t, 'Вручную', circuit: true);
      expect(find.text('0,820 МОм'), findsOneWidget);
      expect(find.text('10.06.2026'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'SOC and temperature series replace snapshots. Signed values, narrow width, same-time points',
    (t) async {
      final trip = BatteryRun(kind: RunKind.trip, start: _at(0))
        ..add(_at(0), {'temp': -5.2, 'soc': 18.4})
        ..add(_at(60), {'temp': 0, 'soc': 16.1});
      final manual = BatteryRun(
        kind: RunKind.manual,
        start: _at(0),
        values: {'hx': 112},
      );
      await _show(t, [
        trip,
        manual,
        _scan(0, {'hx': 114}),
      ], scale: 1.25);
      await _pick(t, 'Температура батареи');
      expect(find.text('2 из 2'), findsOneWidget);
      expect(find.text('0,0 °C'), findsOneWidget);
      await _press(t, 'Предыдущий замер');
      expect(find.text('-5,2 °C'), findsOneWidget);
      await _pick(t, 'SOC');
      expect(find.text('2 из 2'), findsOneWidget);
      expect(find.text('16,10 %'), findsOneWidget);
      await _pick(t, 'Hx');
      expect(find.text('2 из 2'), findsOneWidget);
      expect(find.text('114,00 %'), findsOneWidget);
      await _press(t, 'Предыдущий замер');
      expect(find.text('112,00 %'), findsOneWidget);
      expect(find.text('Вручную'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
