import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/chart_gaps.dart';
import 'package:leaf_link/glass.dart';
import 'package:leaf_link/graphs.dart';
import 'package:leaf_link/load_chart.dart';
import 'package:leaf_link/trip_balance.dart';
import 'package:leaf_link/trip_panel.dart';
import 'package:leaf_link/trip_plots.dart';
import 'package:leaf_link/trip_sag.dart';

class _Canvas implements Canvas {
  final gaps = <Path>[];
  final fills = <Rect>[];
  final colors = <Color>[];
  final shaded = <bool>[];

  @override
  void drawPath(Path path, Paint paint) {
    if (paint.style == PaintingStyle.fill) {
      fills.add(path.getBounds());
    } else if (paint.color.a < 1) {
      gaps.add(Path.from(path));
      colors.add(paint.color);
      shaded.add(paint.shader != null);
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

_Canvas _render(WidgetTester t, Finder root) {
  final canvas = _Canvas();
  final plots = find.descendant(of: root, matching: find.byType(CustomPaint));
  for (final element in plots.evaluate()) {
    final widget = element.widget as CustomPaint;
    widget.painter?.paint(canvas, element.size!);
  }
  return canvas;
}

void main() {
  final start = DateTime(2026, 8, 1, 13);
  DateTime at(int seconds) => start.add(Duration(seconds: seconds));
  Finder key(String id) => find.byKey(ValueKey(id));

  BatteryRun drive() {
    final run = BatteryRun(kind: RunKind.trip, start: start);
    for (final i in [0, 1, 5, 6]) {
      if (i == 5) {
        run.pauseForReconnect(at(2));
        run.resumeAfterReconnect(at(5));
      }
      run.add(at(i), {
        'volts': 380 - i,
        'amps': -10 - i,
        'speed': 30 + i,
        'resistance': i < 5 ? 600 : 220,
        'soc': 80 - i,
        'temp': 24 + i,
        'delta': 10 + i,
        for (var c = 0; c < 96; c++) 'cell$c': c == 0 ? 3810 + i : 3800,
      });
    }
    return run;
  }

  Future<void> mount(WidgetTester t, Widget child) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(width: 350, child: child),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  test('Dashes follow the slope and remain separate on short, flat gaps', () {
    final canvas = _Canvas();
    final stroke = Paint()
      ..color = const Color(0xff1466c3)
      ..strokeWidth = 2;
    final gaps = ChartGaps()..add(Offset.zero, Offset.zero);
    gaps.paint(canvas, stroke);
    expect(canvas.gaps, isEmpty);
    gaps
      ..add(Offset.zero, const Offset(24, 32))
      ..add(const Offset(30, 7), const Offset(36, 7))
      ..paint(canvas, stroke);
    final metrics = canvas.gaps.single.computeMetrics().toList();
    expect(metrics, hasLength(7));
    expect(metrics.take(5).map((m) => m.length), everyElement(closeTo(4, .01)));
    expect(metrics.last.length, closeTo(1.5, .01));
    expect(canvas.colors.single.a, closeTo(.62, .01));
    expect(stroke.color.a, 1);
    expect(stroke.strokeWidth, 2);
  });

  testWidgets('Live and restored load lanes only connect observed endpoints', (
    t,
  ) async {
    final run = drive();
    for (final r in [run, BatteryRun.fromJson(run.toJson())]) {
      final before = r.toJson();
      await mount(t, LoadChart(run: r, live: identical(r, run)));
      final canvas = _render(t, key('load-plots'));
      expect(canvas.gaps, hasLength(4));
      expect(canvas.colors.toSet(), hasLength(4));
      for (final path in canvas.gaps) {
        expect(path.computeMetrics().length, greaterThan(8));
        expect(path.getBounds().left, greaterThan(39));
        expect(path.getBounds().right, lessThan(343));
      }
      expect(canvas.fills, hasLength(6));
      expect(
        canvas.fills.any((rect) => rect.left < 175 && rect.right > 175),
        isFalse,
      );
      expect(r.speedAt(at(3)), isNull);
      expect(r.toJson(), before);
    }
  });

  testWidgets('No dashes until reconnection supplies a new reading', (t) async {
    final r = BatteryRun(kind: RunKind.trip, start: start)
      ..add(at(0), {'volts': 380, 'amps': 0})
      ..add(at(1), {'volts': 375, 'amps': -15})
      ..pauseForReconnect(at(2));
    await mount(t, LoadChart(run: r, live: true));
    expect(_render(t, key('load-plots')).gaps, isEmpty);
    r
      ..resumeAfterReconnect(at(4))
      ..add(at(4), {'volts': 375, 'amps': -15});
    await mount(t, LoadChart(run: r, live: true));
    final paths = _render(t, key('load-plots')).gaps;
    expect(paths, hasLength(3));
    expect(paths.every((p) => p.getBounds().height == 0), isTrue);
  });

  testWidgets('Insulation and power keep separate breaks and colours', (
    t,
  ) async {
    final r = drive()
      ..add(at(7), {'volts': 375, 'amps': -5})
      ..add(at(8), {'volts': 375, 'amps': -10, 'resistance': 400});
    await mount(t, TripPanel(run: r, live: false));
    t.widget<GlassTabs>(find.byType(GlassTabs).first).changed(3);
    await t.pumpAndSettle();
    final plot = _render(t, key('isolation-chart'));
    expect(plot.shaded, [true, false]);
    expect(
      plot.gaps.first.getBounds().right,
      greaterThan(plot.gaps.last.getBounds().right),
    );
    expect(r.isolationTrace[r.isolationTrace.length - 2].mohm, isNull);
  });

  testWidgets(
    'Combined plot, load timeline and both cell series mark a short disconnect',
    (t) async {
      final r = drive();
      await t.pumpWidget(MaterialApp(home: TripPlots(run: r)));
      expect(_render(t, key('chart-overlaid')).gaps, hasLength(4));
      await mount(t, TripSag(run: r, live: false));
      t.widget<GlassTabs>(find.byType(GlassTabs).first).changed(1);
      await t.pumpAndSettle();
      expect(_render(t, key('sag-timeline')).gaps, hasLength(2));
      await mount(
        t,
        TripBalance(
          run: r,
          live: false,
          selection: TripSelection()..capacity = 62,
        ),
      );
      expect(_render(t, key('trip-spread-chart')).gaps, hasLength(2));
    },
  );

  testWidgets(
    'Battery graphs use the recorded pause even for a short interval',
    (t) async {
      await t.binding.setSurfaceSize(const Size(390, 1200));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final r = BatteryRun(kind: RunKind.trip, start: start)
        ..add(at(0), {'soc': 85, 'temp': 30})
        ..pauseForReconnect(at(1))
        ..resumeAfterReconnect(at(3))
        ..add(at(3), {'soc': 84, 'temp': 30});
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GraphsPage(voltage: const [], battery: r),
          ),
        ),
      );
      expect(_render(t, find.byType(GraphsPage)).gaps, hasLength(2));
    },
  );
}
