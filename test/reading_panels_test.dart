import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_page.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/electrical_panel.dart';
import 'package:leaf_link/isolation_scale.dart';
import 'package:leaf_link/vehicle_view.dart';
import 'package:leaf_link/run_details.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/temperature_sensors.dart';

const _current = 'ZE1-123456';
const _other = 'ZE1-654321';

String _health() {
  final data = ByteData(331)
    ..setUint16(0, 0x6161)
    ..setUint16(4, 9000)
    ..setUint32(14, 1587600);
  return data.buffer
      .asUint8List()
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();
}

BatteryRun _reading({String? vin, int day = 3, RunKind kind = RunKind.scan}) =>
    BatteryRun(
      kind: kind,
      start: DateTime(2026, 3, day),
      vin: vin,
      values: {
        'isolation': 901,
        'resistance': 4981.432,
        'temp': 22,
        't1': 21,
        't2': 22,
        't4': 23,
        'battery12Volts': 13.12,
        'amps': -15,
        'volts': 368,
      },
      pages: {'2161': _health()},
    );

Widget _car(LeafSession s) => VehicleView(
  session: s,
  settings: () {},
  snapshot: VehicleView.snapshotFor(s),
);

Future<void> _display(WidgetTester tester, Widget content) async {
  tester.view.physicalSize = const Size(320, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: content)));
  await tester.pumpAndSettle();
}

void _checkElectrical() {
  expect(find.byType(ElectricalPanel), findsOneWidget);
  expect(
    find.descendant(
      of: find.byType(ElectricalPanel),
      matching: find.text('13,12 В'),
    ),
    findsOneWidget,
  );
}

void _checkBattery() {
  expect(find.byType(TemperatureSensors), findsOneWidget);
  expect(find.bySemanticsLabel('Датчик 3, нет показания'), findsOneWidget);
  expect(find.bySemanticsLabel('Датчик 4, 23 °C'), findsOneWidget);
  expect(find.byType(IsolationScale), findsOneWidget);
  expect(find.text('LBC 901'), findsOneWidget);
}

void main() {
  testWidgets(
    'Car follows the connected vehicle independently of the history selection',
    (tester) async {
      final s = LeafSession()
        ..phase = LinkPhase.connected
        ..reading = _reading(vin: _current)
        ..batteryRecords.add(_reading(vin: _other, day: 1))
        ..selectVehicle(_other);
      addTearDown(s.dispose);
      s.reading!.receivedAt['battery12Volts'] = DateTime.now();
      expect(s.runs.single.vin, _other);
      await _display(tester, _car(s));
      expect(find.text('Автомобиль'), findsOneWidget);
      expect(find.textContaining('Кузов $_current'), findsOneWidget);
      expect(find.textContaining('≈ 62 кВт·ч'), findsOneWidget);
      expect(find.textContaining(_other), findsNothing);
      _checkElectrical();
      expect(find.byType(IsolationScale), findsNothing);
      expect(find.byType(TemperatureSensors), findsNothing);
      expect(s.selectedVin, _other);
      s.selectVehicle(_current);
      await _display(tester, BatteryPage(session: s));
      expect(find.byType(ElectricalPanel), findsNothing);
      _checkBattery();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a 17-character vehicle identifier is labelled VIN', (
    tester,
  ) async {
    const vin = 'JN1AZ0CP0BT123456';
    final s = LeafSession()
      ..batteryRecords.add(_reading(vin: vin))
      ..selectVehicle(vin);
    addTearDown(s.dispose);
    await _display(tester, _car(s));
    expect(find.textContaining('VIN $vin'), findsOneWidget);
    expect(find.textContaining('Кузов'), findsNothing);
  });

  for (final vin in [null, _current]) {
    testWidgets('no old isolation during empty poll, VIN $vin', (tester) async {
      final s = LeafSession()
        ..batteryRecords.add(_reading(vin: vin, day: 1))
        ..phase = LinkPhase.connected
        ..reading = BatteryRun(
          kind: RunKind.scan,
          start: DateTime(2026, 3, 2),
          vin: vin,
        )
        ..selectVehicle(vin);
      addTearDown(s.dispose);
      await _display(tester, _car(s));
      expect(find.textContaining('кВт·ч'), findsNothing);
      if (vin == null) {
        expect(find.text('Без VIN'), findsOneWidget);
        expect(find.textContaining('VIN '), findsNothing);
        expect(find.textContaining('Кузов'), findsNothing);
      }
      expect(find.byType(IsolationScale), findsNothing);
      expect(find.byType(TemperatureSensors), findsNothing);
      await _display(tester, BatteryPage(session: s));
      expect(find.byType(IsolationScale), findsNothing);
      expect(find.byType(TemperatureSensors), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('battery summary uses sensor slots from the selected car', (
    tester,
  ) async {
    final s = LeafSession()
      ..batteryRecords.add(_reading(vin: _other))
      ..selectVehicle(_other);
    addTearDown(s.dispose);
    await _display(tester, BatteryPage(session: s));
    expect(find.byType(TemperatureSensors), findsOneWidget);
    expect(find.text('LBC 901'), findsOneWidget);
    expect(find.textContaining('VIN'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final kind in [RunKind.scan, RunKind.trip]) {
    testWidgets(
      'one panel per reading, comparison restricted to the same VIN for $kind',
      (tester) async {
        final run = _reading(vin: _current, kind: kind);
        final s = LeafSession()
          ..batteryRecords.addAll([
            run,
            _reading(vin: _other, day: 2),
            _reading(vin: _current, day: 1),
          ])
          ..selectVehicle(_other);
        addTearDown(s.dispose);
        await _display(tester, const Text('Журнал'));
        final route = showRun(tester.element(find.text('Журнал')), s, run);
        await tester.pumpAndSettle();
        expect(find.text('Кузов $_current'), findsOneWidget);
        expect(find.text('Батарея ≈ 62 кВт ч'), findsOneWidget);
        expect(
          find.textContaining('Сравнение с сеансом 01.03.2026'),
          findsOneWidget,
        );
        _checkElectrical();
        _checkBattery();
        expect(tester.takeException(), isNull);
        await tester.pageBack();
        await tester.pumpAndSettle();
        await route;
      },
    );
  }
}
