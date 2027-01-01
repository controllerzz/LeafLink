import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/elm327.dart';
import 'package:leaf_link/ze1.dart';

const vcm = IsolationSource.vcm;
const lbc = IsolationSource.lbc;

final _start = DateTime.utc(2025, 2, 1);

String _hex(List<int> data) =>
    data.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

List<int> _vcm(int raw) => [0x62, 0x12, 0x4f, raw >> 8, raw & 0xff];

String _lbc(int raw, {bool alternate = false}) {
  final b = ByteData(alternate ? 79 : 53)
    ..setUint16(0, alternate ? 0x6105 : 0x6101)
    ..setInt32(8, -30000)
    ..setUint16(20, 38000)
    ..setUint16(alternate ? 26 : 24, raw);
  return _hex(b.buffer.asUint8List());
}

BatteryRun _restore(
  IsolationSource source,
  Map<String, String> pages, {
  bool unavailable = false,
}) {
  final run = BatteryRun(
    start: _start,
    kind: RunKind.scan,
    pages: pages,
    isolationSource: source,
    values: {'isolation': 903, 'resistance': 5000},
  )..isolationUnavailable = unavailable;
  return BatteryRun.fromJson(jsonDecode(jsonEncode(run.toJson())));
}

void _noCurrent(BatteryRun run) {
  expect(run.hasIsolationSource, isTrue);
  expect(run.values, isNot(contains('resistance')));
  expect(run.values, isNot(contains('isolation')));
  expect(run.isolationMohm, isNull);
  expect(run.isolationVpp, isNull);
}

