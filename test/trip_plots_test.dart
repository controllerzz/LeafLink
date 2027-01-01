import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/glass.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/trip_channels.dart';
import 'package:leaf_link/trip_export.dart';
import 'package:leaf_link/trip_plots.dart';
import 'package:leaf_link/trip_speed.dart';

// Inspect the actual projected paths and cursor points, not just the labels.
class _PlotCanvas implements Canvas {
  final paths = <int, Rect>{};
  final markers = <int, Offset>{};

  @override
  void drawPath(Path path, Paint paint) {
    paths[paint.color.toARGB32()] = path.getBounds();
  }

  @override
  void drawCircle(Offset c, double radius, Paint paint) {
    if (paths.containsKey(paint.color.toARGB32())) {
      markers[paint.color.toARGB32()] = c;
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  final start = DateTime(2026, 1, 1, 10);
  DateTime t(int s) => start.add(Duration(seconds: s));
  BatteryRun drive() => BatteryRun(kind: RunKind.trip, start: start)
    ..add(t(0), {'volts': 380, 'amps': 0, 'speed': 0})
    ..missSpeed()
    ..add(t(1), {'volts': 372, 'amps': -20})
    ..add(t(2), {'volts': 360, 'amps': -80, 'speed': 13});
  Finder key(String s) => find.byKey(ValueKey(s));

  testWidgets(
    'Combined constants keep distinct levels, even if another channel begins to vary',
    (tester) async {
      final r = BatteryRun(kind: RunKind.trip, start: start);
      for (var i = 0; i < 3; i++) {
        r.add(t(i), {'volts': 380, 'amps': 0, 'speed': 0});
      }
      final session = LeafSession()..reading = r;
      addTearDown(session.dispose);
      Future<void> show() => tester.pumpWidget(
        MaterialApp(
          home: TripPlots(run: r, session: session),
        ),
      );
      _PlotCanvas render(String id) {
        final plot = find
            .descendant(of: key(id), matching: find.byType(CustomPaint))
            .first;
        final canvas = _PlotCanvas();
        tester
            .widget<CustomPaint>(plot)
            .painter!
            .paint(canvas, tester.getSize(plot));
        return canvas;
      }

      await show();
      final initial = render('chart-overlaid');
      expect(initial.paths, hasLength(4));
      expect(initial.paths.values.map((p) => p.top).toSet(), hasLength(4));
      for (final e in initial.paths.entries) {
        expect(e.value.height, 0);
        expect(e.value.width, greaterThan(0));
        expect(initial.markers[e.key]!.dy, e.value.top);
      }
      expect(
        tester.widget<Text>(key('plot-value-volts')).data,
        startsWith('380'),
      );
      expect(
        tester.widget<Text>(key('plot-value-speed')).data,
        startsWith('0'),
      );
      r.add(t(3), {'volts': 380, 'amps': 0, 'speed': 5});
      await show();
      final next = render('chart-overlaid');
      expect(next.paths[speedColor.toARGB32()]!.height, greaterThan(0));
      for (final color in initial.paths.keys.where(
        (c) => c != speedColor.toARGB32(),
      )) {
        expect(next.paths[color]!.top, initial.paths[color]!.top);
      }
      await tester.tap(key('chart-overlaid'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(key('plot-value-speed')).data,
        startsWith('0'),
      );
      tester.widget<GlassTabs>(find.byType(GlassTabs).first).changed(1);
      await tester.pumpAndSettle();
      final single = render('chart-volts');
      expect(single.paths.values.single.top, closeTo(64, .1));
    },
  );

  testWidgets('Speed lane preserves a gap and a real zero', (tester) async {
    final r = drive();
    for (final i in [0, 1, 2]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SpeedStrip(run: r, at: t(i)),
          ),
        ),
      );
      final text = tester.widget<Text>(key('trip-speed')).data!;
      expect(text, i == 1 ? '—' : startsWith(i == 0 ? '0' : '13'));
    }
  });

