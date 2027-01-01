import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/ecu_catalogue.dart';
import 'package:leaf_link/ecu_parameter_data.dart';
import 'package:leaf_link/elm327.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/trip_channels.dart';
import 'package:leaf_link/ze1.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late EcuFamily family;
  late EcuProfile profile;
  late List<EcuParameter> parameters;
  const route = (tx: '797', rx: '79A');
  TripChannel channel(String cmd, [int index = 0]) => TripChannel.from(
    family,
    route,
    profile,
    parameters.where((p) => p.command == cmd).elementAt(index),
  );
  setUpAll(() async {
    final catalogue = await EcuCatalogue.load();
    family = catalogue.owners[route]!;
    profile = family.variants(route).firstWhere((p) => p.id == '1036');
    parameters = await loadEcuParameters(family.id, profile.id);
  });
  test('Trip speeds match the two live VCM definitions, including zero and missing replies', () {
    for (final (query, data, value) in [
      (LeafQuery.speed, [0x62, 0x11, 2, 0], 0.0),
      (LeafQuery.speed, [0x62, 0x11, 2, 89], 89.0),
      (LeafQuery.preciseSpeed, [0x62, 0x12, 0x1a, 3, 121], 88.9),
    ]) {
      final c = channel(query.request);
      expect(c.unit, 'km/h');
      expect(c.decode(data), closeTo(value, 1e-8));
      expect(Ze1.decode(query, data)['speed'], closeTo(value, 1e-8));
      expect(Ze1.decode(query, [...data, 0]), isEmpty);
      expect(Ze1.decode(query, data.sublist(1)), isEmpty);
    }
    expect(Ze1.decode(LeafQuery.speed, [0x62, 0x11, 2, 255]), isEmpty);
    expect(channel('221102').decode([0x62, 0x11, 2, 255]), isNull);
    expect(
      Ze1.decode(LeafQuery.preciseSpeed, [0x62, 0x12, 0x1a, 255, 255]),
      isEmpty,
    );
  });
  test(
    'Only trusted catalogue parameters can be reloaded for polling',
    () async {
      expect(parameters.where((p) => p.identification && p.chartable), isEmpty);
      expect(
        parameters.firstWhere((p) => p.command == '221405').chartable,
        isFalse,
      );
      final c = channel('221255');
      expect(c.decode([0x62, 0x12, 0x55, 0xff, 0xfb]), -5);
      expect(c.decode([0x62, 0x12, 0x55, 0x01]), isNull);
      expect(c.decode([0x62, 0x12, 0x56, 0x01, 2]), isNull);
      final restored = await TripChannel.restoreSelection([
        c.toJson()..[8] = 'Incorrect',
        c.toJson()..[4] = '14FFFFFF',
        c.toJson()..[4] = '22F190',
        c.toJson()..[2] = '79B',
        c.toJson()..[1] = 'bad',
      ]);
      expect(restored.single.title, c.title);
      expect(restored.single.id, c.id);
      expect(restored.single.live, isTrue);
      final s = LeafSession();
      addTearDown(s.dispose);
      s.setTripChannels([TripChannel.archived(c.toJson())!, c, c]);
      expect(s.tripChannels, [c]);
      s.setTripChannels([TripChannel.archived(c.toJson())!]);
      expect(s.tripChannels, isEmpty);
    },
  );
  test('Independent clocks, missed samples, reconnect, and archive preserve actual points', () {
    final start = DateTime(2026, 1, 1);
    DateTime t(int s) => start.add(Duration(seconds: s));
    final c = channel('221255');
    final r = BatteryRun(kind: RunKind.trip, start: start)
      ..add(t(0), {'volts': 375, 'amps': -20})
      ..add(t(1), {'speed': 0})
      ..addChannel(c, t(2), -7)
      ..missSpeed()
      ..addChannel(c, t(3), null)
      ..add(t(4), {'speed': 20})
      ..addChannel(c, t(5), 11)
      ..pauseForReconnect(t(6));
    expect(r.values['speed'], isNull);
    r
      ..resumeAfterReconnect(t(7))
      ..add(t(7), {'speed': 42})
      ..addChannel(c, t(8), 27)
      ..add(t(9), {'speed': 52});
    final saved = BatteryRun.fromJson(jsonDecode(jsonEncode(r)));
    for (final run in [r, saved]) {
      expect(run.speedAt(t(1)), 0);
      expect(run.speedAt(t(3)), isNull);
      expect(run.speedAt(t(6)), isNull);
      expect(run.speedAt(t(7)), 42);
      expect(run.speedAt(t(15)), isNull);
      expect(run.speedGap(t(1), t(4)), isTrue);
      expect(run.speedGap(t(4), t(7)), isTrue);
      expect(run.speedGap(t(7), t(9)), isFalse);
      expect(run.channels.keys, [c.id]);
      expect(run.channelTraces[c.id]!.map((p) => p.value), [-7, 11, 27]);
      expect(run.channelGap(c.id, t(2), t(5)), isTrue);
      expect(run.channelGap(c.id, t(5), t(8)), isTrue);
      expect(run.voltageTrace, hasLength(1));
      expect(run.isolationTrace.where((p) => p.kw != null), hasLength(1));
      expect(run.loadTrace.points.where((p) => p.amps != null), hasLength(1));
    }
    expect(saved.channels[c.id]!.live, isFalse);
    expect(saved.toJson()['channelSeries'], r.toJson()['channelSeries']);
  });
  test('Changing selection retains channels beyond the live limit', () {
    final start = DateTime(2026, 1, 1);
    final choices = parameters
        .where((p) => p.chartable)
        .map((p) => TripChannel.from(family, route, profile, p))
        .take(TripChannel.limit + 1)
        .toList();
    final run = BatteryRun(kind: RunKind.trip, start: start);
    final s = LeafSession()..reading = run;
    addTearDown(s.dispose);
    expect(() => s.setTripChannels(choices), throwsArgumentError);
    s.setTripChannels(choices.take(TripChannel.limit).toList());
    for (final c in s.tripChannels) {
      run.addChannel(c, start, 1);
    }
    s.setTripChannels([choices.last]);
    run.addChannel(choices.last, start.add(const Duration(seconds: 1)), 4);
    s.setTripChannels([choices.first]);
    final end = start.add(const Duration(seconds: 2));
    run.addChannel(choices.first, end, 3);
    final saved = BatteryRun.fromJson(jsonDecode(jsonEncode(run)));
    expect(saved.channels, hasLength(TripChannel.limit + 1));
    expect(saved.channelGap(choices.first.id, start, end), isTrue);
    expect(saved.channelTraces[choices.first.id]!.last.value, 3);
  });
  test('A custom-only trip remains available after disconnect', () {
    final start = DateTime(2026, 1, 1);
    final c = channel('221255');
    final run = BatteryRun(kind: RunKind.trip, start: start)
      ..addChannel(c, start, 375)
      ..pauseForReconnect(start)
      ..finish(byUser: true, at: start);
    final saved = BatteryRun.fromJson(jsonDecode(jsonEncode(run)));
    expect(saved.hasRecord, isTrue);
    expect(saved.complete, isTrue);
    expect(saved.channelTraces[c.id]!.single.value, 375);
  });
  test('Supplemental reads share one serial poll, restore preferences and never duplicate a DID', () async {
    final dir = await Directory.systemTemp.createTemp('trip-telemetry');
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final sent = <String>[];
    final peers = <Socket>[];
    // Positive pack current requires a VCM mode check, even on a trip.
    final charge = [
      '7BB1035610100000000',
      '7BB21000000002E5E00',
      '7BB2200000000000000',
      '7BB2399890000000000',
      for (int i = 4; i <= 7; i++) '7BB2${i}00000000000000',
    ].join('\r');
    socket.listen((peer) {
      peers.add(peer);
      final command = StringBuffer();
      peer.listen((data) {
        for (final byte in data) {
          if (byte != 13) {
            command.writeCharCode(byte);
            continue;
          }
          final cmd = command.toString();
          command.clear();
          sent.add(cmd);
          final reply = switch (cmd) {
            'ATI' => 'ELM327 v1.5',
            'ATRV' => '12.8V',
            '2101' => charge,
            '22114E' => '79A0462114E02',
            '22121A' => '79A0562121A0136',
            '221308' => '79A0462130804',
            '221255' => '79A056212550003',
            _ => cmd.startsWith('AT') ? 'OK' : 'NO DATA',
          };
          peer.write('$reply\r>');
        }
      });
    });
    final log = LocalLog(dir);
    final s = LeafSession(log: log);
    addTearDown(() async {
      s.dispose();
      for (final peer in peers) {
        peer.destroy();
      }
      await socket.close();
      await dir.delete(recursive: true);
    });
    final parameters = [
      channel('221308'),
      channel('221308', 1),
      channel('221255'),
      channel('22121A'),
    ];
    s.setTripChannels(parameters);
    final ready = Completer<void>();
    s.addListener(() {
      final run = s.reading;
      if (!ready.isCompleted &&
          run != null &&
          run.speedTrace.length >= 2 &&
          run.channelTraces.length == 4 &&
          s.monitoringReady) {
        ready.complete();
      }
    });
    await s.connect(
      socket.address.address,
      socket.port,
      mode: RunKind.trip,
      continuous: true,
    );
    await ready.future.timeout(const Duration(seconds: 6));
    final r = s.reading!;
    expect(r.values['chargeMode'], 2);
    expect(sent.where((q) => q == '22114E'), hasLength(1));
    expect(sent, containsAllInOrder(['221102', '22114E', '221103']));
    expect(r.speedTrace.first.value, 31);
    expect(r.channelTraces[parameters[0].id]!.first.value, 1);
    expect(r.channelTraces[parameters[1].id]!.first.value, 0);
    expect(r.channelTraces[parameters[2].id]!.first.value, 3);
    expect(
      sent.where((q) => q == '221308').length,
      r.channelTraces[parameters[0].id]!.length,
    );
    expect(
      sent.where((q) => q == '22121A').length,
      r.channelTraces[parameters[3].id]!.length,
    );
    expect(sent.where((q) => q == '221102'), hasLength(1));
    expect(sent, isNot(contains('14FFFFFF')));
    await s.stop();
    final restored = LeafSession(log: log);
    addTearDown(restored.dispose);
    await restored.restore();
    expect(restored.tripChannels.map((c) => c.id), parameters.map((c) => c.id));
    expect(restored.batteryRecords.first.speedTrace, r.speedTrace);
    expect(restored.batteryRecords.first.channelTraces, r.channelTraces);
  });
}
