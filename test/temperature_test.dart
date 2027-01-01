import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/temperature.dart';
import 'package:leaf_link/temperature_sensors.dart';

Uint8List _pdu(List<(int, int)> pairs) {
  final b = ByteData(31)..setUint16(0, 0x6104);
  for (final (i, pair) in pairs.indexed) {
    b.setUint16(2 + 3 * i, pair.$1);
    b.setInt8(4 + 3 * i, pair.$2);
  }
  return b.buffer.asUint8List();
}

void main() {
  test(
    'ZE1 capture uses all four physical thermistors and their ADC codes',
    () {
      const reply =
          '610402340F02251002350F02330F0F00FFFFFFFFFFFFFFFFFFFFFFFFFFFFFF';
      final result = Temperature.decode([
        for (int i = 0; i < reply.length; i += 2)
          int.parse(reply.substring(i, i + 2), radix: 16),
      ]);
      expect(result, {
        't1': 15,
        'therm1': 564,
        't2': 16,
        'therm2': 549,
        't3': 15,
        'therm3': 565,
        't4': 15,
        'therm4': 563,
        'temp': 15.25,
        'tempMin': 15,
        'tempMax': 16,
        'tempDelta': 1,
      });
      expect(result.keys.toSet(), Temperature.keys);
    },
  );

  test('missing third slot never renumbers slot four, -1 °C is valid', () {
    for (final missing in [0, 0xffff]) {
      final result = Temperature.decode(
        _pdu([(510, -12), (400, -1), (missing, 70), (280, 25)]),
      );
      expect(result, {
        't1': -12,
        'therm1': 510,
        't2': -1,
        'therm2': 400,
        't4': 25,
        'therm4': 280,
        'temp': 4,
        'tempMin': -12,
        'tempMax': 25,
        'tempDelta': 37,
      });
    }
  });

  test('partial and missing temperatures never fill in a battery average', () {
    expect(
      Temperature.decode(_pdu([(600, -41), (500, 0), (400, 91), (300, 90)])),
      {'t2': 0, 'therm2': 500, 't4': 90, 'therm4': 300},
    );
    expect(Temperature.decode(_pdu([(540, -40)])), {'t1': -40, 'therm1': 540});
    expect(Temperature.decode(_pdu([])), isEmpty);
    expect(Temperature.decode(_pdu(List.filled(4, (0xffff, -1)))), isEmpty);
  });

  test('reject incomplete, overlong, malformed or unrelated PDUs', () {
    final valid = _pdu([(600, 11), (590, 12), (580, 13)]);
    for (final invalid in <List<int>>[
      [],
      valid.sublist(0, 30),
      [...valid, 0],
      [0x62, ...valid.skip(1)],
      [0x61, 0x05, ...valid.skip(2)],
      [...valid.take(30), 256],
      [...valid.take(4), -1, ...valid.skip(5)],
    ]) {
      expect(Temperature.decode(invalid), isEmpty);
    }
  });

  testWidgets('four sensor markers fit one 240 pt row with large text', (
    tester,
  ) async {
    Future<void> render(Map<String, num> values) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
            child: Align(
              child: SizedBox(
                width: 240,
                child: TemperatureSensors(values: values),
              ),
            ),
          ),
        ),
      ),
    );
    await render({'t1': -40, 't2': -1, 't4': 90, 'temp': 16.33});
    final xs = <double>[];
    final ys = <double>[];
    for (int i = 1; i <= 4; i++) {
      final label = find.text('Т$i');
      expect(label, findsOneWidget);
      xs.add(tester.getCenter(label).dx);
      ys.add(tester.getCenter(label).dy);
    }
    expect(xs, orderedEquals([...xs]..sort()));
    expect(
      ys.reduce((a, b) => a > b ? a : b) - ys.reduce((a, b) => a < b ? a : b),
      lessThan(3),
    );
    expect(find.text('-40°'), findsOneWidget);
    expect(find.text('-1°'), findsOneWidget);
    expect(find.text('—'), findsOneWidget);
    expect(find.text('90°'), findsOneWidget);
    expect(find.textContaining('16,33'), findsNothing);
    expect(find.bySemanticsLabel('Датчик 3, нет показания'), findsOneWidget);
    await render({'t1': 15, 't2': 16, 't3': 15, 't4': 15});
    expect(find.text('—'), findsNothing);
    expect(find.text('15°'), findsNWidgets(3));
    expect(find.bySemanticsLabel('Датчик 3, 15 °C'), findsOneWidget);
    await render({'temp': 12});
    expect(find.text('Т1'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
