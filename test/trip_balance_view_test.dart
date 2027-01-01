import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/trip_balance.dart';
import 'package:leaf_link/trip_panel.dart';
import 'package:leaf_link/trip_sag.dart';

final _start = DateTime(2026, 9, 13, 9, 8);
DateTime _at(int seconds) => _start.add(Duration(seconds: seconds));

// Keys are the one-based group numbers visible in the UI.
void _frame(
  BatteryRun run,
  int second,
  Map<int, int> overrides, {
  bool paired = true,
}) {
  final mv = List.generate(96, (i) => overrides[i + 1] ?? 4000);
  run.add(_at(second).add(const Duration(milliseconds: 100)), {
    for (final (i, v) in mv.indexed) 'cell$i': v,
    'delta': mv.reduce(math.max) - mv.reduce(math.min),
  }, cellLoad: paired ? run.loadTrace.points.last : null);
}

BatteryRun _drive([int? kwh]) {
  final run = BatteryRun(kind: RunKind.trip, start: _start, tripLayoutKwh: kwh)
    ..add(_start, {'volts': 380, 'amps': 0})
    ..add(_at(1), {'volts': 350, 'amps': -100});
  // The peak for the whole pack and the 40 kWh MD2 occur at different times.
  _frame(run, 1, {1: 3900, 96: 4100});
  _frame(run, 3, {5: 3970, 8: 4040}, paired: false);
  run.add(_at(7), {'volts': 370, 'amps': -20});
  _frame(run, 7, {2: 3995, 5: 3970, 7: 4010, 8: 3990, 96: 4020});
  return run;
}

Finder _key(String key) => find.byKey(ValueKey(key));

void _inside(String key, String text) {
  expect(
    find.descendant(of: _key(key), matching: find.text(text)),
    findsOneWidget,
  );
}

void _spreads(int? pack, int? module) {
  _inside('peak-pack', pack == null ? '—' : '$pack мВ');
  _inside('peak-module', module == null ? '—' : '$module мВ');
}

void _missingLoad() {
  for (final title in ['Нагрузка', 'Мощность', 'Просадка']) {
    final label = find.descendant(
      of: find.byType(TripBalance),
      matching: find.text(title),
    );
    final field = find.ancestor(of: label, matching: find.byType(Column)).first;
    expect(
      find.descendant(of: field, matching: find.text('—')),
      findsOneWidget,
    );
  }
}

