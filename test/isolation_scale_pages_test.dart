import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/glass.dart';
import 'package:leaf_link/isolation_scale.dart';
import 'package:leaf_link/main.dart';
import 'package:leaf_link/run_details.dart';
import 'package:leaf_link/session.dart';

BatteryRun _reading(num? kohm, {bool cells = false}) => BatteryRun(
  kind: RunKind.scan,
  start: DateTime(2026, 12, 17, 15, 20),
  complete: true,
  values: {
    'volts': 366.2,
    'soc': 72.5,
    'soh': 87.62,
    'hx': 92.15,
    'resistance': ?kohm,
    if (cells) ...{
      'delta': 9,
      for (int i = 0; i < 96; i++) 'cell$i': 3800 + i % 10,
    },
  },
  pages: {if (kohm == null) '2105': '6105${'00' * 24}03FF${'00' * 51}'},
);

void main() {
  Future<LeafSession> open(
    WidgetTester tester,
    BatteryRun run, {
    Size size = const Size(320, 740),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final s = LeafSession()
      ..enableAuto(false)
      ..batteryRecords.addAll([
        run,
        BatteryRun(
          kind: RunKind.manual,
          start: DateTime(2024),
          values: {'resistance': 9500},
        ),
      ]);
    await tester.pumpWidget(LeafApp(session: s));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Батарея').last);
    await tester.pumpAndSettle();
    await Scrollable.ensureVisible(
      tester.element(find.byKey(const ValueKey('battery-isolation'))),
      alignment: .5,
    );
    await tester.pumpAndSettle();
    return s;
  }

  void checkScale(
    WidgetTester tester,
    double? mohm,
    String? text,
    Color color,
  ) {
    final scale = find.byType(IsolationScale);
    expect(scale, findsOneWidget);
    expect(tester.widget<IsolationScale>(scale).mohm, mohm);
    expect(find.text('250 кОм'), findsOneWidget);
    expect(find.text('500 кОм'), findsOneWidget);
    if (text == null) {
      expect(find.textContaining('МОм'), findsNothing);
    } else {
      final reading = find.text(text);
      expect(find.textContaining('МОм'), findsOneWidget);
      expect(tester.widget<Text>(reading).style?.color, color);
      expect(
        tester.getBottomLeft(reading).dy,
        lessThan(tester.getTopLeft(scale).dy),
      );
    }
    expect(tester.takeException(), isNull);
  }

  testWidgets(
    'insulation is reachable below SOH and above all cells on a compact screen',
    (tester) async {
      await open(
        tester,
        _reading(250, cells: true),
        size: const Size(320, 640),
      );
      checkScale(tester, .250, '0,250 МОм', IsolationZone.low.ink);
      final bottom = tester.getBottomLeft(find.byType(IsolationScale)).dy;
      expect(bottom, greaterThan(tester.getBottomLeft(find.text('SOH')).dy));
      expect(
        bottom,
        lessThan(tester.getTopLeft(find.text('Напряжение ячеек')).dy),
      );
      expect(
        bottom,
        lessThanOrEqualTo(tester.getTopLeft(find.byType(GlassNavigation)).dy),
      );
      await tester.tap(find.byKey(const ValueKey('battery-isolation')));
      await tester.pumpAndSettle();
      expect(find.textContaining('P0AA6'), findsOneWidget);
      expect(find.textContaining('P0AA6 проверьте VCM'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final (kohm, zone, summary, detail) in [
    (250.0, IsolationZone.low, '0,250 МОм', '0,25 МОм'),
    (375.0, IsolationZone.middle, '0,375 МОм', '0,375 МОм'),
    (500.0, IsolationZone.high, '0,500 МОм', '0,5 МОм'),
    (null, null, null, null),
  ]) {
    testWidgets(
      'same division and unit after changing tabs and opening details for $kohm kOhm',
      (tester) async {
        final run = _reading(kohm);
        final s = await open(tester, run);
        final mohm = kohm == null ? null : kohm / 1000;
        final ink = zone?.ink ?? isolationInk(null);
        checkScale(tester, mohm, summary, ink);
        await tester.tap(find.text('Авто').last);
        await tester.pumpAndSettle();
        expect(find.byType(IsolationScale), findsNothing);
        await tester.tap(find.text('Батарея').last);
        await tester.pumpAndSettle();
        checkScale(tester, mohm, summary, ink);
        final context = tester.element(find.text('Сопротивление изоляции'));
        final route = showRun(context, s, run);
        await tester.pumpAndSettle();
        checkScale(tester, mohm, detail, ink);
        if (kohm == null) expect(find.text('Нет замера'), findsOneWidget);
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        await route;
      },
    );
  }
}
