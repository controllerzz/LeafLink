import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/electrical.dart';
import 'package:leaf_link/electrical_panel.dart';

void main() {
  test('VCM 12 V voltage and signed battery current for both directions', () {
    // OBDb Nissan-Leaf tests/test_cases/2020/commands/797.79A.221103
    // and 221183. The application receives the payload after the ISO-TP PCI.
    expect(
      Electrical.decode('221103', [0x62, 0x11, 3, 0xa3])['battery12Volts'],
      closeTo(13.04, 1e-10),
    );
    for (final (raw, amps) in [
      (0xff4b, -0.70703),
      (0xff5b, -0.64453),
      (0xff84, -0.48438),
      (0x064f, 6.30859375),
      (0x0000, 0.0),
    ]) {
      final result = Electrical.decode('221183', [
        0x62,
        0x11,
        0x83,
        raw >> 8,
        raw & 255,
      ]);
      expect(result['battery12Amps'], closeTo(amps, 0.000005));
    }
  });

  test(
    'ZE1 A/C and motor power use distinct scales and preserve real zeros',
    () {
      // OBDb 2020 vectors for 221261 and 221146.
      for (final (raw, watts) in [(0, 0), (0x0b, 550), (0x11, 850)]) {
        expect(Electrical.decode('221261', [0x62, 0x12, 0x61, raw]), {
          'acWatts': watts,
        });
      }
      for (final (raw, watts) in [
        (0, 0),
        (0x36, 2160),
        (0x70, 4480),
        (0x2aa, 27280),
      ]) {
        expect(
          Electrical.decode('221146', [0x62, 0x11, 0x46, raw >> 8, raw & 255]),
          {'motorWatts': watts},
        );
      }
    },
  );

  test(
    'optional 1247 is half-volts and rejects invalid or implausible values',
    () {
      // Synthetic example. This DID has no published 2020 fixture in OBDb.
      expect(Electrical.decode('221247', [0x62, 0x12, 0x47, 2, 0xd1]), {
        'vcmVolts': 360.5,
      });
      for (final raw in [0, 199, 901, 0x3ff, 0xffff]) {
        expect(
          Electrical.decode('221247', [0x62, 0x12, 0x47, raw >> 8, raw & 255]),
          isEmpty,
        );
      }
    },
  );

  test(
    'require matching DID, positive service, exact length and valid bytes',
    () {
      for (final (request, pdu) in [
        ('221103', [0x62, 0x11, 3, 0xa3]),
        ('221183', [0x62, 0x11, 0x83, 0xff, 0x4b]),
        ('221261', [0x62, 0x12, 0x61, 0x0b]),
        ('221146', [0x62, 0x11, 0x46, 0, 0x36]),
        ('221247', [0x62, 0x12, 0x47, 2, 0xd1]),
      ]) {
        for (final malformed in [
          <int>[],
          pdu.sublist(1),
          pdu.sublist(0, pdu.length - 1),
          [...pdu, 0, 0],
          [...pdu]..[0] = 0x7f,
          [...pdu]..[1] = 0,
          [...pdu]..[2] = 0,
          [...pdu]..last = -1,
          [...pdu]..last = 256,
          [...pdu.take(3), ...List.filled(pdu.length - 3, 255)],
        ]) {
          expect(
            Electrical.decode(request, malformed),
            isEmpty,
            reason: '$request $malformed',
          );
        }
      }
      expect(Electrical.decode('221151', [0x62, 0x11, 0x51, 3]), isEmpty);
      expect(Electrical.decode('221103', [0x62, 0x11, 3, 0]), isEmpty);
      expect(Electrical.decode('221146', [0x62, 0x11, 0x46, 0x80, 0]), isEmpty);
    },
  );

  test(
    'estimates prioritise VCM volts and fall back only to fresh HV data',
    () {
      final batch = <String, num>{
        'vcmVolts': 360,
        'volts': 400,
        'amps': -12,
        'acWatts': 450,
        'motorWatts': 2160,
        'battery12Volts': 13.04,
        'auxVolts': 13.1,
      };
      expect(Electrical.calculate(batch), {
        'acAmpsEstimate': 1.25,
        'inverterAmpsEstimate': 6,
      });
      expect(batch.containsKey('acAmpsEstimate'), isFalse);
      batch.remove('vcmVolts');
      expect(Electrical.calculate(batch), {
        'acAmpsEstimate': 1.125,
        'inverterAmpsEstimate': 5.4,
      });
      batch.remove('volts');
      expect(Electrical.calculate(batch), isEmpty);
      for (final value in [0, 12, 99, 451, double.nan, double.infinity]) {
        expect(Electrical.calculate({...batch, 'volts': value}), isEmpty);
      }
    },
  );

  test(
    'never infer drive current during charge, regen or unknown direction',
    () {
      for (final amps in <num?>[null, 0, 12, -601, double.nan]) {
        expect(
          Electrical.calculate({
            'volts': 360,
            'amps': ?amps,
            'motorWatts': 2160,
            'acWatts': 0,
          }),
          {'acAmpsEstimate': 0},
        );
      }
      expect(Electrical.calculate({'volts': 360, 'amps': -12}), isEmpty);
      for (final invalid in [-1, 999999, double.nan, double.infinity]) {
        expect(
          Electrical.calculate({
            'volts': 360,
            'amps': -12,
            'acWatts': invalid,
            'motorWatts': invalid,
          }),
          isEmpty,
        );
      }
      expect(Electrical.keys, {
        'battery12Volts',
        'battery12Amps',
        'acWatts',
        'motorWatts',
        'vcmVolts',
        'acAmpsEstimate',
        'inverterAmpsEstimate',
      });
    },
  );

  Future<void> panel(WidgetTester tester, Map<String, num> values) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(18),
            child: ElectricalPanel(values: values),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'electrical panel shows sources, estimated currents and powers on narrow screens',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final measurements = <String, num>{
        'battery12Volts': 13.04,
        'battery12Amps': -0.70703,
        'auxVolts': 13.1,
        'amps': -12.5,
        'volts': 360,
        'motorWatts': 2160,
        'acWatts': 450,
      };
      await panel(tester, {
        ...measurements,
        ...Electrical.calculate(measurements),
      });
      for (final text in [
        'АКБ 12 В по VCM',
        '13,04 В',
        '-0,71 А',
        'Ток батареи по LBC',
        '-12,50 А',
        'Инвертор, оценка по тяге',
        '≈ 1,25 А',
        '≈ 6,00 А',
      ]) {
        expect(find.text(text), findsOneWidget);
      }
      expect(find.textContaining('450 Вт'), findsOneWidget);
      expect(find.textContaining('2160 Вт'), findsOneWidget);
      expect(find.text('13,10 В'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'missing readings stay absent and fallback 12 V is labelled LBC',
    (tester) async {
      await panel(tester, {'auxVolts': 13.1, 'acWatts': 450});
      expect(find.text('Питание 12 В по LBC'), findsOneWidget);
      expect(find.text('13,10 В'), findsOneWidget);
      expect(find.text('—'), findsNWidgets(4));
      expect(find.textContaining('0,00 А'), findsNothing);
      expect(find.textContaining('450 Вт'), findsOneWidget);
    },
  );
}
