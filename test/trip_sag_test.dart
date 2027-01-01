import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/trend_chart.dart';
import 'package:leaf_link/trip_sag.dart';

Finder _key(String key) => find.byKey(ValueKey('sag-$key'));
String _value(WidgetTester t, String key) => t.widget<Text>(_key(key)).data!;
final _start = DateTime(2026, 12, 31, 23, 59, 58);
DateTime _at(num seconds) =>
    _start.add(Duration(milliseconds: (seconds * 1000).round()));
BatteryRun _drive() => BatteryRun(kind: RunKind.trip, start: _start)
  ..add(_at(0), {'volts': 380, 'amps': 0})
  ..add(_at(1.25), {'volts': 360, 'amps': -100})
  ..add(_at(2), {'volts': 372, 'amps': -50})
  ..add(_at(3), {'volts': 378, 'amps': -50});

Future<void> _show(
  WidgetTester t,
  BatteryRun run, {
  bool live = true,
  double scale = 1,
}) async {
  await t.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: SingleChildScrollView(
            child: SizedBox(
              width: 246,
              child: TripSag(run: run, live: live),
            ),
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}

Future<void> _tap(WidgetTester t, Finder f) async {
  await t.tap(f);
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}

void main() {
  testWidgets(
    'Resistance selects steps and keeps a fixed height through gaps',
    (t) async {
      final run = BatteryRun(kind: RunKind.trip, start: _start);
      await _show(t, run, scale: 1.65);
      await _tap(t, find.text('Сопротивление'));
      final frame = t.getRect(find.byType(TripSag));
      expect(find.textContaining('Ждём роста'), findsOneWidget);
      expect(find.byType(TrendChart), findsNothing);
      run.add(_at(0), {'volts': 380, 'amps': 0, 'temp': 14, 'soc': 55});
      run.add(_at(.7), {'volts': 376, 'amps': -80});
      run.add(_at(1.7), {'volts': 372, 'amps': -120});
      await _show(t, run, scale: 1.65);
      final chart = find.byType(TrendChart);
      final rendered = t.widget<TrendChart>(chart);
      expect(rendered.connect, isFalse);
      expect(rendered.points.map((p) => p.value), [50, 100]);
      expect(rendered.reference?.value, 75);
      expect(t.getRect(find.byType(TripSag)), frame);
      expect(
        t.widget<Text>(find.byKey(const ValueKey('resistance-readout'))).data,
        '100,0',
      );
      await t.tapAt(t.getTopLeft(chart) + const Offset(12, 40));
      await t.pumpAndSettle();
      expect(
        t.widget<Text>(find.byKey(const ValueKey('resistance-readout'))).data,
        '50,0',
      );
      expect(find.text('0,0 → 80,0 А'), findsOneWidget);
      expect(find.text('380,00 → 376,00 В'), findsOneWidget);
      expect(find.textContaining('SOC 55,0 %'), findsOneWidget);
      run.pauseForReconnect(_at(1.9));
      await _show(t, run, scale: 1.65);
      expect(find.text('Пауза'), findsOneWidget);
      expect(t.getRect(find.byType(TripSag)), frame);
      run.resumeAfterReconnect(_at(2));
      run.add(_at(2.1), {'volts': 360, 'amps': -200});
      run.add(_at(3), {'volts': 354, 'amps': -240});
      await _show(t, run, scale: 1.65);
      expect(
        t.widget<Text>(find.byKey(const ValueKey('resistance-readout'))).data,
        '50,0',
      );
      expect(t.widget<TrendChart>(chart).points.length, 3);
      await _tap(t, find.byTooltip('К последнему скачку'));
      expect(
        t.widget<Text>(find.byKey(const ValueKey('resistance-readout'))).data,
        '150,0',
      );
      expect(find.textContaining('SOC —'), findsOneWidget);
      await _tap(t, find.text('По времени'));
      expect(_key('timeline'), findsOneWidget);
      expect(chart, findsNothing);
    },
  );

  testWidgets(
    'Scatter picks by current and sag, follows the peak and preserves the sampled frame',
    (t) async {
      final run = _drive();
      await _show(t, run);
      expect(_value(t, 'drop'), '2,00 В');
      expect(_value(t, 'current'), '+50,0 А');
      expect(_value(t, 'power'), '+18,9 кВт');
      expect(_value(t, 'base'), 'База 380,00 В в 00:00');
      expect(find.text('100,0 А   36,0 кВт'), findsOneWidget);
      final rect = t.getRect(_key('chart'));
      // Two actual readings at 50 A with different drops.
      final load =
          rect.topLeft +
          Offset(40 + (rect.width - 50) * .5, 10 + (rect.height - 34) * .6);
      await t.tapAt(load);
      await t.pumpAndSettle();
      expect(_value(t, 'drop'), '8,00 В');
      expect(_value(t, 'time'), '00:02');
      expect(_value(t, 'voltage'), '372,00 В');
      expect(_value(t, 'power'), '+18,6 кВт');
      await t.dragFrom(load, rect.topRight - const Offset(10, 10) - load);
      await t.pumpAndSettle();
      expect(_value(t, 'time'), '00:01,250');
      expect(_value(t, 'drop'), '20,00 В');
      run.add(_at(4), {'volts': 390, 'amps': 40});
      await _show(t, run);
      expect(_value(t, 'drop'), '20,00 В');
      expect(_value(t, 'current'), '+100,0 А');
      await _tap(t, _key('follow'));
      expect(_value(t, 'drop'), '—');
      expect(_value(t, 'current'), '−40,0 А');
      expect(_value(t, 'power'), '−15,6 кВт');
      await _tap(t, _key('peak'));
      expect(_value(t, 'time'), '00:01,250');
      expect(_value(t, 'voltage'), '360,00 В');
      await _tap(t, find.text('По времени'));
      expect(_key('timeline'), findsOneWidget);
      expect(_value(t, 'time'), '00:01,250');
      await _tap(t, _key('timeline'));
      expect(_value(t, 'time'), '00:02');
      await _tap(t, find.text('По току'));
      expect(_value(t, 'time'), '00:02');
    },
  );

  testWidgets(
    'Drops and pauses clear live readings, keep the peak and do not bridge a dropped sample',
    (t) async {
      final run = _drive();
      await _show(t, run);
      run.gap(missingPackAt: _at(4));
      await _show(t, run);
      expect(find.text('Нет замера'), findsOneWidget);
      expect(_key('chart'), findsOneWidget);
      for (final value in ['voltage', 'current', 'power', 'drop']) {
        expect(_value(t, value), '—');
      }
      run.add(_at(5), {'volts': 345, 'amps': -50});
      await _show(t, run);
      expect(_value(t, 'drop'), '—');
      expect(_value(t, 'voltage'), '345,00 В');
      run.pauseForReconnect(_at(5));
      await _show(t, run);
      expect(find.text('Пауза'), findsOneWidget);
      expect(_value(t, 'voltage'), '—');
      await _tap(t, _key('peak'));
      expect(_value(t, 'voltage'), '360,00 В');
      expect(find.text('Сейчас'), findsNothing);
      await _tap(t, _key('follow'));
      expect(_value(t, 'power'), '—');
      run.resumeAfterReconnect(_at(6));
      await _show(t, run);
      expect(_value(t, 'voltage'), '—');
      run.add(_at(7), {'volts': 380, 'amps': -5});
      run.add(_at(8), {'volts': 375, 'amps': -20});
      await _show(t, run);
      expect(_value(t, 'drop'), '5,00 В');
      expect(_value(t, 'base'), 'База 380,00 В в 00:07');
      expect(find.text('20,00 В'), findsOneWidget);
    },
  );

  testWidgets(
    'Compact geometry at 246 pt. Voltage-only, flat traces, a gap and first valid sag',
    (t) async {
      final run = BatteryRun(kind: RunKind.trip, start: _start);
      await _show(t, run, scale: 1.65);
      final frame = t.getRect(find.byType(TripSag));
      final peak = t.getRect(_key('peak'));
      Future<void> check() async {
        await _show(t, run, scale: 1.65);
        expect(t.getRect(find.byType(TripSag)), frame);
        expect(t.getRect(_key('peak')), peak);
      }

      expect(find.text('Нет замеров напряжения'), findsOneWidget);
      run.add(_at(0), {'volts': 370});
      await check();
      expect(_key('timeline'), findsOneWidget);
      expect(_value(t, 'drop'), '—');
      expect(_value(t, 'current'), '—');
      expect(_value(t, 'voltage'), '370,00 В');
      run.add(_at(2), {'volts': 370, 'amps': 0});
      await check();
      run.add(_at(33), {'volts': 300, 'amps': -90});
      await check();
      expect(_value(t, 'drop'), '—');
      expect(_key('timeline'), findsOneWidget);
      run.add(_at(3605), {'volts': 380, 'amps': 0});
      run.add(_at(3606.25), {'volts': 369.5, 'amps': -30});
      await check();
      expect(_key('chart'), findsOneWidget);
      expect(_value(t, 'drop'), '10,50 В');
      expect(_value(t, 'time'), '01:00:06,250');
      run.gap(missingPackAt: _at(3607));
      await check();
      expect(_value(t, 'drop'), '—');
    },
  );

  testWidgets(
    'Saved trips restore a matched pair, never invent a baseline for old voltage tracks',
    (t) async {
      final run = _drive()..finish(byUser: true, at: _at(3));
      final saved = BatteryRun.fromJson(run.toJson()..remove('loadSeries'));
      await _show(t, saved, live: false);
      expect(_value(t, 'drop'), '2,00 В');
      await _tap(t, _key('peak'));
      expect(_value(t, 'power'), '+36,0 кВт');
      expect(find.text('К концу'), findsOneWidget);
      final old = BatteryRun.fromJson(
        run.toJson()
          ..remove('loadSeries')
          ..remove('powerSeries'),
      );
      await _show(t, old, live: false);
      expect(_key('timeline'), findsOneWidget);
      expect(_value(t, 'drop'), '—');
      expect(_value(t, 'power'), '—');
      expect(_value(t, 'voltage'), '378,00 В');
      expect(find.text('100,0 А   36,0 кВт'), findsOneWidget);
      expect(t.widget<InkWell>(_key('peak')).onTap, isNull);
      await _tap(t, find.text('По току'));
      expect(find.text('Нет замеров просадки'), findsOneWidget);
      expect(_key('chart'), findsNothing);
    },
  );
}
