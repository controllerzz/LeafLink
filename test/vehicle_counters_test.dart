import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/elm327.dart';
import 'package:leaf_link/vehicle_counters.dart';
import 'package:leaf_link/vehicle_statistics.dart';

class _Elm implements ElmClient {
  _Elm(this.pdus);
  final List<List<int>?> pdus;
  final sent = <String>[];
  @override
  Future<({List<int>? bytes, String status})> exchangeEcu(
    EcuCommand request, {
    required bool Function() stillActive,
  }) async {
    sent.add('${request.tx} ${request.rx} ${request.request}');
    return (bytes: pdus.removeAt(0), status: 'test');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

BatteryRun _scan([Map<String, num>? values]) =>
    BatteryRun(kind: RunKind.scan, start: DateTime(2020), values: values);

void main() {
  test(
    'VCM and SBW use distinct physical routes, SBW 2102 never overwrites cells',
    () async {
      final client = _Elm([
        [0x62, 0x12, 0x01, 0x12, 0x34],
        [0x61, 0x02, 0x01, 0x02, 0x03, ...List.filled(28, 99)],
      ]);
      final run = _scan()..pages['2102'] = '6102';
      await readVehicleCounters(client, run, () => true);
      expect(client.sent, ['797 79A 221201', '79D 7BD 2102']);
      expect(run.values, {'readyCount': 0x1234, 'ignitionCount': 0x010203});
      expect(run.pages, {'2102': '6102'});
      final saved = BatteryRun.fromJson(run.toJson());
      expect(saved.values, run.values);
    },
  );

  test('Wrong DID, all-ones sentinel, unsupported SBW and closed sessions are ignored', () async {
    for (final client in [
      _Elm([
        [0x62, 0x12, 0x02, 1, 2],
        [0x61, 2, 1, 2, 3],
      ]),
      _Elm([
        [0x62, 0x12, 0x01, 255, 255],
        [0x61, 2, ...List.filled(31, 255)],
      ]),
      _Elm([null, null]),
    ]) {
      final run = _scan();
      await readVehicleCounters(client, run, () => true);
      expect(run.values, isEmpty);
    }
    final client = _Elm([
      [0x62, 0x12, 0x01, 1, 2],
    ]);
    final run = _scan();
    await readVehicleCounters(client, run, () => client.sent.isEmpty);
    expect(client.sent, hasLength(1));
    expect(run.values, isEmpty);
  });

  test(
    'Trip starts use one complete histogram from the latest usable record',
    () {
      final newest = _scan({
        'driveStart0': 3,
        for (int i = 0; i < 8; i++) 'driveSoc$i': i,
      });
      final older = _scan({for (int i = 0; i < 8; i++) 'driveStart$i': 7});
      expect(tripStarts([newest, older]), 28);
      newest.values['driveSoc7'] = 65535;
      expect(tripStarts([newest, older]), 56);
      expect(tripStarts([newest]), isNull);
    },
  );

  testWidgets(
    'Car totals use only saved trips and charge counters for this VIN',
    (t) async {
      t.view.physicalSize = const Size(320, 680);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final run = BatteryRun(
        start: DateTime(2026),
        kind: RunKind.scan,
        vin: 'ZE1-000001',
        values: {'vcmAc': 45},
      );
      BatteryRun trip(String vin, int n) => BatteryRun(
        start: DateTime(2025, 1, n),
        kind: RunKind.trip,
        complete: true,
        vin: vin,
        values: {'vcmAc': 99, 'vcmDc': n, 'lbcKm': 2000 + n},
        observedSeconds: n * 3600.0,
      );
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: VehicleStatistics(
                run: run,
                records: [trip('ZE1-000002', 5), trip('ZE1-000001', 3)],
              ),
            ),
          ),
        ),
      );
      expect(find.text('2 003 км'), findsOneWidget);
      expect(find.text('2 005 км'), findsNothing);
      expect(find.text('45'), findsOneWidget);
      expect(find.text('99'), findsNothing);
      expect(find.text('3 ч 00 мин'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
