import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/pack_layout.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/vehicle_view.dart';

void main() {
  for (final layout in [PackLayout.large, PackLayout.standard]) {
    testWidgets('Module spreads, tied peaks and gaps on ${layout.kwh} kWh', (
      t,
    ) async {
      t.view.physicalSize = const Size(320, 780);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final run = BatteryRun(kind: RunKind.scan, start: DateTime.now());
      final session = LeafSession()
        ..enableAuto(false)
        ..reading = run
        ..phase = LinkPhase.connected;
      final a = layout.module(1), b = layout.module(7);
      void update({bool flat = false}) {
        run.add(DateTime.now(), {
          for (int i = 0; i < 96; i++) 'cell$i': 3950,
          if (!flat) ...{
            'cell${a.end - 1}': 3932,
            'cell${b.end - 1}': 3932,
            'cell${layout.module(3).start - 1}': 3956,
          },
          'delta': flat ? 0 : 24,
          't1': 21,
          't2': 22,
          't4': 23,
        });
      }

      Finder key(String k) => find.byKey(ValueKey(k));
      String? text(int id) => t.widget<Text>(key('module-spread-$id')).data;
      Container tile(int id) => t.widget<Container>(key('module-fill-$id'));
      Color? fill(int id) => (tile(id).decoration! as BoxDecoration).color;
      BorderSide outline(int id) =>
          (tile(id).foregroundDecoration! as BoxDecoration).border!.top;
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      }

      update();
      await t.pumpWidget(
        MaterialApp(
          home: VehicleView(
            session: session,
            snapshot: run,
            initialCapacity: layout.kwh,
          ),
        ),
      );
      await t.pumpAndSettle();
      await tap(find.text('Ячейки'));
      await tap(find.text('Разбаланс'));
      await tap(key('open-pack-plan'));

      for (final md in layout.modules) {
        expect(key('module-spread-${md.id}'), findsOneWidget);
      }
      expect(text(1), '18 мВ');
      expect(text(7), '18 мВ');
      expect(text(3), '6 мВ');
      expect(text(2), '0 мВ');
      expect(fill(1), fill(7));
      expect(fill(1), isNot(fill(2)));
      expect(outline(1), outline(7));
      expect(outline(1).width, greaterThan(outline(3).width));

      await tap(key('plan-md-7'));
      expect(find.text('MD7   №${b.end}'), findsOneWidget);
      expect(find.text('3932 мВ'), findsWidgets);
      await tap(key('plan-group-${b.start}'));
      expect(find.text('MD7   №${b.start}'), findsOneWidget);
      final plan = t.getRect(key('vehicle-pack-plan'));
      final md7 = t.getRect(key('plan-md-7'));
      session.cellsStale = true;
      await t.pump(const Duration(seconds: 1));
      expect(t.getRect(key('vehicle-pack-plan')), plan);
      expect(t.getRect(key('plan-md-7')), md7);
      expect(text(1), '—');
      expect(text(7), '—');
      expect(fill(1), fill(3));
      expect(fill(1), fill(7));
      expect(find.text('3932 мВ'), findsNothing);
      expect(outline(1), outline(3));

      session.cellsStale = false;
      update(flat: true);
      await t.pump(const Duration(seconds: 1));
      expect(text(1), '0 мВ');
      expect(text(7), '0 мВ');
      expect(outline(1), outline(3));
      expect(fill(1), fill(7));
      expect(find.text('MD7   №${b.start}'), findsOneWidget);
      expect(t.getRect(key('vehicle-pack-plan')), plan);

      await tap(find.text('Температура'));
      expect(key('module-spread-7'), findsNothing);
      expect(
        find.text('Позиции T2 и T4 ориентировочные.'),
        layout.kwh == 62 ? findsOneWidget : findsNothing,
      );
      await t.pumpWidget(const SizedBox());
      session.dispose();
    });
  }
}
