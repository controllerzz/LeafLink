import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/session.dart';

void main() {
  final loopback = InternetAddress.loopbackIPv4;
  final start = DateTime.fromMillisecondsSinceEpoch(1700000000000);
  late Directory directory;
  late LocalLog log;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('leaf_link_session_');
    log = LocalLog(directory);
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  LeafSession newSession() {
    final session = LeafSession(log: LocalLog(directory))
      ..host = loopback.address;
    addTearDown(session.dispose);
    return session;
  }

  VoltageSession recordAt(DateTime time) =>
      VoltageSession(start: time, identity: 'ELM327 v1.5', samples: []);

  Future<void> append(VoltageSession record, double value) {
    final sample = (
      time: record.start.add(Duration(seconds: record.samples.length * 2)),
      value: value,
    );
    record.samples.add(sample);
    return log.append(record, sample);
  }

  test(
    'restores adapter settings and ordered sessions without reconnecting',
    () async {
      final first = recordAt(start);
      final second = recordAt(start.add(const Duration(minutes: 5)));
      await Future.wait([
        append(first, 12.6),
        append(first, 12.7),
        append(second, 13.2),
        log.remember(loopback.address, 35000),
      ]);

      final restored = newSession()..port = 1;
      await restored.restore();
      expect(restored.host, loopback.address);
      expect(restored.port, 35000);
      expect(restored.phase, LinkPhase.idle);
      expect(restored.samples, isEmpty);
      expect(restored.storageWarning, isNull);
      expect(restored.records.map((r) => r.start), [second.start, first.start]);
      expect(restored.records.first.identity, second.identity);
      expect(restored.records.first.samples, second.samples);
      expect(restored.records.last.samples, first.samples);
    },
  );

  test('old preferences retain the host and port, without restoring obsolete settings', () async {
    final settings = File('${directory.path}/adapter.json');
    await settings.writeAsString(
      '{"host":"192.168.3.5","port":4222,"demo":true}',
    );
    final session = newSession();
    await session.restore();
    expect(session.host, '192.168.3.5');
    expect(session.port, 4222);
    expect(session.records, isEmpty);
    expect(session.runs, isEmpty);
    expect(await log.preferences(), {'host': '192.168.3.5', 'port': 4222});
  });

  test(
    'a truncated final line preserves earlier readings after restart',
    () async {
      final record = recordAt(start);
      await append(record, 12.4);
      await append(record, 12.5);
      final file = await directory
          .list()
          .where((f) => f.path.endsWith('.jsonl'))
          .single;
      await (file as File).writeAsString(
        '[1700000004000,12.',
        mode: FileMode.append,
      );

      final restored = newSession();
      await restored.restore();
      expect(restored.storageWarning, isNull);
      expect(restored.records.single.samples, record.samples);
    },
  );

  test(
    'deletion removes just the selected session and survives a restart',
    () async {
      final first = recordAt(start);
      final second = recordAt(start.add(const Duration(microseconds: 1)));
      await append(first, 12.6);
      await append(second, 12.7);
      final session = newSession();
      await session.restore();
      await session.delete(session.records.first);
      expect(session.records.single.start, first.start);
      expect(session.storageWarning, isNull);
      final restored = newSession();
      await restored.restore();
      expect(restored.records.single.start, first.start);
      expect(restored.records.single.samples, first.samples);
    },
  );

  test('cold start shows only measurements stored on this device', () async {
    final session = newSession();
    await session.restore();
    expect(session.records, isEmpty);
    expect(session.batteryRecords, isEmpty);
    expect(await log.load(), isEmpty);

    final server = await _Adapter.open();
    await session.connect(loopback.address, server.port);
    expect(session.phase, LinkPhase.connected);
    expect(session.samples.single.value, 12.6);
    final measuredAt = session.samples.single.time;
    await session.stop();
    expect(session.phase, LinkPhase.idle);
    expect(session.records.single.samples.single.time, measuredAt);
    expect(session.storageWarning, isNull);

    final restored = newSession();
    await restored.restore();
    expect(restored.port, server.port);
    expect(restored.adapterReport, contains("ELM327"));
    expect(restored.adapterReport, contains("ATRV"));
    expect(restored.records.single.samples.single.value, 12.6);
    expect(
      restored.records.single.samples.single.time.millisecondsSinceEpoch,
      measuredAt.millisecondsSinceEpoch,
    );
    expect(server.connections, 1);
    expect(server.commands, ['ATI', 'ATRV']);
  });

  test('cancelling during identification allows an immediate retry on the same port', () async {
    final server = await _Adapter.open(holdFirstIdentity: true);
    final session = newSession();
    final pending = session.connect(loopback.address, server.port);
    await server.firstRequest.future.timeout(const Duration(seconds: 3));
    expect(session.phase, LinkPhase.connecting);
    await session.stop();
    expect(session.phase, LinkPhase.idle);
    expect(session.records, isEmpty);

    final retry = session.connect(loopback.address, server.port);
    await Future.wait([pending, retry]);
    expect(server.connections, 2);
    expect(server.commands, ['ATI', 'ATI', 'ATRV']);
    expect(session.phase, LinkPhase.connected);
    expect(session.message, isNull);
    expect(session.identity, 'ELM327 v1.5');
    expect(session.samples.single.value, 12.6);
    await session.stop();
    await session.stop();
    expect(session.records, hasLength(1));

    // Deletion must also follow any pending writes from the successful retry.
    await session.delete(session.records.single);
    expect(session.records, isEmpty);
    expect(session.samples, isEmpty);
    expect(session.storageWarning, isNull);
    expect(await log.load(), isEmpty);
  });
}

class _Adapter {
  _Adapter(this._server, this._holdFirstIdentity) {
    _server.listen((peer) {
      _peers.add(peer);
      final hold = _holdFirstIdentity && connections == 1;
      final command = StringBuffer();
      peer.listen((data) {
        for (final byte in data) {
          if (byte != 13) {
            command.writeCharCode(byte);
            continue;
          }
          final request = command.toString();
          command.clear();
          commands.add(request);
          if (!firstRequest.isCompleted) firstRequest.complete();
          if (hold) continue;
          switch (request) {
            case 'ATI':
              peer.write('ELM327 v1.5\r>');
            case 'ATRV':
              peer.write('12.6V\r>');
            default:
              peer.write('?\r>');
          }
        }
      }, onDone: peer.destroy);
    });
  }

  static Future<_Adapter> open({bool holdFirstIdentity = false}) async {
    final listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final adapter = _Adapter(listener, holdFirstIdentity);
    addTearDown(adapter.close);
    return adapter;
  }

  final ServerSocket _server;
  final bool _holdFirstIdentity;
  final _peers = <Socket>[];
  final firstRequest = Completer<void>();
  final commands = <String>[];
  int get connections => _peers.length;
  int get port => _server.port;

  Future<void> close() async {
    await _server.close();
    for (final peer in _peers) {
      peer.destroy();
    }
  }
}
