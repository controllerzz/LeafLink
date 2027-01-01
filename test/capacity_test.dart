import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_dashboard.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/vehicle_view.dart' show VehicleFrame;
import 'package:leaf_link/capacity.dart';
import 'package:leaf_link/elm327.dart';
import 'package:leaf_link/ze1.dart';
import 'package:leaf_link/measurement_history.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/main.dart';

String _page(int soh, int ah) {
  final b = ByteData(331)
    ..setUint16(0, 0x6161)
    ..setUint16(4, soh)
    ..setUint32(14, ah);
  return b.buffer
      .asUint8List()
      .map((n) => n.toRadixString(16).padLeft(2, '0'))
      .join();
}

BatteryRun _reading({
  int soh = 8905,
  int ah = 1570842,
  num? soc = 86.0828,
  bool manual = false,
}) => BatteryRun(
  kind: manual ? RunKind.manual : RunKind.scan,
  start: DateTime(2026, 1),
  values: {'ah': ah / 10000, 'soh': soh / 100, 'soc': ?soc},
  pages: {if (!manual) '2161': _page(soh, ah)},
);

void main() {
  testWidgets('SOH dot stays centred at health independently of SOC and Hx', (
    t,
  ) async {
    for (final (soh, soc) in [
      (8905, 0),
      (8905, 86),
      (8905, 100),
      (5000, 50),
      (1, 25),
      (10000, 87),
    ]) {
      final c = CapacityEstimate.from(
        _reading(soh: soh, soc: soc)..values['hx'] = 110,
      )!;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 284,
                child: CapacityStrip(c, onTap: () {}),
              ),
            ),
          ),
        ),
      );
      final scale = t.getRect(find.byKey(const ValueKey('soh-gradient')));
      final marker = t.getRect(find.byKey(const ValueKey('soh-marker')));
      expect(
        marker.center.dx,
        closeTo(scale.left + scale.width * soh / 10000, .001),
      );
      expect(marker.center.dy, closeTo(scale.center.dy, .001));
      expect(marker.width, 20);
      expect(
        t.getRect(find.byType(CapacityStrip)).contains(marker.topLeft),
        isTrue,
      );
      expect(
        t.getRect(find.byType(CapacityStrip)).contains(marker.bottomRight),
        isTrue,
      );
      expect(t.takeException(), isNull);
    }
  });

  testWidgets(
    'Battery shows charge and voltage separately from capacity and wear',
    (t) async {
      t.view.physicalSize = const Size(320, 680);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final run = _reading()..values.addAll({'hx': 78.82, 'volts': 394.62});
      final s = LeafSession()
        ..enableAuto(false)
        ..batteryRecords.add(run);
      await t.pumpWidget(LeafApp(session: s));
      await t.pumpAndSettle();
      final card = find.byType(CapacityStrip);
      expect(card, findsNothing);
      await t.tap(find.text('Батарея').last);
      await t.pumpAndSettle();
      expect(card, findsOneWidget);
      for (final value in ['Заряд', 'Напряжение', '394,6 В', '86,1 %']) {
        expect(
          find.descendant(
            of: find.byType(BatteryHero),
            matching: find.text(value),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: card, matching: find.text(value)),
          findsNothing,
        );
      }
      for (final value in [
        'Ёмкость',
        'SOH',
        'Hx',
        'Износ',
        '89,05 %',
        '78,82 %',
        '10,95 %',
        '157,08 А·ч',
        '≈ 47,5 из 55,2',
      ]) {
        expect(find.text(value), findsOneWidget);
        expect(
          find.descendant(of: card, matching: find.text(value)),
          findsOneWidget,
        );
      }
      await t.tap(find.text('Hx'));
      await t.pumpAndSettle();
      expect(find.byType(CapacityCard), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(CapacityCard),
          matching: find.text('78,82 %'),
        ),
        findsOneWidget,
      );
      expect(find.text('Сейчас'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Module summary follows the 40/62 kWh pack and drops stale voltages',
    (t) async {
      t.view.physicalSize = const Size(320, 680);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      for (final (ah, count, peak) in [(1154000, 24, 3), (1764000, 16, 8)]) {
        final run = _reading(soh: 10000, ah: ah);
        run.values.addAll({
          'delta': 95,
          for (int i = 0; i < 96; i++) 'cell$i': 3500 + i,
        });
        Future<void> display(bool stale) => t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: BatteryBalance(
                  VehicleFrame(run, live: false, stale: stale, now: run.end),
                ),
              ),
            ),
          ),
        );
        await display(false);
        expect(find.text('95 мВ'), findsOneWidget);
        expect(find.text('$peak мВ'), findsOneWidget);
        expect(find.textContaining(RegExp(r'^M[0-9]+ ')), findsNWidgets(count));
        expect(find.text('Максимум №96'), findsOneWidget);
        expect(find.text('3595 мВ'), findsOneWidget);
        await display(true);
        expect(find.text('95 мВ'), findsNothing);
        expect(
          find.textContaining(RegExp(r'^M[0-9]+  —')),
          findsNWidgets(count),
        );
        expect(t.takeException(), isNull);
      }
    },
  );

  testWidgets('History keeps estimated charge, health and 210B apart', (
    t,
  ) async {
    final run = _reading()..values['lbcEnergyAtStart'] = 44.13;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: MeasurementHistory(runs: [run])),
      ),
    );
    Future<void> check(String metric, String result) async {
      await t.tap(find.byKey(const ValueKey('history-metric')));
      await t.pumpAndSettle();
      await t.tap(find.text(metric).last);
      await t.pumpAndSettle();
      expect(find.text(result), findsOneWidget);
    }

    await check('Износ', '10,95 %');
    await check('При полном заряде', '55,21 кВт·ч');
    await check('Остаток энергии', '47,53 кВт·ч');
    await check('Остаток по LBC', '44,13 кВт·ч');
  });

  test('Full Ah already reflects SOH, charge is a fraction of this amount', () {
    final c = CapacityEstimate.from(_reading())!;
    expect(c.nominal, 62);
    expect(c.wear, closeTo(10.95, 1e-8));
    expect(c.originalAh, closeTo(176.4, 1e-3));
    expect(c.leftAh, closeTo(157.0842 * 0.860828, 1e-7));
    expect(c.lostAh, closeTo(176.4 - 157.0842, 1e-3));
    expect(c.fullEnergy, closeTo(55.211, 1e-8));
    expect(c.leftEnergy, closeTo(55.211 * 0.860828, 1e-7));
  });
  test('40 kWh, zero SOC, missing SOC and unknown profiles stay distinct', () {
    final c = CapacityEstimate.from(_reading(soh: 10000, ah: 1154000, soc: 0))!;
    expect(c.nominal, 40);
    expect(c.leftAh, 0);
    expect(c.leftEnergy, 0);
    expect(c.wear, 0);
    expect(c.fullEnergy, 40);
    expect(CapacityEstimate.from(_reading(soc: null))!.leftAh, isNull);
    expect(CapacityEstimate.from(_reading(soc: 101))!.leftEnergy, isNull);
    expect(CapacityEstimate.from(_reading(manual: true))!.fullEnergy, isNull);
    expect(CapacityEstimate.from(_reading(ah: 800000))!.fullEnergy, isNull);
    expect(CapacityEstimate.from(_reading(soh: 0)), isNull);
    expect(CapacityEstimate.from(_reading(soh: 65535)), isNull);
    expect(CapacityEstimate.from(_reading(ah: 0)), isNull);
    final partial = _reading()..values.remove('soh');
    expect(CapacityEstimate.from(partial), isNull);
  });
  testWidgets(
    'Partial pack shows remaining Ah without inventing health or opening details',
    (t) async {
      final at = DateTime(2026);
      Future<void> show(
        Map<String, num> partial, [
        Map<String, DateTime> times = const {},
      ]) => t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CapacityStrip(
              null,
              partial: partial,
              partialReceivedAt: times,
              onTap: null,
            ),
          ),
        ),
      );
      final values = {'soc': 84.7, 'packAh': 157.08, 'hx': 78.82};
      await show(values, {'packAh': at, 'soc': at});
      expect(find.text('≈ 133,05 А·ч'), findsOneWidget);
      expect(find.text('157,08 А·ч'), findsOneWidget);
      expect(find.text('78,82 %'), findsOneWidget);
      expect(find.text('—'), findsNWidgets(2)); // SOH and wear
      expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);
      expect(find.byKey(const ValueKey('soh-gradient')), findsNothing);
      expect(find.textContaining('кВт·ч'), findsNothing);
      await show({'soc': 0, 'ah': 157.08});
      expect(find.text('≈ 0,00 А·ч'), findsOneWidget);
      await show(values, {
        'packAh': at,
        'soc': at.add(const Duration(seconds: 1)),
      });
      expect(find.textContaining('≈'), findsNothing);
      for (final invalid in <Map<String, num>>[
        {'soc': 50},
        {'ah': 99},
        {'soc': 101, 'ah': 53},
        {'soc': -1, 'ah': 50},
        {'soc': double.nan, 'ah': 91},
        {'ah': double.infinity, 'soc': 60},
        {'ah': 0, 'soc': 0},
      ]) {
        await show(invalid);
        expect(find.textContaining('≈'), findsNothing);
      }
      expect(t.takeException(), isNull);
    },
  );

  test('210B reading requires full 5SF1B layout and an in-range raw value', () {
    final b = ByteData(90)
      ..setUint16(0, 0x610b)
      ..setUint8(8, 255)
      ..setUint32(10, 4750000);
    final page = b.buffer.asUint8List()..fillRange(51, 90, 255);
    Map<String, num> result() => Ze1.decode(LeafQuery.energy, page);
    expect(result(), {'lbcEnergyAtStart': 47.5});
    expect(Ze1.decode(LeafQuery.energy, page.sublist(0, 89)), isEmpty);
    b.setUint32(10, 0xffffffff);
    expect(result(), isEmpty);
    b.setUint32(10, 0);
    expect(result(), {'lbcEnergyAtStart': 0});
    b.setUint8(89, 0);
    expect(result(), isEmpty);
    b.setUint8(89, 255);
    b.setUint8(8, 0);
    expect(result(), isEmpty);
    b.setUint8(8, 255);
    b.setUint8(1, 1);
    expect(result(), isEmpty);
  });
  testWidgets('Narrow overview and battery card with and without SOC', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 680);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    var tapped = false;
    for (final r in [_reading(), _reading(manual: true, soc: null)]) {
      final c = CapacityEstimate.from(r)!;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  CapacityStrip(
                    c,
                    onTap: () {
                      tapped = true;
                    },
                  ),
                  CapacityCard(c),
                ],
              ),
            ),
          ),
        ),
      );
      expect(t.takeException(), isNull);
      if (c.soc != null) {
        expect(find.text('≈ 47,5 кВт·ч'), findsOneWidget);
        expect(find.text('≈ 55,2 кВт·ч'), findsOneWidget);
        expect(find.text('Сейчас'), findsOneWidget);
        await t.tap(find.byType(CapacityStrip));
        expect(tapped, isTrue);
      } else {
        expect(find.textContaining('кВт·ч'), findsNothing);
        expect(find.text('Сейчас'), findsNothing);
      }
    }
  });
}
