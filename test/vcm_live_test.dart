import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/ze1.dart';

const _lbc = IsolationSource.lbc;
const _vcm = IsolationSource.vcm;
const _timeout = Duration(seconds: 8);

// An independently valid 907 in every pack makes an accidental fallback visible.
String _pack(int amps) {
  final b = ByteData(53)
    ..setUint16(0, 0x6101)
    ..setInt32(8, amps * 1000)
    ..setUint16(20, 38000)
    ..setUint16(24, 907);
  final data = b.buffer.asUint8List();
  String frame(List<int> bytes) =>
      '7BB${bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase().padRight(16, '0')}';
  return [
    frame([0x10, data.length, ...data.take(6)]),
    for (var i = 0; i < 7; i++)
      frame([0x21 + i, ...data.skip(6 + 7 * i).take(7)]),
  ].join('\r');
}

String _did(int raw) =>
    '79A 05 62 12 4F ${(raw >> 8).toRadixString(16).padLeft(2, '0')} ${(raw & 255).toRadixString(16).padLeft(2, '0')} 00 00'
        .toUpperCase();

class _Elm {
  _Elm(this.server) {
    server.listen((socket) {
      sockets.add(socket);
      unawaited(_serve(socket));
    });
  }
  final ServerSocket server;
  final sockets = <Socket>[];
  final commands = <String>[];
  final vcmRoutes = <(String, String)>[];
  final amps = <int>[];
  final vcmReplies = <String>[];
  final didRequested = Completer<void>();
  Completer<void>? holdDid;
  int get packs => commands.where((s) => s == '2101').length;

  Future<void> _serve(Socket socket) async {
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
      final command = StringBuffer();
      var tx = '', rx = '';
      await for (final bytes in socket) {
        for (final b in bytes) {
          if (b != 13) {
            command.writeCharCode(b);
            continue;
          }
          final cmd = command.toString();
          command.clear();
          commands.add(cmd);
          if (cmd.startsWith('ATSH')) tx = cmd.substring(4);
          if (cmd.startsWith('ATCRA')) rx = cmd.substring(5);
          if (cmd == '22124F') {
            vcmRoutes.add((tx, rx));
            if (!didRequested.isCompleted) didRequested.complete();
            await holdDid?.future;
          }
          final reply = switch (cmd) {
            'ATI' => 'ELM327 v1.5',
            'ATRV' => '12.8V',
            '2101' => _pack(amps.isEmpty ? -30 : amps.removeAt(0)),
            '22124F' => vcmReplies.isEmpty ? _did(901) : vcmReplies.removeAt(0),
            _ => cmd.startsWith('AT') ? 'OK' : 'NO DATA',
          };
          socket.write('$reply\r>');
          await socket.flush();
        }
      }
    } on SocketException {
      // The session may close between writing the request and receiving it.
    } finally {
      socket.destroy();
    }
  }

  Future<void> close() async {
    if (holdDid?.isCompleted == false) holdDid!.complete();
    for (final socket in sockets) {
      socket.destroy();
    }
    await server.close();
  }
}

Future<void> _until(LeafSession s, bool Function() condition) async {
  final event = Completer<void>();
  void check() {
    if (!event.isCompleted && condition()) event.complete();
  }

  s.addListener(check);
  try {
    check();
    await event.future.timeout(
      _timeout,
      onTimeout: () =>
          fail('Timeout at ${s.phase}, ${s.message}\n${s.adapterReport}'),
    );
  } finally {
    s.removeListener(check);
  }
}

