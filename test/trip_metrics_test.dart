import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';

final start = DateTime.utc(2026, 1, 1);
DateTime at(num seconds) =>
    start.add(Duration(microseconds: (seconds * 1e6).round()));
Map<String, num> pack(num volts, num amps) => {'volts': volts, 'amps': amps};
BatteryRun trip() => BatteryRun(kind: RunKind.trip, start: start);

void main() {
  test('trip extrema use actual sensor pairs, instantaneous powers and signed current', () {
    final run = trip()
      ..add(at(0), pack(360, 0))
      ..add(at(1), {'tempMin': 9, 'tempMax': 12, 'temp': 10})
      ..add(at(2.5), pack(330, -100))
      ..add(at(3), {'tempMin': 16, 'tempMax': 20, 'temp': 18})
      ..add(at(4), pack(340, -80))
      ..add(at(5), pack(370, 50));
    final v = run.values;
    expect(v['tripMinVolts'], 330);
    expect(v['tripMaxVolts'], 370);
    expect(v['tripMinTemp'], 9);
    expect(v['tripMaxTemp'], 20);
    expect(v['tripMaxTempDelta'], 4);
    expect(v['peakDrawKw'], 33);
    expect(v['peakRegenKw'], 18.5);
    expect(v['maxSagVolts'], 30);
    expect(v['sagLowVolts'], 330);
    expect(v['sagBaseVolts'], 360);
    expect(v['sagPeakAt'], 2.5);
    expect(v['sagPeakAmps'], -100);
    expect(v['sagVolts'], isNull);
    expect(run.powerTrace.map((p) => p.value), [0, 33, 27.2, -18.5]);
    expect(run.voltageTrace.map((p) => p.value), [360, 330, 340, 370]);
  });

  test('latest near-idle sample applies through exactly 30 seconds', () {
    final run = trip()
      ..add(at(0), pack(400, 0))
      ..add(at(1), pack(390, 5))
      ..add(at(2), pack(380, -5))
      ..add(at(32), pack(365, -5.01));
    expect(run.values['sagVolts'], 15);
    expect(run.values['sagBaseVolts'], 380);
    run.add(at(32.000001), pack(340, -55));
    expect(run.values['sagVolts'], isNull);
    expect(run.values['maxSagVolts'], 15);
    expect(run.values['sagPeakAt'], 32);
  });

  test(
    'sag requires a measured fall, discharge and an uninterrupted baseline',
    () {
      final run = trip()
        ..add(at(0), pack(380, -30))
        ..add(at(1), pack(350, -45))
        ..add(at(2), pack(370, 1))
        ..add(at(3), pack(375, -12))
        ..add(at(4), pack(355, 14))
        ..add(at(5), pack(350, -50))
        ..add(at(6), pack(372, 0))
        ..gap()
        ..add(at(7), pack(325, -50));
      expect(run.values['maxSagVolts'], isNull);
      expect(run.values['sagVolts'], isNull);
      run.add(at(8), pack(369, 0));
      run.add(at(9), pack(340, -70));
      expect(run.values['sagVolts'], 29);
      run.add(at(10), {'tempMin': 18, 'tempMax': 19});
      expect(run.values['sagVolts'], 29);
      run.add(at(11), pack(360, -10));
      expect(run.values['sagVolts'], 9);
      expect(run.values['maxSagVolts'], 29);
      run.gap();
      expect(run.values['sagVolts'], isNull);
      expect(run.values['sagPeakAmps'], -70);
      run.add(at(12), pack(375, 0));
      run.add(at(13), pack(320, -120));
      expect(run.values['maxSagVolts'], 55);
      expect(run.values['sagBaseVolts'], 375);
      expect(run.values['sagPeakAt'], 13);
    },
  );

  test(
    'incomplete samples never reuse old current, voltage, or temperature',
    () {
      final run = trip()
        ..add(at(0), pack(360, 0))
        ..add(at(2), {'volts': 325, 'tempMin': 0})
        ..add(at(3), {'amps': -99, 'tempMax': 10})
        ..add(at(4), pack(340, -10));
      expect(run.values['tripMaxTempDelta'], isNull);
      expect(run.values['tripMinTemp'], 0);
      expect(run.values['tripMinVolts'], 325);
      expect(run.values['maxSagVolts'], isNull);
      expect(run.powerTrace.map((e) => e.value), [0, 3.4]);
      expect(run.values['peakDrawKw'], 3.4);
      expect(run.observedSeconds, 0);
    },
  );

  test(
    'JSON retains subsecond peaks and old trips without series remain valid',
    () {
      final run = trip()
        ..add(at(0), pack(360, 1))
        ..add(at(0.25), pack(335, -150))
        ..add(at(0.5), pack(363, 100))
        ..add(at(0.75), pack(360, 1))
        ..finish(byUser: true, at: at(1));
      final report = jsonDecode(run.diagnostics());
      expect(report['version'], '0.8.24');
      final restored = BatteryRun.fromJson(report['session']);
      expect(restored.voltageTrace, run.voltageTrace);
      expect(restored.powerTrace, run.powerTrace);
      expect(restored.powerTrace[1], (time: at(0.25), value: 50.25));
      expect(restored.powerTrace[2], (time: at(0.5), value: -36.3));
      expect(restored.values['sagPeakAt'], 0.25);
      expect(restored.values, run.values);
      final old = BatteryRun.fromJson(
        run.toJson()
          ..remove('voltageSeries')
          ..remove('powerSeries'),
      );
      expect(old.voltageTrace, isEmpty);
      expect(old.powerTrace, isEmpty);
    },
  );

  test('other session types do not collect trip data', () {
    for (final kind in RunKind.values.where((k) => k != RunKind.trip)) {
      final run = BatteryRun(start: start, kind: kind)
        ..add(at(0), pack(360, 2))
        ..add(at(2), {...pack(350, -10), 'tempMin': 2, 'tempMax': 8});
      expect(run.values['tripMinVolts'], isNull);
      expect(run.values['peakDrawKw'], isNull);
      expect(run.values['tripMaxTempDelta'], isNull);
      expect(run.values['maxSagVolts'], isNull);
      expect(run.toJson(), isNot(contains('voltageSeries')));
      expect(run.toJson(), isNot(contains('powerSeries')));
    }
  });
}
