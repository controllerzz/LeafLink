import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/vehicle_view.dart';

Finder _key(String name) => find.byKey(ValueKey(name));
Finder _summary(String value) =>
    find.descendant(of: _key('relative-summary'), matching: find.text(value));
Finder _cell(int n, String value) =>
    find.descendant(of: _key('relative-cell-$n'), matching: find.text(value));

// Four lows, two highs and 90 equal groups. The exact pack mean is
// 3897.875 mV, including all groups outside the selected module.
Map<String, num> _sample() => {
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

Future<void> _show(WidgetTester t, LeafSession session, int kwh) async {
  t.view.physicalSize = const Size(320, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      home: VehicleView(
        session: session,
        snapshot: session.reading,
        initialCapacity: kwh,
      ),
    ),
  );
  await t.pumpAndSettle();
  await _tap(t, find.text('Ячейки'));
  await _tap(t, find.text('± от среднего'));
}

void main() {
  for (final kwh in [40, 62]) {
    testWidgets(
      'Pack-relative values, selection and tied extrema on $kwh kWh',
      (t) async {
        final session = LeafSession()
          ..enableAuto(false)
          ..reading = BatteryRun(
            start: DateTime(2026),
            kind: RunKind.scan,
            values: _sample(),
          );
        await _show(t, session, kwh);
        expect(_summary('Среднее по 96'), findsOneWidget);
        expect(_summary('3897,9 мВ'), findsOneWidget);
        expect(_summary('18 мВ'), findsOneWidget);
        expect(_summary('№2'), findsWidgets);
        expect(_summary('−7,9 мВ'), findsWidgets);

        void checkGrid() {
          expect(
            find.byWidgetPredicate((w) {
              final key = w.key;
              return key is ValueKey<String> &&
                  key.value.startsWith('relative-cell-');
            }),
            findsNWidgets(96),
          );
          expect(_cell(1, '+0,1'), findsOneWidget);
          expect(_cell(7, '+10,1'), findsOneWidget);
          expect(_cell(96, '−7,9'), findsOneWidget);
        }

        checkGrid();
        await _tap(t, _key('show-all-groups'));
        expect(_key('relative-cell-96').hitTestable(), findsOneWidget);
        await _tap(t, _key('relative-cell-96'));
        await _tap(t, _key('back-to-map'));
        expect(_summary('№96'), findsOneWidget);
        expect(_key('show-all-groups').hitTestable(), findsOneWidget);
        await _tap(t, _key('relative-cell-1'));
        expect(_summary('№1'), findsOneWidget);
        expect(_summary('+0,1 мВ'), findsOneWidget);
        for (final n in [2, 8, 76, 96, 2]) {
          await _tap(t, _key('relative-min'));
          expect(_summary('№$n'), findsWidgets);
        }
        await _tap(t, _key('open-pack-plan'));
        checkGrid();
        expect(_summary('№2'), findsWidgets);
        for (final n in [7, 80, 7]) {
          await _tap(t, _key('relative-max'));
          expect(_summary('№$n'), findsWidgets);
          expect(_summary('+10,1 мВ'), findsWidgets);
        }
        await _tap(t, _key('close-pack-plan'));
        expect(_summary('№7'), findsWidgets);
        await _tap(t, find.text('Разбаланс'));
        expect(_key('relative-summary'), findsNothing);
        expect(_key('relative-cell-1'), findsNothing);
        await t.pumpWidget(const SizedBox());
        session.dispose();
      },
    );
  }

  testWidgets(
    'Stale, incomplete and equal frames keep relative grid geometry',
    (t) async {
      final run = BatteryRun(kind: RunKind.scan, start: DateTime.now())
        ..add(DateTime.now(), _sample());
      final session = LeafSession()
        ..enableAuto(false)
        ..reading = run
        ..phase = LinkPhase.connected;
      await _show(t, session, 62);
      await _tap(t, _key('relative-cell-7'));
      final header = t.getRect(_key('relative-summary'));
      final tile = t.getRect(_key('relative-cell-7'));

      Future<void> refresh() async {
        await t.pump(const Duration(seconds: 1));
        expect(t.takeException(), isNull);
        expect(t.getRect(_key('relative-summary')), header);
        expect(t.getRect(_key('relative-cell-7')), tile);
      }

      session.cellsStale = true;
      await refresh();
      expect(_summary('3897,9 мВ'), findsNothing);
      expect(_cell(7, '—'), findsOneWidget);
      expect(_cell(96, '—'), findsOneWidget);

      session.cellsStale = false;
      run.values.remove('cell30');
      await refresh();
      expect(_cell(7, '—'), findsOneWidget);
      expect(_summary('18 мВ'), findsNothing);

      run.add(DateTime.now(), {
        for (int i = 0; i < 96; i++) 'cell$i': 3950,
        'delta': 0,
      });
      await refresh();
      expect(_summary('№7'), findsWidgets);
      expect(_summary('0,0 мВ'), findsWidgets);
      expect(_cell(7, '0,0'), findsOneWidget);
      expect(_cell(96, '0,0'), findsOneWidget);

      run.add(DateTime.now(), _sample());
      await refresh();
      expect(_summary('№7'), findsWidgets);
      expect(_cell(7, '+10,1'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      session.dispose();
    },
  );
}
