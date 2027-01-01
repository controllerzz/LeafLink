import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_page.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/electrical_panel.dart';
import 'package:leaf_link/isolation_scale.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/temperature_sensors.dart';
import 'package:leaf_link/trip_panel.dart';

void main() {
  final start = DateTime(2026, 1, 1);
  const values = <String, num>{
    'temp': 24.25,
    't1': 20,
    't2': 27,
    't3': 26,
    't4': 24,
    'tempMin': 20,
    'tempMax': 27,
    'tempDelta': 7,
    'battery12Volts': 14.11,
    'battery12Amps': -150.25,
    'motorWatts': 109840,
    'acWatts': 5400,
    'acAmpsEstimate': 13.62,
    'inverterAmpsEstimate': 326.5,
    'isolation': 605,
    'resistance': 249.257,
  };
  void phone(WidgetTester t) {
    t.view.physicalSize = const Size(320, 1800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  testWidgets(
    'Fresh, missing and restored sensor frames keep the live summary in place',
    (t) async {
      phone(t);
      final run = BatteryRun(
        kind: RunKind.scan,
        start: start,
        values: {'soh': 89, 'hx': 82, 'odo': 1000},
      );
      final s = LeafSession()
        ..reading = run
        ..phase = LinkPhase.connected;
      addTearDown(s.dispose);
      Future<List<double>> frame() async {
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(body: BatteryPage(session: s)),
          ),
        );
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        return [
          for (final f in [
            find.byType(IsolationScale),
            find.byType(TemperatureSensors),
            find.text('Одометр'),
            find.text('Открыть сеансы'),
          ])
            t.getTopLeft(f).dy,
        ];
      }

      final blank = await frame();
      run.values.addAll(values);
      expect(await frame(), blank);
      expect(find.text('27°'), findsOneWidget);
      expect(find.text('0,249 МОм'), findsOneWidget);
      run.values.removeWhere((k, v) => values.containsKey(k));
      expect(await frame(), blank);
      expect(find.text('27°'), findsNothing);
      expect(find.text('0,249 МОм'), findsNothing);
      expect(find.bySemanticsLabel('Датчик 2, нет показания'), findsOneWidget);
      run.values.addAll({
        't1': -5,
        't2': -6,
        't4': -4,
        'temp': -5,
        'resistance': 10000,
      });
      expect(await frame(), blank);
    },
  );
  testWidgets('Empty battery polls retain the slots without old readings', (
    t,
  ) async {
    phone(t);
    final run = BatteryRun(kind: RunKind.scan, start: start);
    final s = LeafSession()
      ..batteryRecords.add(
        BatteryRun(
          kind: RunKind.scan,
          start: start.subtract(const Duration(days: 1)),
          values: {'t1': 40, 'temp': 40, 'isolation': 901, 'resistance': 4981},
          pages: {'2163': '61632002'},
        ),
      )
      ..reading = run
      ..phase = LinkPhase.connected;
    addTearDown(s.dispose);
    Future<double> render() async {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
              child: BatteryPage(session: s),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      return t.getTopLeft(find.text('Открыть сеансы')).dy;
    }

    final empty = await render();
    expect(find.byType(TemperatureSensors), findsNothing);
    expect(find.text('02.2020'), findsOneWidget);
    run.values.addAll(values);
    expect(await render(), empty);
    expect(find.text('27°'), findsOneWidget);
    expect(find.text('LBC 605'), findsOneWidget);
    run.values.clear();
    expect(await render(), empty);
    expect(find.text('27°'), findsNothing);
    expect(find.text('LBC 605'), findsNothing);
    expect(find.text('40°'), findsNothing);
    expect(find.text('LBC 901'), findsNothing);
    expect(find.text('02.2020'), findsOneWidget);
  });

  testWidgets(
    'Trip isolation scale and plot keep the same slots across first sample and gaps',
    (t) async {
      phone(t);
      final run = BatteryRun(kind: RunKind.trip, start: start);
      Future<void> render() async {
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: TripPanel(run: run),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      }

      List<double> positions() => [
        t.getTopLeft(find.byType(IsolationScale)).dy,
        t.getTopLeft(find.byKey(const ValueKey('isolation-max'))).dy,
        t.getTopLeft(find.text('Электрика')).dy,
      ];
      await render();
      await t.tap(find.text('Изоляция'));
      await t.pumpAndSettle();
      final pending = positions();
      expect(find.text('Нет замеров изоляции'), findsOneWidget);
      run.add(start, {'volts': 380, 'amps': 0, 'resistance': 10000});
      await render();
      expect(positions(), pending);
      expect(find.byKey(const ValueKey('isolation-chart')), findsOneWidget);
      run.add(start.add(const Duration(seconds: 1)), {
        'volts': 352,
        'amps': -230,
      });
      await render();
      expect(positions(), pending);
      expect(find.text('Нет замера'), findsOneWidget);
    },
  );
  for (final scale in [1.0, 1.5]) {
    testWidgets(
      'Trip geometry stays fixed through blank readings, sag and electrical fallback at $scale',
      (t) async {
        phone(t);
        final run = BatteryRun(kind: RunKind.trip, start: start);
        Future<List<double>> frame() async {
          await t.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: MediaQuery(
                  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: TripPanel(run: run),
                  ),
                ),
              ),
            ),
          );
          await t.pumpAndSettle();
          expect(t.takeException(), isNull);
          return [
            t.getTopLeft(find.text('Максимальная просадка')).dy,
            t.getTopLeft(find.byType(IsolationScale)).dy,
            t.getTopLeft(find.text('Электрика')).dy,
            t.getSize(find.byType(ElectricalPanel)).height,
            t.getSize(find.byType(TripPanel)).height,
          ];
        }

        final initial = await frame();
        run.add(start, {'volts': 380, 'amps': 0, 'auxVolts': 13.321});
        expect(await frame(), initial);
        run.add(start.add(const Duration(seconds: 1)), {
          ...values,
          'volts': 358.8,
          'amps': -225.28,
          'soc': 100,
        });
        expect(await frame(), initial);
        expect(find.text('14,11 В'), findsOneWidget);
        run.values.removeWhere((k, _) => values.containsKey(k));
        run.gap(missingPackAt: start.add(const Duration(seconds: 2)));
        expect(await frame(), initial);
        expect(find.text('14,11 В'), findsNothing);
        expect(find.text('13,32 В'), findsOneWidget);
        expect(find.text('27°'), findsNothing);
      },
    );
  }
}
