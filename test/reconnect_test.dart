import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/elm327.dart';
import 'package:leaf_link/session.dart';

// Keep the real BLE platform codec, ELM prompt parser and polling timers.
// Only the platform side is substituted, including the disconnect event.
String _multi(String id, List<int> data) {
  String line(List<int> bytes) =>
      '$id${bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase().padRight(16, '0')}';
  return [
    line([0x10 | (data.length >> 8), data.length & 0xff, ...data.take(6)]),
    for (int i = 6, seq = 1; i < data.length; i += 7, seq++)
      line([0x20 | (seq & 15), ...data.skip(i).take(7)]),
  ].join('\r');
}

class _Bench {
  static const channel = MethodChannel('leaflink/ble');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final commands = <String>[];
  final connections = <String>[];
  String vin = 'ZE1-123456';
  String totals = 'NO DATA';
  int volts = 375;
  int soc = 70;
  int failedConnections = 0;
  bool canDown = false;
  final packErrors = <String>[];
  String manual = '7E8 03 7F 22 31';
  bool writing = false, overlapping = false;
  void Function()? duringPack;

  String get pack {
    if (packErrors.isNotEmpty) return packErrors.removeAt(0);
    final pdu = ByteData(53)
      ..setUint16(0, 0x6101)
      ..setInt32(8, -20000)
      ..setUint16(20, volts * 100)
      ..setUint16(24, 907)
      ..setUint32(32, soc * 10000);
    return _multi('7BB', pdu.buffer.asUint8List());
  }

  late final cells = _multi('7BB', [
    0x61,
    0x02,
    for (int i = 0; i < 96; i++) ...[0x0F, 0x10 + i],
    0,
    0,
    0,
    0,
  ]);

  Future<void> emit(String method, [Object? data]) =>
      messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, data)),
        null,
      );
  Future<void> drop() => emit('disconnected');

  void open() {
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'scan':
          return [
            {'name': 'Viecar', 'id': 'radio', 'rssi': -42},
          ];
        case 'connect':
          connections.add(call.arguments as String);
          if (failedConnections > 0) {
            failedConnections--;
            throw PlatformException(code: 'notFound');
          }
          return 'Viecar';
        case 'close':
          return null;
        case 'write':
          if (writing) overlapping = true;
          writing = true;
          try {
            final cmd = String.fromCharCodes(call.arguments as Uint8List)
                .trim();
            commands.add(cmd);
            if (cmd == '2101') duringPack?.call();
            final answer = switch (cmd) {
              'ATI' => 'ELM327 v1.5',
              'ATRV' => '13.0V',
              _ when canDown && !cmd.startsWith('AT') => 'CAN ERROR',
              '2181' when vin.isEmpty => 'NO DATA',
              '2181' => _multi('79A', [
                0x61,
                0x81,
                ...vin.codeUnits,
                ...List.filled(19 - vin.length, 0),
              ]),
              '2101' => pack,
              '2102' => cells,
              '2165' => totals,
              '22F123' => manual,
              _ when cmd.startsWith('AT') => 'OK',
              _ => 'NO DATA',
            };
            await emit('bytes', Uint8List.fromList('$answer\r>'.codeUnits));
            return null;
          } finally {
            writing = false;
          }
        default:
          fail('Unexpected operation ${call.method}');
      }
    });
  }
}

