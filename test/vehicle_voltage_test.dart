import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/vehicle_view.dart';

Finder _key(String name) => find.byKey(ValueKey(name));
Finder _inside(String key, String text) =>
    find.descendant(of: _key(key), matching: find.text(text));

Map<String, num> get _sample => {
  for (int i = 0; i < 96; i++) 'cell$i': 3898,
  for (final n in [2, 8, 76, 96]) 'cell${n - 1}': 3890,
  for (final n in [7, 80]) 'cell${n - 1}': 3908,
  'delta': 18,
};

Future<void> _tap(WidgetTester t, Finder f) async {
  if (f.hitTestable().evaluate().isEmpty) await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}

Future<LeafSession> _show(
  WidgetTester t, {
  int? kwh,
  bool small = false,
}) async {
  t.view.physicalSize = Size(320, small ? 568 : 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final run = BatteryRun(kind: RunKind.scan, start: DateTime.now())
    ..add(DateTime.now(), _sample);
  final session = LeafSession()
    ..enableAuto(false)
    ..reading = run
    ..phase = LinkPhase.connected;
  await t.pumpWidget(
    MaterialApp(
      home: VehicleView(
        session: session,
        snapshot: run,
        initialCapacity: kwh,
        settings: () {},
      ),
    ),
  );
  await t.pumpAndSettle();
  await _tap(t, find.text('Ячейки'));
  return session;
}

void main() {
  for (final kwh in [40, 62]) {
    testWidgets('Voltages on map, grid and enlarged plan, $kwh kWh', (t) async {
      final s = await _show(t, kwh: kwh);
      await _tap(t, _key('show-all-groups'));
      expect(_key('voltage-cell-96').hitTestable(), findsOneWidget);
      final sample = _sample;
      for (int i = 1; i <= 96; i++) {
        expect(_inside('voltage-cell-$i', '$i'), findsOneWidget);
        expect(
          _inside('voltage-cell-$i', '${sample['cell${i - 1}']}'),
          findsOneWidget,
        );
      }
      expect(_inside('voltage-min', '3890 мВ'), findsOneWidget);
      expect(_inside('voltage-max', '3908 мВ'), findsOneWidget);
      expect(find.textContaining('Среднее 3897,9'), findsOneWidget);

      Color fill(int n) {
        final container = t.widget<Container>(
          find.descendant(
            of: _key('voltage-cell-$n'),
            matching: find.byType(Container),
          ),
        );
        return (container.decoration! as BoxDecoration).color!;
      }

      expect(fill(96).b, greaterThan(fill(1).b));
      expect(fill(80).r, greaterThan(fill(1).r));
      expect(fill(80), fill(7));
      await _tap(t, _key('voltage-cell-96'));
      expect(_inside('back-to-map', '3,890 В'), findsOneWidget);
      await _tap(t, _key('voltage-min'));
      expect(_inside('voltage-min', 'Мин №2'), findsOneWidget);
      await _tap(t, _key('voltage-min'));
      expect(_inside('voltage-min', 'Мин №8'), findsOneWidget);
      await _tap(t, _key('back-to-map'));
      await _tap(t, find.text('± от среднего'));
      expect(_inside('relative-summary', '№8'), findsOneWidget);
      await _tap(t, find.text('Напряжение'));
      await _tap(t, _key('open-pack-plan'));
      expect(_key('plan-group-8'), findsOneWidget);
      await t.scrollUntilVisible(_key('voltage-cell-80'), 270);
      await t.pumpAndSettle();
      await _tap(t, _key('voltage-cell-80'));
      await _tap(t, _key('back-to-map'));
      expect(_key('plan-group-80'), findsOneWidget);
      await _tap(t, find.text('Разбаланс'));
      expect(_key('voltage-grid'), findsNothing);
      await t.pumpWidget(const SizedBox());
      s.dispose();
    });
  }

  testWidgets('Voltage grid hides invalid readings without a known layout', (
    t,
  ) async {
    final s = await _show(t);
    expect(find.text('Выберите схему батареи'), findsOneWidget);
    await _tap(t, _key('voltage-cell-7'));
    final tile = t.getRect(_key('voltage-cell-7'));
    final grid = t.getRect(_key('voltage-grid'));
    Future<void> refresh() async {
      await t.pump(const Duration(seconds: 1));
      expect(t.getRect(_key('voltage-cell-7')), tile);
      expect(t.getRect(_key('voltage-grid')), grid);
      expect(t.takeException(), isNull);
    }

    s.cellsStale = true;
    await refresh();
    expect(_inside('voltage-cell-7', '—'), findsOneWidget);
    expect(_inside('voltage-cell-96', '—'), findsOneWidget);
    expect(_inside('back-to-map', '3,908 В'), findsNothing);
    s.cellsStale = false;
    s.reading!.values.remove('cell30');
    await refresh();
    expect(_inside('voltage-cell-7', '—'), findsOneWidget);
    s.reading!.add(DateTime.now(), {
      for (int i = 0; i < 96; i++) 'cell$i': 3950,
      'delta': 0,
    });
    await refresh();
    expect(_inside('voltage-cell-7', '3950'), findsOneWidget);
    expect(_inside('voltage-cell-96', '3950'), findsOneWidget);
    expect(find.text('Все напряжения равны'), findsOneWidget);
    expect(t.widget<InkWell>(_key('voltage-min')).onTap, isNull);
    s.reading!.add(DateTime.now(), _sample);
    await refresh();
    expect(_inside('back-to-map', '3,908 В'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    s.dispose();
  });

  testWidgets('All 96 shortcut reaches the grid on a short screen', (t) async {
    final s = await _show(t, kwh: 62, small: true);
    await _tap(t, _key('show-all-groups'));
    expect(_key('voltage-cell-96').hitTestable(), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    s.dispose();
  });
}
