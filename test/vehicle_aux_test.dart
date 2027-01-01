import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/electrical_panel.dart';
import 'package:leaf_link/i18n.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/vehicle_view.dart';

void main() {
  final start = DateTime.utc(2026, 1, 21);
  DateTime at(int ms) => start.add(Duration(milliseconds: ms));

  VehicleFrame frame(BatteryRun run, int ms, {bool live = true}) =>
      VehicleFrame(run, live: live, stale: false, now: at(ms));

  test('12 V uses VCM before LBC and expires each source independently', () {
    final run = BatteryRun(kind: RunKind.scan, start: start)
      ..add(start, {'battery12Volts': 13.04, 'battery12Amps': -0.54})
      ..add(at(6000), {'auxVolts': 12.63});
    final preferred = frame(run, 8500);
    expect(preferred.battery12Volts, 13.04);
    expect(preferred.battery12Amps, -0.54);
    final fallback = frame(run, 8501);
    expect(fallback.battery12Volts, 12.63);
    expect(fallback.battery12Amps, isNull);
    expect(fallback.electricalValues, {'auxVolts': 12.63});
    expect(run.values['battery12Volts'], 13.04);
    expect(run.values['battery12Amps'], -0.54);
    expect(frame(run, 10500).battery12Volts, 12.63);
    expect(frame(run, 10501).battery12Volts, isNull);
  });

  test('traction readings never substitute for either 12 V measurement', () {
    final run = BatteryRun(kind: RunKind.scan, start: start)
      ..add(start, {'volts': 394.62, 'amps': 11.87});
    final traction = frame(run, 0);
    expect(traction.voltage, 394.62);
    expect(traction.current, 11.87);
    expect(traction.battery12Volts, isNull);
    expect(traction.battery12Amps, isNull);
    run.add(at(1), {'battery12Amps': 0});
    expect(frame(run, 1).battery12Volts, isNull);
    expect(frame(run, 1).battery12Amps, 0);
    run.add(at(8502), {'battery12Volts': 12.77});
    expect(frame(run, 8502).battery12Volts, 12.77);
    expect(frame(run, 8502).battery12Amps, isNull);
  });

  test('a saved frame uses the recording end, never the phone clock', () {
    final run = BatteryRun(kind: RunKind.scan, start: start)
      ..add(start, {'battery12Volts': 13.04})
      ..add(at(9000), {'auxVolts': 12.63, 'battery12Amps': 0.54});
    final saved = frame(run, 60000, live: false);
    expect(saved.battery12Volts, 12.63);
    expect(saved.battery12Amps, 0.54);
    final live = frame(run, 60000);
    expect(live.battery12Volts, isNull);
    expect(live.battery12Amps, isNull);
  });

  test('a paused trip suppresses 12 V even with cached recent values', () {
    const cached = {
      'battery12Volts': 13.04,
      'battery12Amps': -0.54,
      'auxVolts': 12.63,
    };
    final run = BatteryRun(kind: RunKind.trip, start: start)
      ..add(start, cached)
      ..pauseForReconnect(at(100));
    // Exercise the display guard independently of the session's cache cleanup.
    run.values.addAll(cached);
    for (final key in cached.keys) {
      run.receivedAt[key] = start;
    }
    expect(run.pausedForReconnect, isTrue);
    for (final live in [true, false]) {
      final paused = frame(run, 101, live: live);
      expect(paused.battery12Volts, isNull);
      expect(paused.battery12Amps, isNull);
    }
    run.resumeAfterReconnect(at(200));
    run.add(at(201), {'battery12Volts': 12.95, 'battery12Amps': 0.2});
    final fresh = frame(run, 201);
    expect(fresh.battery12Volts, 12.95);
    expect(fresh.battery12Amps, 0.2);
  });

  final battery = find.byKey(const ValueKey('vehicle-aux-battery'));
  final readings = find.byKey(const ValueKey('vehicle-aux-readings'));
  Finder reading(String text) =>
      find.descendant(of: readings, matching: find.text(text));

  void smallPhone(WidgetTester t) {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  for (final english in [false, true]) {
    testWidgets(
      '12 V battery sits left of the motor in Energy only (${english ? "en" : "ru"})',
      (t) async {
        smallPhone(t);
        final previous = LeafLanguage.current.value;
        addTearDown(() => LeafLanguage.current.value = previous);
        LeafLanguage.current.value = Locale(english ? 'en' : 'ru');
        final now = DateTime.now();
        final run = BatteryRun(kind: RunKind.scan, start: now)
          ..add(now, {
            'battery12Volts': 13.04,
            'battery12Amps': -0.54,
            'auxVolts': 12.63,
          });
        final session = LeafSession()
          ..reading = run
          ..phase = LinkPhase.connected;
        addTearDown(session.dispose);
        await t.pumpWidget(
          MaterialApp(
            home: VehicleView(
              session: session,
              settings: () {},
              initialCapacity: 62,
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(battery, findsOneWidget);
        expect(readings, findsOneWidget);
        expect(reading(english ? '12 V battery' : 'АКБ 12 В'), findsOneWidget);
        expect(reading(english ? '13.04 V' : '13,04 В'), findsOneWidget);
        expect(reading(english ? '-0.54 A' : '-0,54 А'), findsOneWidget);

        await t.tap(find.text(english ? 'Cells' : 'Ячейки'));
        await t.pumpAndSettle();
        expect(battery, findsNothing);
        expect(readings, findsNothing);
        await t.tap(find.text(english ? 'Energy' : 'Энергия'));
        await t.pumpAndSettle();
        expect(battery, findsOneWidget);
        expect(reading(english ? '13.04 V' : '13,04 В'), findsOneWidget);

        final motor = t.getRect(find.byKey(const ValueKey('connector-motor')));
        final icon = t.getRect(battery);
        final labels = t.getRect(readings);
        const screen = Rect.fromLTWH(0, 0, 320, 640);
        expect(icon.isEmpty, isFalse);
        expect(icon.intersect(screen), icon);
        expect(labels.intersect(screen), labels);
        expect(icon.right, lessThan(motor.left));
        expect(icon.center.dy, inInclusiveRange(motor.top, motor.bottom));
        expect(labels.right, lessThanOrEqualTo(icon.left));
        expect(labels.overlaps(motor), isFalse);
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets('the scene and electrical panel agree when VCM expires', (
    t,
  ) async {
    smallPhone(t);
    final run = BatteryRun(kind: RunKind.scan, start: start)
      ..add(start, {'battery12Volts': 13.04, 'battery12Amps': -0.54})
      ..add(at(9000), {'auxVolts': 12.63});
    final session = LeafSession();
    addTearDown(session.dispose);
    await t.pumpWidget(
      MaterialApp(
        home: VehicleView(session: session, snapshot: run, settings: () {}),
      ),
    );
    await t.pumpAndSettle();
    expect(reading('12,63 В'), findsOneWidget);
    expect(reading('—'), findsOneWidget);
    final details = find.byType(ElectricalPanel);
    await t.scrollUntilVisible(
      details,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await t.pumpAndSettle();
    Finder field(String text) =>
        find.descendant(of: details, matching: find.text(text));
    expect(field('Питание 12 В по LBC'), findsOneWidget);
    expect(field('12,63 В'), findsOneWidget);
    expect(field('13,04 В'), findsNothing);
    expect(field('-0,54 А'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'missing 12 V values, fallback, positive and zero current are distinct',
    (t) async {
      smallPhone(t);
      final session = LeafSession();
      addTearDown(session.dispose);
      Future<void> display(Map<String, num> values) async {
        final run = BatteryRun(kind: RunKind.scan, start: start)
          ..add(start, {'volts': 394.62, 'amps': 11.87, ...values});
        await t.pumpWidget(
          MaterialApp(
            home: VehicleView(session: session, snapshot: run, settings: () {}),
          ),
        );
        await t.pumpAndSettle();
        expect(readings, findsOneWidget);
        expect(t.takeException(), isNull);
      }

      await display({});
      expect(reading('—'), findsNWidgets(2));
      expect(reading('394,62 В'), findsNothing);
      expect(reading('11,87 А'), findsNothing);
      final original = t.getRect(readings);
      await display({'auxVolts': 12.63});
      expect(reading('12,63 В'), findsOneWidget);
      expect(reading('—'), findsOneWidget);
      await display({'battery12Amps': 0.54});
      expect(reading('+0,54 А'), findsOneWidget);
      expect(reading('—'), findsOneWidget);
      await display({'battery12Volts': 13.04, 'battery12Amps': 0});
      expect(reading('13,04 В'), findsOneWidget);
      expect(reading('0,00 А'), findsOneWidget);
      expect(reading('—'), findsNothing);
      expect(t.getRect(readings), original);
    },
  );
}