Future<void> _show(WidgetTester t, BatteryRun run, {double scale = 1}) async {
  await t.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData.fromView(t.view)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: TripPanel(run: run),
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

Future<void> _layout(WidgetTester t, String label) async {
  await _tap(t, _key('trip-layout'));
  await _tap(t, find.widgetWithText(PopupMenuItem<int>, label));
}

void _smallScreen(WidgetTester t) {
  t.view.physicalSize = const Size(320, 568);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

void main() {
  testWidgets(
    '40 kWh shortcuts, distinct battery and module peaks, all 96 groups',
    (t) async {
      _smallScreen(t);
      final run = _drive(40);
      await _show(t, run);
      _inside('trip-shortcut-2', '50 мВ');
      _inside('trip-worst-module', 'Макс. MD2');
      _inside('trip-worst-module', '40 мВ');
      await _tap(t, _key('trip-worst-module'));
      expect(find.byType(TripBalance), findsOneWidget);
      expect(find.text('40 кВт·ч'), findsOneWidget);
      expect(find.text('MD2     №5–8'), findsOneWidget);
      expect(_key('trip-md-24'), findsOneWidget);
      _inside('peak-module', 'Внутри MD2');
      _spreads(50, 40);
      _inside('peak-pack', 'Пик  200 мВ');
      _inside('peak-module', 'Пик  70 мВ');
      _inside('trip-group-5', '3970');
      _inside('trip-group-5', '−22,5');
      _inside('trip-group-5', '−29,8');

      await _tap(t, _key('peak-pack'));
      expect(find.text('09:08:01'), findsOneWidget);
      _spreads(200, 0);
      expect(find.text('Мин №1   3900 мВ'), findsOneWidget);
      expect(find.text('Макс №96   4100 мВ'), findsOneWidget);
      expect(find.text('100,0 А'), findsOneWidget);
      expect(find.text('35,0 кВт'), findsOneWidget);
      expect(find.text('30,00 В'), findsOneWidget);

      await _tap(t, _key('peak-module'));
      expect(find.text('09:08:03'), findsOneWidget);
      _spreads(70, 70);
      _missingLoad();
      await _tap(t, _key('trip-follow'));
      expect(find.text('09:08:07'), findsOneWidget);
      expect(find.text('20,0 А'), findsOneWidget);
      await _tap(t, _key('trip-md-24'));
      _inside('peak-module', 'Внутри MD24');
      _inside('peak-module', 'Пик  100 мВ');
      _spreads(50, 20);
      expect(find.text('MD24     №93–96'), findsOneWidget);
      _inside('trip-group-96', '+15,0');
      _inside('trip-group-96', '+20,2');

      await _tap(t, find.text('Все 96'));
      expect(_key('relative-grid'), findsOneWidget);
      final keys = t.allWidgets.map((w) => w.key).whereType<ValueKey<String>>();
      expect(
        keys.map((k) => k.value).where((v) => v.startsWith('relative-cell-')),
        [for (var n = 1; n <= 96; n++) 'relative-cell-$n'],
      );
      _inside('relative-cell-5', '−29,8');
      await _tap(t, _key('relative-cell-2'));
      _inside('peak-module', 'Внутри MD1');
      _spreads(50, 5);
      _inside('back-to-map', '3,995 В');
      await _tap(t, find.text('Модули'));
      expect(find.text('MD1     №1–4'), findsOneWidget);
      await _tap(t, find.text('Батарея'));
      await _tap(t, _key('trip-shortcut-2'));
      expect(_key('relative-grid'), findsOneWidget);
      await _tap(t, find.text('Батарея'));
      await _tap(t, _key('trip-shortcut-1'));
      expect(find.byType(TripSag), findsOneWidget);
      await _tap(t, find.text('Ячейки'));
      expect(_key('relative-grid'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'saved 62 kWh trip restores module ranges, peak load and time on a small screen',
    (t) async {
      _smallScreen(t);
      final run = _drive(62)..finish(byUser: true, at: _at(9));
      final saved = BatteryRun.fromJson(jsonDecode(jsonEncode(run.toJson())));
      await _show(t, saved, scale: 1.25);
      await _tap(t, find.text('Ячейки'));
      expect(find.text('Последний замер'), findsOneWidget);
      expect(find.text('62 кВт·ч'), findsOneWidget);
      expect(_key('trip-md-16'), findsOneWidget);
      expect(_key('trip-md-17'), findsNothing);
      expect(find.text('MD1     №1–7'), findsOneWidget);
      _inside('trip-group-5', '−26,4');
      _spreads(50, 40);
      await _tap(t, _key('trip-md-2'));
      expect(find.text('MD2     №8–14'), findsOneWidget);
      _spreads(50, 10);
      _inside('peak-module', 'Пик  40 мВ');
      await _tap(t, _key('trip-md-7'));
      expect(find.text('MD7     №31–39'), findsOneWidget);
      _spreads(50, 0);
      await _tap(t, _key('trip-md-16'));
      expect(find.text('MD16     №90–96'), findsOneWidget);
      await _tap(t, _key('peak-module'));
      _spreads(200, 100);
      expect(find.text('09:08:01'), findsOneWidget);
      expect(find.text('100,0 А'), findsOneWidget);
      expect(find.text('30,00 В'), findsOneWidget);
      await _tap(t, find.text('Изоляция'));
      expect(find.byType(TripBalance), findsNothing);
      await _tap(t, find.text('Ячейки'));
      _inside('peak-module', 'Внутри MD16');
      expect(find.text('09:08:01'), findsOneWidget);
      await _tap(t, _key('trip-follow'));
      expect(find.text('09:08:07'), findsOneWidget);
      _spreads(50, 20);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'unknown layout offers only the grid until a manual choice and leaves the trip untouched',
    (t) async {
      _smallScreen(t);
      final run = _drive();
      final original = jsonEncode(run.toJson());
      await _show(t, run, scale: 1.25);
      await _tap(t, find.text('Ячейки'));
      expect(find.text('Выбрать батарею'), findsOneWidget);
      expect(_key('relative-grid'), findsOneWidget);
      expect(_key('trip-md-1'), findsNothing);
      _spreads(50, null);
      await _layout(t, '40 кВт·ч');
      _inside('peak-module', 'Внутри MD2');
      _spreads(50, 40);
      await _tap(t, _key('trip-md-24'));
      await _layout(t, '62 кВт·ч');
      _inside('peak-module', 'Внутри MD16');
      _spreads(50, 20);
      await _layout(t, 'Авто');
      expect(_key('relative-grid'), findsOneWidget);
      _spreads(50, null);
      expect(run.estimatedKwh, isNull);
      expect(jsonEncode(run.toJson()), original);
    },
  );

  testWidgets(
    'pause hides live values, timeline selects real frames without borrowing load',
    (t) async {
      _smallScreen(t);
      final run = _drive(40);
      await _show(t, run);
      await _tap(t, find.text('Ячейки'));
      run.pauseForReconnect(_at(8));
      await _show(t, run);
      expect(find.text('На паузе'), findsOneWidget);
      _spreads(null, null);
      _missingLoad();
      final chart = _key('trip-spread-chart');
      await t.ensureVisible(chart);
      await t.pumpAndSettle();
      final rect = t.getRect(chart);
      await t.tapAt(rect.centerLeft + const Offset(30, 0));
      await t.pumpAndSettle();
      expect(find.text('09:08:01'), findsOneWidget);
      expect(find.text('100,0 А'), findsOneWidget);
      await t.tapAt(rect.center);
      await t.pumpAndSettle();
      expect(find.text('09:08:03'), findsOneWidget);
      _spreads(70, 70);
      _missingLoad();
      await _tap(t, _key('trip-follow'));
      expect(find.text('На паузе'), findsOneWidget);
      run.resumeAfterReconnect(_at(10));
      _frame(run, 11, {5: 3910}, paired: false);
      await _show(t, run);
      _spreads(90, 90);
      _inside('peak-module', 'Пик  90 мВ');
      expect(find.text('09:08:11'), findsOneWidget);
      _missingLoad();
      run.add(_at(17), {'volts': 360, 'amps': -30});
      await _show(t, run);
      expect(find.text('Нет замера 96 групп'), findsOneWidget);
      _spreads(null, null);
      _inside('peak-pack', 'Пик  200 мВ');
      _missingLoad();
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'a legacy trip with power samples cannot show a fictional cell history',
    (t) async {
      _smallScreen(t);
      final run = BatteryRun(
        kind: RunKind.trip,
        start: _start,
        tripLayoutKwh: 40,
      )..add(_at(1), {'volts': 360, 'amps': -15});
      await _show(t, run);
      await _tap(t, find.text('Ячейки'));
      expect(find.text('Пока нет полных замеров'), findsOneWidget);
      _spreads(null, null);
      _missingLoad();
      run.finish(byUser: true, at: _at(2));
      final saved = BatteryRun.fromJson(run.toJson());
      await _show(t, saved);
      expect(_key('trip-shortcut-2'), findsNothing);
      await _tap(t, find.text('Ячейки'));
      expect(
        find.text('В этой поездке нет сохранённых замеров 96 групп.'),
        findsOneWidget,
      );
      expect(_key('trip-spread-chart'), findsNothing);
    },
  );
}
