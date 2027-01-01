import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/glass.dart';
import 'package:leaf_link/main.dart';
import 'package:leaf_link/session.dart';

class _LayerSession extends LeafSession {
  VehicleLayer? layer;

  @override
  void showVehicleLayer(VehicleLayer? next) {
    super.showVehicleLayer(next);
    layer = next;
  }
}

void main() {
  const tabs = ['Авто', 'Батарея', 'Графики', 'Блоки', 'История'];
  final nav = find.byType(GlassNavigation);
  Finder item(String label) =>
      find.descendant(of: nav, matching: find.text(label));

  for (final size in [
    const Size(320, 640),
    const Size(402, 874),
    const Size(874, 402),
  ]) {
    testWidgets('Drag between five tabs and cancel a drag at $size', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(LeafApp(session: LeafSession()));
      await tester.pumpAndSettle();
      int current() => tester.widget<GlassNavigation>(nav).index;
      Offset center(String label) => tester.getCenter(item(label));
      final buttons = find.descendant(
        of: nav,
        matching: find.byType(GlassTabs),
      );
      expect(tester.widget<GlassTabs>(buttons).labels, tabs);
      expect(current(), 0);
      expect(find.text('Автомобиль'), findsOneWidget);
      for (int i = 1; i < tabs.length; i++) {
        expect(center(tabs[i]).dx, greaterThan(center(tabs[i - 1]).dx));
      }
      Future<void> slide(String a, String b, {bool cancel = false}) async {
        final from = center(a), to = center(b);
        final drag = await tester.startGesture(from);
        await drag.moveTo((to + from) / 2);
        await tester.pump(const Duration(milliseconds: 35));
        await drag.moveTo(to);
        await tester.pump();
        if (cancel) {
          await drag.cancel();
        } else {
          await drag.up();
        }
        await tester.pumpAndSettle();
      }

      await slide('Авто', 'История');
      expect(current(), 4);
      expect(find.text('История пока пуста'), findsOneWidget);
      await slide('История', 'Батарея');
      expect(current(), 1);
      expect(find.text('Гистограммы'), findsOneWidget);
      await slide('Батарея', 'Авто', cancel: true);
      expect(current(), 1);
      expect(find.text('Гистограммы'), findsOneWidget);
      await tester.tap(item('Авто'));
      await tester.pumpAndSettle();
      expect(current(), 0);
      expect(find.text('Энергия'), findsOneWidget);
      expect(find.byTooltip('Настройки'), findsOneWidget);
      expect(item('Обзор'), findsNothing);
      await slide('Авто', 'Графики');
      expect(current(), 2);
      expect(find.text('Нет измерений'), findsOneWidget);
      await slide('Графики', 'Авто');
      expect(current(), 0);
      expect(find.text('Автомобиль'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'Vehicle mode persists across tabs and only the visible page requests vehicle data',
    (t) async {
      t.view.physicalSize = const Size(375, 812);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final s = _LayerSession()..enableAuto(false);
      await t.pumpWidget(LeafApp(session: s));
      await t.pumpAndSettle();
      final layers = find.byWidgetPredicate(
        (w) => w is GlassTabs && w.labels.contains('Энергия'),
      );
      void expectLayer(VehicleLayer expected) {
        expect(find.text('Автомобиль'), findsOneWidget);
        expect(t.widget<GlassTabs>(layers).selected, expected.index);
        expect(s.layer, expected);
      }

      Future<void> tap(Finder f) async {
        await t.tap(f);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      }

      expectLayer(VehicleLayer.energy);
      for (final (label, expected, other) in const [
        ('Ячейки', VehicleLayer.cells, 'История'),
        ('Температура', VehicleLayer.temperature, 'Батарея'),
        ('Энергия', VehicleLayer.energy, 'Графики'),
      ]) {
        await tap(find.text(label));
        expectLayer(expected);
        await tap(item(other));
        expect(find.text('Автомобиль'), findsNothing);
        expect(s.layer, isNull);
        await tap(item('Авто'));
        expectLayer(expected);
      }
    },
  );
}
