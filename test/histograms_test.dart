import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/elm327.dart';
import 'package:leaf_link/histograms.dart';
import 'package:leaf_link/ze1.dart';

void main() {
  test('5SF1B scale matches all controller histogram labels', () {
    // Cross-check the scale only. These constants do not identify
    // individual sessions or the location of their persistent history.
    const rawSoc = [200000, 300000, 400000, 500000, 600000, 700000, 850000];
    for (final metric in [
      HistogramMetric.chargeSoc,
      HistogramMetric.driveSoc,
      HistogramMetric.signalSoc,
    ]) {
      expect(metric.edges(true).map((edge) => edge * 10000), rawSoc);
      expect(metric.ranges(true), [
        '< 20',
        '20–30',
        '30–40',
        '40–50',
        '50–60',
        '60–70',
        '70–85',
        '85+',
      ]);
    }
    for (final metric in [
      HistogramMetric.chargeStart,
      HistogramMetric.chargePeak,
      HistogramMetric.driveStart,
      HistogramMetric.drivePeak,
    ]) {
      expect(metric.edges(true), [35, 40, 45, 50, 55, 60, 65]);
      expect(metric.ranges(true), [
        '< 35',
        '35–40',
        '40–45',
        '45–50',
        '50–55',
        '55–60',
        '60–65',
        '65+',
      ]);
    }
  });

  final start = DateTime.utc(2026, 12, 31, 23, 55);
  BatteryRun run(
    RunKind kind,
    Map<String, num> values, {
    bool complete = true,
    Duration length = const Duration(minutes: 30),
  }) => BatteryRun(
    start: start,
    end: start.add(length),
    kind: kind,
    values: values,
    complete: complete,
  );
  Map<String, num> table(String prefix, int count) => {
    for (var i = 0; i < 8; i++) '$prefix$i': count,
  };

  test('5SF1B 2162 maps all seven big-endian tables in firmware order', () {
    // Distinct row and column bytes expose swaps, wrong strides and shifts.
    final response = [
      0x61,
      0x62,
      0,
      27,
      0,
      14,
      0,
      3,
      for (int row = 1; row <= 7; row++)
        for (int column = 0; column < 8; column++) ...[row, column],
    ];
    final data = RunHistograms.controller([
      run(RunKind.scan, Ze1.decode(LeafQuery.usage, response)),
    ]);
    expect(data.counts, {RunKind.ac: 27, RunKind.dc: 14});
    const order = [
      HistogramMetric.driveStart,
      HistogramMetric.chargeStart,
      HistogramMetric.drivePeak,
      HistogramMetric.chargePeak,
      HistogramMetric.driveSoc,
      HistogramMetric.chargeSoc,
      HistogramMetric.signalSoc,
    ];
    expect(data.bins.keys, unorderedEquals(order));
    for (final (row, metric) in order.indexed) {
      expect(data.bins[metric], List.generate(8, (i) => 256 * (row + 1) + i));
    }
    expect(data.bins[HistogramMetric.chargeEnd], isNull);
  });

  test('partial signal and peak rows cannot replace complete older rows', () {
    final data = RunHistograms.controller([
      run(RunKind.scan, {
        'drivePeak0': 444,
        'signalSoc7': 555,
        'driveStart7': 888,
      }),
      run(RunKind.scan, {
        ...table('drivePeak', 0),
        'drivePeak0': 10,
        'drivePeak7': 21,
        ...table('signalSoc', 0),
        'signalSoc6': 31,
        'signalSoc7': 41,
      }),
    ]);
    expect(data.bins[HistogramMetric.drivePeak], [10, 0, 0, 0, 0, 0, 0, 21]);
    expect(data.bins[HistogramMetric.signalSoc], [0, 0, 0, 0, 0, 0, 31, 41]);
    expect(data.bins[HistogramMetric.driveStart], isNull);
  });

  test(
    'latest complete table per metric, no merging bins or adding counters',
    () {
      final data = RunHistograms.controller([
        run(RunKind.scan, {
          'ac': 0,
          'dc': 65535,
          ...table('driveSoc', 0),
          ...table('chargeStart', 101),
          'chargeStart5': 65535,
          'chargePeak0': 14,
        }),
        run(RunKind.trip, {
          'ac': 13,
          'dc': 9,
          ...table('driveSoc', 2),
          ...table('chargeStart', 3),
          ...table('chargePeak', 7),
        }),
        run(RunKind.scan, {
          'ac': 12,
          'dc': 8,
          ...table('chargeStart', 10),
          'driveStart7': 30,
        }),
      ]);
      expect(data.counts, {RunKind.ac: 0, RunKind.dc: 9});
      expect(data.bins[HistogramMetric.driveSoc], List.filled(8, 0));
      expect(data.bins[HistogramMetric.chargeStart], List.filled(8, 3));
      expect(data.bins[HistogramMetric.chargePeak], List.filled(8, 7));
      expect(data.bins[HistogramMetric.chargeEnd], isNull);
      expect(data.bins[HistogramMetric.driveStart], isNull);
      expect(data.durations, isEmpty);
      expect(HistogramMetric.chargeStart.edges(true), [
        35,
        40,
        45,
        50,
        55,
        60,
        65,
      ]);
      expect(HistogramMetric.driveSoc.edges(true), [
        20,
        30,
        40,
        50,
        60,
        70,
        85,
      ]);
    },
  );

  test(
    'local samples use the selected mode and include exact lower limits',
    () {
      final data = RunHistograms.records([
        run(RunKind.scan, {'startTemp': 20, 'startSoc': 20, 'ac': 19}),
        run(RunKind.manual, {'startTemp': 20, 'startSoc': 20, 'dc': 21}),
        run(RunKind.trip, {
          'startTemp': -1,
          'startSoc': 20,
          'endTemp': 20,
          ...table('drivePeak', 20),
          ...table('signalSoc', 20),
        }),
        run(RunKind.ac, {'startTemp': 0, 'startSoc': 85, 'endTemp': 35}),
        run(RunKind.dc, {
          'startTemp': 45,
          'startSoc': 19.99,
          'endTemp': 30,
        }, complete: false),
        run(RunKind.dc, {'startSoc': 101, 'temp': 33}),
      ]);
      expect(data.counts, {RunKind.ac: 1, RunKind.dc: 2});
      expect(data.bins[HistogramMetric.driveSoc], [0, 1, 0, 0, 0, 0, 0, 0]);
      expect(data.bins[HistogramMetric.driveStart], [
        1,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
      ]);
      expect(data.bins[HistogramMetric.chargeStart], [
        0,
        1,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        1,
      ]);
      expect(data.bins[HistogramMetric.chargeEnd], [
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        1,
        0,
        0,
      ]);
      expect(data.bins[HistogramMetric.chargeSoc], [1, 0, 0, 0, 0, 0, 0, 1]);
      expect(data.bins[HistogramMetric.chargePeak], isNull);
      expect(data.bins[HistogramMetric.drivePeak], isNull);
      expect(data.bins[HistogramMetric.signalSoc], isNull);
    },
  );

  test('duration is positive elapsed time in completed recordings by mode', () {
    const sample = {'volts': 365};
    final data = RunHistograms.records([
      run(RunKind.dc, sample, length: const Duration(minutes: 10)),
      run(RunKind.dc, sample, length: const Duration(seconds: 599)),
      run(RunKind.ac, sample, length: const Duration(hours: 8)),
      run(RunKind.ac, sample, complete: false),
      run(RunKind.ac, sample, length: Duration.zero),
      run(RunKind.dc, sample, length: const Duration(seconds: -1)),
      run(RunKind.trip, sample),
    ]);
    expect(data.durations, {
      RunKind.ac: const Duration(hours: 8),
      RunKind.dc: const Duration(minutes: 19, seconds: 59),
    });
    expect(data.bins[HistogramMetric.dcTime], [1, 1, 0, 0, 0, 0, 0, 0, 0, 0]);
    expect(data.bins[HistogramMetric.acTime], [0, 0, 0, 0, 0, 0, 0, 0, 0, 1]);
    expect(data.bins[HistogramMetric.chargeEnd], isNull);
  });

  testWidgets('source and event selectors at 360 logical pixels', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final record = run(RunKind.ac, {
      'ac': 432,
      'dc': 23,
      'startTemp': 20,
      'endTemp': 27,
      ...table('chargePeak', 12),
      ...table('chargeStart', 0),
      ...table('drivePeak', 13),
      ...table('signalSoc', 2),
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Histograms(runs: [record]),
            ],
          ),
        ),
      ),
    );
    expect(find.text('432'), findsOneWidget);
    expect(find.text('SOC в начале зарядки, %'), findsNothing);
    expect(find.text('Пиковая температура, °C'), findsOneWidget);
    await tester.tap(find.text('Поездка'));
    await tester.pumpAndSettle();
    expect(find.text('Пиковая температура в поездке, °C'), findsOneWidget);
    expect(find.text('Всего 104'), findsOneWidget);
    expect(find.text('65+'), findsOneWidget);
    await tester.tap(find.text('Полный заряд'));
    await tester.pumpAndSettle();
    expect(find.text('SOC при полном заряде, %'), findsOneWidget);
    expect(find.text('SOC в момент флага полного заряда LBC.'), findsOneWidget);
    expect(find.textContaining('0x02'), findsNothing);
    expect(find.text('Всего 16'), findsOneWidget);
    expect(find.text('70–85'), findsOneWidget);
    expect(find.text('85+'), findsOneWidget);
    await tester.tap(find.text('Записи'));
    await tester.pumpAndSettle();
    expect(find.text('Полный заряд'), findsNothing);
    expect(find.text('SOC при полном заряде, %'), findsNothing);
    expect(find.text('Температура в конце, °C'), findsOneWidget);
    expect(find.text('30 мин'), findsOneWidget);
    await tester.tap(find.text('Время'));
    await tester.pumpAndSettle();
    expect(find.text('Медленные зарядки AC, мин'), findsOneWidget);
    await tester.tap(find.text('Контроллер'));
    await tester.pumpAndSettle();
    expect(find.text('Время'), findsNothing);
    expect(find.text('Пиковая температура, °C'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
