import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/run_details.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/trip_panel.dart';

void main() {
  final start = DateTime(2026, 12, 15, 11, 25);
  DateTime after(int seconds) => start.add(Duration(seconds: seconds));

  BatteryRun drive() => BatteryRun(kind: RunKind.trip, start: start)
    ..add(start, {'volts': 380, 'amps': 0, 'tempMin': -2, 'tempMax': 4})
    ..add(after(2), {'volts': 360, 'amps': -100})
    ..add(after(4), {
      'volts': 372,
      'amps': -50,
      'tempMin': 1,
      'tempMax': 5,
      'temp': 3.1,
      'soc': 62.4,
    });

  Future<void> show(
    WidgetTester tester,
    BatteryRun run, {
    double scale = 1,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: 280, // A 320 pt iPhone with two 20 pt margins.
                child: SingleChildScrollView(child: TripPanel(run: run)),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('a live trip distinguishes a current dip from the peak', (
    tester,
  ) async {
    final run = drive();
    await show(tester, run);
    expect(find.text('372,00 В'), findsOneWidget);
    expect(find.text('SOC  62,4 %'), findsOneWidget);
    expect(find.text('Батарея  3,1 °C'), findsOneWidget);
    expect(find.text('8,00 В'), findsOneWidget);
    expect(find.text('20,00 В'), findsOneWidget);
    expect(find.text('00:02'), findsOneWidget);
    expect(find.text('380,00 В → 360,00 В при 100,0 А'), findsOneWidget);
    expect(find.text('-2,0 °C'), findsOneWidget);
    expect(find.text('5,0 °C'), findsOneWidget);
    expect(find.text('6,0 °C'), findsOneWidget);
    expect(find.text('18,6 кВт'), findsOneWidget);
    expect(find.text('Пик  36,0 кВт'), findsOneWidget);
    expect(find.text('0,025 кВт ч'), findsOneWidget);

    run.add(after(6), {'volts': 390, 'amps': 40});
    await show(tester, run);
    expect(find.text('8,00 В'), findsNothing);
    expect(find.text('20,00 В'), findsOneWidget);
    expect(find.text('В батарею'), findsOneWidget);
    expect(find.text('15,6 кВт'), findsOneWidget);
    expect(find.text('0,002 кВт ч'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing reference, one sample and interrupted voltage trace', (
    tester,
  ) async {
    final run = BatteryRun(kind: RunKind.trip, start: start);
    await show(tester, run, scale: 1.5);
    expect(find.text('Нет замеров напряжения'), findsOneWidget);
    expect(find.text('—'), findsWidgets);
    expect(find.text('0,00 В'), findsNothing);
    run.add(start, {'volts': 372.25, 'amps': -38});
    await show(tester, run, scale: 1.5);
    expect(find.text('Нет замеров напряжения'), findsNothing);
    expect(find.text('372,25 В'), findsWidgets);
    expect(find.text('0,00 В'), findsNothing);
    run.gap();
    run.add(after(3601), {'volts': 372.25});
    await show(tester, run, scale: 1.5);
    expect(find.text('Мощность разряда'), findsNothing);
    await tester.ensureVisible(find.byIcon(Icons.info_outline_rounded));
    await tester.tap(find.byIcon(Icons.info_outline_rounded));
    await tester.pumpAndSettle();
    expect(find.textContaining('30 секунд'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'stored trip shows voltage history without duplicating energy rows',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final run = drive()..finish(byUser: true, at: after(4));
      final saved = BatteryRun.fromJson(run.toJson());
      final session = LeafSession()..batteryRecords.add(saved);
      addTearDown(session.dispose);
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: Text('Open'))),
      );
      final route = showRun(tester.element(find.text('Open')), session, saved);
      await tester.pumpAndSettle();
      expect(find.byType(TripPanel), findsOneWidget);
      expect(find.text('Время'), findsOneWidget);
      expect(find.text('00:04'), findsOneWidget);
      expect(find.text('20,00 В'), findsOneWidget);
      expect(find.text('Просадка'), findsNothing);
      expect(find.text('Рекуперация'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await route;
    },
  );
}
