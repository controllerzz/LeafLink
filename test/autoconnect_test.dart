import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/session.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('leaflink/ble');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory temp;
  late LocalLog log;
  late List<String> calls;
  late List<String> connectedIds;
  late List<Object?> scanArguments;
  late List<String> names;
  late bool radioPresent;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('leaf-auto-');
    log = LocalLog(temp);
    calls = [];
    scanArguments = [];
    connectedIds = [];
    names = ['Other', 'Viecar'];
    radioPresent = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'scan') {
        scanArguments.add(call.arguments);
        return [
          for (var i = 0; i < names.length; i++)
            {'name': names[i], 'id': 'device-$i', 'rssi': -44 - i},
        ];
      }
      if (call.method == 'connect') {
        connectedIds.add(call.arguments as String);
        if (!radioPresent) throw PlatformException(code: 'notFound');
        return 'Viecar · FFF1/FFF2';
      }
      if (call.method == 'write') {
        final cmd = String.fromCharCodes(call.arguments as Uint8List).trim();
        final reply = switch (cmd) {
          'ATI' => 'ELM327 v1.5',
          'ATRV' => '13.0V',
          '2169' => '7BB076169010000A374',
          _ => cmd.startsWith('AT') ? 'OK' : 'NO DATA',
        };
        final bytes = Uint8List.fromList('$reply\r>'.codeUnits);
        await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall('bytes', bytes)),
          null,
        );
      }
      return null;
    });
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await temp.delete(recursive: true);
  });

  const local = '127.0.0.1';
  const radio = (id: 'device-1', name: 'Viecar', rssi: -45);

  // Use the real TCP client, ELM prompt parser and BLE platform codec. Keep
  // all network traffic on loopback, even for an unrecognized TCP endpoint.
  Future<int> serve(
    List<String> commands, {
    String? identity = 'ELM327 v1.5',
    Completer<void>? firstRequest,
    bool dropDuringPolling = false,
  }) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final clients = <Socket>[];
    server.listen((socket) {
      clients.add(socket);
      final request = StringBuffer();
      socket.listen((bytes) {
        for (final byte in bytes) {
          if (byte != 13) {
            request.writeCharCode(byte);
            continue;
          }
          final command = request.toString();
          request.clear();
          commands.add(command);
          if (dropDuringPolling && command == '2103') {
            socket.destroy();
            return;
          }
          if (firstRequest != null && !firstRequest.isCompleted) {
            firstRequest.complete();
          }
          final answer = switch (command) {
            'ATI' => identity,
            'ATRV' => '13.3V',
            _ => command.startsWith('AT') ? 'OK' : 'NO DATA',
          };
          if (answer != null) socket.write('$answer\r>');
        }
      }, onDone: socket.destroy);
    });
    addTearDown(() async {
      await server.close();
      for (final client in clients) {
        client.destroy();
      }
    });
    return server.port;
  }

  Future<LeafSession> open({bool hasRoute = true}) async {
    final s = LeafSession(
      log: log,
      resolveWifi: (host) async {
        expect(host, local);
        return hasRoute ? local : null;
      },
    );
    await s.restore();
    s.setVisible(true);
    addTearDown(() async {
      await s.stop();
      s.dispose();
    });
    return s;
  }

  Future<void> oneScan(LeafSession s) async {
    final done = Completer<void>();
    void check() {
      if (!done.isCompleted && !s.active && !s.closing && s.device != null) {
        done.complete();
      }
    }

    s.addListener(check);
    await s.checkLink();
    await done.future.timeout(const Duration(seconds: 6));
    s.removeListener(check);
  }

  test(
    'single exact Viecar, one shot, remembered id, no duplicated snapshot',
    () async {
      LeafSession build() => LeafSession(
        log: log,
        resolveWifi: (_) => throw StateError('wrong link'),
      );
      final s = build()..setVisible(true);
      await oneScan(s);
      expect(s.runs.single.values['dropKm'], 41844);
      expect(s.adapterReport, contains('BLE (авто)'));
      expect(s.adapterReport, isNot(contains('device-1')));
      await s.checkLink();
      expect(calls.where((m) => m == 'connect'), hasLength(1));
      expect(calls.where((m) => m == 'close'), hasLength(1));
      s.dispose();
      final restored = build();
      await restored.restore();
      expect(restored.device?.name, 'Viecar');
      restored.setVisible(true);
      await oneScan(restored);
      expect(calls.where((m) => m == 'scan'), hasLength(1));
      expect(calls.where((m) => m == 'connect'), hasLength(2));
      expect(connectedIds, [radio.id, radio.id]);
      restored.dispose();
    },
  );
  test('an explicitly saved unnamed radio is restored by ID, including Wi-Fi backup', () async {
    const unnamed = (id: 'manual-ble', name: '', rssi: -55);
    await log.remember(local, 35000, device: unnamed);
    final s = await open();
    expect(s.savedDevice?.id, unnamed.id);
    expect(s.savedDevice?.name, isEmpty);
    await oneScan(s);
    expect(connectedIds, [unnamed.id]);
    expect(calls, isNot(contains('scan')));
    await log.remember(local, 35000, wifi: true, backup: unnamed);
    final restored = LeafSession(log: log);
    addTearDown(restored.dispose);
    await restored.restore();
    expect(restored.wifiChosen, isTrue);
    expect(restored.savedDevice?.id, unnamed.id);
    expect(restored.savedDevice?.name, isEmpty);
  });

  test('automatic scans ignore unnamed and unrelated BLE devices', () async {
    names = ['', '  ', 'Desk clock'];
    final s = LeafSession(resolveWifi: (_) async => null)..setVisible(true);
    addTearDown(() async {
      await s.stop();
      s.dispose();
    });
    await s.checkLink();
    expect(s.device, isNull);
    expect(s.nearbyAdapters, isEmpty);
    expect(calls, ['scan']);
    expect(scanArguments, [null]);
  });

  test('never choose between multiple adapters, never connect to similar device names', () async {
    for (final choices in [
      ['Viecar', 'Viecar'],
      ['OBDII', 'Viecar'],
      ['OBDII Plus', 'NotViecar'],
    ]) {
      names = choices;
      final s = LeafSession(resolveWifi: (_) async => null)..setVisible(true);
      try {
        await s.checkLink();
        expect(s.device, isNull);
        expect(s.nearbyAdapters.map((d) => d.name), choices);
        expect(s.nearbyAdapters.map((d) => d.id), ['device-0', 'device-1']);
        expect(s.runs, isEmpty);
      } finally {
        await s.stop();
        s.dispose();
      }
    }
    expect(calls, ['scan', 'scan', 'scan']);
  });

  for (final name in ['Viecar', 'obdii']) {
    test('saved Wi-Fi without a route discovers a unique $name', () async {
      names = ['Other', name];
      await log.remember(local, 35000, wifi: true);
      final s = await open(hasRoute: false);
      await s.checkLink();
      expect(s.phase, LinkPhase.connected);
      expect(s.wifiChosen, isFalse);
      expect(s.device?.name, name);
      expect(calls.take(2), ['scan', 'connect']);
      expect(s.samples.single.value, 13);
    });
  }

  testWidgets(
    'a newly powered BLE adapter is found on the next scheduled check',
    (tester) async {
      names = ['Other'];
      final s = LeafSession(resolveWifi: (_) async => null)
        ..chooseAdapter(address: local, number: 35000)
        ..setVisible(true);
      addTearDown(s.dispose);
      await tester.pump(const Duration(seconds: 2));
      expect(calls, ['scan']);
      expect(s.active, isFalse);
      names.add('Viecar');
      for (var i = 0; i < 80 && !s.active; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(s.phase, LinkPhase.connected, reason: '${s.adapterReport} $calls');
      expect(s.device?.id, radio.id);
      expect(calls.where((m) => m == 'scan'), hasLength(2));
      expect(calls.where((m) => m == 'connect'), hasLength(1));
      await s.stop();
      // Let the pending first-pass retry wake and observe the closed link.
      await tester.pump(const Duration(seconds: 1));
    },
  );

  test(
    'an empty initial search leaves Wi-Fi eligible when a route appears',
    () async {
      final commands = <String>[];
      final port = await serve(commands);
      names = ['NotViecar'];
      var wifi = false;
      final s = LeafSession(resolveWifi: (_) async => wifi ? local : null)
        ..chooseAdapter(address: local, number: port)
        ..setVisible(true);
      addTearDown(s.dispose);
      await s.checkLink();
      expect(commands, isEmpty);
      expect(calls, ['scan']);
      wifi = true;
      await s.checkLink();
      expect(s.phase, LinkPhase.connected);
      expect(s.wifiChosen, isTrue);
      expect(commands.where((cmd) => cmd == 'ATI'), hasLength(1));
      expect(calls, ['scan']);
      await s.stop();
    },
  );

  testWidgets('stop between two searches survives a foreground transition', (
    tester,
  ) async {
    names = [];
    final s = LeafSession(resolveWifi: (_) async => null)..setVisible(true);
    addTearDown(s.dispose);
    await tester.pump(const Duration(seconds: 2));
    expect(s.waitingForAdapter, isTrue);
    s.settingsOpen(true);
    await s.disconnectAdapter();
    expect(s.waitingForAdapter, isFalse);
    names = ['Other', 'Viecar'];
    s.settingsOpen(false);
    s.setVisible(false);
    s.setVisible(true);
    await tester.pump(const Duration(seconds: 20));
    expect(calls, ['scan']);
  });

  test('after a Wi-Fi drop an ordinary scan can resume via BLE', () async {
    final commands = <String>[];
    final port = await serve(commands, dropDuringPolling: true);
    final s =
        LeafSession(resolveWifi: (_) async => commands.isEmpty ? local : null)
          ..chooseAdapter(address: local, number: port)
          ..setVisible(true);
    addTearDown(s.dispose);
    final switched = Completer<void>();
    s.addListener(() {
      if (!switched.isCompleted &&
          s.phase == LinkPhase.connected &&
          s.device?.id == radio.id) {
        switched.complete();
      }
    });
    await s.checkLink();
    await switched.future.timeout(const Duration(seconds: 6));
    expect(commands, containsAllInOrder(['ATI', '2181', '2103']));
    expect(s.wifiChosen, isFalse);
    expect(s.recovering, isFalse);
    expect(connectedIds, [radio.id]);
    await s.stop();
  });

  test(
    'explicit BLE reconnect never switches to a different endpoint',
    () async {
      final commands = <String>[];
      final port = await serve(commands);
      await log.remember(local, port, device: radio);
      radioPresent = false;
      final s = await open();
      s.settingsOpen(true);
      await s.connectSaved(onlySelected: true);
      expect(connectedIds, [radio.id]);
      expect(calls, isNot(contains('scan')));
      expect(commands, isEmpty);
      expect(s.wifiChosen, isFalse);
      expect(s.device?.id, radio.id);
      expect(s.active, isFalse);
    },
  );

  test(
    'missing saved BLE falls back to TCP, keeps both endpoints across restarts',
    () async {
      final commands = <String>[];
      final port = await serve(commands);
      await log.remember(local, port, device: radio, hideVin: true);
      radioPresent = false;
      final first = await open();
      await first.checkLink();
      expect(first.phase, LinkPhase.connected);
      expect(first.wifiChosen, isTrue);
      expect(first.device, isNull);
      expect(first.savedDevice?.id, radio.id);
      expect(first.samples.single.value, 13.3);
      expect(commands, containsAllInOrder(['ATI', 'ATRV', '2181']));
      expect(calls.where((m) => m == 'connect'), hasLength(1));
      await first.stop();

      // Both are available. The previous working Wi-Fi wins without a scan.
      calls.clear();
      radioPresent = true;
      final second = await open();
      expect(second.vinHidden.value, isTrue);
      expect(second.savedDevice?.id, radio.id);
      await second.checkLink();
      expect(second.phase, LinkPhase.connected);
      expect(second.wifiChosen, isTrue);
      expect(calls, isEmpty);
      await second.stop();

      // With no route, the exact saved BLE ID wins over nearby BLE devices.
      names = ['Viecar', 'Viecar'];
      final third = await open(hasRoute: false);
      await third.checkLink();
      expect(third.phase, LinkPhase.connected);
      expect(third.device?.id, radio.id);
      expect(third.wifiChosen, isFalse);
      expect(third.port, port);
      expect(calls.first, 'connect');
      expect(commands.where((cmd) => cmd == 'ATI'), hasLength(2));
    },
  );

  for (final automatic in [true, false]) {
    test(
      'unrecognized TCP endpoint gets only ATI, BLE fallback with auto=$automatic',
      () async {
        final commands = <String>[];
        final port = await serve(commands, identity: 'Unknown device');
        await log.remember(local, port, wifi: true, auto: automatic);
        final s = await open();
        await s.connectSaved();
        expect(commands, ['ATI']);
        if (automatic) {
          expect(s.phase, LinkPhase.connected);
          expect(s.device?.id, radio.id);
          expect(calls.take(2), ['scan', 'connect']);
        } else {
          expect(s.active, isFalse);
          expect(calls, isEmpty);
        }
      },
    );
  }

  test(
    'a restored Wi-Fi trip cannot migrate to a nearby BLE adapter',
    () async {
      final commands = <String>[];
      final port = await serve(commands, identity: 'Unknown device');
      await log.remember(local, port, wifi: true, backup: radio);
      final start = DateTime.now();
      final trip = BatteryRun(kind: RunKind.trip, start: start)
        ..add(start, {'volts': 390, 'amps': -15});
      await RunStore(temp).save(trip);
      await File('${temp.path}/active-trip.json')
          .writeAsString(jsonEncode([trip.key, 'wifi/$local/$port']));
      final s = await open();
      expect(s.tripPaused, isTrue);
      expect(s.device, isNull);
      expect(s.savedDevice?.id, radio.id);
      await s.connectSaved();
      expect(s.tripPaused, isTrue);
      expect(s.reading?.key, trip.key);
      expect(commands, ['ATI']);
      expect(calls, isEmpty);
    },
  );

  test('stopping an unresponsive Wi-Fi probe cancels BLE fallback and future probes', () async {
    final commands = <String>[];
    final waiting = Completer<void>();
    final port = await serve(commands, identity: null, firstRequest: waiting);
    await log.remember(local, port, wifi: true);
    final s = await open();
    final probe = s.checkLink();
    await waiting.future.timeout(const Duration(seconds: 3));
    await s.disconnectAdapter();
    await probe;
    s.setVisible(false);
    s.setVisible(true);
    await s.checkLink();
    expect(s.phase, LinkPhase.idle);
    expect(s.recovering, isFalse);
    expect(commands, ['ATI']);
    expect(calls, isEmpty);
  });
  test('prefs off and settings sheet suspend automatic lookups', () async {
    await log.remember('192.168.0.10', 35000, auto: false);
    final s = LeafSession(log: log);
    await s.restore();
    s.setVisible(true);
    await s.checkLink();
    expect(s.autoConnect, false);
    s.settingsOpen(true);
    s.enableAuto(true);
    await s.checkLink();
    expect(calls, isEmpty);
    s.settingsOpen(false);
    s.setVisible(false);
    await s.checkLink();
    expect(calls, isEmpty);
    await log.saveReport('done');
    s.dispose();
  });
  test('cancelling a saved Wi-Fi lookup prevents Bluetooth fallback', () async {
    final pending = Completer<String?>();
    await log.remember('192.168.0.10', 35000, wifi: true);
    final s = LeafSession(log: log, resolveWifi: (_) => pending.future);
    await s.restore();
    s.setVisible(true);
    final task = s.checkLink();
    s.setVisible(false);
    pending.complete('192.168.0.11');
    await task;
    expect(calls, isEmpty);
    expect(s.phase, LinkPhase.idle);
    s.dispose();
  });
  test(
    'opening the gear keeps a running scan, stopping it survives app resume',
    () async {
      final result = Completer<List<Map<String, Object>>>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'scan') return result.future;
        return null;
      });
      final s = LeafSession(resolveWifi: (_) async => null)..setVisible(true);
      addTearDown(s.dispose);
      final task = s.checkLink();
      expect(s.finding, isTrue);
      s.settingsOpen(true);
      expect(s.finding, isTrue);
      await s.disconnectAdapter();
      result.complete([
        {'id': 'one', 'name': 'Viecar', 'rssi': -42},
      ]);
      await task;
      s.settingsOpen(false);
      s.setVisible(false);
      s.setVisible(true);
      await s.checkLink();
      expect(s.finding, isFalse);
      expect(s.active, isFalse);
      expect(calls.where((m) => m == 'scan'), hasLength(1));
      expect(calls, isNot(contains('connect')));
    },
  );

  test(
    'a cancelled Wi-Fi lookup does not open a socket or touch Bluetooth',
    () async {
      final result = Completer<String?>();
      int lookups = 0;
      final s =
          LeafSession(
              resolveWifi: (_) {
                lookups++;
                return result.future;
              },
            )
            ..chooseAdapter(address: '192.168.0.10', number: 35000)
            ..settingsOpen(true);
      addTearDown(s.dispose);
      final task = s.connectSaved();
      await s.connectSaved();
      expect(s.finding, isTrue);
      await s.disconnectAdapter();
      result.complete('192.168.0.2');
      await task;
      expect(lookups, 1);
      expect(s.active, isFalse);
      expect(s.phase, LinkPhase.idle);
      expect(calls, isEmpty);
    },
  );
}
