import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/vehicle.dart';

const _vin = '1N4BZ1CP8LC300123';
const _frame = 'ZE1-123456';
const _temperaturePage =
    '610402340F02251002350F02330F0F00FFFFFFFFFFFFFFFFFFFFFFFFFFFFFF';

String _hex(List<int> bytes) =>
    bytes.map((n) => n.toRadixString(16).padLeft(2, '0')).join();

String _health(double nominal, {int soh = 8310}) {
  final b = ByteData(331)
    ..setUint16(0, 0x6161)
    ..setUint16(4, soh)
    ..setUint32(14, (nominal * soh).round());
  return _hex(b.buffer.asUint8List());
}

BatteryRun _scan([String? vin]) => BatteryRun(
  start: DateTime.utc(2025, 5, 12, 14),
  kind: RunKind.scan,
  vin: vin,
  values: {'soc': 72},
);

void main() {
  test('VCM 2181 accepts complete VIN and padded domestic chassis numbers', () {
    for (final id in [_vin, _frame, 'AZE0-654321', 'ZE0-000001']) {
      expect(VehicleId.decode([0x61, 0x81, ...id.codeUnits]), id);
      expect(
        VehicleId.decode([
          0x61,
          0x81,
          0xff,
          0x20,
          ...id.toLowerCase().codeUnits,
          0,
          0x1b,
        ]),
        id,
      );
      expect(VehicleId.normalize(' \x00\x1b${id.toLowerCase()}\xff '), id);
    }
  });

  test(
    'bad replies, placeholders and invalid filename components fail closed',
    () {
      for (final invalid in <Object?>[
        null,
        123,
        [],
        '',
        '      ',
        'ZE1-000000',
        'ZE1-12345',
        'ZE1-1234567',
        'ZE2-123456',
        'ZE1-12\x003456',
        'ZE1-12 3456',
        'ZE1-12345６',
        'ZE1-123456\n',
        '../$_frame',
        '..',
        'runs/$_vin',
        'A' * 17,
        '0' * 17,
        _vin.substring(1),
        '${_vin}A',
        for (final bad in ['I', 'Q', 'O', '-', '\x1b', '\x00', '\xff', '/'])
          _vin.replaceRange(2, 3, bad),
      ]) {
        expect(VehicleId.normalize(invalid), isNull, reason: '$invalid');
        if (invalid is String) {
          expect(VehicleId.decode([0x61, 0x81, ...invalid.codeUnits]), isNull);
        }
      }
      for (final bytes in <List<int>>[
        [],
        [0x61],
        [0x61, 0x81],
        [0x61, 0x82, ..._vin.codeUnits],
        [0x7f, 0x81, ..._vin.codeUnits],
        [0x61, 0x81, ..._vin.codeUnits, -1],
        [0x61, 0x81, 256, ..._vin.codeUnits],
      ]) {
        expect(VehicleId.decode(bytes), isNull);
      }
    },
  );

  test(
    'local logs retain a normalized ID, reports omit identity and raw replies',
    () {
      final raw = _hex([0x61, 0x81, ..._vin.codeUnits]);
      final run = _scan(' ${_vin.toLowerCase()} ')
        ..pages.addAll({
          '2181': raw,
          'start_2181': raw,
          '2101': raw,
          '2104': _temperaturePage,
        });
      expect(run.vin, _vin);
      expect(BatteryRun.fromJson(run.toJson()).vin, _vin);
      expect(
        BatteryRun.fromJson({
          ...run.toJson(),
          'vin': [123],
        }).vin,
        isNull,
      );
      final text = run.diagnostics();
      final report = jsonDecode(text);
      expect(report['version'], '0.8.24');
      expect(report.containsKey('profile'), isFalse);
      expect(report['session'].containsKey('vin'), isFalse);
      expect(report['session']['pages'], {'2104': _temperaturePage});
      expect(text, isNot(contains(raw)));
      expect(text, isNot(contains(_vin)));
      expect(run.pages['2181'], raw);
      expect(run.toJson()['vin'], _vin);
    },
  );

  test(
    'pack estimate uses only a valid complete 2161 and both 3% boundaries',
    () {
      final run = _scan()..values.addAll({'ah': 115.4, 'soh': 100});
      expect(run.estimatedKwh, isNull);
      for (final (reference, expected) in [(115.4, 40), (176.4, 62)]) {
        run.pages['2161'] = _health(reference);
        expect(run.estimatedKwh, expected);
        expect(BatteryRun.fromJson(run.toJson()).estimatedKwh, expected);
        for (final factor in [.97, 1.03]) {
          run.pages['2161'] = _health(reference * factor, soh: 10000);
          expect(run.estimatedKwh, expected);
        }
        for (final factor in [.9699, 1.0301]) {
          run.pages['2161'] = _health(reference * factor, soh: 10000);
          expect(run.estimatedKwh, isNull);
        }
      }
      final full = _health(115.4);
      for (final raw in [
        '',
        full.substring(0, 660),
        '${full}00',
        full.replaceRange(0, 4, '6162'),
        full.replaceRange(20, 21, 'g'),
        full.replaceRange(8, 12, '0000'),
        _health(176.4, soh: 10001),
        _health(0),
        _health(135),
      ]) {
        run.pages['2161'] = raw;
        expect(run.estimatedKwh, isNull);
      }
    },
  );

  test(
    '2104 replaces three-probe snapshots in place, keeping historical metrics',
    () {
      final old = _scan()
        ..values.addAll({
          'temp': 19,
          't1': 18,
          't2': 19,
          't3': 20,
          'therm3': 563,
          'tripMinTemp': 12,
          'startTemp': 14,
        });
      expect(BatteryRun.fromJson(old.toJson()).values, old.values);
      old.pages['2104'] = _temperaturePage;
      final restored = BatteryRun.fromJson(old.toJson());
      expect(restored.values, {
        'soc': 72,
        'temp': 15.25,
        'tempMin': 15,
        'tempMax': 16,
        'tempDelta': 1,
        't1': 15,
        't2': 16,
        't3': 15,
        't4': 15,
        'therm1': 564,
        'therm2': 549,
        'therm3': 565,
        'therm4': 563,
        'tripMinTemp': 12,
        'startTemp': 14,
      });
      old.pages['2104'] = _temperaturePage.replaceRange(16, 20, 'ffff');
      final three = BatteryRun.fromJson(old.toJson()).values;
      expect(three['t3'], isNull);
      expect(three['therm3'], isNull);
      expect(three['t4'], 15);
    },
  );

  test('missing current isolation survives restore without losing the previous PDU', () {
    final page = ByteData(53)
      ..setUint16(0, 0x6101)
      ..setUint16(20, 36500)
      ..setUint16(24, 901);
    final run = _scan();
    expect(run.toJson().containsKey('isolationUnavailable'), isFalse);
    run.isolationUnavailable = true;
    run.clearIsolation();
    expect(run.hasIsolationSource, isTrue);
    run.pages['2101'] = _hex(page.buffer.asUint8List());
    final restored = BatteryRun.fromJson(run.toJson());
    expect(restored.isolationUnavailable, isTrue);
    expect(restored.values['isolation'], isNull);
    expect(restored.isolationMohm, isNull);
    expect(restored.values['volts'], 365);
    expect(restored.pages, run.pages);
    run.isolationUnavailable = false;
    expect(BatteryRun.fromJson(run.toJson()).isolationMohm, isNotNull);
  });

  group('RunStore', () {
    late Directory parent;
    late RunStore store;
    setUp(() async {
      parent = await Directory.systemTemp.createTemp('vehicle_runs_');
      store = RunStore(parent);
    });
    tearDown(() => parent.delete(recursive: true));

    test(
      'same timestamp stays separate across VIN, chassis and unknown',
      () async {
        for (final id in [_vin, _frame, '../bad']) {
          final run = _scan(id);
          await store.save(run);
          final folder = id == '../bad' ? 'unknown' : id;
          expect(
            await File('${parent.path}/runs/$folder/${run.key}.json').exists(),
            isTrue,
          );
        }
        expect(await Directory('${parent.path}/ze1-62').exists(), isFalse);
        expect(
          (await store.load()).map((r) => r.vin),
          unorderedEquals([_vin, _frame, null]),
        );
        await store.delete(_scan(_vin));
        expect(
          (await store.load()).map((r) => r.vin),
          unorderedEquals([_frame, null]),
        );
      },
    );

    test(
      'legacy records read and delete in place, new snapshots win',
      () async {
        final old = _scan()..pages['2104'] = _temperaturePage;
        final file = File('${parent.path}/ze1-62/${old.key}.json');
        await file.parent.create();
        Future<void> legacy() => file.writeAsString(jsonEncode(old.toJson()));
        await legacy();
        final restored = (await store.load()).single;
        expect(restored.vin, isNull);
        expect(restored.values['therm4'], 563);
        await store.delete(restored);
        expect(await file.exists(), isFalse);
        await legacy();
        restored.values['soc'] = 81;
        await store.save(restored);
        expect((await store.load()).single.values['soc'], 81);
        await store.save(_scan(_frame));
        await store.delete(restored);
        expect(await file.exists(), isFalse);
        expect((await store.load()).single.vin, _frame);
      },
    );

    test('ignores mismatched IDs and refuses linked vehicle folders', () async {
      final other = Directory('${parent.path}/other');
      await other.create();
      final run = _scan(_vin);
      final target = File('${other.path}/${run.key}.json');
      await target.writeAsString(jsonEncode(run.toJson()));
      await store.directory.create();
      await Link('${store.directory.path}/$_vin').create(other.path);
      final misplaced = File('${store.directory.path}/$_frame/${run.key}.json');
      await misplaced.parent.create();
      await target.copy(misplaced.path);
      expect(await store.load(), isEmpty);
      await expectLater(store.save(run), throwsA(isA<FileSystemException>()));
      await store.delete(run);
      expect(await target.exists(), isTrue);
    });
  });
}
