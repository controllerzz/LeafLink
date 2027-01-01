import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/temperature.dart';
import 'package:leaf_link/temperature_sensors.dart';
import 'package:leaf_link/vehicle_view.dart';

void main() {
  testWidgets('only 40 kWh skips missing T3, never renumbers T4', (t) async {
    final inputs = Temperature.decode([
      0x61,
      0x04,
      2,
      9,
      14,
      2,
      7,
      15,
      255,
      255,
      255,
      2,
      2,
      16,
      ...List.filled(17, 255),
    ]);
    Future<void> render(int? kwh, Map<String, num> values) => t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 240,
            child: TemperatureSensors(
              layoutKwh: kwh,
              values: values,
              reserveSpace: true,
            ),
          ),
        ),
      ),
    );
    for (final kwh in [null, 62, 40]) {
      await render(kwh, inputs);
      for (final n in [1, 2, 4]) {
        expect(find.text('Т$n'), findsOneWidget);
      }
      expect(find.text('Т3'), kwh == 40 ? findsNothing : findsOneWidget);
      expect(find.bySemanticsLabel('Датчик 4, 16 °C'), findsOneWidget);
    }
    final last = t.getRect(find.text('Т4'));
    for (final n in [1, 2, 4]) {
      await render(40, {...inputs}..remove('t$n'));
      expect(find.text('Т3'), findsNothing);
      expect(find.bySemanticsLabel('Датчик $n, нет показания'), findsOneWidget);
      expect(find.text('—'), findsOneWidget);
    }
    await render(40, {});
    expect(find.text('—'), findsNWidgets(3));
    expect(find.text('Т3'), findsNothing);
    await render(40, {...inputs, 't3': 0});
    expect(find.bySemanticsLabel('Датчик 3, 0 °C'), findsOneWidget);
    expect(find.text('—'), findsNothing);
    await render(40, inputs);
    expect(t.getRect(find.text('Т4')), last);
    expect(t.takeException(), isNull);
  });

  for (final kwh in [null, 40, 62]) {
    testWidgets('temperature channel positions on the car, $kwh', (t) async {
      t.view.physicalSize = const Size(320, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final session = LeafSession()..enableAuto(false);
      final run = BatteryRun(
        start: DateTime(2026),
        kind: RunKind.scan,
        values: {'t1': 20, 't4': 27},
      );
      Future<void> render() async {
        await t.pumpWidget(
          MaterialApp(
            home: VehicleView(
              session: session,
              snapshot: run,
              initialCapacity: kwh,
            ),
          ),
        );
        await t.pumpAndSettle();
      }

      Future<void> tap(Finder item) async {
        await t.ensureVisible(item);
        await t.pumpAndSettle();
        await t.tap(item);
        await t.pumpAndSettle();
      }

      await render();
      await tap(find.text('Температура'));
      for (final n in [1, 2, 4]) {
        expect(find.text('T$n'), findsOneWidget);
      }
      expect(find.text('T3'), kwh == 40 ? findsNothing : findsOneWidget);
      expect(find.text('Δ 7 °C'), findsOneWidget);
      if (kwh == 40) {
        run.values['t3'] = 35;
        await render();
        expect(find.text('T3'), findsOneWidget);
        expect(find.text('35 °C'), findsOneWidget);
        expect(find.text('Δ 15 °C'), findsOneWidget);
        expect(find.textContaining('T3  MD'), findsNothing);
        await tap(find.byKey(const ValueKey('open-pack-plan')));
        expect(find.byKey(const ValueKey('plan-t3')), findsNothing);
        expect(find.textContaining('T3  35 °C'), findsOneWidget);
      }
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      session.dispose();
    });
  }
}