void main() {
  late Directory directory;
  late LeafSession session;
  late _Elm elm;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('leaf_vcm_');
    session = LeafSession(log: LocalLog(directory));
    elm = _Elm(await ServerSocket.bind(InternetAddress.loopbackIPv4, 0));
  });

  tearDown(() async {
    await session.stop();
    session.dispose();
    await elm.close();
    await directory.delete(recursive: true);
  });

  Future<void> connect(RunKind mode) => session.connect(
    elm.server.address.address,
    elm.server.port,
    mode: mode,
    continuous: true,
  );

  Future<LeafSession> restart() async {
    final restored = LeafSession(log: LocalLog(directory));
    addTearDown(restored.dispose);
    await restored.restore();
    expect(restored.storageWarning, isNull);
    return restored;
  }

  test('default monitoring uses LBC and an offline change persists', () async {
    expect(session.isolationSource, _lbc);
    await connect(RunKind.scan);
    await _until(session, () => session.monitoringReady);
    expect(session.reading!.values['isolation'], 907);
    await session.stop();
    expect(elm.commands, isNot(contains('22124F')));
    expect(elm.commands, isNot(contains('2105')));
    final before = await restart();
    expect(before.batteryRecords.single.isolationSource, _lbc);
    expect(before.isolationSource, _lbc);
    before.selectIsolationSource(_vcm);
    await before.log!.report(); // Drain queued writes before reopening the log.
    final after = await restart();
    expect(after.isolationSource, _vcm);
    expect(after.batteryRecords.single.isolationSource, _lbc);
    expect(after.batteryRecords.single.values['isolation'], 907);
  });

  test(
    'VCM monitoring never fills 03FF or NO DATA with a pack reading',
    () async {
      session.selectIsolationSource(_vcm);
      elm.vcmReplies.addAll([_did(901), _did(0x03ff), 'NO DATA']);
      final visible = <num>[];
      session.addListener(() {
        final raw = session.reading?.values['isolation'];
        if (raw != null) visible.add(raw);
      });
      await connect(RunKind.scan);
      await _until(session, () => session.monitoringReady);
      final run = session.reading!;
      expect(run.isolationSource, _vcm);
      expect(run.values['isolation'], 901);
      expect(run.isolationMohm, closeTo(4.981432, 0.000001));
      await _until(session, () => run.pages['22124F'] == '62124F03FF');
      expect(run.isolationMohm, isNull);
      expect(run.values['isolation'], isNull);
      await _until(session, () => run.isolationUnavailable);
      expect(run.isolationMohm, isNull);
      expect(run.values['isolation'], isNull);
      await session.stop();
      expect(visible, everyElement(901));
      expect(elm.commands, isNot(contains('2105')));
      expect(elm.vcmRoutes, List.filled(3, ('797', '79A')));
      final saved = (await restart()).batteryRecords.single;
      expect(saved.isolationSource, _vcm);
      expect(saved.isolationUnavailable, isTrue);
      expect(saved.isolationMohm, isNull);
      expect(saved.values['volts'], 380);
      expect(saved.values['amps'], -30);
    },
  );

  test(
    'VCM trip uses one sample per pack, signed power, gaps and saved source',
    () async {
      session.selectIsolationSource(_vcm);
      elm.amps.addAll([-30, 10, -20, -50]);
      elm.vcmReplies.addAll([_did(901), 'NO DATA', _did(700), _did(0x03ff)]);
      await connect(RunKind.trip);
      await _until(session, () => session.monitoringReady);
      final run = session.reading!;
      expect(run.isolationSource, _vcm);
      expect(run.values['isolation'], 901);
      expect(run.isolationTrace.single.kw, 11.4);
      expect(run.pages['start_22124F'], '62124F0385');
      session.selectIsolationSource(_lbc);
      expect(session.isolationSource, _vcm);
      expect(run.isolationSource, _vcm);
      await _until(session, () => run.isolationTrace.length >= 2);
      expect(run.isolationUnavailable, isTrue);
      expect(run.isolationMohm, isNull);
      expect(run.values['isolation'], isNull);
      await _until(session, () => run.isolationTrace.length >= 3);
      expect(run.isolationUnavailable, isFalse);
      expect(run.values['isolation'], 700);
      await _until(session, () => run.isolationTrace.length >= 4);
      expect(run.isolationMohm, isNull);
      expect(run.values['isolation'], isNull);
      await session.stop();
      expect(elm.commands, isNot(contains('2105')));
      expect(elm.packs, 4);
      expect(elm.vcmRoutes, List.filled(4, ('797', '79A')));
      expect(run.isolationTrace.map((p) => p.kw), [11.4, -3.8, 7.6, 19.0]);
      expect(run.isolationTrace.map((p) => p.mohm), [
        Ze1.isolationMegaohms(901),
        null,
        Ze1.isolationMegaohms(700),
        null,
      ]);
      expect(
        run.isolationTrace.map((p) => p.time),
        run.powerTrace.map((p) => p.time),
      );
      final restored = await restart();
      final saved = restored.batteryRecords.single;
      expect(restored.isolationSource, _vcm);
      expect(saved.isolationSource, _vcm);
      expect(saved.complete, isTrue);
      expect(saved.kind, RunKind.trip);
      expect(saved.pages['22124F'], '62124F03FF');
      expect(saved.pages['start_22124F'], '62124F0385');
      expect(saved.isolationTrace, run.isolationTrace);
      expect(saved.maxIsolation, run.isolationTrace.first);
      expect(saved.minIsolation, run.isolationTrace[2]);
      expect(saved.isolationMohm, isNull);
      expect(saved.values['volts'], 380);
    },
  );

  test(
    'a late VCM reply after switching back never contaminates LBC',
    () async {
      final hold = elm.holdDid = Completer<void>();
      final displayed = <num>[];
      session.addListener(() {
        final raw = session.reading?.values['isolation'];
        if (raw != null) displayed.add(raw);
      });
      await connect(RunKind.scan);
      await _until(session, () => session.monitoringReady);
      final run = session.reading!;
      expect(run.values['isolation'], 907);
      session.selectIsolationSource(_vcm);
      expect(run.isolationSource, _vcm);
      expect(run.isolationMohm, isNull);
      await elm.didRequested.future.timeout(_timeout);
      final sent = elm.packs;
      expect(run.isolationMohm, isNull);
      session.selectIsolationSource(_lbc);
      expect(run.isolationSource, _lbc);
      expect(run.isolationMohm, isNull);
      hold.complete();
      await _until(
        session,
        () => elm.packs > sent && run.values['isolation'] == 907,
      );
      await session.stop();
      expect(displayed, everyElement(907));
      expect(elm.vcmRoutes, [('797', '79A')]);
      expect(elm.sockets, hasLength(1));
      expect(run.pages, isNot(contains('22124F')));
      final restored = await restart();
      expect(restored.isolationSource, _lbc);
      expect(restored.batteryRecords.single.values['isolation'], 907);
    },
  );
}
