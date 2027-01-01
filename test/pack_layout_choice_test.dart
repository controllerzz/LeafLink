import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/session.dart';

String _health(int nominal) {
  final b = ByteData(331)
    ..setUint16(0, 0x6161)
    ..setUint16(4, 10000)
    ..setUint32(14, nominal == 40 ? 1154000 : 1764000);
  return b.buffer
      .asUint8List()
      .map((n) => n.toRadixString(16).padLeft(2, '0'))
      .join();
}

BatteryRun _scan(String? vin, {int? observed}) => BatteryRun(
  kind: RunKind.scan,
  start: DateTime(2026, 12, 31),
  vin: vin,
  pages: {if (observed != null) '2161': _health(observed)},
  values: {
    'packAh': 157.0842,
    'ah': 157.0842,
    't1': 15,
    't2': 16,
    't3': 15,
    't4': 15,
  },
);

void main() {
  const car = 'ZE1-123456', other = 'ZE1-654321';
  late Directory directory;
  setUp(
    () async =>
        directory = await Directory.systemTemp.createTemp('pack-layout-'),
  );
  tearDown(() => directory.delete(recursive: true));
  LeafSession session() {
    final s = LeafSession(log: LocalLog(directory));
    addTearDown(s.dispose);
    return s;
  }

  test(
    'Auto uses only 2161 and manual layout never changes the nominal estimate',
    () async {
      final s = session();
      final run = _scan(car);
      s.batteryRecords.add(_scan(car, observed: 62));
      expect(s.packLayoutKwh(run), isNull);
      expect(s.manualLayoutKwh(run), isNull);
      final pending = s.setPackLayout(run, 40);
      expect(s.manualLayoutKwh(run), 40);
      expect(s.packLayoutKwh(run), 40);
      expect(run.estimatedKwh, isNull);
      await pending;
      run.pages['2161'] = _health(62);
      expect(s.packLayoutKwh(run), 40);
      expect(run.estimatedKwh, 62);
      await s.setPackLayout(run, null);
      expect(s.manualLayoutKwh(run), isNull);
      expect(s.packLayoutKwh(run), 62);
      run.pages.remove('2161');
      expect(s.packLayoutKwh(run), isNull);
    },
  );

  test(
    'a choice survives reconnection and restart only for that VIN',
    () async {
      final s = session();
      final a = _scan(car), b = _scan(other);
      await s.setPackLayout(a, 62);
      expect(s.packLayoutKwh(_scan(car)), 62);
      expect(s.packLayoutKwh(b), isNull);
      await s.setPackLayout(b, 40);
      final next = session();
      await next.restore();
      expect(next.manualLayoutKwh(_scan(car)), 62);
      expect(next.manualLayoutKwh(_scan(other)), 40);
      expect(next.packLayoutKwh(_scan(null)), isNull);
      await next.setPackLayout(_scan(car), null);
      final last = session();
      await last.restore();
      expect(last.manualLayoutKwh(_scan(car)), isNull);
      expect(last.manualLayoutKwh(_scan(other)), 40);
      expect(last.packLayoutKwh(_scan(car, observed: 40)), 40);
    },
  );

  test('unidentified sessions cannot borrow each other’s layout', () async {
    final s = session();
    final first = _scan(null), second = _scan('invalid');
    await s.setPackLayout(first, 62);
    expect(s.packLayoutKwh(first), 62);
    expect(s.packLayoutKwh(second), isNull);
    expect(directory.listSync(), isEmpty);
    await s.setPackLayout(first, null);
    expect(s.packLayoutKwh(first), isNull);
    await expectLater(s.setPackLayout(first, 75), throwsArgumentError);
  });

  test('a broken layout sidecar does not lose adapter settings', () async {
    final s = session();
    await s.log!.remember('192.168.0.10', 35000, wifi: true);
    await File('${directory.path}/pack-layouts.json').writeAsString('{');
    await s.restore();
    expect(s.wifiChosen, isTrue);
    expect(s.storageWarning, isNotNull);
    expect(s.packLayoutKwh(_scan(car, observed: 62)), 62);
  });
}
