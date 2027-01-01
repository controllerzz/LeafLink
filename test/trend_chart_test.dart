import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/theme.dart';
import 'package:leaf_link/trend_chart.dart';

Future<Rect> _show(
  WidgetTester t,
  List<({int x, num value})> points, {
  bool connect = true,
  double width = 300,
  double textScale = 1,
  ValueChanged<int>? onPick,
}) async {
  int index = points.isEmpty ? 0 : points.length - 1;
  await t.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: SingleChildScrollView(
            child: Column(
              children: [
                SizedBox(
                  width: width,
                  child: StatefulBuilder(
                    builder: (_, update) => TrendChart(
                      points: points,
                      selected: index,
                      accent: orange,
                      connect: connect,
                      onSelect: (i) {
                        update(() => index = i);
                        onPick?.call(i);
                      },
                      formatX: (x) => x.toString().padLeft(10, '0'),
                      formatY: (v) => v.toStringAsFixed(0),
                    ),
                  ),
                ),
                const SizedBox(height: 1200),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  return t.getRect(find.byType(TrendChart));
}

void main() {
  testWidgets(
    'Labels and height stay stable for a single point and a flat series',
    (t) async {
      final empty = await _show(t, []);
      final one = await _show(t, [(x: 40000, value: 8200)]);
      expect(one.height, empty.height);
      expect(find.text('0000040000'), findsOneWidget);
      expect(find.text('8200'), findsOneWidget);
      final flat = await _show(
        t,
        [(x: 0, value: 1000000), (x: 234, value: 1000000)],
        width: 220,
        textScale: 2,
      );
      expect(flat.height, one.height);
      expect(find.text('1000000'), findsOneWidget);
      expect(find.text('0000000000'), findsOneWidget);
      expect(find.text('0000000234'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('Select by actual elapsed time with tap and horizontal swipe', (
    t,
  ) async {
    final chosen = <int>[];
    const base = 1798628400000000;
    final r = await _show(
      t,
      [
        (x: base, value: 97),
        (x: base + 1, value: 90),
        (x: base + 100, value: 85),
      ],
      width: 550,
      onPick: chosen.add,
    );
    expect(find.text('97'), findsOneWidget);
    expect(find.text('85'), findsOneWidget);
    await t.tapAt(r.centerLeft + const Offset(3, 0));
    await t.pump();
    expect(chosen.last, 0);
    await t.tapAt(r.centerLeft + Offset(r.width * .30, 0));
    await t.pump();
    expect(chosen.last, 1);
    // A uniform distribution by index would still select the middle point.
    await t.tapAt(r.centerLeft + Offset(r.width * .63, 0));
    await t.pump();
    expect(chosen.last, 2);
    await t.dragFrom(
      r.centerRight - const Offset(3, 0),
      Offset(-r.width + 6, 0),
    );
    await t.pumpAndSettle();
    expect(chosen.last, 0);
    await t.dragFrom(r.centerLeft + const Offset(3, 0), Offset(r.width - 6, 0));
    await t.pumpAndSettle();
    expect(chosen.last, 2);
  });

  for (final connect in [true, false]) {
    testWidgets(
      'Mileage duplicates can be picked separately (connect=$connect)',
      (t) async {
        final chosen = <int>[];
        final r = await _show(
          t,
          [
            (x: 1, value: 96),
            (x: 2, value: 91),
            (x: 2, value: 98),
            (x: 3, value: 93),
          ],
          connect: connect,
          onPick: chosen.add,
        );
        await t.tapAt(r.topCenter + const Offset(0, 12));
        await t.pump();
        expect(chosen.last, 2);
        await t.tapAt(r.bottomCenter - const Offset(0, 36));
        await t.pump();
        expect(chosen.last, 1);
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'All measurements can share one mileage, vertical swipe scrolls the page',
    (t) async {
      final chosen = <int>[];
      final r = await _show(t, [
        (x: 3, value: 45),
        (x: 3, value: 91),
        (x: 3, value: 80),
      ], onPick: chosen.add);
      expect(find.text('0000000003'), findsOneWidget);
      await t.tapAt(r.topCenter + const Offset(0, 12));
      await t.pump();
      expect(chosen.last, 1);
      await t.tapAt(r.bottomCenter - const Offset(0, 36));
      await t.pump();
      expect(chosen.last, 0);
      chosen.clear();
      await t.dragFrom(r.center, const Offset(0, -70));
      await t.pumpAndSettle();
      expect(chosen, isEmpty);
      expect(t.getRect(find.byType(TrendChart)).top, lessThan(r.top));
    },
  );
}
