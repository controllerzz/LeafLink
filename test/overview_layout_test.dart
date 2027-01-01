import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/battery_page.dart';
import 'package:leaf_link/charge_forecast_card.dart';
import 'package:leaf_link/electrical_panel.dart';
import 'package:leaf_link/cell_chart.dart';
import 'package:leaf_link/vehicle_view.dart';
import 'package:leaf_link/run_details.dart';
import 'package:leaf_link/session.dart';

void main() {
  for (final size in [const Size(320, 680), const Size(402, 874)]) {
    for (final battery in [true, false]) {
      final tab = battery ? 'Battery' : 'Car';
      testWidgets(
        '$tab has no vertical drift across empty, normal, equal and stale frames at $size',
        (t) async {
          t.view.physicalSize = size;
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.reset);
          final now = DateTime.now();
          final run = BatteryRun(kind: RunKind.scan, start: now);
          final s = LeafSession()
            ..reading = run
            ..phase = LinkPhase.connected;
          addTearDown(s.dispose);
          Future<List<double>> frame({bool charging = false}) async {
            await t.pumpWidget(
              MaterialApp(
                home: Scaffold(
                  body: battery
                      ? BatteryPage(session: s, charts: () {})
                      : VehicleView(session: s, active: false, settings: () {}),
                ),
              ),
            );
            await t.pump();
            expect(t.takeException(), isNull);
            // The energy panel can be below the vehicle illustration, beyond
            // the list cache. Measure in scroll coordinates at phone size.
            final scroll = find.byType(Scrollable).first;
            final position = t.state<ScrollableState>(scroll).position;
            position.jumpTo(0);
            await t.pump();
            final forecast = find.byType(ChargeForecastCard);
            final panels = battery
                ? [
                    find.text('Заряд'),
                    find.text('Напряжение'),
                    find.byKey(const ValueKey('battery-isolation')),
                    find.byKey(const ValueKey('battery-temperature')),
                    find.byType(CellChart),
                  ]
                : [forecast, find.byType(ElectricalPanel)];
            final positions = <double>[];
            for (final panel in panels) {
              if (panel.evaluate().isEmpty) {
                await t.scrollUntilVisible(
                  panel,
                  140,
                  scrollable: scroll,
                  maxScrolls: 15,
                );
                await t.pumpAndSettle();
              }
              if (panel == forecast) {
                expect(
                  find.descendant(
                    of: forecast,
                    matching: find.text('Зарядка AC'),
                  ),
                  charging ? findsOneWidget : findsNothing,
                );
              }
              positions.add(t.getTopLeft(panel).dy + position.pixels);
              positions.add(t.getBottomLeft(panel).dy + position.pixels);
            }
            return positions;
          }

          // FittedBox transforms can differ by a floating-point rounding error.
          final initial = orderedEquals(
            (await frame()).map((y) => closeTo(y, 1e-8)),
          );
          run.add(now, {
            'soc': 86.08,
            'volts': 394.62,
            'amps': 11.87,
            'chargeMode': 2,
            'ah': 157.0842,
            'hx': 78.82,
            'soh': 89.05,
            'isolation': 605,
            'resistance': 249.257,
            'temp': 24.25,
            't1': 20,
            't2': 27,
            't3': 26,
            't4': 24,
            'battery12Amps': -150.25,
            'delta': 95,
            for (int i = 0; i < 96; i++) 'cell$i': 3910 + i,
          });
          expect(await frame(charging: true), initial);
          run.values.remove('chargeMode');
          run.values.remove('resistance');
          run.values.remove('t1');
          run.values.remove('battery12Amps');
          s.cellsStale = true;
          expect(await frame(), initial);
          if (battery) expect(find.text('Нет обновления'), findsOneWidget);
          run.values.clear();
          expect(await frame(), initial);
          s.cellsStale = false;
          run.add(DateTime.now(), {
            'soc': 5,
            'volts': 305,
            'temp': -15.15,
            't2': -19,
            'delta': 0,
            for (int i = 0; i < 96; i++) 'cell$i': 3910,
          });
          expect(await frame(), initial);
          if (battery) {
            expect(find.text('Все группы по 3910 мВ'), findsOneWidget);
          }
          expect(t.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'Commissioning and estimated accounting are different, tied to the selected car and source page',
    (t) async {
      t.view.physicalSize = const Size(360, 1900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final run = BatteryRun(
        kind: RunKind.scan,
        start: DateTime(2026, 9, 13),
        vin: 'ZE1-123456',
        values: {'elapsedMin': 3481575},
        pages: {'2163': '61632002'},
      );
      final second = BatteryRun(
        kind: RunKind.scan,
        start: DateTime(2026, 9, 14),
        vin: 'ZE1-654321',
        values: {'soh': 89},
        pages: {'2163': '61632312'},
      );
      final s = LeafSession()
        ..batteryRecords.addAll([second, run])
        ..selectVehicle(run.vin);
      addTearDown(s.dispose);
      Future<void> display() async {
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(body: BatteryPage(session: s)),
          ),
        );
        await t.pumpAndSettle();
      }

      await display();
      expect(find.text('Дата ввода в эксплуатацию'), findsOneWidget);
      expect(find.text('Начало учёта батареи'), findsOneWidget);
      expect(find.text('02.2020'), findsOneWidget);
      expect(find.text('12.2023'), findsNothing);
      final closed = showRun(t.element(find.byType(BatteryPage)), s, run);
      await t.pumpAndSettle();
      expect(find.text('Дата по LBC'), findsOneWidget);
      expect(find.text('02.2020'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      await closed;
      s.selectVehicle(second.vin);
      await display();
      expect(find.text('02.2020'), findsNothing);
      expect(find.text('12.2023'), findsOneWidget);
      second.pages.remove('2163');
      await display();
      expect(find.text('Дата ввода в эксплуатацию'), findsNothing);
    },
  );
}