  testWidgets('Trip cursor, separate lanes and saved parameter visibility', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final r = drive();
    await tester.pumpWidget(MaterialApp(home: TripPlots(run: r)));
    final chart = key('chart-overlaid');
    expect(chart, findsOneWidget);
    expect(tester.widget<Text>(key('plot-value-speed')).data, startsWith('13'));
    await tester.tap(chart);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(key('plot-time')).data, '10:00:01');
    expect(tester.widget<Text>(key('plot-value-speed')).data, '—');
    tester.widget<GlassTabs>(find.byType(GlassTabs).first).changed(1);
    await tester.pumpAndSettle();
    expect(key('chart-speed'), findsOneWidget);
    await tester.tap(key('plot-settings'));
    await tester.pumpAndSettle();
    expect(key('trip-ecu-block'), findsNothing);
    await tester.tap(key('show-speed'));
    await tester.tap(find.byType(FilledButton).last);
    await tester.pumpAndSettle();
    expect(key('chart-speed'), findsNothing);
    expect(key('chart-volts'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Picker schedules a real numeric ECU parameter for this trip', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final r = drive();
    final s = LeafSession()..reading = r;
    addTearDown(s.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: TripPlots(run: r, session: s),
      ),
    );
    await tester.tap(key('plot-settings'));
    await tester.pumpAndSettle();
    tester.widget<GlassTabs>(find.byType(GlassTabs).first).changed(1);
    final rows = find.byType(CheckboxListTile);
    await tester.pump();
    for (int i = 0; i < 60 && rows.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 35)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(key('trip-ecu-block'), findsOneWidget);
    expect(rows, findsWidgets);
    await tester.tap(rows.first);
    await tester.pump();
    await tester.tap(rows.at(1));
    await tester.pump();
    expect(find.byType(InputChip), findsWidgets);
    await tester.tap(find.byType(FilledButton).last);
    await tester.pumpAndSettle();
    expect(s.tripChannels.length, 2);
    final first = s.tripChannels.first, second = s.tripChannels.last;
    expect(first.live && second.live, isTrue);
    final a = key('plot-value-${first.id}'), b = key('plot-value-${second.id}');
    expect(tester.getCenter(a).dy, lessThan(tester.getCenter(b).dy));
    expect(
      tester.getCenter(b).dy,
      lessThan(tester.getCenter(key('plot-value-speed')).dy),
    );
    final color = tester.widget<Text>(a).style!.color;
    // The second ECU can reply before the first. Its position and color
    // are chosen by the user, not by the order of successful replies.
    r.addChannel(second, t(3), 7);
    r.addChannel(first, t(4), 8);
    await tester.pumpWidget(
      MaterialApp(
        home: TripPlots(run: r, session: s),
      ),
    );
    expect(tester.getCenter(a).dy, lessThan(tester.getCenter(b).dy));
    expect(tester.widget<Text>(a).style!.color, color);
    expect(tester.widget<Text>(a).data, startsWith('8'));
    expect(tester.widget<Text>(b).data, startsWith('7'));
    expect(tester.takeException(), isNull);
  });

  test('Report retains speed breaks and anonymous numeric channel samples', () {
    final c = TripChannel.archived([
      '1',
      '2',
      '797',
      '79A',
      '221102',
      '3',
      '4',
      'VCM',
      'PRIVATE',
      'km/h',
    ])!;
    final r = drive()..addChannel(c, t(3), 91.25);
    final report = TripExport(r);
    expect(report.data()['speed'], [
      [0, 0, 0],
      [2000, 13, 1],
    ]);
    expect(report.data()['channels'], {
      '797 221102 #1': [
        [3000, 91.25, 0],
      ],
    });
    expect(report.csv(), isNot(contains('PRIVATE')));
    expect(report.csv(), contains('91,25'));
  });
}