void main() {
  test('VCM 22124F reproduces the reference and the full 10-bit range', () {
    expect(LeafQuery.vcmIsolation.request, '22124F');
    final reference = Ze1.decode(LeafQuery.vcmIsolation, [
      0x62,
      0x12,
      0x4f,
      3,
      0x85,
    ]);
    expect(reference['isolation'], 901);
    expect(reference['resistance']! / 1000, closeTo(4.981432, 0.000001));
    for (var raw = 0; raw < 0x3ff; raw++) {
      final result = Ze1.decode(LeafQuery.vcmIsolation, _vcm(raw));
      expect(result, {
        'isolation': raw,
        'resistance': Ze1.isolationMegaohms(raw)! * 1000,
      });
    }
  });

  test('VCM rejects padded, partial, unrelated and invalid responses', () {
    for (final pdu in <List<int>>[
      [],
      [0x62, 0x12, 0x4f, 3],
      [..._vcm(901), 0],
      [0x7f, 0x22, 0x31],
      [0x61, 0x12, 0x4f, 3, 0x85],
      [0x62, 0x11, 0x4f, 3, 0x85],
      [0x62, 0x12, 0x47, 3, 0x85],
      _vcm(0x03ff),
      _vcm(0x0400),
      _vcm(0xffff),
      [0x62, 0x12, 0x4f, -1, 0x85],
      [0x62, 0x12, 0x4f, 0, 256],
    ]) {
      expect(Ze1.decode(LeafQuery.vcmIsolation, pdu), isEmpty, reason: '$pdu');
    }
  });

  test(
    'the selected ECU wins, preserving power and start pages separately',
    () {
      final pages = {
        '2101': _lbc(907),
        '2105': _lbc(0, alternate: true),
        'start_22124F': _hex(_vcm(100)),
        '22124F': _hex(_vcm(901)),
      };
      for (final source in IsolationSource.values) {
        final run = _restore(source, pages);
        expect(run.isolationSource, source);
        expect(source.label, source == vcm ? 'VCM' : 'LBC');
        expect(run.values['volts'], 380);
        expect(run.values['amps'], -30);
        final raw = source == vcm ? 901 : 907;
        expect(run.values['isolation'], raw);
        expect(run.isolationMohm, Ze1.isolationMegaohms(raw));
        expect(run.isolationVpp, Ze1.isolationVolts(raw));
        final report = jsonDecode(run.diagnostics());
        expect(report['version'], '0.8.23');
        expect(report['session']['isolationSource'], source.name);
        expect(report['session']['pages'], pages);
        expect(
          BatteryRun.fromJson(report['session']).isolationMohm,
          run.isolationMohm,
        );
      }
      final only = _restore(vcm, {'22124F': _hex(_vcm(0))});
      expect(only.isolationMohm, .01);
      expect(only.isolationVpp, 0);
      expect(only.values['volts'], isNull);
    },
  );

  test('missing or invalid VCM never borrows LBC or an initial sample', () {
    for (final bad in [
      null,
      '',
      'ZZ',
      '62124F03',
      '6212470385',
      _hex(_vcm(1023)),
    ]) {
      final run = _restore(vcm, {
        '2101': _lbc(907),
        '2105': _lbc(908, alternate: true),
        'start_22124F': _hex(_vcm(901)),
        '22124F': ?bad,
      });
      _noCurrent(run);
      expect(run.values['volts'], 380);
      expect(run.pages['start_22124F'], _hex(_vcm(901)));
    }
    _noCurrent(_restore(vcm, {}));
    _noCurrent(_restore(vcm, {'start_22124F': _hex(_vcm(901))}));
  });

  test(
    'missing or invalid LBC never borrows VCM or overrides 2101 sentinel',
    () {
      for (final bad in [null, 'ZZ', '6101', _lbc(0x3ff)]) {
        _noCurrent(
          _restore(lbc, {
            '2101': ?bad,
            if (bad == _lbc(0x3ff)) '2105': _lbc(906, alternate: true),
            '22124F': _hex(_vcm(901)),
          }),
        );
      }
      expect(
        _restore(lbc, {
          '2105': _lbc(906, alternate: true),
          '22124F': _hex(_vcm(901)),
        }).values['isolation'],
        906,
      );
    },
  );

  test(
    'missing replies suppress cached pages for either source after reload',
    () {
      final pages = {'2101': _lbc(907), '22124F': _hex(_vcm(901))};
      for (final source in IsolationSource.values) {
        final run = _restore(source, pages, unavailable: true);
        _noCurrent(run);
        expect(run.isolationUnavailable, isTrue);
        expect(run.pages, pages);
        expect(run.values['volts'], 380);
      }
    },
  );

  test(
    'older logs default to LBC and unknown sources cannot claim a value',
    () {
      final run = BatteryRun(
        start: _start,
        kind: RunKind.scan,
        pages: {'2101': _lbc(907), '22124F': _hex(_vcm(901))},
      );
      expect(run.isolationSource, lbc);
      final old = run.toJson()..remove('isolationSource');
      expect(BatteryRun.fromJson(old).values['isolation'], 907);
      _noCurrent(BatteryRun.fromJson({...old, 'isolationSource': 'other'}));
      run.isolationSource = vcm;
      expect(BatteryRun.fromJson(run.toJson()).values['isolation'], 901);
    },
  );

  test(
    'a combined trip sample keeps one VCM value and one load per timestamp',
    () {
      final run = BatteryRun(
        kind: RunKind.trip,
        start: _start,
        isolationSource: vcm,
        pages: {'2101': _lbc(907), 'start_22124F': _hex(_vcm(901))},
      );
      for (final (second, raw) in [901, 0x03ff, 500].indexed) {
        run.pages['22124F'] = _hex(_vcm(raw));
        run.add(_start.add(Duration(seconds: second)), {
          'volts': 380,
          'amps': -30,
          ...Ze1.decode(LeafQuery.vcmIsolation, _vcm(raw)),
        }, packSample: true);
      }
      final restored = BatteryRun.fromJson(
        jsonDecode(jsonEncode(run.toJson())),
      );
      expect(restored.isolationTrace, run.isolationTrace);
      expect(restored.isolationTrace.map((p) => p.kw), [11.4, 11.4, 11.4]);
      expect(restored.isolationTrace.map((p) => p.mohm), [
        Ze1.isolationMegaohms(901),
        null,
        Ze1.isolationMegaohms(500),
      ]);
      expect(restored.maxIsolation, restored.isolationTrace.first);
      expect(restored.minIsolation, restored.isolationTrace.last);
      expect(restored.values['isolation'], 500);
    },
  );
}
