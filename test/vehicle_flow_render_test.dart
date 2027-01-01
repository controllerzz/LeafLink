import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/vehicle_view.dart';

void main() {
  testWidgets(
    'Only powered branches carry a moving highlight, including a split load',
    (t) async {
      t.view.physicalSize = const Size(402, 874);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final run = BatteryRun(kind: RunKind.scan, start: DateTime.now());
      final session = LeafSession()
        ..enableAuto(false)
        ..phase = LinkPhase.connected
        ..reading = run;
      addTearDown(session.dispose);
      void update(double amps, int mode, int motor, int climate) {
        run.add(DateTime.now(), {
          'volts': 390,
          'amps': amps,
          'chargeMode': mode,
          'acWatts': climate,
          'motorWatts': motor,
        });
      }

      update(12, 2, 0, 0);
      await t.pumpWidget(
        MaterialApp(home: VehicleView(session: session, initialCapacity: 62)),
      );
      await t.pump(const Duration(milliseconds: 35));
      Future<List<int>> pixels() async {
        final layer = t.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('power-paths')),
        );
        final result = await t.runAsync(() async {
          final image = await layer.toImage();
          final bytes = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          image.dispose();
          return bytes!.buffer.asUint8List();
        });
        return result!;
      }

      final charging = await pixels();
      await t.pump(const Duration(milliseconds: 315));
      final moved = await pixels();
      expect(moved, isNot(orderedEquals(charging)));
      // A red, blue or green stroke should dominate the other channels by
      // a visible margin. The surrounding greys and white edges never qualify.
      int count(List<int> rgba, int channel) {
        var n = 0;
        for (int i = 0; i < rgba.length; i += 4) {
          final value = rgba[i + channel];
          if (rgba[i + 3] > 230 &&
              value - rgba[i + (channel + 1) % 3] > 28 &&
              value - rgba[i + (channel + 2) % 3] > 28) {
            n++;
          }
        }
        return n;
      }

      expect(count(charging, 1), greaterThan(120));
      expect(count(charging, 0), 0);
      expect(count(charging, 2), 0);
      update(-100, 0, 36000, 2000);
      await t.pump(const Duration(seconds: 1));
      final drive = await pixels();
      expect(count(drive, 0), greaterThan(100));
      expect(count(drive, 2), greaterThan(30));
      expect(count(drive, 1), 0);

      // Check the actual white chevrons, not just flags in the model. The
      // car faces up, so each arrow's tip is below its wings on regeneration.
      final layer = find.byKey(const ValueKey('power-paths'));
      final origin = t.getTopLeft(layer);
      final width = t.getSize(layer).width.round();
      Offset terminal(String branch) =>
          t.getCenter(find.byKey(ValueKey('connector-$branch'))) - origin;
      final motor = terminal('motor'), battery = terminal('battery');
      final junctionY = terminal('climate').dy;
      double arrowTip(List<int> image, double y) {
        final tip = <int>[], wings = <int>[];
        for (int j = y.round() - 9; j <= y.round() + 9; j++) {
          for (int i = motor.dx.floor() - 7; i <= motor.dx.ceil() + 7; i++) {
            final pos = (j * width + i) * 4;
            if (image[pos] < 235 ||
                image[pos + 1] < 235 ||
                image[pos + 2] < 235) {
              continue;
            }
            final distance = (i + .5 - motor.dx).abs();
            if (distance <= 1) tip.add(j);
            if (distance >= 4) wings.add(j);
          }
        }
        double mean(List<int> rows) =>
            rows.reduce((a, b) => a + b) / rows.length;
        return mean(tip) - mean(wings);
      }

      update(100, 0, 0, 2000);
      await t.pump(const Duration(seconds: 1));
      final regen = await pixels();
      expect(count(regen, 1), greaterThan(100));
      expect(count(regen, 0), 0);
      expect(count(regen, 2), greaterThan(30));
      expect(find.text('Рекуперация'), findsWidgets);
      expect(find.text('39,00 кВт'), findsWidgets);
      expect(find.text('2,00 кВт'), findsWidgets);
      expect(find.text('41,00 кВт'), findsNothing);
      for (final y in [
        (motor.dy + junctionY) / 2,
        junctionY + (battery.dy - junctionY) / 3,
      ]) {
        expect(arrowTip(drive, y), lessThan(-1));
        expect(arrowTip(regen, y), greaterThan(1));
      }

      update(0, 0, 0, 0);
      await t.pump(const Duration(seconds: 1));
      final idle = await pixels();
      for (int channel = 0; channel < 3; channel++) {
        expect(count(idle, channel), 0);
      }
      expect(idle.where((n) => n > 0).length, greaterThan(1800));
      await t.pump(const Duration(milliseconds: 330));
      expect(await pixels(), orderedEquals(idle));
      await t.pumpWidget(const SizedBox());
    },
  );
}
