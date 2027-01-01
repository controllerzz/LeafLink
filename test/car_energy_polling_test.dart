import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/session.dart';

String _frames(ByteData page) {
  final bytes = page.buffer.asUint8List();
  String frame(List<int> data) =>
      '7BB${data.map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase().padRight(16, '0')}';
  return [
    frame([0x10, bytes.length, ...bytes.take(6)]),
    for (int i = 6, n = 1; i < bytes.length; i += 7, n++)
      frame([0x20 | (n & 15), ...bytes.skip(i).take(7)]),
  ].join('\r');
}

void main() {
  const channel = MethodChannel('leaflink/ble');
  final pack = _frames(
    ByteData(53)
      ..setUint16(0, 0x6101)
      ..setInt32(8, -20000)
      ..setUint16(20, 38320)
      ..setUint32(32, 800000),
  );
  final groups = ByteData(198)..setUint16(0, 0x6102);
  for (int i = 0; i < 96; i++) {
    groups.setUint16(2 + 2 * i, 3950 + i);
  }
  final cells = _frames(groups);

  for (final kind in [RunKind.scan, RunKind.trip]) {
    testWidgets(
      'Car energy refreshes 12 V and power alongside isolation in ${kind.name}',
      (tester) async {
        final s = LeafSession()
          ..showVehicleLayer(VehicleLayer.energy)
          ..selectIsolationSource(IsolationSource.vcm);
        final messenger = tester.binding.defaultBinaryMessenger;
        addTearDown(() {
          s.dispose();
          messenger.setMockMethodCallHandler(channel, null);
        });
        var initial = true;
        String? header;
        final commands = <String>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'connect') return 'Viecar';
          if (call.method == 'close') return null;
          if (call.method != 'write') fail('Unexpected BLE operation');
          final cmd = String.fromCharCodes(call.arguments as Uint8List).trim();
          commands.add(cmd);
          if (cmd.startsWith('ATSH')) header = cmd;
          final reply = switch (cmd) {
            'ATI' => 'ELM327 v1.5',
            'ATRV' => '13V',
            '2101' => pack,
            '2102' when header == 'ATSH79B' => cells,
            '221102' => '79A0462110228',
            '22114E' => '79A0462114E00',
            '221103' => initial ? '79A04621103A0' : '79A04621103A3',
            '221183' => initial ? '79A056211830000' : '79A05621183FF80',
            '22124F' => '79A0562124F038C',
            '221247' => '79A056212470300',
            '221261' => '79A046212610C',
            '221146' => '79A056211460064',
            _ => cmd.startsWith('AT') ? 'OK' : 'NO DATA',
          };
          final data = Uint8List.fromList('$reply\r>'.codeUnits);
          await messenger.handlePlatformMessage(
            channel.name,
            channel.codec.encodeMethodCall(MethodCall('bytes', data)),
            null,
          );
          return null;
        });

        unawaited(
          s.connect(
            '192.168.0.10',
            35000,
            via: (id: 'test', name: 'Viecar', rssi: -40),
            continuous: true,
            mode: kind,
          ),
        );
        for (int i = 0; i < 80 && !s.canToggleTrip; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(
          s.canToggleTrip,
          isTrue,
          reason: '${s.phase} ${s.message} ${s.adapterReport} $commands',
        );
        final readings = s.reading!.values;
        expect(readings['battery12Volts'], closeTo(12.8, .001));
        expect(readings['battery12Amps'], 0);
        commands.clear();
        initial = false;
        for (int tick = 0; tick < 4; tick++) {
          await tester.pump(
            Duration(milliseconds: kind == RunKind.scan ? 650 : 450),
          );
        }
        for (final cmd in ['22114E', '221146', '221247', '221261']) {
          expect(commands.where((q) => q == cmd), hasLength(2), reason: cmd);
        }
        final pairStarts = [
          for (var i = 0; i < commands.length; i++)
            if (commands[i] == '221103') i,
        ];
        expect(pairStarts, hasLength(4));
        for (final index in pairStarts) {
          expect(commands[index + 1], '221183');
        }
        expect(commands.where((q) => q == '221183'), hasLength(4));
        expect(s.adapterReport, contains('Интервалы 221103 (3)'));
        expect(s.adapterReport, contains('Интервалы 221183 (3)'));
        expect(commands.where((q) => q == '22124F'), hasLength(4));
        expect(commands.where((q) => q == '2101'), hasLength(4));
        expect(commands, contains('2102'));
        expect(readings['battery12Volts'], closeTo(13.04, .001));
        expect(readings['battery12Amps'], -.5);
        expect(readings['vcmVolts'], 384);
        expect(readings['motorWatts'], 4000);
        expect(readings['acWatts'], 600);
        expect(readings['delta'], 95);
        if (kind == RunKind.trip) {
          s.showVehicleLayer(null);
          commands.clear();
          await tester.pump(const Duration(milliseconds: 450));
          expect(
            commands.where((q) => !q.startsWith('AT')),
            containsAllInOrder([
              '2101',
              '22124F',
              '221102',
              '221103',
              '221183',
            ]),
          );
          expect(commands, isNot(contains('2102')));
          commands.clear();
          await tester.pump(const Duration(milliseconds: 450));
          expect(
            commands,
            containsAllInOrder(['2101', '22124F', '221102', '2102']),
          );
          expect(commands.where((q) => q == 'ATSH797'), hasLength(1));
          expect(commands, isNot(contains('221103')));
        }
        await s.stop();
      },
    );
  }
}
