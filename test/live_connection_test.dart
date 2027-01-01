import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart' show BackButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/elm327.dart';
import 'package:leaf_link/main.dart';
import 'package:leaf_link/trip_panel.dart';
import 'package:leaf_link/session.dart';

// The same 53-byte 61 01 reply as a ZE1 pack, split across eight CAN frames.
// Padding in the last frame is outside the announced ISO-TP length.
String _pack(
  int soc, {
  int isolation = 0,
  int milliamps = -12500,
  int centivolts = 36525,
}) {
  final page = ByteData(53)
    ..setUint16(0, 0x6101)
    ..setInt32(8, milliamps)
    ..setUint16(20, centivolts)
    ..setUint16(24, isolation)
    ..setUint32(32, soc);
  final bytes = page.buffer.asUint8List();
  String frame(List<int> data) =>
      '7BB${data.map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase().padRight(16, '0')}';
  return [
    frame([0x10, bytes.length, ...bytes.take(6)]),
    for (var i = 0; i < 7; i++)
      frame([0x21 + i, ...bytes.skip(6 + 7 * i).take(7)]),
  ].join('\r');
}

String _cells(int low) => _cellFrame([low, ...List.filled(95, 4050)]);

String _cellFrame(List<int> millivolts) {
  final b = ByteData(198)..setUint16(0, 0x6102);
  for (var i = 0; i < 96; i++) {
    b.setUint16(2 + i * 2, millivolts[i]);
  }
  return _lbcFrames(b);
}

String _relay(int flags) => _lbcFrames(
  ByteData(28)
    ..setUint16(0, 0x6103)
    ..setUint16(12, 4124)
    ..setUint16(14, 4102)
    ..setUint8(27, flags),
);

String _lbcFrames(ByteData b) {
  final pdu = b.buffer.asUint8List();
  String frame(List<int> data) =>
      '7BB${data.map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase().padRight(16, '0')}';
  return [
    frame([0x10 | (pdu.length >> 8), pdu.length & 255, ...pdu.take(6)]),
    for (int i = 6, n = 1; i < pdu.length; i += 7, n++)
      frame([0x20 | (n & 15), ...pdu.skip(i).take(7)]),
  ].join('\r');
}

String _identityReply(String vin) {
  final pdu = [
    0x61,
    0x81,
    ...vin.codeUnits,
    ...List.filled(19 - vin.length, 0),
  ];
  String frame(List<int> data) =>
      '79A${data.map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase().padRight(16, '0')}';
  return [
    frame([0x10, pdu.length, ...pdu.take(6)]),
    for (int i = 6, n = 0; i < pdu.length; i += 7, n++)
      frame([0x21 + n, ...pdu.skip(i).take(7)]),
  ].join('\r');
}

// No saved endpoint or storage. Prevent an accidental TCP fallback even if
// the code under test regresses to the default Wi-Fi address.
Future<void> _offline(Future<void> Function() body) => IOOverrides.runZoned(
  body,
  socketStartConnect: (host, port, {sourceAddress, sourcePort = 0}) =>
      fail('Unexpected TCP connection to $host:$port'),
  socketConnect: (host, port, {sourceAddress, sourcePort = 0, timeout}) =>
      fail('Unexpected TCP connection to $host:$port'),
);

