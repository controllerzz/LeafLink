import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/overview_cadence.dart';
import 'package:leaf_link/elm327.dart';

void main() {
  for (final vcm in [false, true]) {
    test('charge confirmation shares the VCM budget, VCM isolation=$vcm', () {
      final cadence = OverviewCadence()..chargeModeAttempt(0);
      final modes = <int>[];
      final sensors = <LeafQuery>[];
      for (int tick = 1; tick <= 35; tick++) {
        final queries = cadence.electrical(
          vcm: vcm,
          tick: tick,
          checkCharge: true,
        );
        expect(queries.length, lessThanOrEqualTo(1));
        if (queries.contains(LeafQuery.chargeMode)) {
          modes.add(tick);
          cadence.chargeModeAttempt(tick);
        } else {
          sensors.addAll(queries);
        }
        cadence.finish(
          const Duration(milliseconds: 980),
          damaged: false,
          electrical: queries.isNotEmpty,
        );
      }
      expect(modes, [5, 10, 15, 20, 25, 30, 35]);
      expect(sensors.take(5), LeafQuery.electrical.toList());
    });
  }

  test('continuous missing cell frames cannot lock out faster pack or optional readings', () {
    final cadence = OverviewCadence();
    final slow = <int>[], deferred = <int>[];
    for (var i = 0; i < 10; i++) {
      if (!cadence.fast) slow.add(i);
      if (cadence.deferAuxiliary(true)) deferred.add(i);
      cadence.finish(
        const Duration(seconds: 1),
        damaged: true,
        electrical: false,
      );
    }
    expect(slow, [2]);
    expect(deferred, [0, 1, 2]);
    cadence.finish(
      const Duration(milliseconds: 500),
      damaged: false,
      electrical: false,
    );
    expect(cadence.fast, isTrue);
    expect(cadence.deferAuxiliary(true), isTrue);
  });

  test('unsupported contactors remain infrequent, a dropped frame gets a second chance', () {
    final cadence = OverviewCadence();
    final attempts = <int>[];
    for (var i = 0; i < 35; i++) {
      if (cadence.checkRelay(i)) {
        attempts.add(i);
        cadence.relayReply(i, received: i == 15);
      }
    }
    expect(attempts, [0, 15, 16, 17, 32]);
  });
}
