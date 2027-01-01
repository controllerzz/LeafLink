import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/vehicle_view.dart';

void main() {
  const battery = FlowBranch.battery, port = FlowBranch.port;
  const motor = FlowBranch.motor, climate = FlowBranch.climate;
  final start = DateTime.utc(2026, 9);
  VehicleFrame frame(BatteryRun? run, {int ms = 0}) => VehicleFrame(
    run,
    live: true,
    stale: false,
    now: start.add(Duration(milliseconds: ms)),
  );
  VehicleFrame snapshot(Map<String, num> values) =>
      frame(BatteryRun(start: start, kind: RunKind.scan)..add(start, values));

  void branches(VehicleFrame f, Map<FlowBranch, num> expected) {
    expect(f.hasFlow, expected.isNotEmpty);
    for (final branch in FlowBranch.values) {
      final power = f.flow(branch);
      final active = expected.containsKey(branch);
      expect(power.active, active, reason: branch.name);
      expect(
        power.watts,
        closeTo(expected[branch] ?? 0, 1e-6),
        reason: branch.name,
      );
      expect(
        power.level,
        active ? allOf(greaterThan(0), lessThanOrEqualTo(1)) : equals(0),
      );
      expect(power.width, greaterThan(0));
    }
  }

  test('Confirmed charging follows net battery input, never a motor guess', () {
    for (final mode in [1, 2, 3]) {
      final f = snapshot({
        'volts': 400,
        'amps': 12,
        'chargeMode': mode,
        'motorWatts': 800,
        'acWatts': 950,
      });
      branches(f, {port: 5750, battery: 4800, climate: 950});
      expect(f.regenerating, isFalse);
      expect(f.flow(port).toBus, isTrue);
      expect(f.flow(battery).toBus, isFalse);
      expect(f.flow(port).width, greaterThan(f.flow(battery).width));
    }
    branches(snapshot({'chargeMode': 2, 'volts': 400, 'amps': 0}), {});
    branches(snapshot({'chargeMode': 3, 'volts': 400, 'amps': -2}), {
      battery: 800,
    });
    branches(snapshot({'volts': 400, 'amps': 12, 'motorWatts': 800}), {
      battery: 4800,
    });
  });

  test('Regeneration reverses the motor and battery paths using net input', () {
    for (final unsignedMotor in [null, 0, 800]) {
      final f = snapshot({
        'volts': 400,
        'amps': 30,
        'chargeMode': 0,
        'motorWatts': ?unsignedMotor,
        'acWatts': 750,
      });
      expect(f.regenerating, isTrue);
      branches(f, {battery: 12000, motor: 12750, climate: 750});
      expect(f.flow(motor).toBus, isTrue);
      expect(f.flow(battery).toBus, isFalse);
      expect(f.flow(climate).toBus, isFalse);
      expect(f.flow(motor).width, greaterThan(f.flow(battery).width));
      expect(f.intoBattery, 12000);
      expect(f.flow(motor).ink, f.flow(battery).ink);
      expect(f.motor, unsignedMotor);
    }
    final noClimate = snapshot({'volts': 400, 'amps': 30, 'chargeMode': 0});
    expect(noClimate.flow(motor).width, noClimate.flow(battery).width);
    final stationary = snapshot({
      'volts': 400,
      'amps': 0,
      'chargeMode': 2,
      'acWatts': 1200,
    });
    branches(stationary, {climate: 1200});
  });

  test('A fresh non-charging VCM reading is needed for regeneration', () {
    const pack = {'volts': 400, 'amps': 10};
    for (final missing in [
      {'speed': 50},
      {'chargeMode': 0, 'speed': 0},
      {'chargeMode': 0, 'relayState': 0},
    ]) {
      branches(snapshot({...pack, ...missing}), {battery: 4000});
    }
    final run = BatteryRun(kind: RunKind.trip, start: start)
      ..add(start, {...pack, 'speed': 60, 'chargeMode': 0});
    expect(frame(run).regenerating, isTrue);
    run.add(start.add(const Duration(seconds: 6)), pack);
    branches(frame(run, ms: 6000), {battery: 4000});
    run.add(start.add(const Duration(seconds: 9)), {...pack, 'speed': 40});
    branches(frame(run, ms: 9000), {battery: 4000});
    run.add(start.add(const Duration(seconds: 10)), {'chargeMode': 0});
    expect(frame(run, ms: 10000).regenerating, isTrue);
    run.pauseForReconnect(start.add(const Duration(seconds: 11)));
    branches(frame(run, ms: 11000), {});
  });

  test(
    'Drive and climate use their own measurements, including climate alone',
    () {
      final drive = snapshot({
        'volts': 400,
        'amps': -97,
        'motorWatts': 36200,
        'acWatts': 1300,
      });
      branches(drive, {battery: 38800, motor: 36200, climate: 1300});
      expect(drive.flow(motor).toBus, isFalse);
      expect(drive.flow(battery).toBus, isTrue);
      expect(drive.flow(motor).width, greaterThan(drive.flow(climate).width));
      branches(
        snapshot({'amps': 0, 'volts': 400, 'motorWatts': 1200, 'acWatts': 800}),
        {climate: 800},
      );
      branches(snapshot({'volts': 400, 'amps': -12}), {battery: 4800});
      branches(frame(null), {});
    },
  );

  test('Expired and mismatched frames never energize related branches', () {
    final r = BatteryRun(kind: RunKind.scan, start: start)
      ..add(start, {
        'volts': 400,
        'amps': -10,
        'motorWatts': 2200,
        'acWatts': 900,
        'chargeMode': 2,
      });
    branches(frame(r, ms: 4501), {climate: 900});
    r.add(start.add(const Duration(seconds: 5)), {'volts': 390, 'amps': -10});
    r.add(start.add(const Duration(milliseconds: 5100)), {'volts': 391});
    branches(frame(r, ms: 5100), {climate: 900});
    r.add(start.add(const Duration(seconds: 6)), {'volts': 390, 'amps': 10});
    branches(frame(r, ms: 8501), {battery: 3900});
    branches(frame(r, ms: 10501), {});
  });

  test(
    'Inactive branches share grey tones, gradients track direction and load',
    () {
      final idle = snapshot({'volts': 400, 'amps': 0, 'acWatts': 0});
      for (final branch in FlowBranch.values) {
        final flow = idle.flow(branch);
        expect(flow.start, idle.flow(battery).start);
        expect(flow.end, idle.flow(battery).end);
        expect(flow.ink, idle.flow(battery).ink);
      }
      final charging = snapshot({'volts': 400, 'amps': 10, 'chargeMode': 2});
      final drive = snapshot({'volts': 400, 'amps': -10, 'motorWatts': 4000});
      final boost = snapshot({'volts': 400, 'amps': -100});
      final input = charging.flow(battery), output = drive.flow(battery);
      expect(input.start, isNot(input.end));
      expect(input.end, charging.flow(port).end);
      expect(input.ink, isNot(output.ink));
      expect(output.end, drive.flow(motor).end);
      expect(output.end, isNot(boost.flow(battery).end));
    },
  );

  test('Power scale suppresses rounded zeroes, increases and saturates', () {
    PowerFlow load(num amps) =>
        snapshot({'volts': 400, 'amps': amps}).flow(battery);
    for (final a in [-0.01, 0, 0.01]) {
      branches(snapshot({'volts': 400, 'amps': a, 'chargeMode': 2}), {});
    }
    final off = load(0);
    final first = load(.0125);
    expect(first.active, isTrue);
    expect(first.width, greaterThan(off.width));
    final medium = load(150);
    expect(medium.level, greaterThan(.5));
    expect(medium.level, lessThan(1));
    expect(medium.width, greaterThan(first.width));
    expect(load(-150).width, medium.width);
    final limit = load(300);
    expect(limit.level, 1);
    expect(limit.width, greaterThan(medium.width));
    expect(load(400).width, limit.width);
    expect(load(400).watts, 160000);
  });

  testWidgets(
    'Only a visible live flow with motion enabled needs animation frames',
    (t) async {
      final run = BatteryRun(start: DateTime.now(), kind: RunKind.scan);
      final s = LeafSession()
        ..enableAuto(false)
        ..phase = LinkPhase.connected
        ..reading = run;
      addTearDown(s.dispose);
      Future<bool> ticking({bool visible = true, bool reduce = false}) async {
        await t.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                disableAnimations: reduce,
                size: const Size(390, 844),
              ),
              child: VehicleView(session: s, active: visible, snapshot: run),
            ),
          ),
        );
        await t.pump(const Duration(milliseconds: 50));
        return t.binding.transientCallbackCount > 0;
      }

      run.add(DateTime.now(), {'volts': 400, 'amps': -10, 'motorWatts': 3000});
      expect(await ticking(), isTrue);
      expect(await ticking(visible: false), isFalse);
      expect(await ticking(reduce: true), isFalse);
      expect(await ticking(), isTrue);
      run.add(DateTime.now(), {'volts': 400, 'amps': 0, 'motorWatts': 0});
      expect(await ticking(), isFalse);
      run.add(DateTime.now(), {'acWatts': 800});
      expect(await ticking(), isTrue);
      s.phase = LinkPhase.idle;
      s.reading = null;
      expect(await ticking(), isFalse);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
}
