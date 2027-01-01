import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/main.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/trip_panel.dart';

const _vin = 'ZE1-123456';
Finder _key(String key) => find.byKey(ValueKey(key));

BatteryRun _reading(DateTime at) => BatteryRun(
  kind: RunKind.scan,
  start: at,
  vin: _vin,
  values: {
    for (var i = 0; i < 96; i++) 'cell$i': 3900 + i,
    'delta': 95,
    'packAh': 157.08,
    't1': 15,
    't2': 16,
    't3': 15,
    't4': 15,
  },
);

Future<void> _tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

Future<void> _show(WidgetTester t, LeafSession session) async {
  t.view.physicalSize = const Size(390, 844);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(LeafApp(session: session));
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    'Car retains a manual layout across readings and Auto still requires 2161',
    (t) async {
      final at = DateTime(2026, 12, 30, 10);
      final first = _reading(at);
      final s = LeafSession()
        ..enableAuto(false)
        ..batteryRecords.add(first)
        ..selectVehicle(_vin);
      await _show(t, s);
      expect(find.text('Обзор'), findsNothing);
      await _tap(t, find.text('Ячейки'));
      expect(find.text('Выберите схему батареи'), findsOneWidget);
      await _tap(t, find.text('62 кВт·ч'));
      expect(_key('open-pack-plan'), findsOneWidget);
      expect(s.packLayoutKwh(first), 62);
      expect(first.estimatedKwh, isNull);

      final next = _reading(at.add(const Duration(hours: 1)));
      s
        ..reading = next
        ..phase = LinkPhase.connected
        ..toggleVinPrivacy();
      await t.pumpAndSettle();
      expect(_key('open-pack-plan'), findsOneWidget);
      expect(s.packLayoutKwh(next), 62);
      await _tap(t, find.byTooltip('Схема батареи'));
      await _tap(
        t,
        find.descendant(
          of: find.byType(PopupMenuItem<int>),
          matching: find.text('Авто'),
        ),
      );
      expect(s.packLayoutKwh(next), isNull);
      expect(s.manualLayoutKwh(first), isNull);
      expect(find.text('Выберите схему батареи'), findsOneWidget);
      expect(_key('open-pack-plan'), findsNothing);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'A pinned trip measurement survives switching vehicle layers and main tabs',
    (t) async {
      final start = DateTime.now().subtract(const Duration(seconds: 4));
      final run = BatteryRun(kind: RunKind.trip, start: start, vin: _vin)
        ..add(start, {'volts': 380, 'amps': 0})
        ..add(start.add(const Duration(seconds: 1)), {
          'volts': 360,
          'amps': -100,
        })
        ..add(start.add(const Duration(seconds: 2)), {
          'volts': 372,
          'amps': -50,
        })
        ..add(start.add(const Duration(seconds: 3)), {
          'volts': 378,
          'amps': -50,
        });
      final s = LeafSession()
        ..enableAuto(false)
        ..reading = run
        ..phase = LinkPhase.connected
        ..selectVehicle(_vin);
      await s.setPackLayout(run, 62);
      await _show(t, s);
      expect(_key('vehicle-trip-toggle'), findsOneWidget);
      await _tap(t, find.text('Нагрузка'));
      await _tap(t, _key('sag-peak'));
      String time() => t.widget<Text>(_key('sag-time')).data!;
      expect(time(), '00:01');
      await _tap(t, find.text('Ячейки').first);
      expect(find.byType(TripPanel), findsNothing);
      expect(_key('open-pack-plan'), findsOneWidget);
      run.add(start.add(const Duration(seconds: 4)), {
        'volts': 390,
        'amps': 40,
      });
      await _tap(t, find.text('Батарея').last);
      await _tap(t, find.text('Авто').last);
      await _tap(t, find.text('Поездка'));
      expect(time(), '00:01');
      expect(t.widget<Text>(_key('sag-voltage')).data, '360,00 В');
      await _tap(
        t,
        find.descendant(
          of: find.byType(TripPanel),
          matching: find.text('Ячейки'),
        ),
      );
      expect(
        find.descendant(
          of: _key('trip-layout'),
          matching: find.text('62 кВт·ч'),
        ),
        findsOneWidget,
      );
      await _tap(t, _key('trip-layout'));
      await _tap(t, find.text('40 кВт·ч'));
      expect(s.manualLayoutKwh(run), 40);
      expect(run.estimatedKwh, isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
}
