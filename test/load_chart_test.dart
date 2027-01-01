import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/graphs.dart';
import 'package:leaf_link/load_chart.dart';
import 'package:leaf_link/measurement_history.dart';

final _start = DateTime(2026, 8, 1, 13);
DateTime _at(num seconds) =>
    _start.add(Duration(microseconds: (seconds * 1e6).round()));
BatteryRun _record([RunKind kind = RunKind.scan]) =>
    BatteryRun(start: _start, kind: kind)
      ..add(_at(0), {'volts': 380, 'amps': 1})
      ..add(_at(.75), {'volts': 350, 'amps': -100})
      ..add(_at(1), {'temp': 23}, packSample: false)
      ..add(_at(4), {'volts': 390, 'amps': 20});

void main() {
  test('paired 2101 samples, raw LBC sign, peak and freshness per key', () {
    for (final kind in [RunKind.trip, RunKind.scan, RunKind.ac, RunKind.dc]) {
      final run = _record(kind);
      expect(run.receivedAt, {'volts': _at(4), 'amps': _at(4), 'temp': _at(1)});
      expect(run.toJson()['timeByField'], {
        'volts': 4000000,
        'amps': 4000000,
        'temp': 1000000,
      });
      final saved = BatteryRun.fromJson(jsonDecode(jsonEncode(run.toJson())));
      expect(saved.receivedAt, run.receivedAt);
      for (final sample in [run, saved]) {
        final trace = sample.loadTrace;
        expect(sample.hasLoadTrace, isTrue);
        expect(trace.points.map((p) => p.time), [_at(0), _at(.75), _at(4)]);
        expect(trace.points.map((p) => p.amps), [1, -100, 20]);
        expect(trace.points.map((p) => p.drawAmps), [-1, 100, -20]);
        expect(trace.points.map((p) => p.kw), [-.38, 35, -7.8]);
        expect(trace.maximum?.time, _at(.75));
        expect(trace.maximum?.reference?.time, _at(0));
        expect(trace.maximum?.sag, 30);
      }
    }
    expect(_record(RunKind.manual).hasLoadTrace, isFalse);
  });

  test(
    'missed, partial, unrelated and delayed samples never borrow other fields',
    () {
      final run = BatteryRun(start: _start, kind: RunKind.trip)
        ..add(_at(0), {'volts': 370, 'amps': 2})
        ..gap()
        ..add(_at(1), {'volts': 360, 'amps': -55})
        ..add(_at(2), {'amps': -25})
        ..add(_at(3), {'volts': 360})
        ..add(_at(4), {'volts': 370, 'amps': 2})
        ..gap(missingPackAt: _at(5))
        ..add(_at(6), {'volts': 355, 'amps': -40})
        ..add(_at(7), {'acWatts': 900}, packSample: false)
        ..add(_at(15), {'volts': 360, 'amps': 2})
        ..gap(missingPackAt: _at(16));
      for (final item in [run, BatteryRun.fromJson(run.toJson())]) {
        final samples = item.loadTrace.points;
        expect(samples, hasLength(9));
        expect(samples[1].joins(samples[0]), isFalse);
        expect(samples[2].volts, isNull);
        expect(samples[2].drawAmps, 25);
        expect(samples[3].drawAmps, isNull);
        expect(samples[3].volts, 360);
        expect(samples[2].kw, isNull);
        expect(samples[3].kw, isNull);
        expect(samples[5].kw, isNull);
        expect(samples[6].joins(samples[5]), isFalse);
        expect(samples[7].joins(samples[6]), isFalse);
        expect(samples.last.kw, isNull);
        expect(item.loadTrace.maximum, isNull);
      }
    },
  );

  test(
    'older logs recover current only from time-matched voltage and power',
    () {
      final raw = _record(RunKind.trip).toJson()..remove('loadSeries');
      final saved = BatteryRun.fromJson(raw);
      expect(saved.loadTrace.maximum?.sag, 30);
      expect(saved.loadTrace.points.map((p) => p.amps), [1, -100, 20]);
      raw['powerSeries'] = [
        [0, -.38],
        [750001, 35],
        [4000000, -7.8],
      ];
      final partial = BatteryRun.fromJson(raw);
      expect(partial.loadTrace.points.map((p) => p.amps), [1, null, 20]);
      expect(partial.loadTrace.maximum, isNull);
      final old = BatteryRun.fromJson(raw..remove('voltageSeries'));
      expect(old.hasLoadTrace, isFalse);
    },
  );

  testWidgets(
    'one cursor for all three graphs, peak focus and follow on 320 pt',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final run = _record();
      Future<void> rebuild() async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ListView(
                padding: const EdgeInsets.all(20),
                children: [LoadChart(run: run, live: true)],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      String? value(String name) =>
          tester.widget<Text>(find.byKey(ValueKey('load-$name'))).data;
      void expectValues(String volts, String amps, String kw) {
        expect(value('voltage'), volts);
        expect(value('current'), amps);
        expect(value('power'), kw);
      }

      await rebuild();
      expectValues('390,0 В', '−20,0 А', '−7,8 кВт');
      await tester.tap(find.byKey(const ValueKey('load-peak')));
      await tester.pumpAndSettle();
      expectValues('350,0 В', '100,0 А', '35,0 кВт');
      expect(value('time'), contains('13:00:00,750'));
      run.add(_at(70), {'volts': 365, 'amps': -20});
      await rebuild();
      expectValues('350,0 В', '100,0 А', '35,0 кВт');
      final plot = tester.getRect(find.byKey(const ValueKey('load-plots')));
      await tester.tapAt(plot.topLeft + const Offset(36, 45));
      await tester.pumpAndSettle();
      expectValues('380,0 В', '−1,0 А', '−0,4 кВт');
      await tester.dragFrom(
        plot.centerLeft + const Offset(30, 0),
        Offset(plot.width - 35, 0),
      );
      await tester.pumpAndSettle();
      expectValues('390,0 В', '−20,0 А', '−7,8 кВт');
      await tester.tap(find.byKey(const ValueKey('load-follow')));
      await tester.pumpAndSettle();
      expectValues('365,0 В', '20,0 А', '7,3 кВт');
      // The latest one-minute window has only one point. The earlier
      // peak remains reachable without being snapped to that point.
      await tester.tap(find.byKey(const ValueKey('load-peak')));
      await tester.pumpAndSettle();
      expectValues('350,0 В', '100,0 А', '35,0 кВт');
      await tester.tap(find.byKey(const ValueKey('load-follow')));
      await tester.pumpAndSettle();
      run.gap(missingPackAt: _at(71));
      await rebuild();
      expectValues('—', '—', '—');
      expect(find.text('Пауза'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('singleton and partial rows do not make a false zero', (
    tester,
  ) async {
    final run = BatteryRun(start: _start, kind: RunKind.scan)
      ..add(_start, {'volts': 368.0});
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: LoadChart(run: run, live: false)),
      ),
    );
    expect(find.text('368,0 В'), findsOneWidget);
    expect(find.text('—'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'load, battery, measurement history and adapter are distinct views',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final run = _record();
      final manual = BatteryRun(
        kind: RunKind.manual,
        start: _at(-30),
        values: {'soh': 86.7},
      );
      final trip = _record(RunKind.trip);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GraphsPage(
              voltage: [(time: _at(2), value: 13.2)],
              recordings: [run, trip],
              live: run,
              measurements: [run, trip, manual],
              histograms: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(LoadChart), findsOneWidget);
      expect(find.text('Сейчас'), findsOneWidget);
      expect(find.byKey(const ValueKey('graph-recording')), findsOneWidget);
      Future<void> tap(String caption) async {
        await tester.tap(find.text(caption));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await tap('Батарея');
      expect(find.text('Температура батареи'), findsOneWidget);
      await tap('Замеры');
      final history = tester.widget<MeasurementHistory>(
        find.byType(MeasurementHistory),
      );
      expect(history.runs, [run, trip, manual]);
      expect(history.live, run);
      expect(find.byKey(const ValueKey('graph-recording')), findsNothing);
      await tap('ELM327');
      expect(find.text('Питание адаптера'), findsOneWidget);
      await tap('Нагрузка');
      expect(find.byType(LoadChart), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('graph-recording')));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Поездка').last);
      await tester.pumpAndSettle();
      expect(tester.widget<LoadChart>(find.byType(LoadChart)).run, trip);
      expect(find.text('Конец'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
