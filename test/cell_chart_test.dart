import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/cell_chart.dart';

const _bars = ValueKey('cell-bars');
const _boundary = ValueKey('plot-test');

Future<void> showChart(
  WidgetTester tester,
  List<int> cells, {
  double width = 320,
  double scale = 1,
}) async {
  tester.view.physicalSize = Size(width, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(platform: TargetPlatform.iOS),
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 34),
            children: [
              RepaintBoundary(
                key: _boundary,
                child: CellChart(
                  key: const ValueKey('current-reading'),
                  height: 112,
                  millivolts: cells,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

List<int> _ties() => List.filled(96, 3800)
  ..[3] = 3792
  ..[95] = 3792
  ..[4] = 3808
  ..[80] = 3808;

Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('The legend explains the same voltage colors in both modes', (
    tester,
  ) async {
    final low = find.text('Ниже среднего');
    final high = find.text('Выше среднего');
    final legend = find.bySemanticsLabel(
      RegExp('Синий цвет означает напряжение'),
    );
    for (final width in [280.0, 320.0, 402.0]) {
      await showChart(tester, _ties(), width: width, scale: 1.6);
      for (final mode in ['мВ', '± от среднего']) {
        await tap(tester, find.text(mode));
        expect(legend, findsOneWidget);
        final ramp = find.descendant(
          of: legend,
          matching: find.byType(DecoratedBox),
        );
        final decoration =
            tester.widget<DecoratedBox>(ramp).decoration as BoxDecoration;
        expect(decoration.gradient!.colors, const [
          Color(0xff1466c3),
          Color(0xff849199),
          Color(0xffd55109),
        ]);
        expect(
          tester.widget<Text>(low).style?.color,
          decoration.gradient!.colors.first,
        );
        expect(
          tester.widget<Text>(high).style?.color,
          decoration.gradient!.colors.last,
        );
        expect(tester.getRect(low).right, lessThan(tester.getRect(ramp).left));
        expect(
          tester.getRect(high).left,
          greaterThan(tester.getRect(ramp).right),
        );
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('Both extremes cycle through every matching group and wrap', (
    tester,
  ) async {
    await showChart(tester, _ties());
    expect(find.text('Минимум №4'), findsOneWidget);
    expect(find.text('Максимум №5'), findsOneWidget);
    expect(find.text('16 мВ'), findsOneWidget);
    expect(find.text('1/2'), findsNWidgets(2));
    final min = find.byKey(const ValueKey('cell-min'));
    final max = find.byKey(const ValueKey('cell-max'));
    await tap(tester, min);
    expect(find.text('Группа №4'), findsOneWidget);
    expect(find.text('−8 мВ'), findsOneWidget);
    await tap(tester, min);
    expect(find.text('Группа №96'), findsOneWidget);
    expect(find.text('Минимум №96'), findsOneWidget);
    expect(find.text('2/2'), findsOneWidget);
    await tap(tester, min);
    expect(find.text('Группа №4'), findsOneWidget);
    await tap(tester, max);
    expect(find.text('Группа №5'), findsOneWidget);
    expect(find.text('+8 мВ'), findsOneWidget);
    await tap(tester, max);
    expect(find.text('Группа №81'), findsOneWidget);
    expect(find.text('Максимум №81'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Absolute and signed scales use the exact mean and keep the selected group on refresh',
    (tester) async {
      final cells = List.filled(96, 3800)..[95] = 3801;
      await showChart(tester, cells);
      expect(find.text('3800,01 мВ'), findsOneWidget);
      expect(find.text('−0,01 мВ'), findsOneWidget);
      await tap(tester, find.text('± от среднего'));
      expect(find.text('0'), findsOneWidget);
      expect(find.text('+1'), findsOneWidget);
      expect(find.text('−1'), findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('cell-max')));
      expect(find.text('Группа №96'), findsOneWidget);
      expect(find.text('+0,99 мВ'), findsOneWidget);
      cells[95] = 3798;
      cells[8] = 3802;
      await showChart(tester, cells);
      expect(find.text('Группа №96'), findsOneWidget);
      expect(find.text('−2 мВ'), findsOneWidget);
      expect(find.text('Максимум №9'), findsOneWidget);
      expect(find.text('Минимум №96'), findsOneWidget);
      expect(find.text('0'), findsOneWidget);
      await tap(tester, find.text('мВ'));
      expect(find.text('0'), findsNothing);
      expect(find.text('Группа №96'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Center tap, full horizontal drag and arrow steps reach all 96 cells at 320 px',
    (tester) async {
      final cells = List.generate(96, (i) => 3700 + i);
      await showChart(tester, cells);
      await tap(tester, find.byType(CellChart));
      expect(find.textContaining('Группа №'), findsOneWidget);
      expect(find.text('Группа №1'), findsNothing);
      final plot = tester.getRect(find.byKey(_bars));
      for (final i in [0, 23, 47, 71, 95]) {
        await tester.tapAt(
          Offset(plot.left + (i + .5) * plot.width / 96, plot.center.dy),
        );
        await tester.pump();
        expect(find.text('Группа №${i + 1}'), findsOneWidget);
      }
      await tap(tester, find.byTooltip('Следующая группа'));
      expect(find.text('Группа №1'), findsOneWidget);
      await tap(tester, find.byTooltip('Предыдущая группа'));
      expect(find.text('Группа №96'), findsOneWidget);
      final finger = await tester.startGesture(plot.center);
      await finger.moveTo(plot.centerLeft - const Offset(12, 0));
      await tester.pump();
      expect(find.text('Группа №1'), findsOneWidget);
      await finger.moveTo(plot.centerRight + const Offset(12, 0));
      await tester.pump();
      expect(find.text('Группа №96'), findsOneWidget);
      await finger.up();
      await tester.pumpAndSettle();
      expect(find.text('Группа №96'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'All equal and extreme readings fit a narrow screen with larger text',
    (tester) async {
      await showChart(tester, List.filled(96, 3900), scale: 1.6);
      await tap(tester, find.text('± от среднего'));
      expect(find.text('Все группы по 3900 мВ'), findsOneWidget);
      expect(find.text('Ниже среднего'), findsNothing);
      expect(find.text('Выше среднего'), findsNothing);
      expect(find.text('0 мВ'), findsNWidgets(2));
      expect(find.text('0'), findsOneWidget);
      expect(find.byKey(const ValueKey('cell-max')), findsNothing);
      await tap(tester, find.byTooltip('Предыдущая группа'));
      expect(find.text('Группа №96'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await showChart(tester, List.filled(96, 1000)..[95] = 5000, scale: 1.6);
      expect(find.text('4000 мВ'), findsOneWidget);
      expect(find.text('+3958,33 мВ'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Colors follow measured voltage and signed bars lie on opposite sides of zero',
    (tester) async {
      final cells = List.generate(96, (i) => 3800 + (i % 5 - 2) * 4)
        ..[95] = 3800;
      await showChart(tester, cells, width: 452);
      await tap(tester, find.text('± от среднего'));
      final chart = tester.getRect(find.byKey(_boundary));
      final plot = tester.getRect(find.byKey(_bars)).shift(-chart.topLeft);
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(_boundary),
      );
      const ratio = 3.0;
      final pixels = await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: ratio);
        try {
          return (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        } finally {
          image.dispose();
        }
      });
      final stride = (chart.width * ratio).ceil() * 4;
      int channel(int index, int dy, int c) {
        final x = plot.left + plot.width * (index + .5) / 96;
        final y = plot.center.dy + dy;
        return pixels!.getUint8(
          (y * ratio).floor() * stride + (x * ratio).floor() * 4 + c,
        );
      }

      // Same voltage at different horizontal positions uses the same hue.
      expect(channel(5, 12, 2), greaterThan(channel(5, 12, 0)));
      expect(channel(9, -12, 0), greaterThan(channel(9, -12, 2)));
      expect(channel(5, 12, 0), lessThan(channel(6, 12, 0)));
      expect(channel(9, -12, 0), greaterThan(channel(8, -12, 0)));
      expect(channel(5, 12, 2), closeTo(channel(75, 12, 2), 1));
      expect(channel(5, -12, 3), 0);
      expect(channel(9, 12, 3), 0);
      expect(tester.takeException(), isNull);
    },
  );
}
