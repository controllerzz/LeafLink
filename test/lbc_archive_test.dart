import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/elm327.dart';
import 'package:leaf_link/lbc_archive.dart';
import 'package:leaf_link/ze1.dart';

void main() {
  test(
    '5SF1B signed correction and two model constraints, backfill on reload',
    () {
      final p = ByteData(331)
        ..setUint16(0, 0x6161)
        ..setUint16(4, 8743)
        ..setUint16(148, 9226)
        ..setUint16(195, 192)
        ..setUint16(197, 582)
        ..setInt16(158, -483)
        ..setUint32(150, 100 * 86400)
        ..setUint32(154, 84 * 86400);
      final b = p.buffer.asUint8List();
      final d = Ze1.decode(LeafQuery.health, b);
      expect(d['sohCorrection'], -4.83);
      expect(d['sohBase'], 92.26);
      expect(d['calendar'], 5.82);
      expect(d['cycling'], 1.92);
      expect(d['correctionDays'], 16);
      final r = BatteryRun(
        kind: RunKind.scan,
        start: DateTime(2026),
        pages: {
          '2161': b.map((x) => x.toRadixString(16).padLeft(2, '0')).join(),
        },
      );
      expect(BatteryRun.fromJson(r.toJson()).values, d);
      p.setInt16(158, 483);
      expect(Ze1.decode(LeafQuery.health, b).containsKey('cycling'), isFalse);
      p.setUint16(4, 9709);
      expect(Ze1.decode(LeafQuery.health, b)['sohCorrection'], 4.83);
      p.setUint16(195, 193);
      expect(Ze1.decode(LeafQuery.health, b).containsKey('sohBase'), isFalse);
    },
  );
  test('2169 allows both saturation limits, never invents a rollback', () {
    Map<String, num> d(int n, int km) => Ze1.decode(
      LeafQuery.decreases,
      (ByteData(7)
            ..setUint16(0, 0x6169)
            ..setUint8(2, n)
            ..setUint32(3, km))
          .buffer
          .asUint8List(),
    );
    expect(d(0, 0), {'dropCount': 0, 'dropKm': 0});
    expect(d(255, 999999), {'dropCount': 255, 'dropKm': 999999});
    expect(d(2, 53201)['dropKm'], 53201);
    expect(d(0, 250), isEmpty);
    expect(d(2, 1), isEmpty);
    expect(d(2, 1000000), isEmpty);
  });
  test('2165 lifetime fields, DC and other modes stay separate', () {
    final p = ByteData(380)
      ..setUint16(0, 0x6165)
      ..setUint32(18, 87654)
      ..setUint32(334, 720000)
      ..setUint32(10, 0x40000000)
      ..setUint32(358, 42040)
      ..setUint32(362, 999)
      ..setUint32(366, 120)
      ..setUint32(370, 70123)
      ..setUint32(374, 3000000);
    final b = p.buffer.asUint8List();
    final v = Ze1.decode(LeafQuery.totals, b);
    expect(v['lbcKm'], 87654);
    expect(v['driveNetAh'], 200);
    expect(v['dcEstimateKwh'], 62.5);
    expect(v['dcMin'], 120);
    expect(v['acMin'], 70123);
    expect(v['elapsedMin'], 3000000);
    expect(v['specialMin'], 999);
    expect(v['driveMin'], 42040);
    expect(Ze1.decode(LeafQuery.totals, b.sublist(0, 379)), isEmpty);
    b.fillRange(2, 380, 255);
    expect(Ze1.decode(LeafQuery.totals, b), isEmpty);
  });
  ByteData fixture() {
    final p = ByteData(622)..setUint16(0, 0x6167);
    for (var i = 0; i < 5; i++) {
      p
        ..setUint16(612 + 2 * i, 9600 - 500 * i)
        ..setUint16(462 + 2 * i, 10100 - 100 * i)
        ..setUint16(42 + 2 * i, 1000 + i)
        ..setUint16(442 + 2 * i, 19 + i)
        ..setUint32(592 + 4 * i, 6000 + i)
        ..setUint32(572 + 4 * i, 150 + i);
    }
    return p;
  }

  test('2167 charge steps, signs, saturation and unused slots', () {
    final p = fixture()
      ..setUint16(472, 17)
      ..setUint16(478, 29)
      ..setUint16(480, 0xffff)
      ..setInt16(482, -2)
      ..setInt16(484, -32768)
      ..setInt16(486, 32767);
    final v = Ze1.decode(LeafQuery.milestones, p.buffer.asUint8List());
    expect(v['driveNetAhY1'], 3400);
    expect(v['driveNetAhY5'], 5800);
    expect(v['driveNetAhY8'], isNull);
    expect(v['specialAhY1'], -400);
    expect(v['specialAhY2'], isNull);
    expect(v['specialAhY3'], isNull);
  });
  test('2167 milestones, interval sums, missing data and saturation', () {
    final p = fixture();
    final b = p.buffer.asUint8List();
    Map<String, num> decode() => Ze1.decode(LeafQuery.milestones, b);
    final v = decode();
    expect(v['hxY1'], 101);
    expect(v['sohY5'], 81);
    expect(v['kmY2'], 6406.4);
    expect(v['sumKmY2'], 12806.4);
    expect(v['sumKmY8'], 32064);
    expect(v['dcY8'], 23);
    expect(v['acMinY5'], 6003);
    expect(v['dcMinY3'], 152);
    expect(v.containsKey('kmY4'), isFalse);
    p
      ..setUint16(614, 0)
      ..setUint16(464, 65535);
    expect(decode().containsKey('kmY2'), isFalse);
    expect(decode().containsKey('sumKmY5'), isFalse);
    expect(decode()['kmY5'], 6419.2);
    p.setUint16(42, 65535);
    expect(decode().containsKey('sumKmY1'), isFalse);
    expect(Ze1.decode(LeafQuery.milestones, b.sublist(0, 621)), isEmpty);
    for (final sentinel in [0, 255]) {
      b.fillRange(2, 622, sentinel);
      expect(decode(), isEmpty);
    }
  });
  testWidgets(
    'LBC archive on narrow iPhone shows the 3–5 interval and scan-only comparison',
    (tester) async {
      tester.view.physicalSize = const Size(320, 840);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final run = BatteryRun(
        kind: RunKind.scan,
        start: DateTime(2026),
        values: {
          ...Ze1.decode(LeafQuery.milestones, fixture().buffer.asUint8List()),
          'lbcKm': 45678,
          'odo': 42007,
          'lbcCounter': 50007,
          'dropCount': 2,
          'dropKm': 8000,
          'acMin': 1224,
          'dcMin': 4,
          'driveNetAh': 123.56,
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(children: [LbcTimeline(run), LbcTotals(run)]),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('checkpoint-5')));
      await tester.pumpAndSettle();
      expect(find.text('Период 3–5 г.'), findsOneWidget);
      expect(find.text('100 ч 3 мин'), findsOneWidget);
      expect(find.text('0 км'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
