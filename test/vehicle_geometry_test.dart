import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/vehicle_view.dart';

void main() {
  for (final capacity in [40, 62]) {
    testWidgets(
      'Stable geometry with missing BLE pages and tab changes ($capacity)',
      (t) async {
        t.view.physicalSize = const Size(320, 800);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final now = DateTime.now();
        final r = BatteryRun(kind: RunKind.scan, start: now);
        final s = LeafSession()
          ..enableAuto(false)
          ..reading = r
          ..phase = LinkPhase.connected;
        final data = {
          'volts': 394.62,
          'amps': 11.87,
          'soc': 86.0828,
          'chargeMode': 2,
          'ah': 157.0842,
          'resistance': 5300,
          'contactors': 1,
          'motorWatts': 1200,
          'acWatts': 300,
          't1': 15,
          't2': 27,
          't3': 23,
          't4': 21,
          for (int i = 0; i < 96; i++) 'cell$i': 3900 + i,
          'delta': 95,
        };
        Future<void> setActive(bool active) async {
          await t.pumpWidget(
            MaterialApp(
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(320, 800),
                  disableAnimations: true,
                ),
                child: IndexedStack(
                  index: active ? 0 : 1,
                  children: [
                    VehicleView(
                      session: s,
                      snapshot: r,
                      initialCapacity: capacity,
                      settings: () {},
                      active: active,
                    ),
                    const SizedBox(),
                  ],
                ),
              ),
            ),
          );
          await t.pumpAndSettle();
        }

        Finder keyed(String k) => find.byKey(ValueKey(k));
        Future<void> tap(Finder f) async {
          await t.ensureVisible(f);
          await t.pumpAndSettle();
          await t.tap(f);
          await t.pumpAndSettle();
        }

        Future<void> compare(String key, {String? check}) async {
          final before = t.getRect(keyed(key));
          final anchor = check == null ? null : t.getRect(keyed(check));
          r.receivedAt.clear();
          s.cellsStale = true;
          await t.pump(const Duration(seconds: 1));
          expect(t.getRect(keyed(key)), before, reason: key);
          if (check != null) expect(t.getRect(keyed(check)), anchor);
          expect(keyed('charge-forecast'), findsNothing);
          expect(find.text('3900 мВ'), findsNothing);
          expect(find.text('27 °C'), findsNothing);
          expect(t.takeException(), isNull);
          r.add(DateTime.now(), data);
          s.cellsStale = false;
          await t.pump(const Duration(seconds: 1));
          expect(t.getRect(keyed(key)), before);
          expect(t.takeException(), isNull);
        }

        r.add(now, data);
        await setActive(true);
        expect(keyed('charge-forecast'), findsOneWidget);
        await compare('vehicle-info-energy');
        await tap(keyed('charge-forecast'));
        await t.drag(keyed("charge-forecast"), const Offset(0, -191));
        await t.pumpAndSettle();
        await compare('vehicle-info-energy');
        expect(keyed('charge-forecast'), findsOneWidget);
        await tap(keyed('charge-forecast'));
        await tap(find.text('Ячейки'));
        await compare('vehicle-info-cells');
        await tap(keyed('open-pack-plan'));
        final planHeight = t.getSize(keyed('vehicle-pack-plan')).height;
        await tap(keyed('plan-md-3'));
        expect(t.getSize(keyed('vehicle-pack-plan')).height, planHeight);
        await tap(keyed('plan-md-7'));
        await tap(keyed(capacity == 40 ? 'plan-group-28' : 'plan-group-39'));
        expect(t.getSize(keyed('vehicle-pack-plan')).height, planHeight);
        await compare('vehicle-pack-plan', check: 'plan-md-7');
        await setActive(false);
        await setActive(true);
        expect(
          find.text(capacity == 40 ? 'MD7   №28' : 'MD7   №39'),
          findsOneWidget,
        );
        await tap(find.text('Температура'));
        await tap(keyed('plan-t2'));
        await compare('vehicle-pack-plan', check: 'plan-t2');
        await tap(keyed('close-pack-plan'));
        await compare('vehicle-info-temperature');
        await t.pumpWidget(const SizedBox());
        s.dispose();
      },
    );
  }
}
