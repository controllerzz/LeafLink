import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/vehicle_view.dart';

void main() {
  BatteryRun run() => BatteryRun(
    kind: RunKind.scan,
    start: DateTime(2026),
    values: {
      for (int i = 0; i < 96; i++) 'cell$i': 3900 + i,
      'delta': 95,
      't1': 20,
      't2': 27,
      't3': 23,
      't4': 21,
    },
  );
  Finder key(String value) => find.byKey(ValueKey(value));
  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  for (final capacity in [40, 62]) {
    testWidgets('Interactive battery plan $capacity on a narrow phone', (
      t,
    ) async {
      t.view.physicalSize = const Size(320, 680);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final session = LeafSession();
      final record = run();
      await t.pumpWidget(
        MaterialApp(
          home: VehicleView(
            session: session,
            snapshot: record,
            initialCapacity: capacity,
          ),
        ),
      );
      await t.pumpAndSettle();
      await tap(t, find.text('Ячейки'));
      await tap(t, key('open-pack-plan'));
      expect(find.text('План батареи'), findsOneWidget);
      expect(find.text('-47,5 мВ от среднего'), findsOneWidget);
      await tap(t, key('plan-max'));
      expect(find.text('+47,5 мВ от среднего'), findsOneWidget);
      expect(key('plan-group-96'), findsOneWidget);
      await tap(t, key('plan-md-7'));
      final n = capacity == 62 ? 39 : 28;
      await tap(t, key('plan-group-$n'));
      expect(find.text('MD7   №$n'), findsOneWidget);
      await tap(t, key('plan-min'));
      expect(find.text('MD1   №1'), findsOneWidget);
      await tap(t, find.text('Температура'));
      await tap(t, key('plan-t2'));
      expect(find.text('Датчик T2 показывает 27 °C'), findsOneWidget);
      await tap(t, key('plan-md-10'));
      expect(find.textContaining('по соседним датчикам'), findsOneWidget);
      await tap(t, key('close-pack-plan'));
      expect(find.text('Автомобиль'), findsOneWidget);
      await tap(t, find.textContaining('T2  MD'));
      expect(find.text('Датчик T2 показывает 27 °C'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('Автомобиль'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      session.dispose();
    });
  }

  testWidgets('Missing measurements do not show invented values', (t) async {
    final session = LeafSession();
    final record = run();
    record.values.removeWhere(
      (k, _) => ['t1', 't2', 't4', 'cell50'].contains(k),
    );
    await t.pumpWidget(
      MaterialApp(
        home: VehicleView(
          session: session,
          snapshot: record,
          initialCapacity: 62,
        ),
      ),
    );
    await t.pumpAndSettle();
    await tap(t, find.text('Ячейки'));
    await tap(t, key('open-pack-plan'));
    expect(find.text('Нет данных по ячейкам'), findsOneWidget);
    expect(key('plan-min'), findsNothing);
    await tap(t, find.text('Температура'));
    expect(find.text('Датчик T3 показывает 23 °C'), findsOneWidget);
    await tap(t, key('plan-t1'));
    expect(find.text('Нет замера T1'), findsOneWidget);
    await tap(t, key('plan-md-10'));
    expect(find.text('В модуле нет датчика.'), findsOneWidget);
    await tap(t, find.text('Энергия'));
    expect(find.text('Автомобиль'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    session.dispose();
  });
  testWidgets('A live plan follows new frames and hides stale groups', (
    t,
  ) async {
    final record = BatteryRun(kind: RunKind.scan, start: DateTime.now());
    record.add(DateTime.now(), run().values);
    final session = LeafSession()
      ..enableAuto(false)
      ..reading = record
      ..phase = LinkPhase.connected;
    await t.pumpWidget(
      MaterialApp(
        home: VehicleView(
          session: session,
          snapshot: record,
          initialCapacity: 62,
        ),
      ),
    );
    await t.pumpAndSettle();
    await tap(t, find.text('Ячейки'));
    await tap(t, key('open-pack-plan'));
    await tap(t, key('plan-min'));
    expect(find.text('MD1   №1'), findsOneWidget);
    expect(find.text('3900 мВ'), findsWidgets);
    record.add(DateTime.now(), {...run().values, 'cell0': 3898, 'delta': 97});
    await t.pump(const Duration(seconds: 1));
    expect(find.text('3898 мВ'), findsWidgets);
    expect(find.text('3900 мВ'), findsNothing);
    session.cellsStale = true;
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Нет обновления ячеек'), findsOneWidget);
    expect(find.text('3898 мВ'), findsNothing);
    session.cellsStale = false;
    await t.pump(const Duration(seconds: 1));
    expect(find.text('MD1   №1'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    session.dispose();
  });
}
