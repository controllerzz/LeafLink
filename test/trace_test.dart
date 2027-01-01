import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/graphs.dart';

void main() {
  final start = DateTime(2026, 1, 1, 10);
  BatteryRun run(int count) {
    final r = BatteryRun(start: start, kind: RunKind.ac);
    for (int i = 0; i < count; i++) {
      r.add(start.add(Duration(seconds: i * 2)), {
        'soc': i / 5,
        'temp': -20 + i / 10,
      });
    }
    return r;
  }

  test('Series preserve bounds, recent sample and gaps across restart', () {
    final record = run(301);
    final gap = start.add(const Duration(hours: 1));
    record.add(gap, {'soc': 82.4, 'temp': 24});
    final restored = BatteryRun.fromJson(record.toJson());
    expect(restored.socTrace, record.socTrace);
    expect(restored.tempTrace, record.tempTrace);
    expect(restored.socTrace.length, lessThan(64));
    expect(restored.socTrace.first, (time: start, value: 0.0));
    expect(restored.tempTrace.first, (time: start, value: -20.0));
    expect(restored.socTrace.last, (time: gap, value: 82.4));
    expect(restored.tempTrace.last, (time: gap, value: 24.0));
    expect(restored.socTrace.reversed.elementAt(1).value, 60);
  });
  for (final count in [1, 301]) {
    testWidgets('Real SOC and temperature chart on 320px, $count samples', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GraphsPage(
              voltage: const [],
              battery: run(count),
              sessionTitle: 'Запись',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('SOC'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  }
}