Future<void> _until(WidgetTester t, bool Function() ready) async {
  for (int i = 0; i < 160 && !ready(); i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
  expect(ready(), isTrue, reason: 'Condition was not met in 16 seconds');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late LeafSession s;
  late _Bench bench;
  setUp(() {
    bench = _Bench()..open();
    s = LeafSession(
      resolveWifi: (_) async => fail('Unexpected Wi-Fi fallback'),
    );
  });
  tearDown(() {
    s.dispose();
    expect(bench.overlapping, isFalse);
    bench.messenger.setMockMethodCallHandler(_Bench.channel, null);
  });

  Future<void> connect(WidgetTester t, {bool trip = false}) async {
    s.setVisible(true);
    unawaited(s.connectSaved());
    await _until(t, () => s.canToggleTrip);
    expect(s.reading!.vin, bench.vin);
    expect(s.reading!.values['volts'], 375);
    if (trip) {
      unawaited(s.toggleTrip());
      await _until(t, () => s.onTrip && s.canToggleTrip);
      expect(s.reading!.pages['start_2101'], isNotNull);
    }
  }

  Future<void> pause(WidgetTester t) async {
    await bench.drop();
    await _until(t, () => s.recovering && s.tripPaused && !s.closing);
    expect(s.canSendUds, isFalse);
    expect(s.canToggleTrip, isFalse);
    expect(bench.connections, ['radio']);
    expect(s.events.value.any((e) => e.source == 'BLE' && e.isError), isTrue);
  }

  test(
    'a paused trip and errors survive relaunch until the trip is ended',
    () async {
      final dir = await Directory.systemTemp.createTemp('leaflink-trip-');
      addTearDown(() => dir.delete(recursive: true));

      Future<void> reopen() async {
        s.dispose();
        s = LeafSession(
          log: LocalLog(dir),
          resolveWifi: (_) async => fail('Unexpected Wi-Fi fallback'),
        );
        await s.restore();
        expect(s.storageWarning, isNull);
      }

      Future<void> waitFor(bool Function() ready) async {
        if (ready()) return;
        final done = Completer<void>();
        void onState() {
          if (!done.isCompleted && ready()) done.complete();
        }

        s.addListener(onState);
        try {
          await done.future.timeout(const Duration(seconds: 10));
        } finally {
          s.removeListener(onState);
        }
      }

      await reopen();
      s.setVisible(true);
      await s.connectSaved();
      await waitFor(() => s.canToggleTrip);
      await s.toggleTrip();
      await waitFor(() => s.onTrip && s.canToggleTrip);
      final trip = s.reading!;
      final key = trip.key;
      final start = trip.pages['start_2101'];
      expect(start, isNotNull);
      bench.volts = 341;
      final rejected = await s.sendUds(
        UdsRequest.parse('7E0', '7E8', '22 F1 23'),
      );
      expect(rejected.status, contains('7F 22 31'));
      await waitFor(() => trip.values['volts'] == 341);
      await bench.drop();
      await waitFor(() => s.phase == LinkPhase.failed && s.tripPaused);
      expect(s.storageWarning, isNull);
      s.setVisible(false);

      await reopen();
      expect(s.onTrip, isTrue);
      expect(s.recovering, isTrue);
      expect(s.tripPaused, isTrue);
      expect(s.reading!.key, key);
      expect(s.reading!.vin, bench.vin);
      expect(s.reading!.pages['start_2101'], start);
      expect(s.reading!.values['tripMinVolts'], 341);
      expect(s.reading!.values['volts'], isNull);
      expect(
        s.batteryRecords.where((item) => item.kind == RunKind.trip),
        isEmpty,
      );
      expect(s.events.value.any((e) => e.source == 'BLE' && e.isError), isTrue);
      expect(
        s.events.value.any(
          (e) =>
              e.source == 'UDS' && e.isError && e.message.contains('7F 22 31'),
        ),
        isTrue,
      );
      expect(
        s.events.value.map((e) => e.message).join(),
        isNot(contains(bench.vin)),
      );

      bench.volts = 390;
      s.setVisible(true);
      await waitFor(() => s.canToggleTrip && s.onTrip && !s.tripPaused);
      expect(s.reading!.key, key);
      expect(s.reading!.values['tripMaxVolts'], 390);
      expect(s.reading!.values['tripMinVolts'], 341);
      await s.stop();
      expect(s.storageWarning, isNull);

      await reopen();
      expect(s.reading, isNull);
      expect(s.recovering, isFalse);
      expect(s.tripPaused, isFalse);
      final saved = s.batteryRecords.singleWhere((r) => r.kind == RunKind.trip);
      expect(saved.complete, isTrue);
      expect(saved.key, key);
      expect(saved.pages['start_2101'], start);
      expect(
        saved.voltageTrace.map((p) => p.value),
        containsAllInOrder([375, 341, 390]),
      );
      expect(bench.connections, ['radio', 'radio']);
    },
  );

  testWidgets(
    'Saved obdii paces VIN and cells on startup, fast polls, trip and reconnect',
    (t) async {
      s.chooseAdapter(via: (id: 'radio', name: 'obdii', rssi: -45));
      await connect(t);
      await _until(
        t,
        () => bench.commands.where((q) => q == '2102').length >= 3,
      );
      expect(s.reading!.pages['2102'], hasLength(396));
      unawaited(s.toggleTrip());
      await _until(t, () => s.onTrip && s.canToggleTrip);
      await pause(t);
      await _until(t, () => !s.tripPaused && s.canToggleTrip);
      expect(bench.connections, ['radio', 'radio']);
      expect(bench.commands, isNot(contains('ATST10')));
      expect(bench.commands, isNot(contains('ATFCSD300003')));
      String? flow;
      for (final cmd in bench.commands) {
        if (cmd == 'ATI') flow = null;
        if (cmd.startsWith('ATFCSD')) flow = cmd;
        if (!cmd.startsWith('AT')) expect(flow, 'ATFCSD300032', reason: cmd);
      }
      await s.stop();
    },
  );

  testWidgets(
    'CAN errors on startup keep BLE open and resume under the new VIN',
    (t) async {
      bench.canDown = true;
      s.setVisible(true);
      unawaited(s.connectSaved());
      await _until(t, () => s.scanStatus?.contains('Нет связи по CAN') == true);
      final link = s.diagnosticLink;
      final empty = s.reading!;
      expect(link, isNotNull);
      expect(s.canToggleTrip, isFalse);
      expect(empty.vin, isNull);
      expect(empty.hasRecord, isFalse);
      expect(s.samples, hasLength(1));
      List<String> requests() =>
          bench.commands.where((c) => !c.startsWith('AT')).toList();
      expect(requests(), ['2181', '2103', '2101']);
      await t.pump(const Duration(seconds: 1));
      expect(requests(), hasLength(3));
      for (int i = 0; i < 4; i++) {
        await t.pump(const Duration(seconds: 2));
      }
      expect(requests().skip(3), List.filled(4, '2181'));
      expect(s.recovering, isFalse);
      expect(s.phase, LinkPhase.connected);
      expect(s.diagnosticLink, same(link));
      expect(bench.connections, ['radio']);
      bench.vin = 'ZE1-654321';
      bench.volts = 352;
      bench.canDown = false;
      await _until(t, () => s.canToggleTrip);
      expect(s.diagnosticLink, same(link));
      expect(s.reading, isNot(same(empty)));
      expect(s.reading!.vin, bench.vin);
      expect(s.selectedVin, bench.vin);
      expect(s.scanStatus, isNull);
      expect(s.reading!.values['volts'], 352);
      expect(s.reading!.pages['2102'], isNotNull);
      expect(requests().skip(7).take(4), ['2181', '2103', '2101', '2104']);
      expect(bench.connections, ['radio']);
      expect(s.records.single.vin, isNull);
      expect(s.visibleVoltage, isEmpty);
      expect(s.batteryRecords, isEmpty);
      await s.stop();
      expect(s.batteryRecords.single.vin, bench.vin);
    },
  );

  testWidgets(
    'Idle CAN probes service one manual and one scanner read without replay',
    (t) async {
      bench.canDown = true;
      s.setVisible(true);
      unawaited(s.connectSaved());
      await _until(t, () => s.scanStatus?.contains('Нет связи по CAN') == true);
      s.setUdsConsoleOpen(true);
      final manual = s.sendUds(UdsRequest.parse('7E0', '7E8', '22 F1 23'));
      await _until(t, () => s.canSendUds);
      expect((await manual).status, 'CAN ERROR');
      final scanner = s.ecuRead('797', '79A', '2183');
      await _until(t, () => s.canDiagnose);
      expect((await scanner).status, 'CAN ERROR');
      s.setUdsConsoleOpen(false);
      bench.canDown = false;
      await _until(t, () => s.canToggleTrip);
      expect(bench.commands.where((c) => c == '22F123'), hasLength(1));
      expect(bench.commands.where((c) => c == '2183'), hasLength(1));
      expect(bench.commands.any((c) => c.startsWith('14')), isFalse);
      expect(bench.connections, ['radio']);
      await s.stop();
    },
  );

  testWidgets(
    'A real BLE loss still reconnects during CAN standby, stop cancels probes',
    (t) async {
      bench.canDown = true;
      s.setVisible(true);
      unawaited(s.connectSaved());
      await _until(t, () => s.scanStatus?.contains('Нет связи по CAN') == true);
      await bench.drop();
      await _until(
        t,
        () =>
            bench.connections.length == 2 &&
            s.scanStatus?.contains('Нет связи по CAN') == true,
      );
      await s.stop();
      final count = bench.commands.length;
      await t.pump(const Duration(seconds: 12));
      expect(bench.commands.length, count);
      expect(bench.connections, ['radio', 'radio']);
      expect(s.batteryRecords, isEmpty);
      expect(s.phase, LinkPhase.idle);
    },
  );

  testWidgets('CAN errors on an active trip keep its VIN and samples', (
    t,
  ) async {
    await connect(t, trip: true);
    final trip = s.reading!;
    final first = trip.pages['start_2101'];
    bench.commands.clear();
    bench.canDown = true;
    await _until(t, () => bench.commands.where((c) => c == '2101').length >= 4);
    expect(s.onTrip, isTrue);
    expect(s.reading, same(trip));
    expect(s.tripPaused, isFalse);
    bench.canDown = false;
    bench.volts = 344;
    await _until(t, () => trip.values['volts'] == 344);
    expect(trip.pages['start_2101'], first);
    expect(trip.vin, bench.vin);
    expect(bench.commands, isNot(contains('2181')));
    expect(bench.connections, ['radio']);
    await s.stop();
  });

  testWidgets('failed BLE retries back off without replacing a paused trip', (
    t,
  ) async {
    await connect(t, trip: true);
    final trip = s.reading!;
    bench.failedConnections = 4;
    await pause(t);
    for (final (i, seconds) in [1, 2, 4, 8].indexed) {
      await t.pump(Duration(milliseconds: seconds * 1000 - 200));
      expect(bench.connections, hasLength(i + 1));
      await _until(
        t,
        () => bench.connections.length == i + 2 && s.phase == LinkPhase.failed,
      );
      expect(s.tripPaused, isTrue);
      expect(s.recovering, isTrue);
      expect(s.reading, same(trip));
      expect(trip.complete, isFalse);
    }
    bench.volts = 348;
    await t.pump(const Duration(seconds: 14));
    expect(bench.connections, hasLength(5));
    await _until(t, () => s.canToggleTrip && !s.recovering);
    expect(bench.connections, List.filled(6, 'radio'));
    expect(s.reading, same(trip));
    expect(trip.values['tripMaxVolts'], 375);
    expect(trip.values['tripMinVolts'], 348);
    await s.stop();
  });

  testWidgets('a BLE reconnection resumes the same VIN and original trip', (
    t,
  ) async {
    await connect(t, trip: true);
    final trip = s.reading!;
    final key = trip.key;
    final start = trip.pages['start_2101'];
    bench.volts = 341;
    await _until(t, () => trip.values['volts'] == 341);
    expect(trip.values['tripMinVolts'], 341);
    final before = trip.observedSeconds;
    await pause(t);
    expect(s.reading, same(trip));
    expect(trip.complete, isFalse);
    expect(trip.values['volts'], isNull);
    bench.volts = 390;
    bench.soc = 68;
    expect(trip.relaySessions, isNull);
    bench.totals = _multi('7BB', [
      0x61,
      0x65,
      ...List.filled(376, 0),
      0x24,
      0x67,
    ]);
    await _until(
      t,
      () => s.onTrip && !s.recovering && !s.tripPaused && s.canToggleTrip,
    );
    expect(bench.connections, ['radio', 'radio']);
    expect(trip.relaySessions?.count, 9319);
    expect(bench.commands.where((q) => q == '2181'), hasLength(2));
    expect(s.reading!.key, key);
    expect(s.reading!.pages['start_2101'], start);
    expect(s.reading!.values['startSoc'], 70);
    expect(s.reading!.values['soc'], 68);
    expect(s.reading!.values['tripMinVolts'], 341);
    expect(s.reading!.values['tripMaxVolts'], 390);
    expect(
      s.reading!.observedSeconds,
      before,
      reason: 'The outage must not accumulate energy',
    );
    expect(
      s.reading!.isolationTrace.any((point) => point.mohm == null),
      isTrue,
    );
    expect(s.batteryRecords.where((v) => v.kind == RunKind.trip), isEmpty);
    await s.stop();
    final saved = s.batteryRecords.singleWhere((v) => v.kind == RunKind.trip);
    expect(saved.key, key);
    expect(saved.complete, isTrue);
    expect(
      saved.voltageTrace.map((p) => p.value),
      containsAllInOrder([375, 341, 390]),
    );
    await t.pump(const Duration(seconds: 20));
    expect(bench.connections, hasLength(2));
  });

  testWidgets(
    'a missing VIN keeps the trip paused, a queued read never crosses connections',
    (t) async {
      await connect(t, trip: true);
      final trip = s.reading!;
      final pending = s.sendUds(UdsRequest.parse('7E0', '7E8', '22 F1 23'));
      expect(s.canSendUds, isFalse);
      await pause(t);
      expect((await pending).bytes, isNull);
      bench.vin = '';
      bench.volts = 405;
      await _until(
        t,
        () => bench.connections.length == 2 && s.phase == LinkPhase.failed,
      );
      expect(s.reading, same(trip));
      expect(s.tripPaused, isTrue);
      expect(s.recovering, isTrue);
      expect(trip.values['tripMaxVolts'], 375);
      expect(bench.commands.last, '2181');
      await t.pump(const Duration(seconds: 1));
      expect(bench.connections, hasLength(2));
      bench.vin = trip.vin!;
      bench.volts = 364;
      await _until(t, () => s.canToggleTrip && !s.tripPaused);
      expect(bench.connections, hasLength(3));
      expect(s.reading, same(trip));
      expect(trip.values['tripMinVolts'], 364);
      expect(trip.values['tripMaxVolts'], 375);
      expect(bench.commands, isNot(contains('22F123')));
      await s.stop();
    },
  );

  testWidgets(
    'a vehicle change cannot append the second car to the first trip',
    (t) async {
      await connect(t, trip: true);
      final first = s.reading!;
      await pause(t);
      bench.vin = 'ZE1-654321';
      bench.volts = 390;
      await _until(
        t,
        () => bench.connections.length >= 2 && !s.recovering && !s.closing,
      );
      expect(s.onTrip, isFalse);
      final old = s.batteryRecords.singleWhere((v) => v.kind == RunKind.trip);
      expect(old.key, first.key);
      expect(old.vin, 'ZE1-123456');
      expect(old.values['tripMaxVolts'], 375);
      expect(old.voltageTrace.map((p) => p.value), isNot(contains(390)));
      if (s.active) {
        await _until(t, () => s.canToggleTrip);
        expect(s.reading!.vin, bench.vin);
        expect(s.reading!.kind, RunKind.scan);
        expect(s.reading!.values['volts'], 390);
      }
      await s.stop();
    },
  );

  for (final trip in [false, true]) {
    testWidgets(
      'settings defer idle recovery but let trips resume, trip=$trip',
      (t) async {
        await connect(t, trip: trip);
        final previous = s.reading;
        await bench.drop();
        await _until(t, () => s.recovering && !s.closing);
        s.settingsOpen(true);
        if (trip) {
          await _until(t, () => !s.recovering && s.canToggleTrip);
          expect(s.reading, same(previous));
        } else {
          await t.pump(const Duration(seconds: 15));
          await s.checkLink();
          expect(bench.connections, ['radio']);
        }
        s.settingsOpen(false);
        await _until(t, () => !s.recovering && s.canToggleTrip);
        expect(bench.connections, ['radio', 'radio']);
        await s.stop();
      },
    );
  }

  for (final lost in [false, true]) {
    testWidgets(
      'gear pauses the same trip without background retries, lost=$lost',
      (t) async {
        await connect(t, trip: true);
        final trip = s.reading!;
        if (lost) await pause(t);
        s.settingsOpen(true);
        await s.disconnectAdapter();
        s.settingsOpen(false);
        expect(s.tripPaused, isTrue);
        expect(s.recovering, isFalse);
        expect(s.reading, same(trip));
        s.setVisible(false);
        await s.stop(byUser: false);
        s.setVisible(true);
        await t.pump(const Duration(seconds: 40));
        expect(bench.connections, ['radio']);
        s.settingsOpen(true);
        unawaited(s.connectSaved());
        await _until(t, () => s.canToggleTrip && !s.tripPaused);
        s.settingsOpen(false);
        expect(bench.connections, ['radio', 'radio']);
        expect(s.reading, same(trip));
        expect(trip.values['tripMaxVolts'], 375);
        await s.stop();
      },
    );
  }

  testWidgets(
    'manual stop while waiting cancels retries and retains the trip',
    (t) async {
      await connect(t, trip: true);
      final key = s.reading!.key;
      await pause(t);
      await s.stop();
      expect(s.tripPaused, isFalse);
      expect(s.recovering, isFalse);
      expect(s.reading, isNull);
      final saved = s.batteryRecords.singleWhere((v) => v.kind == RunKind.trip);
      expect(saved.key, key);
      expect(saved.complete, isTrue);
      expect(saved.values['tripMaxVolts'], 375);
      await t.pump(const Duration(seconds: 40));
      expect(bench.connections, ['radio']);
    },
  );

  testWidgets(
    'repeated prompt-terminated NO DATA and NRC keep the adapter open',
    (t) async {
      await connect(t);
      final run = s.reading;
      bench.packErrors.addAll([
        'NO DATA',
        '7BB037F2131',
        'NO DATA',
        '7BB037F2122',
        'NO DATA',
      ]);
      bench.volts = 355;
      await _until(t, () => bench.packErrors.isEmpty);
      await _until(t, () => s.reading?.values['volts'] == 355);
      expect(s.reading, same(run));
      expect(bench.connections, ['radio']);
      expect(
        s.events.value.any(
          (e) =>
              e.source == 'UDS' && e.isError && e.message.contains('7F 21 31'),
        ),
        isTrue,
      );
      expect(
        s.events.value.any((e) => e.source == 'BLE' && e.isError),
        isFalse,
      );
      await s.stop();
    },
  );

  testWidgets(
    'manual request sent between polls survives an NRC and restores LBC',
    (t) async {
      await connect(t);
      final req = UdsRequest.parse('7E0', '7E8', '22 F1 23');
      late Future<({List<int>? bytes, String status})> operation;
      bool queued = false;
      bench.commands.clear();
      bench.duringPack = () {
        bench.duringPack = null;
        if (!s.canSendUds) return;
        operation = s.sendUds(req);
        if (s.canSendUds) return;
        queued = true;
      };
      await _until(t, () => queued && s.canSendUds);
      final result = await operation;
      expect(result.bytes, isNull);
      expect(result.status, contains('7F 22 31'));
      bench.volts = 360;
      await _until(t, () => s.reading?.values['volts'] == 360);
      expect(
        bench.commands,
        containsAllInOrder([
          '2101',
          'ATSH7E0',
          'ATCRA7E8',
          'ATFCSH7E0',
          '22F123',
          'ATSH79B',
          'ATCRA7BB',
          'ATFCSH79B',
          '2101',
        ]),
      );
      expect(bench.commands.where((c) => c == '22F123'), hasLength(1));
      expect(s.reading!.pages.containsKey('22F123'), isFalse);
      expect(bench.connections, ['radio']);
      await s.stop();
    },
  );
}
