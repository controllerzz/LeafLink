import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/isolation_scale.dart';
import 'package:leaf_link/trip_panel.dart';
import 'package:leaf_link/ze1.dart';

void main() {
  test('Colour boundaries use the unrounded resistance including 250 kΩ', () {
    for (final (raw, zone) in [
      (0, IsolationZone.low),
      (605, IsolationZone.low),
      (606, IsolationZone.middle),
      (734, IsolationZone.middle),
      (735, IsolationZone.high),
      (1022, IsolationZone.high),
      (1023, null),
    ]) {
      expect(IsolationZone.of(Ze1.isolationMegaohms(raw)), zone);
    }
    expect(IsolationZone.of(.250), IsolationZone.low);
    expect(IsolationZone.of(.25000001), IsolationZone.middle);
    expect(IsolationZone.of(.49999999), IsolationZone.middle);
    expect(IsolationZone.of(.500), IsolationZone.high);
    expect(IsolationZone.of(double.nan), isNull);
    expect(IsolationZone.of(double.infinity), isNull);
    expect(IsolationZone.of(-1), isNull);
    expect(IsolationZone.low.position(.25), closeTo(1 / 3, 1e-8));
    expect(IsolationZone.high.position(.5), closeTo(2 / 3, 1e-8));
    expect(IsolationZone.high.position(10), closeTo(1, 1e-8));
    expect(IsolationZone.high.position(20), closeTo(1, 1e-8));
  });

  final start = DateTime(2026, 12, 1, 14);
  DateTime time(int s) => start.add(Duration(seconds: s));
  BatteryRun record() => BatteryRun(kind: RunKind.trip, start: start)
    ..add(time(0), {'volts': 380, 'amps': 0, 'resistance': 5300})
    ..add(time(1), {'volts': 355, 'amps': -120, 'resistance': 250})
    ..add(time(2), {'volts': 375, 'amps': -4})
    ..add(time(3), {'volts': 388, 'amps': 30, 'resistance': 6000})
    ..add(time(4), {'volts': 368, 'amps': -12, 'resistance': 385});

  Future<void> mount(
    WidgetTester tester,
    BatteryRun run, {
    double scale = 1,
    bool live = true,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: SingleChildScrollView(
              child: SizedBox(
                width: 280,
                child: TripPanel(run: run, live: live),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  final tab = find.text('Изоляция');
  final chart = find.byKey(const ValueKey('isolation-chart'));
  double? focused(WidgetTester tester) =>
      tester.widget<IsolationScale>(find.byType(IsolationScale)).mohm;

  testWidgets(
    'choose min, max and return to new live data without losing the selection on polls',
    (tester) async {
      final run = record();
      await mount(tester, run);
      await tap(tester, tab);
      expect(chart, findsOneWidget);
      expect(focused(tester), .385);
      expect(find.text('0,250 МОм'), findsOneWidget);
      expect(find.text('6,000 МОм'), findsOneWidget);
      await tap(tester, find.text('Минимум'));
      expect(focused(tester), .25);
      expect(find.text('42,6 кВт'), findsOneWidget);
      expect(find.text('00:01'), findsOneWidget);
      await tap(tester, find.text('Максимум'));
      expect(focused(tester), 6);
      expect(find.text('В батарею'), findsOneWidget);
      expect(find.text('-11,6 кВт'), findsOneWidget);
      run.add(time(5), {'volts': 363, 'amps': -25, 'resistance': 224});
      await mount(tester, run);
      expect(focused(tester), 6);
      await tap(tester, find.text('Сейчас'));
      expect(focused(tester), .224);
      expect(find.text('0,224 МОм'), findsNWidgets(2));
      expect(find.text('0,250 МОм'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'saved trip with a missing sample exposes only synchronized values on tap and drag',
    (tester) async {
      final run = record()..finish(byUser: true, at: time(4));
      await mount(tester, BatteryRun.fromJson(run.toJson()), live: false);
      await tap(tester, tab);
      final rect = tester.getRect(chart);
      await tester.tapAt(Offset(rect.center.dx + 18, rect.center.dy));
      await tester.pumpAndSettle();
      expect(focused(tester), isNull);
      expect(find.text('1,5 кВт'), findsOneWidget);
      expect(find.text('00:02'), findsOneWidget);
      await tester.dragFrom(rect.center, Offset(-rect.width / 2 + 4, 0));
      await tester.pumpAndSettle();
      expect(focused(tester), 5.3);
      await tap(tester, find.text('К концу'));
      expect(focused(tester), .385);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'narrow and enlarged text, constant trace, gaps, no reading or old log',
    (tester) async {
      final run = BatteryRun(kind: RunKind.trip, start: start);
      run.add(start, {'volts': 370, 'amps': -4});
      await mount(tester, run, scale: 1.5);
      await tap(tester, tab);
      expect(find.text('Нет замеров изоляции'), findsOneWidget);
      expect(chart, findsNothing);
      run.add(time(1), {'volts': 367, 'amps': -3, 'resistance': 10});
      await mount(tester, run, scale: 1.5);
      expect(focused(tester), .01);
      run.add(time(3605), {'volts': 367, 'amps': -3, 'resistance': 10});
      await mount(tester, run, scale: 1.5);
      await tap(tester, find.text('Минимум'));
      expect(focused(tester), .01);
      expect(tester.takeException(), isNull);
      final old = BatteryRun.fromJson(run.toJson()..remove('isolationSeries'));
      await mount(tester, old, scale: 1.5, live: false);
      expect(chart, findsNothing);
      expect(find.text('0,010 МОм'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
