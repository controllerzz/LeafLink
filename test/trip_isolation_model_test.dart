import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/elm327.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/ze1.dart';

final start = DateTime.utc(2026, 12, 1, 23, 59, 59);
DateTime at(int us) => start.add(Duration(microseconds: us));
BatteryRun trip() => BatteryRun(start: start, kind: RunKind.trip);

Uint8List pack(int raw, {int ma = -30000}) =>
    (ByteData(53)
          ..setUint16(0, 0x6101)
          ..setInt32(8, ma)
          ..setUint16(20, 38000)
          ..setUint16(24, raw))
        .buffer
        .asUint8List();
String hex(List<int> data) =>
    data.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

BatteryRun roundtrip(BatteryRun run) =>
    BatteryRun.fromJson(jsonDecode(jsonEncode(run.toJson())));

void main() {
  test('NO DATA and a dropped TCP reply both interrupt the trip series', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final session = LeafSession();
    addTearDown(() async {
      session.dispose();
      await server.close();
    });
    final page = pack(901);
    final response = [
      '7BB1035${hex(page.sublist(0, 6))}',
      for (int i = 0; i < 7; i++)
        '7BB2${i + 1}${hex(page.skip(6 + 7 * i).take(7).toList()).padRight(14, '0')}',
    ].join('\r');
    final commands = <String>[];
    var reads = 0;
    server.listen((socket) {
      final command = StringBuffer();
      socket.listen((packet) {
        for (final byte in packet) {
          if (byte != 13) {
            command.writeCharCode(byte);
            continue;
          }
          final request = command.toString();
          commands.add(request);
          command.clear();
          if (request == '2101' && ++reads == 3) {
            socket.destroy();
            return;
          }
          final reply = switch (request) {
            'ATI' => 'ELM327 v1.5',
            'ATRV' => '12.8V',
            '2101' when reads == 1 => response,
            _ => request.startsWith('AT') ? 'OK' : 'NO DATA',
          };
          socket.write('$reply\r>');
        }
      }, onDone: socket.destroy);
    });
    final stopped = Completer<void>();
    session.addListener(() {
      if (session.phase == LinkPhase.failed && !stopped.isCompleted) {
        stopped.complete();
      }
    });
    await session.connect(
      server.address.address,
      server.port,
      mode: RunKind.trip,
    );
    await stopped.future.timeout(const Duration(seconds: 6));
    final saved = session.batteryRecords.single;
    expect(commands.where((c) => !c.startsWith('AT')), [
      '2181',
      '2101',
      '2102',
      '2104',
      '220E01',
      '221103',
      '221183',
      '221247',
      '221261',
      '221146',
      '2101',
      '2101',
    ]);
    expect(saved.isolationTrace.length, 3);
    expect(saved.isolationTrace.first.mohm, closeTo(4.981432015885023, 1e-12));
    expect(saved.isolationTrace.first.kw, 11.4);
    expect(
      saved.isolationTrace.skip(1).every((p) => p.mohm == null && p.kw == null),
      isTrue,
    );
    expect(saved.minIsolation, saved.isolationTrace.first);
    expect(saved.maxIsolation, saved.minIsolation);
    expect(roundtrip(saved).isolationTrace, saved.isolationTrace);
  });

  test(
    'each trip pack has synchronized MΩ, signed kW and full precision time',
    () {
      final run = trip()
        ..add(at(3), {'volts': 380, 'amps': -30, 'resistance': 5300})
        ..add(at(66), {'temp': 19, 'tempMin': 18, 'tempMax': 21})
        ..add(at(67), {'odo': 7890})
        ..add(at(250003), {'volts': 350, 'amps': -80, 'resistance': 1650})
        ..add(at(650009), {'volts': 375, 'amps': 30, 'resistance': 7150})
        ..add(at(1300003), {'volts': 380, 'amps': 0, 'resistance': 1650})
        ..add(at(1700004), {'volts': 360, 'amps': -10, 'resistance': 7150});
      expect(run.isolationTrace, [
        (time: at(3), mohm: 5.3, kw: 11.4),
        (time: at(250003), mohm: 1.65, kw: 28.0),
        (time: at(650009), mohm: 7.15, kw: -11.25),
        (time: at(1300003), mohm: 1.65, kw: 0.0),
        (time: at(1700004), mohm: 7.15, kw: 3.6),
      ]);
      expect(run.minIsolation, run.isolationTrace[1]);
      expect(run.maxIsolation, run.isolationTrace[2]);
      expect(
        run.isolationTrace.map((p) => p.kw),
        run.powerTrace.map((p) => p.value),
      );
      expect(
        run.isolationTrace.map((p) => p.time),
        run.powerTrace.map((p) => p.time),
      );
      final restored = roundtrip(run);
      expect(restored.isolationTrace, run.isolationTrace);
      expect(restored.minIsolation, run.minIsolation);
      expect(restored.maxIsolation, run.maxIsolation);
    },
  );

  test(
    '03FF keeps power, a lost reply breaks both lines, no old load is reused',
    () {
      final run = trip()
        ..add(at(0), Ze1.decode(LeafQuery.pack, pack(901)))
        ..add(at(900000), Ze1.decode(LeafQuery.pack, pack(0x03ff, ma: 20000)));
      expect(run.isolationMohm, isNull);
      expect(run.isolationTrace.last, (time: at(900000), mohm: null, kw: -7.6));
      expect(run.minIsolation?.mohm, closeTo(4.981432015885023, 1e-12));
      expect(run.minIsolation, run.maxIsolation);
      run.gap(missingPackAt: at(1100000));
      expect(run.isolationTrace.last, (
        time: at(1100000),
        mohm: null,
        kw: null,
      ));
      run.add(at(1600000), {'volts': 390, 'resistance': 6000});
      run.add(at(2100000), {'amps': -45, 'resistance': 2200});
      run.add(at(2600000), {'resistance': 4200});
      expect(run.isolationTrace.length, 6);
      expect(run.maxIsolation, (time: at(1600000), mohm: 6.0, kw: null));
      expect(run.minIsolation, (time: at(2100000), mohm: 2.2, kw: null));
      expect(run.isolationTrace.last, (time: at(2600000), mohm: 4.2, kw: null));
      expect(roundtrip(run).isolationTrace, run.isolationTrace);
    },
  );

  test('failed final read does not extend the trip or revive stale 2101 from storage', () async {
    final directory = await Directory.systemTemp.createTemp('trip_isolation_');
    addTearDown(() => directory.delete(recursive: true));
    final run = trip();
    final bytes = pack(901);
    run.pages['2101'] = hex(bytes);
    run.add(at(100), Ze1.decode(LeafQuery.pack, bytes));
    run.gap(missingPackAt: at(500000));
    run.finish(byUser: false, at: at(600000));
    expect(run.end, at(100));
    expect(run.isolationTrace.length, 2);
    expect(run.isolationMohm, isNull);
    final store = RunStore(directory);
    await store.save(run);
    final saved = (await store.load()).single;
    expect(saved.isolationTrace, run.isolationTrace);
    expect(saved.minIsolation, run.minIsolation);
    expect(saved.maxIsolation, run.maxIsolation);
    expect(saved.isolationMohm, isNull);
    expect(saved.values['isolation'], isNull);
    expect(saved.pages, run.pages);
    final report = jsonDecode(saved.diagnostics());
    expect(report['session']['isolationSeries'][1], [500000, null, null]);
  });

  test(
    'gaps alone supply no extrema, non-pack replies never create readings',
    () {
      final run = trip()
        ..add(at(0), {'temp': 15})
        ..add(at(3000), {'odo': 9900})
        ..add(at(4000), {'soc': 62}, packSample: true)
        ..add(at(5000), {'volts': 340, 'amps': -50})
        ..gap(missingPackAt: at(6000));
      expect(run.isolationTrace, [
        (time: at(4000), mohm: null, kw: null),
        (time: at(5000), mohm: null, kw: 17.0),
        (time: at(6000), mohm: null, kw: null),
      ]);
      expect(run.minIsolation, isNull);
      expect(run.maxIsolation, isNull);
      expect(roundtrip(run).minIsolation, isNull);
    },
  );

  test('non-trip runs and old files have no inferred series or extrema', () {
    for (final kind in RunKind.values.where((k) => k != RunKind.trip)) {
      final run = BatteryRun(kind: kind, start: start)
        ..add(start, {'volts': 350, 'amps': -40, 'resistance': 4900})
        ..gap(missingPackAt: at(1500));
      expect(run.toJson(), isNot(contains('isolationSeries')));
      expect(run.isolationTrace, isEmpty);
      expect(run.minIsolation, isNull);
      expect(run.maxIsolation, isNull);
    }
    final legacy = BatteryRun(
      kind: RunKind.trip,
      start: start,
      pages: {'2101': hex(pack(901))},
    );
    final restored = roundtrip(legacy);
    expect(restored.isolationMohm, closeTo(4.981432015885023, 1e-12));
    expect(restored.isolationTrace, isEmpty);
    expect(restored.minIsolation, isNull);
    expect(restored.maxIsolation, isNull);
  });

  test('completed trips reject later samples and stale samples do not move extrema', () {
    final run = trip()
      ..add(at(4), {'resistance': 4200})
      ..add(at(1), {'resistance': 10})
      ..finish(byUser: true, at: at(5))
      ..add(at(6), {'resistance': 9000})
      ..gap(missingPackAt: at(7));
    expect(run.isolationTrace.single, (time: at(4), mohm: 4.2, kw: null));
    expect(run.minIsolation, run.maxIsolation);
  });
}
