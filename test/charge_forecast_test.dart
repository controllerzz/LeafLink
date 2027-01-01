import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/charge_forecast.dart';
import 'package:leaf_link/charge_forecast_card.dart';

void main() {
  final start = DateTime(2026, 1, 7, 23, 10);
  BatteryRun scan({
    int? mode = 2,
    double amps = 11.87,
    double soc = 86.0828,
    DateTime? time,
  }) {
    final t = time ?? start;
    return BatteryRun(start: t, kind: RunKind.scan)
      ..add(t, {'soh': 89.05, 'ah': 157.0842})
      ..add(t, {
        'chargeMode': ?mode,
        'volts': 394.62,
        'amps': amps,
        'soc': soc,
      });
  }

  test('VCM AC and DC only, LBC current, health already in Ah, tomorrow and reached targets', () {
    for (final mode in [1, 2, 3]) {
      final run = scan(mode: mode);
      final c = ChargeForecast.calculate(run, start)!;
      expect(c.dc, mode == 3);
      expect(c.kw, closeTo(4.6841, .001));
      expect(c.to(80), Duration.zero);
      expect(c.to(90), const Duration(minutes: 31));
      expect(c.to(100), const Duration(minutes: 111));
      expect(c.finish(100), DateTime(2026, 1, 8, 1, 1));
      expect(() => c.to(101), throwsRangeError);
    }
    expect(
      ChargeForecast.calculate(scan(soc: 99.9999), start)!.to(100),
      const Duration(minutes: 1),
    );
    expect(
      ChargeForecast.calculate(scan(soc: 100), start)!.to(100),
      Duration.zero,
    );
  });
  test('Regeneration, missing data, reverse direction and gaps suppress the estimate', () {
    for (final mode in [null, 0, 4]) {
      expect(ChargeForecast.calculate(scan(mode: mode), start), isNull);
    }
    for (final a in [0.0, -11.87, double.infinity, double.nan, 601.0]) {
      expect(ChargeForecast.calculate(scan(amps: a), start), isNull);
    }
    for (final k in ['ah', 'soc', 'amps', 'volts', 'chargeMode']) {
      expect(ChargeForecast.calculate(scan()..values.remove(k), start), isNull);
    }
    final run = scan();
    expect(
      ChargeForecast.calculate(run, start.add(const Duration(seconds: 6))),
      isNull,
    );
    final later = start.add(const Duration(seconds: 2));
    run.add(later, {'volts': 390.0, 'amps': 10.0});
    expect(ChargeForecast.calculate(run, later), isNull);
    run.gap(missingPackAt: start.add(const Duration(seconds: 3)));
    expect(
      ChargeForecast.calculate(run, start.add(const Duration(seconds: 3))),
      isNull,
    );
    run.add(start.add(const Duration(seconds: 13)), {
      'volts': 390.0,
      'amps': 10.0,
      'soc': 86.2,
    });
    expect(ChargeForecast.calculate(run, run.end), isNull);
  });
  test('Time weighted net current, no averaging across stale frames, pauses and AC to DC', () {
    final r = scan(amps: 10);
    ChargeForecast? push(int s, num a, {int? mode}) {
      final t = start.add(Duration(seconds: s));
      r.add(t, {'chargeMode': ?mode, 'volts': 394, 'amps': a, 'soc': 86.09});
      return ChargeForecast.calculate(r, t);
    }

    expect(push(1, 20)!.averageAmps, 15);
    expect(push(4, 20, mode: 2)!.averageAmps, 18.75);
    expect(push(6, -1), isNull);
    expect(push(7, 11)!.averageAmps, 11);
    expect(push(8, 100, mode: 3)!.averageAmps, 100);
    expect(push(18, 20, mode: 3)!.averageAmps, 20);
    for (final t in [23, 28, 33, 38, 43, 48, 53]) {
      push(t, 10, mode: 3);
    }
    final c = push(55, 10)!;
    expect(c.averageAmps, 10);
    expect(c.seconds, lessThanOrEqualTo(30));
    r.gap();
    expect(push(56, 22)!.averageAmps, 22);
  });
  test('Confirmed charging energy persists by mode and does not cross gaps or count as regen', () {
    final r = BatteryRun(kind: RunKind.scan, start: start);
    void sample(int s, {num a = 10, int? mode}) {
      final at = start.add(Duration(seconds: s));
      if (mode != null) r.add(at, {'chargeMode': mode});
      r.add(at, {'volts': 400, 'amps': a, 'soc': 81.0, 'ah': 100});
    }

    sample(0);
    sample(4);
    expect(r.values['acInputSeconds'], isNull);
    sample(5, mode: 2);
    sample(8, a: 20);
    expect(r.values['acInputSeconds'], 3);
    expect(r.values['acInputKwh'], closeTo(.005, 1e-8));
    sample(10, a: -7);
    sample(12);
    r.gap();
    sample(13);
    sample(14, mode: 3);
    sample(18, a: 20);
    expect(r.values['acInputSeconds'], 3);
    expect(r.values['dcInputSeconds'], 4);
    sample(27);
    sample(29, mode: 3);
    sample(30, mode: 0);
    sample(31);
    final restored = BatteryRun.fromJson(r.toJson());
    expect(restored.values['dcInputSeconds'], 4);
    expect(restored.values['acInputKwh'], closeTo(.005, 1e-8));
    expect(restored.values['dcInputKwh'], closeTo(24 / 3600, 1e-8));
    expect(restored.values['regenKwh'], isNull);
    expect(restored.values['inKwh'], isNull);
  });
  testWidgets('Compact phone, open details and no ETA after a stale reply', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final now = DateTime.now();
    final r = scan(time: now);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: ChargeForecastCard(run: r),
          ),
        ),
      ),
    );
    expect(find.text('Зарядка AC'), findsOneWidget);
    expect(find.text('≈ 1 ч 51 мин'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('charge-forecast')));
    await t.pumpAndSettle();
    expect(find.text('Достигнуто'), findsOneWidget);
    expect(find.text('≈ 31 мин'), findsOneWidget);
    expect(t.takeException(), isNull);
    // Flutter fake clock controls timers, but not DateTime.now().
    r.receivedAt['chargeMode'] = now.subtract(const Duration(minutes: 1));
    await t.pump(const Duration(seconds: 6));
    expect(find.byKey(const ValueKey('charge-forecast')), findsNothing);
    expect(t.takeException(), isNull);
  });
}