Future<void> _until(LeafSession s, bool Function() condition) async {
  final done = Completer<void>();
  void check() {
    if (!done.isCompleted && condition()) done.complete();
  }

  s.addListener(check);
  try {
    check();
    await done.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () => fail(
        'Timed out in ${s.phase}, ${s.reading?.kind}, '
        '${s.scanStatus}, ${s.message}\n${s.adapterReport}',
      ),
    );
  } finally {
    s.removeListener(check);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('leaflink/ble');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late LeafSession s;
  bool widgetTest = false;
  late List<String> connections;
  late List<String> commands, tripPacks;
  late int scans, closes, soc;
  Duration? nextCellDelay;
  final extraReplies = <String, String>{};
  final extraPacks = <String>[];

  setUp(() {
    widgetTest = false;
    extraReplies.clear();
    extraPacks.clear();
    nextCellDelay = null;
    connections = [];
    commands = [];
    tripPacks = [];
    scans = closes = 0;
    soc = 725000;
    s = LeafSession(resolveWifi: (_) async => null);
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'scan':
          scans++;
          return [
            {'name': 'Viecar Plus', 'id': 'other', 'rssi': -32},
            {'name': 'Viecar', 'id': 'target', 'rssi': -58},
          ];
        case 'connect':
          connections.add(call.arguments as String);
          return 'Viecar · FFF1/FFF2';
        case 'close':
          closes++;
          return null;
        case 'write':
          final cmd = String.fromCharCodes(call.arguments as Uint8List).trim();
          commands.add(cmd);
          if (cmd == '2102' && nextCellDelay != null) {
            final wait = nextCellDelay!;
            nextCellDelay = null;
            await Future<void>.delayed(wait);
          }
          final reply =
              extraReplies[cmd] ??
              switch (cmd) {
                '2101' when extraPacks.isNotEmpty => extraPacks.removeAt(0),
                'ATI' => 'ELM327 v1.5',
                'ATRV' => '13.0V',
                '2101'
                    when s.reading?.kind == RunKind.trip &&
                        tripPacks.isNotEmpty =>
                  tripPacks.removeAt(0),
                '2101' => _pack(soc),
                '2169' => '7BB076169010000A374',
                _ => cmd.startsWith('AT') ? 'OK' : 'NO DATA',
              };
          // An ELM reply can begin before the native write acknowledgement.
          for (final fragment in [
            for (final line in reply.split('\r')) '$line\r',
            '>',
          ]) {
            final bytes = Uint8List.fromList(fragment.codeUnits);
            await messenger.handlePlatformMessage(
              channel.name,
              channel.codec.encodeMethodCall(MethodCall('bytes', bytes)),
              null,
            );
          }
          return null;
        default:
          fail('Unexpected BLE operation ${call.method}');
      }
    });
  });
  tearDown(() {
    if (!widgetTest) s.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });

  Future<void> ready(RunKind kind) async {
    await _until(
      s,
      () =>
          s.monitoringReady &&
          s.reading?.kind == kind &&
          s.reading?.values['soc'] != null,
    );
    expect(s.phase, LinkPhase.connected);
    expect(s.device?.id, 'target');
    expect(s.reading?.values['volts'], 365.25);
    expect(s.reading?.values['amps'], -12.5);
  }

  Future<void> pumpReady(WidgetTester tester, RunKind kind) async {
    for (var i = 0; i < 80; i++) {
      if (s.canToggleTrip && s.reading?.kind == kind) return;
      await tester.pump(const Duration(milliseconds: 100));
    }
    fail('Not ready for $kind. ${s.adapterReport}');
  }

  Iterable<String> samples() =>
      commands.where(const {'2101', '22124F', '2102'}.contains);

  testWidgets(
    'trip records all 96 cells every other pack across screens and preserves exact load on save',
    (tester) async {
      extraReplies['2102'] = _cells(4030);
      unawaited(s.connectSaved());
      await pumpReady(tester, RunKind.scan);
      expect(s.reading!.tripCells.points, isEmpty);
      commands.clear();
      final initial = List.generate(96, (i) => 4000 + i);
      extraReplies['2102'] = _cellFrame(initial);
      unawaited(s.toggleTrip());
      await pumpReady(tester, RunKind.trip);
      final trip = s.reading!;
      final points = trip.tripCells.points;
      expect(samples(), ['2101', '2102']);
      expect(points.single.cells, initial);
      expect(points.single.spread, 95);
      expect(points.single.time, trip.receivedAt['delta']);
      expect(points.single.load, same(trip.loadTrace.points.single));
      expect(points.single.load?.drawAmps, 12.5);

      for (final (i, layer) in [
        null,
        VehicleLayer.energy,
        VehicleLayer.temperature,
      ].indexed) {
        s.showVehicleLayer(layer);
        commands.clear();
        final cells = List.generate(96, (n) => 4100 - n * (i + 1));
        extraReplies['2102'] = _cellFrame(cells);
        extraReplies['2101'] = _pack(soc, milliamps: -3000);
        await tester.pump(const Duration(milliseconds: 450));
        expect(samples(), ['2101']);
        expect(points, hasLength(i + 1));
        final amps = [95, -10, 25][i];
        extraReplies['2101'] = _pack(
          soc,
          milliamps: -amps * 1000,
          centivolts: 35000,
        );
        await tester.pump(const Duration(milliseconds: 450));
        expect(samples(), ['2101', '2101', '2102']);
        expect(points, hasLength(i + 2));
        final point = points.last;
        expect(point.cells, cells);
        expect(point.spread, 95 * (i + 1));
        expect(point.split, isFalse);
        expect(point.load, same(trip.loadTrace.points.last));
        expect(point.load?.volts, 350);
        expect(point.load?.drawAmps, amps);
        expect(point.load?.kw, closeTo(0.35 * amps, 1e-8));
      }
      expect(trip.powerTrace, hasLength(7));
      expect(trip.isolationTrace, hasLength(7));
      unawaited(s.toggleTrip());
      await pumpReady(tester, RunKind.scan);
      expect(s.reading!.tripCells.points, isEmpty);
      final saved = s.batteryRecords.singleWhere((r) => r.kind == RunKind.trip);
      expect(saved.complete, isTrue);
      final restored = BatteryRun.fromJson(
        jsonDecode(jsonEncode(saved.toJson())),
      );
      expect(restored.tripCells.points, hasLength(points.length));
      for (final (i, p) in restored.tripCells.points.indexed) {
        expect(p.time, points[i].time);
        expect(p.cells, points[i].cells);
        expect(p.load?.time, points[i].load?.time);
        expect(p.load?.kw, points[i].load?.kw);
      }
      await s.stop();
    },
  );

  testWidgets(
    'trip cells layer reads every cycle, separates gaps and never reuses load or repeats VCM',
    (tester) async {
      s.selectIsolationSource(IsolationSource.vcm);
      extraReplies.addAll({'2102': _cells(4010), '22124F': '79A0562124F0385'});
      unawaited(s.connectSaved());
      await pumpReady(tester, RunKind.scan);
      commands.clear();
      s.showVehicleLayer(VehicleLayer.cells);
      unawaited(s.toggleTrip());
      await pumpReady(tester, RunKind.trip);
      final trip = s.reading!;
      final points = trip.tripCells.points;
      const cycle = ['2101', '22124F', '2102'];
      expect(samples(), cycle);
      expect(points.single.spread, 40);
      expect(trip.values['isolation'], 901);
      final page = trip.pages['2102'];
      for (final bad in [
        'NO DATA',
        _cellFrame([0, ...List.filled(95, 4100)]),
      ]) {
        commands.clear();
        extraReplies['2102'] = bad;
        await tester.pump(const Duration(milliseconds: 450));
        expect(samples(), cycle);
        expect(s.cellsStale, isTrue);
        expect(trip.tripCells.latest, isNull);
        expect(points, hasLength(1));
        expect(trip.pages['2102'], page);
        expect(trip.values['cell95'], 4050);
        expect(trip.values['delta'], 40);
      }
      commands.clear();
      extraReplies['2102'] = _cells(3990);
      extraReplies['2101'] = _pack(soc, milliamps: -25000);
      await tester.pump(const Duration(milliseconds: 450));
      expect(samples(), cycle);
      expect(s.cellsStale, isFalse);
      expect(points.last.split, isTrue);
      expect(points.last.joins(points.first), isFalse);
      expect(points.last.load?.drawAmps, 25);

      commands.clear();
      extraReplies['2101'] = 'NO DATA';
      extraReplies['2102'] = _cells(4045);
      await tester.pump(const Duration(milliseconds: 450));
      expect(samples(), ['2101', '2102']);
      expect(points.last.spread, 5);
      expect(points.last.load, isNull);
      commands.clear();
      extraReplies['2101'] = _pack(soc, milliamps: 7000);
      extraReplies['2102'] = _cells(4030);
      await tester.pump(const Duration(milliseconds: 450));
      expect(samples(), cycle);
      await s.stop();
      for (final record in [trip, BatteryRun.fromJson(trip.toJson())]) {
        final frames = record.tripCells.points;
        expect(frames.map((p) => p.spread), [40, 60, 5, 20]);
        expect(frames[1].split, isTrue);
        expect(frames.map((p) => p.load?.drawAmps), [12.5, 25, null, -7]);
      }
    },
  );

  test(
    'a slow trip 2102 keeps the 96 groups but drops a pack load older than 1.5 s',
    () => _offline(() async {
      extraReplies['2102'] = _cells(4020);
      await s.connectSaved();
      await ready(RunKind.scan);
      nextCellDelay = const Duration(milliseconds: 1600);
      await s.toggleTrip();
      await ready(RunKind.trip);
      final trip = s.reading!;
      final point = trip.tripCells.points.single;
      expect(point.cells, hasLength(96));
      expect(point.spread, 30);
      expect(
        point.time.difference(trip.loadTrace.points.single.time),
        greaterThan(const Duration(milliseconds: 1500)),
      );
      expect(point.load, isNull);
      await s.stop();
      expect(
        BatteryRun.fromJson(trip.toJson()).tripCells.points.single.load,
        isNull,
      );
    }),
  );

  testWidgets('a custom ECU can be read even if the LBC is absent', (t) async {
    extraReplies['2101'] = 'NO DATA';
    extraReplies['22F123'] = '7E80562F123ABCD';
    s.setVisible(true);
    s.settingsOpen(true);
    s.setUdsConsoleOpen(true);
    unawaited(s.connectSaved());
    for (var i = 0; i < 140; i++) {
      await t.pump(const Duration(milliseconds: 100));
      if (commands.where((c) => c == '2101').length >= 6) break;
    }
    expect(commands.where((c) => c == '2101').length, greaterThanOrEqualTo(6));
    expect(s.canToggleTrip, isFalse);
    expect(s.canSendUds, isTrue);
    final result = s.sendUds(UdsRequest.parse('7E0', '7E8', '22 F1 23'));
    for (var i = 0; i < 40 && !s.canSendUds; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(s.canSendUds, isTrue);
    expect((await result).bytes, [0x62, 0xF1, 0x23, 0xAB, 0xCD]);
    expect(connections, ['target']);
    expect(closes, 0);
    s.setUdsConsoleOpen(false);
    s.settingsOpen(false);
    await s.stop();
  });

  testWidgets(
    'a complete 96-group snapshot is published before every pack read and gaps preserve the last frame',
    (tester) async {
      extraReplies['2102'] = _cells(4010);
      unawaited(s.connectSaved());
      for (var i = 0; i < 80 && !s.canToggleTrip; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(s.canToggleTrip, isTrue);
      final run = s.reading!;
      expect(run.values['cell0'], 4010);
      var firstUpdate = false;
      s.addListener(() {
        if (run.values['cell0'] == 4030 && commands.last == '2102') {
          firstUpdate = true;
        }
      });
      final first = commands.where((c) => c == '2102').length;
      extraReplies['2102'] = _cells(4030);
      await tester.pump(const Duration(milliseconds: 650));
      expect(run.values['delta'], 20);
      expect(firstUpdate, isTrue);
      expect(s.cellsStale, isFalse);
      final page = run.pages['2102'];
      for (final reply in ['NO DATA', _cells(0)]) {
        extraReplies['2102'] = reply;
        await tester.pump(const Duration(milliseconds: 650));
        expect(s.cellsStale, isTrue);
        expect(run.values['cell0'], 4030);
        expect(run.pages['2102'], page);
      }
      extraReplies['2102'] = _cells(4047);
      await tester.pump(const Duration(milliseconds: 650));
      expect(run.values['delta'], 3);
      expect(s.cellsStale, isFalse);
      expect(commands.where((c) => c == '2102').length, first + 4);
      expect(s.adapterReport, contains('Интервалы 2102'));
      await s.stop();
    },
  );

  testWidgets(
    'live overview polls 114E on positive current, expires invalid replies immediately',
    (tester) async {
      extraReplies.addAll({
        '2102': _cells(4015),
        '2101': _pack(soc, milliamps: 11870),
        '22114E': '79A0462114E02',
      });
      unawaited(s.connectSaved());
      for (var i = 0; i < 80 && !s.canToggleTrip; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(s.canToggleTrip, isTrue);
      final run = s.reading!;
      expect(run.values['chargeMode'], 2);
      expect(run.pages['22114E'], '62114E02');
      final since = run.receivedAt['chargeMode'];
      expect(since, isNotNull);
      expect(run.chargingSince, since);
      expect(
        commands,
        containsAllInOrder(['2101', '221146', '22114E', '2102']),
      );
      commands.clear();
      for (final (reply, expected) in [
        ('79A0462114E02', 2),
        ('79A0462114E00', 0),
        ('79A0462114E07', null),
        ('79A0462114E03', 3),
        ('NO DATA', null),
      ]) {
        extraReplies['22114E'] = reply;
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 650));
        }
        expect(commands.where((q) => q == '22114E'), hasLength(1));
        expect(run.values['chargeMode'], expected);
        if (expected == 2) {
          expect(run.chargingSince, since);
          expect(run.receivedAt['chargeMode']!.isAfter(since!), isTrue);
        } else if (expected == 3) {
          expect(run.chargingSince, run.receivedAt['chargeMode']);
        } else {
          expect(run.chargingSince, isNull);
        }
        expect(run.pages.containsKey('22114E'), expected != null);
        expect(run.receivedAt.containsKey('chargeMode'), expected != null);
        expect(
          BatteryRun.fromJson(run.toJson()).values['chargeMode'],
          expected,
        );
        commands.clear();
      }
      await s.stop();
    },
  );

  testWidgets(
    'overview requires SOC and a positive current from one frame and never assumes charging',
    (tester) async {
      extraReplies.addAll({'2102': _cells(4015), '2101': _pack(soc)});
      unawaited(s.connectSaved());
      for (var i = 0; i < 80 && !s.canToggleTrip; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final run = s.reading!;
      expect(s.canToggleTrip, isTrue);
      for (final sample in [
        _pack(soc, milliamps: 0),
        _pack(0xffffff, milliamps: 12000),
      ]) {
        extraReplies['2101'] = sample;
        await tester.pump(const Duration(milliseconds: 650));
      }
      expect(commands, isNot(contains('22114E')));
      extraReplies['2101'] = _pack(soc, milliamps: 12000);
      await tester.pump(const Duration(milliseconds: 650));
      expect(commands, contains('22114E'));
      expect(run.values['chargeMode'], isNull);
      extraReplies['2101'] = _pack(soc);
      await tester.pump(const Duration(milliseconds: 650));
      extraReplies['22114E'] = '79A0462114E01';
      extraReplies['2101'] = _pack(soc, milliamps: 12000);
      await tester.pump(const Duration(milliseconds: 650));
      expect(run.values['chargeMode'], 1);
      extraReplies['2101'] = _pack(soc);
      await tester.pump(const Duration(milliseconds: 650));
      expect(run.values['chargeMode'], isNull);
      expect(run.receivedAt['chargeMode'], isNull);
      expect(run.pages.containsKey('22114E'), isFalse);
      await s.stop();
    },
  );

  testWidgets(
    'a late charge-mode reply cannot mask a missing data page in the report',
    (tester) async {
      s.showVehicleLayer(VehicleLayer.energy);
      extraReplies['2102'] = _cells(4030);
      extraReplies['22114E'] = '79A0462114E02';
      unawaited(s.connectSaved());
      for (var i = 0; i < 80 && !s.canToggleTrip; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(s.canToggleTrip, isTrue);
      final initial = commands
          // The summary counts LeafQuery pages. The VCM READY count and
          // identification are separate reads. SBW uses the same ID as cells.
          .where((q) => q.startsWith('2') && q != '2181' && q != '221201')
          .toSet();
      expect(initial, isNot(contains('22114E')));
      expect(
        s.adapterReport,
        contains('Получено групп данных 3 из ${initial.length}'),
      );
      for (int i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 650));
      }
      expect(commands.where((q) => q == '22114E').length, greaterThan(1));
      final count = 'Получено групп данных 4 из ${initial.length + 1}';
      expect(s.adapterReport, contains(count));
      s.showVehicleLayer(VehicleLayer.cells);
      await s.stop();
      expect(s.adapterReport, contains(count));
    },
  );

  testWidgets(
    'missing cells give one recovery poll, then the live energy view resumes',
    (tester) async {
      extraReplies['2102'] = _cells(4030);
      extraReplies['22114E'] = '79A0462114E02';
      unawaited(s.connectSaved());
      for (var i = 0; i < 80 && !s.canToggleTrip; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(s.canToggleTrip, isTrue);
      s.showVehicleLayer(VehicleLayer.energy);
      commands.clear();
      extraReplies['2102'] = 'NO DATA';
      for (var i = 0; i < 2; i++) {
        await tester.pump(const Duration(milliseconds: 650));
        expect(s.cellsStale, isTrue);
      }
      extraReplies['2102'] = _cells(4044);
      await tester.pump(const Duration(milliseconds: 650));
      expect(s.cellsStale, isFalse);
      expect(commands.where((q) => q == 'ATST96'), hasLength(1));
      expect(commands, isNot(contains('ATSH797')));
      expect(commands.where((q) => q == '2101'), hasLength(3));
      await tester.pump(const Duration(milliseconds: 650));
      expect(
        commands,
        containsAllInOrder([
          'ATST96',
          '2102',
          '2101',
          'ATST10',
          '2102',
          '2101',
          '22114E',
        ]),
      );
      expect(s.reading!.values['chargeMode'], 2);
      await s.stop();
    },
  );

  testWidgets(
    'the selected VCM isolation DID is never deferred during cell recovery',
    (tester) async {
      extraReplies.addAll({
        '2102': _cells(4030),
        '2101': _pack(soc, isolation: 907),
        '22124F': '79A0562124F0385',
      });
      s.selectIsolationSource(IsolationSource.vcm);
      unawaited(s.connectSaved());
      for (var i = 0; i < 80 && !s.canToggleTrip; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(s.canToggleTrip, isTrue);
      final run = s.reading!;
      expect(run.values['isolation'], 901);
      commands.clear();
      extraReplies['2102'] = 'NO DATA';
      for (final (reply, expected) in [
        ('79A0562124F025D', 605),
        ('NO DATA', null),
        ('79A0562124F025E', 606),
      ]) {
        extraReplies['22124F'] = reply;
        await tester.pump(const Duration(milliseconds: 650));
        expect(run.values['isolation'], expected);
      }
      expect(commands.where((q) => q == '22124F'), hasLength(3));
      expect(commands.where((q) => q == 'ATST96'), hasLength(1));
      await s.stop();
    },
  );

  testWidgets('a missed relay page marks only that sample unknown', (
    tester,
  ) async {
    extraReplies.addAll({
      '2102': _cells(4015),
      '2103': _relay(0x0b),
      '2101': _pack(soc, isolation: 907),
    });
    unawaited(s.connectSaved());
    for (var i = 0; i < 80 && !s.canToggleTrip; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(s.canToggleTrip, isTrue);
    final run = s.reading!;
    expect(run.values['contactors'], 1);
    extraReplies['2103'] = 'NO DATA';
    await tester.pump(const Duration(milliseconds: 650));
    expect(run.values['contactors'], isNull);
    expect(run.pages.containsKey('2103'), isFalse);
    extraReplies['2103'] = _relay(0x01);
    await tester.pump(const Duration(milliseconds: 650));
    expect(run.values['contactors'], 0);
    expect(run.isolationReadings.map((r) => r.contactors), [1, null, 0]);
    await s.stop();
  });

  testWidgets(
    '2103 updates the live relay even when 2101 has no valid insulation reading',
    (tester) async {
      extraReplies.addAll({
        '2102': _cells(4015),
        '2103': _relay(0x0b),
        '2101': _pack(soc, isolation: 0x03ff),
      });
      unawaited(s.connectSaved());
      for (var i = 0; i < 80 && !s.canToggleTrip; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(s.canToggleTrip, isTrue);
      final run = s.reading!;
      expect(run.values['relayState'], 1);
      expect(run.receivedAt['relayState'], isNotNull);
      expect(run.isolationMohm, isNull);
      for (final (reply, expected) in [
        (_relay(0x01), 0),
        (_relay(0x09), null),
        (_relay(0x0b), 1),
        (_relay(0x03), null),
        (_relay(0x0b), 1),
        ('NO DATA', null),
        (_relay(0x01), 0),
      ]) {
        extraReplies['2103'] = reply;
        await tester.pump(const Duration(milliseconds: 650));
        expect(run.values['relayState'], expected, reason: reply);
        expect(run.receivedAt.containsKey('relayState'), expected != null);
        expect(run.values['contactors'], isNull);
        expect(run.isolationMohm, isNull);
        expect(run.isolationReadings, isEmpty);
      }
      await s.stop();
    },
  );

  testWidgets(
    'a trip keeps the overview relay count and its time without inheriting the live state',
    (tester) async {
      extraReplies.addAll({
        '2181': _identityReply('ZE1-123456'),
        '2102': _cells(4015),
        '2103': _relay(0x0b),
        '2165': _lbcFrames(
          ByteData(380)
            ..setUint16(0, 0x6165)
            ..setUint32(374, 3000000)
            ..setUint16(378, 4321),
        ),
      });
      unawaited(s.connectSaved());
      for (var i = 0; i < 80 && !s.canToggleTrip; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(s.canToggleTrip, isTrue);
      final scan = s.reading!;
      expect(scan.values['relayState'], 1);
      expect(scan.values['hvRelaySessions'], 4321);
      final measured = scan.receivedAt['hvRelaySessions'];
      expect(measured, isNotNull);
      expect(scan.relaySessions?.count, 4321);
      expect(scan.relaySessions?.at, measured);
      expect(commands.where((q) => q == '2165'), hasLength(1));

      extraReplies['2103'] = 'NO DATA';
      unawaited(s.toggleTrip());
      for (var i = 0; i < 80 && !(s.onTrip && s.canToggleTrip); i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(s.canToggleTrip, isTrue);
      final trip = s.reading!;
      expect(trip.kind, RunKind.trip);
      expect(trip.relaySessions?.count, 4321);
      expect(trip.relaySessions?.at, measured);
      expect(trip.values['hvRelaySessions'], isNull);
      expect(trip.pages.containsKey('2165'), isFalse);
      expect(trip.values['relayState'], isNull);
      expect(trip.receivedAt['relayState'], isNull);
      expect(trip.values['contactors'], isNull);
      expect(commands.where((q) => q == '2165'), hasLength(1));
      await s.stop();
      final saved = BatteryRun.fromJson(trip.toJson());
      expect(saved.relaySessions, scan.relaySessions);
      expect(saved.values['hvRelaySessions'], isNull);
      expect(saved.values['relayState'], isNull);
    },
  );

  test(
    'read 2181 once per connection, never carry over identity or HV estimates',
    () => _offline(() async {
      const id = 'ZE1-123456';
      extraReplies.addAll({
        '2181': _identityReply(id),
        '221103': '79A04621103A3',
        '221183': '79A05621183FF80',
        '221247': '79A056212470315',
        '221261': '79A046212610C',
        '221146': '79A056211460064',
      });
      await s.connectSaved();
      await ready(RunKind.scan);
      final run = s.reading!;
      expect(s.selectedVin, id);
      expect(run.vin, id);
      expect(run.pages, isNot(contains('2181')));
      expect(s.adapterReport, isNot(contains(id)));
      expect(run.diagnostics(), isNot(contains(id)));
      expect(run.values['battery12Volts'], closeTo(13.04, .001));
      expect(run.values['battery12Amps'], -.5);
      expect(run.values['acAmpsEstimate'], closeTo(600 / 394.5, 1e-8));
      expect(run.values['inverterAmpsEstimate'], closeTo(4000 / 394.5, 1e-8));
      await s.toggleTrip();
      await ready(RunKind.trip);
      expect(s.reading!.vin, id);
      await s.stop();
      expect(s.records.single.vin, id);
      expect(commands.where((q) => q == '2181'), hasLength(1));
      extraReplies.clear();
      await s.connectSaved();
      await ready(RunKind.scan);
      expect(s.selectedVin, isNull);
      expect(s.reading!.vin, isNull);
      expect(s.runs, hasLength(1));
      expect(s.reading!.values['inverterAmpsEstimate'], isNull);
      s.selectVehicle(id);
      expect(s.overviewVin, isNull);
      expect(s.runs.every((r) => r.vin == id), isTrue);
      await s.stop();
      expect(s.records.first.vin, isNull);
      expect(commands.where((q) => q == '2181'), hasLength(2));
    }),
  );

  testWidgets(
    'a missed 2101 cannot leave a previous live resistance after restore',
    (tester) async {
      extraPacks.addAll([
        _pack(soc, isolation: 605),
        _pack(soc, isolation: 606),
        'NO DATA',
        _pack(soc, isolation: 907),
      ]);
      unawaited(s.connectSaved());
      for (var i = 0; i < 80 && !s.canToggleTrip; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final run = s.reading!;
      expect(run.isolationMohm, closeTo(.249257, .000001));
      await tester.pump(const Duration(milliseconds: 650));
      expect(run.isolationMohm, closeTo(.250536, .000001));
      await tester.pump(const Duration(milliseconds: 650));
      expect(run.isolationMohm, isNull);
      expect(run.isolationUnavailable, isTrue);
      expect(BatteryRun.fromJson(run.toJson()).isolationMohm, isNull);
      await tester.pump(const Duration(milliseconds: 650));
      expect(run.isolationMohm, closeTo(5.38033, .00001));
      expect(run.isolationUnavailable, isFalse);
      await s.stop();
    },
  );

  test(
    'automatic check keeps polling until the user disconnects',
    () => _offline(() async {
      s.setVisible(true);
      expect(s.monitoringReady, isFalse);
      await s.checkLink();
      await ready(RunKind.scan);
      expect(s.reading?.values['soc'], 72.5);
      soc = 724000;
      await _until(s, () => s.reading?.values['soc'] == 72.4);
      expect(s.phase, LinkPhase.connected);
      expect(closes, 0);

      await s.stop();
      s.setVisible(false);
      s.setVisible(true);
      await s.checkLink();
      expect(s.phase, LinkPhase.idle);
      expect(s.reading, isNull);
      expect(s.monitoringReady, isFalse);
      expect(scans, 1);
      expect(connections, ['target']);
      expect(closes, 1);

      await s.connectSaved();
      await ready(RunKind.scan);
      expect(connections, ['target', 'target']);
      await s.stop();
    }),
  );

  test(
    'manual first connection and a complete trip share one Viecar link',
    () => _offline(() async {
      s.setVisible(true);
      expect(s.device, isNull);
      await s.connectSaved();
      await ready(RunKind.scan);
      expect(scans, 1);
      expect(connections, ['target']);

      await s.toggleTrip();
      await ready(RunKind.trip);
      final trip = s.reading!;
      await _until(s, () => trip.observedSeconds > 0);
      expect(trip.values['outKwh'], greaterThan(0));
      expect(trip.values['inKwh'], 0);

      await s.toggleTrip();
      await ready(RunKind.scan);
      final saved = s.batteryRecords
          .where((r) => r.kind == RunKind.trip)
          .single;
      expect(saved.key, trip.key);
      expect(saved.complete, isTrue);
      expect(saved.values['soc'], 72.5);
      expect(saved.observedSeconds, greaterThan(0));
      expect(scans, 1);
      expect(connections, ['target']);
      expect(closes, 0);

      await s.stop();
      expect(closes, 1);
      expect(
        s.batteryRecords.where((r) => r.kind == RunKind.trip),
        hasLength(1),
      );
    }),
  );
  test(
    'trip insulation and load use each 2101 once, including a 03FF gap',
    () => _offline(() async {
      tripPacks.addAll([
        _pack(soc, isolation: 0x0385),
        _pack(soc, isolation: 0x03ff, milliamps: -90000, centivolts: 34000),
        _pack(soc, isolation: 860, milliamps: -50000, centivolts: 35000),
        _pack(soc, isolation: 907, milliamps: 18000, centivolts: 37000),
      ]);
      s.setVisible(true);
      await s.connectSaved();
      await ready(RunKind.scan);
      final before = s.reading!;
      expect(before.isolationMohm, .01);
      expect(before.isolationTrace, isEmpty);

      await s.toggleTrip();
      await ready(RunKind.trip);
      final trip = s.reading!;
      await _until(s, () => trip.isolationTrace.length >= 2);
      expect(trip.isolationMohm, isNull);
      expect(trip.isolationTrace[1].mohm, isNull);
      expect(trip.isolationTrace[1].kw, closeTo(30.6, 1e-9));
      expect(trip.minIsolation, trip.isolationTrace.first);
      expect(trip.maxIsolation, trip.isolationTrace.first);
      await _until(s, () => trip.isolationTrace.length >= 4);
      await s.toggleTrip();
      await ready(RunKind.scan);
      final after = s.reading!;
      expect(after.isolationTrace, isEmpty);
      expect(after.isolationMohm, .01);
      expect(before.isolationTrace, isEmpty);
      expect(tripPacks, isEmpty);
      expect(commands, isNot(contains('2105')));
      expect(connections, ['target']);

      final saved = s.batteryRecords.singleWhere((r) => r.kind == RunKind.trip);
      expect(saved.complete, isTrue);
      expect(saved.key, trip.key);
      final json =
          jsonDecode(jsonEncode(saved.toJson())) as Map<String, dynamic>;
      final restored = BatteryRun.fromJson(json);
      for (final record in [saved, restored]) {
        final trace = record.isolationTrace;
        expect(trace, hasLength(4));
        final load = record.loadTrace.points;
        expect(load.map((p) => p.time), trace.map((p) => p.time));
        expect(load.map((p) => p.volts), [365.25, 340, 350, 370]);
        expect(load.map((p) => p.drawAmps), [12.5, 90, 50, -18]);
        expect(load.map((p) => p.kw), trace.map((p) => p.kw));
        expect(
          trace.map((point) => point.time),
          record.powerTrace.map((p) => p.time),
        );
        expect(
          trace.map((point) => point.kw),
          record.powerTrace.map((p) => p.value),
        );
        expect(trace.map((point) => point.kw), [
          closeTo(4.565625, 1e-9),
          closeTo(30.6, 1e-9),
          closeTo(17.5, 1e-9),
          closeTo(-6.66, 1e-9),
        ]);
        expect(trace.map((point) => point.mohm), [
          closeTo(4.981432016, 1e-8),
          isNull,
          closeTo(2.255625946, 1e-8),
          closeTo(5.380330465, 1e-8),
        ]);
        expect(record.minIsolation, trace[2]);
        expect(record.maxIsolation, trace[3]);
      }
      expect(restored.isolationTrace, saved.isolationTrace);

      // Older trips have a final pack reading but no synchronized series.
      json.remove('isolationSeries');
      final legacy = BatteryRun.fromJson(json);
      expect(legacy.powerTrace, saved.powerTrace);
      expect(legacy.isolationMohm, closeTo(5.380330465, 1e-8));
      expect(legacy.isolationTrace, isEmpty);
      expect(legacy.minIsolation, isNull);
      expect(legacy.maxIsolation, isNull);

      // Reusing the same BLE link must start a fresh set of extrema.
      await s.toggleTrip();
      await ready(RunKind.trip);
      final next = s.reading!;
      expect(next.isolationTrace.single.mohm, .01);
      expect(next.minIsolation, next.isolationTrace.single);
      expect(next.maxIsolation, next.isolationTrace.single);
      expect(saved.isolationTrace, restored.isolationTrace);
      expect(commands, isNot(contains('2105')));
      expect(connections, ['target']);
      await s.stop();
    }),
  );
  testWidgets(
    'Car starts a trip and opens its saved summary and history on one link',
    (tester) async {
      widgetTest = true;
      // The active vehicle scene otherwise animates continuously on return.
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(LeafApp(session: s));
      await tester.pumpAndSettle();
      expect(find.text('Автомобиль'), findsOneWidget);
      expect(find.text('Подключиться'), findsNothing);
      expect(find.text('Начать поездку'), findsNothing);
      await tester.tap(find.byTooltip('Настройки'));
      await tester.pumpAndSettle();
      expect(find.text('Подключиться'), findsOneWidget);
      await tester.tap(find.text('Подключиться'));
      for (int i = 0; i < 32 && !s.canToggleTrip; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      await tester.pump();
      expect(s.canToggleTrip, isTrue);
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump();
      expect(find.text('Отключиться'), findsNothing);
      expect(find.text('Начать поездку'), findsOneWidget);
      await tester.tap(find.text('Начать поездку'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(TripPanel), findsOneWidget);
      expect(find.text('Отключиться'), findsNothing);
      expect(find.text('Завершить поездку'), findsOneWidget);
      expect(s.reading!.voltageTrace.length, greaterThan(1));
      await tester.tap(find.text('Завершить поездку'));
      await tester.pumpAndSettle();
      expect(find.byType(TripPanel), findsOneWidget);
      expect(s.batteryRecords.first.kind, RunKind.trip);
      expect(s.batteryRecords.first.complete, isTrue);
      expect(connections, ['target']);
      expect(closes, 0);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('История').last);
      await tester.pumpAndSettle();
      expect(find.text('Поездки'), findsOneWidget);
      await tester.tap(find.text('Авто').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Настройки'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Отключиться'));
      await tester.pumpAndSettle();
      expect(find.text('Подключиться'), findsOneWidget);
      expect(s.active, isFalse);
      expect(closes, 1);
      expect(tester.takeException(), isNull);
    },
  );
}
