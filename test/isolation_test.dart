import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/elm327.dart';
import 'package:leaf_link/main.dart';
import 'package:leaf_link/run_details.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/ze1.dart';

Uint8List page(int raw, {bool alternate = false}) {
  final b = ByteData(alternate ? 79 : 53)
    ..setUint16(0, alternate ? 0x6105 : 0x6101)
    ..setUint16(20, 36500)
    ..setUint16(alternate ? 26 : 24, raw);
  return b.buffer.asUint8List();
}

String hex(List<int> b) =>
    b.map((n) => n.toRadixString(16).padLeft(2, '0')).join();

BatteryRun restore(int code, {int year = 2026, String? packet}) {
  final legacy = BatteryRun(
    kind: RunKind.scan,
    start: DateTime(year),
    complete: true,
    values: {'isolation': code},
    pages: {'2101': packet ?? hex(page(code))},
  );
  return BatteryRun.fromJson(legacy.toJson());
}

void main() {
  test('VCM reference values and inclusive saturation limits', () {
    expect(Ze1.isolationVolts(901), 4.3994140625);
    expect(Ze1.isolationMegaohms(901), closeTo(4.981432, 0.000001));
    expect(Ze1.isolationMegaohms(907), closeTo(5.380330, 0.000001));
    expect(Ze1.isolationMegaohms(0), .01);
    expect(Ze1.isolationMegaohms(306), .01);
    expect(Ze1.isolationMegaohms(977), 10);
    expect(Ze1.isolationMegaohms(1022), 10);
    for (final n in [-1, 1023, 1024, 65535]) {
      expect(Ze1.isolationMegaohms(n), isNull);
      expect(Ze1.isolationVolts(n), isNull);
    }
  });

  test('both positive PDUs give identical, monotone results for the whole ADC range', () {
    var previous = 0.0;
    for (var raw = 0; raw <= 1022; raw++) {
      final a = Ze1.decode(LeafQuery.pack, page(raw));
      final b = Ze1.decode(LeafQuery.isolation, page(raw, alternate: true));
      final value = Ze1.isolationMegaohms(raw)!;
      expect(a['isolation'], raw);
      expect(a['resistance'], value * 1000);
      expect(b, {'isolation': raw, 'resistance': value * 1000});
      expect(value, inInclusiveRange(previous, 10));
      previous = value;
    }
  });

  test('legacy readings are recalculated once, broken pages and sentinel cannot revive old values', () {
    final run = restore(901, packet: hex(page(907)));
    expect(run.isolationMohm, closeTo(5.380330, 0.000001));
    expect(run.isolationVpp, 4.4287109375);
    expect(BatteryRun.fromJson(run.toJson()).values, run.values);
    for (final invalid in [
      '6101',
      '6105',
      'z',
      hex(page(0x03ff)),
      hex(page(0xffff)),
    ]) {
      final r = restore(901, packet: invalid);
      expect(r.isolationMohm, isNull);
      expect(r.isolationVpp, isNull);
    }
    final rawOnly = BatteryRun(
      kind: RunKind.scan,
      start: DateTime(2020),
      values: {'isolation': 901},
    );
    expect(
      BatteryRun.fromJson(rawOnly.toJson()).isolationMohm,
      closeTo(4.981432, 0.000001),
    );
    final blank = restore(0);
    expect(blank.isolationMohm, .01);
    expect(blank.isolationVpp, 0);
  });

  testWidgets(
    'same unit in the battery summary, its detail sheet and years at 320 pt',
    (tester) async {
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final s = LeafSession()
        ..batteryRecords.addAll([
          restore(907),
          BatteryRun(
            kind: RunKind.manual,
            start: DateTime(2023),
            values: {'resistance': 935},
          ),
        ]);
      await tester.pumpWidget(LeafApp(session: s));
      await tester.pumpAndSettle();
      Future<void> tap(String label) async {
        final f = find.text(label).last;
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap('Батарея');
      expect(find.text('5,380 МОм'), findsOneWidget);
      final panel = find.byKey(const ValueKey('battery-isolation'));
      await Scrollable.ensureVisible(tester.element(panel), alignment: .5);
      await tester.pumpAndSettle();
      await tester.tap(panel);
      await tester.pumpAndSettle();
      expect(find.text('5,380 МОм'), findsWidgets);
      expect(find.textContaining('Код LBC 907'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap('По годам');
      await tap('SOH');
      await tap('Сопротивление изоляции');
      expect(find.text('5,380 МОм'), findsOneWidget);
      expect(find.text('0,935 МОм'), findsOneWidget);
      expect(find.text('+4,445 МОм'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'an invalid latest reading does not masquerade as an older measurement',
    (tester) async {
      final s = LeafSession()
        ..batteryRecords.addAll([restore(1023), restore(901, year: 2025)]);
      await tester.pumpWidget(LeafApp(session: s));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Батарея').last);
      await tester.pumpAndSettle();
      expect(find.text('Сопротивление изоляции'), findsOneWidget);
      expect(find.textContaining('МОм'), findsNothing);
      final context = tester.element(find.text('Сопротивление изоляции'));
      showRun(context, s, s.batteryRecords.last);
      await tester.pumpAndSettle();
      expect(find.text('4,981432 МОм'), findsOneWidget);
      expect(find.text('4,399414 В'), findsOneWidget);
      expect(find.text('901'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
