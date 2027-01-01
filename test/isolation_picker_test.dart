import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_page.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/glass.dart';
import 'package:leaf_link/isolation_scale.dart';
import 'package:leaf_link/vehicle_view.dart';
import 'package:leaf_link/cell_chart.dart';
import 'package:leaf_link/run_details.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/settings.dart';

class _Session extends LeafSession {
  void refresh() => notifyListeners();
}

final _date = DateTime(2026, 2, 1);
const _measurement = <String, num>{'isolation': 901, 'resistance': 4981.432};

BatteryRun _reading({IsolationSource source = IsolationSource.lbc}) =>
    BatteryRun(
      start: _date,
      kind: RunKind.scan,
      isolationSource: source,
      values: {..._measurement},
    );

Widget _summary(LeafSession s) => BatteryPage(session: s, charts: () {});

Finder get _insulation => find.byKey(const ValueKey('battery-isolation'));

Future<void> _display(
  WidgetTester tester,
  LeafSession s,
  Widget Function() child, {
  double height = 740,
}) async {
  tester.view.physicalSize = Size(320, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ListenableBuilder(
          listenable: s,
          builder: (context, _) => child(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await Scrollable.ensureVisible(tester.element(finder), alignment: .5);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Finder _choice(String label) => find.descendant(
  of: find.byType(IsolationPicker),
  matching: find.text(label),
);

IsolationScale _scale(WidgetTester tester) =>
    tester.widget<IsolationScale>(find.byType(IsolationScale));

void main() {
  testWidgets('choose a source before connecting, without changing history', (
    tester,
  ) async {
    final s = _Session()..batteryRecords.add(_reading());
    addTearDown(s.dispose);
    await _display(tester, s, () => AdapterSheet(session: s), height: 600);
    expect(_choice('LBC'), findsOneWidget);
    await _tap(tester, _choice('VCM'));
    expect(s.isolationSource, IsolationSource.vcm);
    expect(
      tester
          .widget<GlassTabs>(
            find.descendant(
              of: find.byType(IsolationPicker),
              matching: find.byType(GlassTabs),
            ),
          )
          .selected,
      1,
    );
    expect(s.phase, LinkPhase.idle);
    await _display(tester, s, () => _summary(s));
    expect(find.text('LBC 901'), findsOneWidget);
    await _tap(tester, _insulation);
    expect(find.byType(IsolationPicker), findsNothing);
    expect(find.textContaining('Код LBC 901'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('live switch clears both the sheet and the underlying scale', (
    tester,
  ) async {
    final run = _reading();
    final s = _Session()
      ..phase = LinkPhase.connected
      ..reading = run;
    addTearDown(s.dispose);
    await _display(tester, s, () => _summary(s));
    await _tap(tester, _insulation);
    await _tap(tester, _choice('VCM'));
    expect(run.isolationSource, IsolationSource.vcm);
    expect(find.textContaining('МОм'), findsNothing);
    expect(find.text('Нет замера'), findsWidgets);
    expect(find.textContaining('LBC 901'), findsNothing);
    run.isolationUnavailable = false;
    run.values.addAll(_measurement);
    s.refresh();
    await tester.pumpAndSettle();
    expect(find.textContaining('Код VCM 901'), findsOneWidget);
    expect(find.text('4,981 МОм'), findsWidgets);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('VCM 901'), findsOneWidget);
    expect(_scale(tester).source, IsolationSource.vcm);
    expect(tester.takeException(), isNull);
  });

  for (final missing in [true, false]) {
    testWidgets('no fallback for VCM ${missing ? "NO DATA" : "03 FF"}', (
      tester,
    ) async {
      final current = BatteryRun(
        kind: RunKind.scan,
        start: _date,
        isolationSource: IsolationSource.vcm,
        pages: {'2101': '6101', if (!missing) '22124F': '62124F03FF'},
        values: {if (!missing) 'isolation': 1023},
      )..isolationUnavailable = missing;
      final s = _Session()
        ..selectIsolationSource(IsolationSource.vcm)
        ..phase = LinkPhase.connected
        ..batteryRecords.add(_reading())
        ..reading = current;
      addTearDown(s.dispose);
      await _display(tester, s, () => _summary(s));
      expect(_scale(tester).mohm, isNull);
      expect(find.text('Нет замера'), findsOneWidget);
      expect(find.text('VCM'), findsOneWidget);
      expect(find.textContaining('1023'), findsNothing);
      expect(find.textContaining('МОм'), findsNothing);
      await _tap(tester, _insulation);
      expect(_choice('VCM'), findsOneWidget);
      expect(find.textContaining('МОм'), findsNothing);
      expect(find.textContaining('1023'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      final closed = showRun(
        tester.element(find.byType(BatteryPage)),
        s,
        current,
      );
      await tester.pumpAndSettle();
      expect(find.text('По данным VCM'), findsOneWidget);
      expect(find.text('Нет замера'), findsOneWidget);
      expect(find.text('Код LBC'), findsNothing);
      expect(find.text('Амплитуда Vpp'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await closed;
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a trip locks the controller and keeps it for past points', (
    tester,
  ) async {
    final trip =
        BatteryRun(
            kind: RunKind.trip,
            start: _date,
            isolationSource: IsolationSource.vcm,
          )
          ..add(_date, {'volts': 365, 'amps': -15, ..._measurement})
          ..add(_date.add(const Duration(seconds: 2)), {
            'volts': 360,
            'amps': -32,
          });
    final s = _Session()
      ..selectIsolationSource(IsolationSource.vcm)
      ..phase = LinkPhase.connected
      ..reading = trip;
    addTearDown(s.dispose);
    await _display(tester, s, () => AdapterSheet(session: s));
    expect(find.text('Изоляция, VCM'), findsOneWidget);
    expect(_choice('LBC'), findsNothing);
    await _display(
      tester,
      s,
      () => VehicleView(session: s, settings: () {}),
      height: 1700,
    );
    expect(_scale(tester).source, IsolationSource.vcm);
    await _tap(tester, find.text('Изоляция'));
    expect(find.text('VCM'), findsOneWidget);
    expect(find.byType(IsolationPicker), findsNothing);
    await _tap(tester, find.text('Минимум'));
    expect(_scale(tester).mohm, closeTo(4.981432, .000001));
    expect(find.text('VCM'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('history and years keep the source of each measurement', (
    tester,
  ) async {
    final saved = _reading(source: IsolationSource.vcm);
    final s = _Session()
      ..batteryRecords.addAll([
        saved,
        BatteryRun(
          kind: RunKind.scan,
          start: DateTime(2025),
          values: {..._measurement},
        ),
      ]);
    addTearDown(s.dispose);
    await _display(tester, s, () => BatteryPage(session: s), height: 1100);
    expect(find.text('VCM 901'), findsOneWidget);
    await _tap(tester, find.text('По годам'));
    await _tap(tester, find.text('SOH'));
    await _tap(tester, find.text('Сопротивление изоляции').last);
    expect(find.text('VCM'), findsOneWidget);
    expect(find.text('LBC'), findsOneWidget);
    await _tap(tester, find.text('Сеансы'));
    await _tap(tester, find.textContaining('Изоляция VCM'));
    expect(find.text('Код VCM'), findsOneWidget);
    expect(find.text('VCM 901'), findsOneWidget);
    expect(find.text('Код LBC'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a missed 2102 keeps the chosen group and signed scale', (
    tester,
  ) async {
    final run = _reading();
    run.add(DateTime.now(), {
      'delta': 1,
      for (var i = 0; i < 96; i++) 'cell$i': i == 95 ? 3801 : 3800,
    });
    final s = _Session()
      ..phase = LinkPhase.connected
      ..reading = run;
    addTearDown(s.dispose);
    await _display(tester, s, () => _summary(s), height: 700);
    await _tap(tester, find.text('± от среднего'));
    await _tap(tester, find.byKey(const ValueKey('cell-max')));
    for (final stale in [true, false]) {
      s.cellsStale = stale;
      if (!stale) run.values.addAll({'cell95': 3798, 'delta': 2});
      s.refresh();
      await tester.pumpAndSettle();
      expect(
        find.text('Нет обновления'),
        stale ? findsOneWidget : findsNothing,
      );
      final chart = find.byType(CellChart);
      final modes = find.descendant(
        of: chart,
        matching: find.byType(GlassTabs),
      );
      expect(tester.widget<GlassTabs>(modes).selected, 1);
      if (stale) {
        expect(find.text('Нет показаний ячеек'), findsOneWidget);
        expect(tester.widget<CellChart>(chart).millivolts, isEmpty);
      } else {
        expect(find.text('Группа №96'), findsOneWidget);
        expect(
          find.descendant(of: chart, matching: find.text('0')),
          findsOneWidget,
        );
      }
      expect(tester.takeException(), isNull);
    }
  });
}
