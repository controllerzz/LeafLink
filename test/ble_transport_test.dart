import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/adapter_link.dart';
import 'package:leaf_link/elm327.dart';

Matcher _fails(ElmError code) =>
    throwsA(isA<ElmException>().having((e) => e.code, 'code', code));

ElmClient _client(
  ElmPort radio, {
  Duration timeout = const Duration(seconds: 2),
}) {
  final client = ElmClient(host: '', port: 0, radio: radio, timeout: timeout);
  addTearDown(client.disconnect);
  return client;
}

// An ELM UART may send notifications before Android or iOS reports completion
// of the GATT write. Keep these events independently controllable.
class _Radio implements ElmPort {
  late void Function(List<int>) notify;
  late void Function() drop;
  final commands = <String>[];
  int closes = 0;
  Future<void> Function(String)? onWrite;

  @override
  Future<void> open(
    void Function(List<int>) data,
    void Function() disconnected,
  ) async {
    notify = data;
    drop = disconnected;
  }

  @override
  Future<void> write(List<int> data) async {
    expectSync(data.length, inInclusiveRange(2, 20));
    expectSync(data.last, 13);
    final command = String.fromCharCodes(data.take(data.length - 1));
    commands.add(command);
    if (onWrite != null) return onWrite!(command);
    final value = switch (command) {
      'ATI' => 'ELM327 v1.5',
      'ATRV' => '12,8 V',
      _ => throw StateError('Unexpected command $command'),
    };
    send('$command\r\n$value\r\n>', size: 2);
  }

  void send(String value, {int size = 20}) {
    final bytes = value.codeUnits;
    for (var i = 0; i < bytes.length; i += size) {
      notify(bytes.sublist(i, math.min(i + size, bytes.length)));
    }
  }

  @override
  void close() => closes++;
}

// 622 bytes fill one first frame and 88 consecutive frames exactly.
List<String> _archive(List<int> page) {
  String frame(List<int> bytes) =>
      '7BB ${bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ')}';
  return [
    frame([0x12, 0x6e, ...page.take(6)]),
    for (int i = 0; i < 88; i++)
      frame([0x20 | ((i + 1) & 15), ...page.sublist(6 + i * 7, 13 + i * 7)]),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Use the slow BLE profile only for OBDII radios', () {
    for (final name in ['obdii', ' OBDII ', 'OBD-II', 'OBD II']) {
      expect(needsBlePacing(name), isTrue);
    }
    for (final name in ['Viecar', 'ELM327 v1.5', 'OBDLink', 'Other OBDII']) {
      expect(needsBlePacing(name), isFalse);
    }
  });

  group('ELM over a simulated BLE UART', () {
    final list = EcuCommand.read('740', '760', '1902FF');

    testWidgets('Each pending frame extends the same request, even before >', (
      t,
    ) async {
      final radio = _Radio();
      final events = <(String, bool)>[];
      final client = ElmClient(
        host: '',
        port: 0,
        radio: radio,
        onEvent: (_, text, failed) => events.add((text, failed)),
      );
      addTearDown(client.disconnect);
      await client.connect();
      radio.onWrite = (cmd) async {
        if (cmd.startsWith('AT')) return radio.send('OK\r>');
        radio.send(
          '1902ff\r\nSEARCHING...\r760 03 7f 19 78 00 00 00 00\r>',
          size: 2,
        );
      };
      final read = client.exchangeEcu(list, stillActive: () => true);
      await t.pump();
      expect(events.last, ('7F 19 78, блок ещё обрабатывает запрос', false));
      await t.pump(const Duration(seconds: 5));
      radio.send('>\x00 760037F1978\r', size: 1);
      await t.pump(const Duration(seconds: 5));
      radio.send('760037F1978\rNO DATA\r>\r\n');
      await t.pump(const Duration(seconds: 5));
      await expectLater(client.readVoltage(), _fails(ElmError.busy));
      radio.send('760100B5902FF400211\r');
      await t.pump(const Duration(seconds: 1));
      radio.send('76021080AA61A080000\r>', size: 2);
      expect((await read).bytes, [0x59, 2, 255, 64, 2, 17, 8, 10, 166, 26, 8]);
      expect(events.where((e) => e.$2), isEmpty);
      expect(events.where((e) => e.$1.contains('7F 19 78')), hasLength(3));
      expect(events.last, ('OK, 11 байт', false));
      expect(radio.commands.where((s) => !s.startsWith('AT')), ['1902FF']);
    });

    testWidgets('Pending expires once, with a working link and no replay', (
      t,
    ) async {
      final radio = _Radio();
      final client = _client(radio, timeout: const Duration(seconds: 10));
      await client.connect();
      radio.onWrite = (cmd) async {
        if (cmd.startsWith('AT')) return radio.send('OK\r>');
        radio.send('760037F1978\r>');
      };
      final read = client.exchangeEcu(list, stillActive: () => true);
      await t.pump();
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(seconds: 5));
        radio.send('760037F1978\r>');
      }
      await t.pump(const Duration(seconds: 5));
      expect(await read, (
        bytes: null,
        status: 'Нет итогового ответа после 7F 19 78',
      ));
      expect(radio.closes, 0);
      expect(radio.commands.where((s) => !s.startsWith('AT')), ['1902FF']);
      radio.onWrite = null;
      expect(await client.readVoltage(), 12.8);
    });

    testWidgets(
      'An unclosed pending reply is drained at a verified ATRV boundary',
      (t) async {
        final radio = _Radio();
        final client = _client(radio);
        await client.connect();
        radio.onWrite = (cmd) async {
          if (cmd == '1902FF') return radio.send('760037F1978\r');
          if (cmd == 'ATRV') return radio.send('760035902FF\r>ATRV\r12.8V\r>');
          radio.send('OK\r>');
        };
        final read = client.exchangeEcu(list, stillActive: () => true);
        await t.pump();
        await t.pump(const Duration(seconds: 2));
        expect((await read).status, 'Нет итогового ответа после 7F 19 78');
        expect(radio.commands.reversed.take(2), ['ATRV', '1902FF']);
        expect(radio.closes, 0);
        radio.onWrite = null;
        expect(await client.readVoltage(), 12.8);
      },
    );

    testWidgets('BLE acknowledgement still gates a final response after 78', (
      t,
    ) async {
      final radio = _Radio();
      final client = _client(radio);
      await client.connect();
      final ack = Completer<void>();
      radio.onWrite = (cmd) async {
        if (cmd.startsWith('AT')) return radio.send('OK\r>');
        radio.send('760037F1978\r>760035902FF\r>', size: 64);
        return ack.future;
      };
      final read = client.exchangeEcu(list, stillActive: () => true);
      await t.pump();
      await expectLater(client.readVoltage(), _fails(ElmError.busy));
      ack.complete();
      expect((await read).bytes, [0x59, 2, 255]);
    });

    testWidgets('Fast 2102 waits for 78 without restarting or retrying', (
      t,
    ) async {
      final radio = _Radio();
      final client = _client(radio, timeout: const Duration(seconds: 10));
      await client.connect();
      radio.onWrite = (cmd) async {
        if (cmd.startsWith('AT')) return radio.send('OK\r>');
        radio.send('7BB037F2178\r>');
      };
      final read = client.readLeaf(LeafQuery.cells, fast: true, retry: true);
      await t.pump();
      await t.pump(const Duration(seconds: 3));
      radio.send('7BB0361020A\r>');
      expect(await read, [0x61, 2, 10]);
      expect(radio.commands.last, '2102');
      expect(radio.commands.where((s) => s == '2102'), hasLength(1));
    });

    testWidgets('a lost 2102 prompt skips one sample and keeps BLE in sync', (
      t,
    ) async {
      final radio = _Radio();
      final client = _client(radio, timeout: const Duration(seconds: 10));
      await client.connect();
      final probeAck = Completer<void>();
      var pages = 0;
      radio.onWrite = (cmd) async {
        if (cmd == '2102') {
          if (++pages == 1) return radio.send('7BB0361020A\r');
          return radio.send('7BB0361020B\r>');
        }
        if (cmd == 'ATRV') {
          // The entire late response, another old prompt and a burst of
          // notifications precede the probe's own fragmented voltage.
          radio.send('>7BB0361020A\r>\r>ATRV\r13,0 V\r', size: 2);
          return probeAck.future;
        }
        radio.send('OK\r>');
      };
      final read = client.readLeaf(LeafQuery.cells, fast: true, retry: true);
      await t.pump();
      expect(radio.commands.last, '2102');
      await t.pump(const Duration(milliseconds: 1250));
      expect(radio.commands.last, 'ATRV');
      await expectLater(client.readVoltage(), _fails(ElmError.busy));
      radio.send('>');
      await t.pump();
      await expectLater(client.readVoltage(), _fails(ElmError.busy));
      probeAck.complete();
      expect(await read, isNull);
      expect(client.diagnostics, contains(contains('ATRV > OK')));
      expect(pages, 1);
      expect(radio.closes, 0);
      expect(client.leafBlocked, isFalse);
      expect(await client.readLeaf(LeafQuery.cells, fast: true), [0x61, 2, 11]);
      expect(radio.commands.sublist(radio.commands.length - 3), [
        '2102',
        'ATRV',
        '2102',
      ]);
      expect(radio.closes, 0);
    });

    testWidgets(
      'an advancing 2102 stream needs no probe even with a late prompt',
      (t) async {
        final radio = _Radio();
        final client = _client(radio, timeout: const Duration(seconds: 10));
        await client.connect();
        radio.onWrite = (cmd) async {
          radio.send(cmd == '2102' ? '7BB0361' : 'OK\r>');
        };
        final read = client.readLeaf(LeafQuery.cells, fast: true);
        await t.pump();
        await t.pump(const Duration(seconds: 1));
        radio.send('020B\r');
        await t.pump(const Duration(milliseconds: 600));
        radio.send('>');
        expect(await read, [0x61, 2, 11]);
        expect(radio.commands.last, '2102');
        expect(radio.closes, 0);
      },
    );

    for (final scenario in [
      'stale prompt',
      'probe dropped',
      'unacknowledged cell request',
      'paced OBDII',
      'manual 2102',
    ]) {
      testWidgets('2102 recovery fails closed on $scenario', (t) async {
        final radio = _Radio();
        final client = ElmClient(
          host: '',
          port: 0,
          radio: radio,
          pacedBle: scenario == 'paced OBDII',
          timeout: const Duration(seconds: 4),
        );
        addTearDown(client.disconnect);
        await client.connect();
        radio.commands.clear();
        final delayedWrite = Completer<void>();
        radio.onWrite = (cmd) async {
          if (cmd == '2102') {
            radio.send('7BB0361020A\r');
            if (scenario == 'unacknowledged cell request') {
              return delayedWrite.future;
            }
            return;
          }
          if (cmd == 'ATRV') {
            radio.send('>7BB0361020A\r>');
            if (scenario == 'probe dropped') radio.drop();
            return;
          }
          radio.send('OK\r>');
        };
        final read = scenario == 'manual 2102'
            ? client.readCustom(UdsRequest.parse('79B', '7BB', '21 02'))
            : client.readLeaf(LeafQuery.cells, fast: true, retry: true);
        final result = expectLater(
          read,
          _fails(
            scenario == 'probe dropped'
                ? ElmError.disconnected
                : ElmError.timedOut,
          ),
        );
        await t.pump();
        await t.pump(const Duration(milliseconds: 1250));
        final probe = scenario == 'stale prompt' || scenario == 'probe dropped';
        expect(radio.commands.contains('ATRV'), probe);
        await t.pump(const Duration(seconds: 4));
        await result;
        delayedWrite.complete();
        await t.pump(const Duration(seconds: 3));
        expect(radio.commands.where((c) => c == '2102'), hasLength(1));
        expect(
          radio.commands.where((c) => c == 'ATRV'),
          hasLength(probe ? 1 : 0),
        );
        expect(radio.closes, 1);
      });
    }

    test('trip retains quick VCM timing only for matching live DIDs', () async {
      final radio = _Radio();
      final client = _client(radio);
      await client.connect();
      radio.onWrite = (cmd) async {
        final response = switch (cmd) {
          '221102' => '79A0462110228',
          '221103' => '79A04621103A3',
          '221201' => '79A056212012160',
          _ => cmd.startsWith('AT') ? 'OK' : 'NO DATA',
        };
        radio.send('$response\r>');
      };
      Future<List<int>?> read(String cmd) async =>
          (await client.readTripChannel(
            EcuCommand.read('797', '79A', cmd),
            stillActive: () => true,
            reuseTripTiming: true,
          )).bytes;
      await client.readLeaf(LeafQuery.speed, fast: true);
      radio.commands.clear();
      expect(await read('221103'), [0x62, 0x11, 3, 0xa3]);
      expect(await read('221201'), [0x62, 0x12, 1, 0x21, 0x60]);
      expect(radio.commands, ['221103', '221201']);
      await read('221255');
      expect(radio.commands, containsAllInOrder(['ATST96', '221255']));
      await client.readLeaf(LeafQuery.pack, fast: true);
      radio.commands.clear();
      await read('221103');
      expect(
        radio.commands,
        containsAllInOrder(['ATST96', 'ATSH797', '221103']),
      );
      await expectLater(
        client.readTripChannel(
          EcuCommand.clearDtc('797', '79A'),
          stillActive: () => true,
        ),
        throwsArgumentError,
      );
      expect(radio.commands, isNot(contains('14FFFFFF')));
    });
    for (final declined in ['ATAT0', 'ATST28']) {
      test('OBDII falls back once on unsupported $declined', () async {
        final radio = _Radio();
        final client = ElmClient(
          host: '',
          port: 0,
          radio: radio,
          pacedBle: true,
        );
        addTearDown(client.disconnect);
        await client.connect();
        radio.onWrite = (cmd) async {
          if (cmd == declined) return radio.send('?\r>');
          if (cmd.startsWith('AT')) return radio.send('OK\r>');
          if (cmd == '22124F') return radio.send('79A0562124F03850000\r>');
          fail('Unexpected command $cmd');
        };
        for (final fast in [false, true]) {
          expect(await client.readLeaf(LeafQuery.vcmIsolation, fast: fast), [
            0x62,
            0x12,
            0x4f,
            3,
            0x85,
          ]);
        }
        expect(radio.commands.where((q) => q == declined), hasLength(1));
        expect(radio.commands.where((q) => q == '22124F'), hasLength(2));
        expect(
          radio.commands,
          containsAllInOrder([
            declined,
            'ATSP6',
            'ATST96',
            'ATFCSD300032',
            'ATFCSM1',
            '22124F',
          ]),
        );
        expect(radio.closes, 0);
      });
    }

    test(
      'OBDII rejects damaged frames and never retries a manual request',
      () async {
        final radio = _Radio();
        final client = ElmClient(
          host: '',
          port: 0,
          radio: radio,
          pacedBle: true,
        );
        addTearDown(client.disconnect);
        await client.connect();
        var failFrame = true;
        final page = [0x61, 0x67, ...List.generate(620, (i) => i & 255)];
        radio.onWrite = (cmd) async {
          if (cmd.startsWith('AT')) return radio.send('OK\r>');
          final frames = _archive(page);
          if (failFrame) frames.removeAt(18);
          radio.send('${frames.join('\r')}\r>');
        };
        final answer = await client.readCustom(
          UdsRequest.parse('79B', '7BB', '21 67'),
        );
        expect(answer.bytes, isNull);
        expect(radio.commands.where((cmd) => cmd == '2167'), hasLength(1));
        failFrame = false;
        expect(await client.readLeaf(LeafQuery.milestones, fast: true), page);
        expect(radio.commands.where((cmd) => cmd == '2167'), hasLength(2));
        expect(
          radio.commands,
          containsAllInOrder([
            'ATAT0',
            'ATST96',
            'ATFCSD300032',
            '2167',
            'ATST28',
            'ATFCSD300032',
            '2167',
          ]),
        );
        expect(radio.commands, isNot(contains('ATST10')));
        expect(radio.closes, 0);
      },
    );

    test('unsupported live timeout restores an acknowledged conservative route once', () async {
      final radio = _Radio();
      final client = _client(radio);
      await client.connect();
      radio.onWrite = (cmd) async {
        if (cmd == 'ATST10') return radio.send('?\r>');
        if (cmd.startsWith('AT')) return radio.send('OK\r>');
        if (cmd == '22124F') return radio.send('79A0562124F03850000\r>');
        fail('Unexpected command $cmd');
      };
      for (var i = 0; i < 2; i++) {
        expect(await client.readLeaf(LeafQuery.vcmIsolation, fast: true), [
          0x62,
          0x12,
          0x4f,
          3,
          0x85,
        ]);
      }
      expect(radio.commands.where((c) => c == 'ATST10'), hasLength(1));
      expect(
        radio.commands,
        containsAllInOrder([
          'ATST10',
          'ATST96',
          'ATSH797',
          'ATCRA79A',
          'ATFCSH797',
          'ATFCSD30000A',
          'ATFCSM1',
          '22124F',
          '22124F',
        ]),
      );
    });

    test('fragmented echo, reply and prompt complete only after write acknowledgement', () async {
      final radio = _Radio();
      final client = _client(radio);
      final received = Completer<void>();
      final ack = Completer<void>();
      radio.onWrite = (cmd) async {
        if (cmd == 'ATI') {
          radio.send('ATI\r\nELM327 v1.5\r>', size: 1);
          received.complete();
          await ack.future;
        } else {
          expect(cmd, 'ATRV');
          radio.send('ATRV\r12,8 V\r>', size: 3);
        }
      };
      final pending = client.connect();
      await received.future;
      await Future<void>.delayed(Duration.zero);
      expect(radio.commands, ['ATI']);
      await expectLater(client.readVoltage(), _fails(ElmError.busy));
      ack.complete();
      final report = await pending;
      expect(report.identity, 'ELM327 v1.5');
      expect(report.voltage, 12.8);
      expect(radio.commands, ['ATI', 'ATRV']);
      expect(client.diagnostics.first, startsWith('BLE'));
      await client.disconnect();
      await client.disconnect();
      expect(radio.closes, 1);
    });

    test(
      'a broken 2167 can be read again across 20-byte notifications',
      () async {
        final radio = _Radio();
        final client = _client(radio);
        await client.connect();
        final page = [0x61, 0x67, ...List.generate(620, (i) => i & 255)];
        var attempts = 0;
        radio.onWrite = (cmd) async {
          if (cmd == '2167') {
            final frames = _archive(page);
            if (++attempts == 1) frames.removeAt(64);
            radio.send('2167\r${frames.join('\r\n')}\r>');
          } else {
            expect(cmd, startsWith('AT'));
            radio.send('OK\r>');
          }
        };
        expect(await client.readLeaf(LeafQuery.milestones, retry: true), page);
        expect(radio.commands, [
          'ATI',
          'ATRV',
          'ATL0',
          'ATS0',
          'ATSP6',
          'ATST96',
          'ATCAF1',
          'ATCFC1',
          'ATH1',
          'ATSH79B',
          'ATCRA7BB',
          'ATFCSH79B',
          'ATFCSD30000A',
          'ATFCSM1',
          '2167',
          '2167',
        ]);
        expect(
          client.diagnostics.where((s) => s.startsWith('2167')).single,
          contains(
            'OK, 622 байт (повтор после «нарушен порядок кадров ISO-TP»)',
          ),
        );
      },
    );

    test('one BLE scan recovers 2162, 210C and 2169 independently', () async {
      final radio = _Radio();
      final client = _client(radio);
      await client.connect();
      final attempted = <String>{};
      radio.onWrite = (cmd) async {
        if (cmd.startsWith('AT')) return radio.send('OK\r>');
        final first = attempted.add(cmd);
        final data = switch (cmd) {
          '2162' => first ? 'SEARCHING...\rNO DATA' : '7BB03616255',
          '210C' => first ? '7BB 07 61 0C 00' : '7BB07610C000000002A',
          '2169' => first ? '7BB 21 00 01 22 02' : '7BB0761690300012202',
          _ => throw StateError(cmd),
        };
        radio.send('$data\r>', size: 3);
      };
      expect(await client.readLeaf(LeafQuery.usage, retry: true), [
        0x61,
        0x62,
        0x55,
      ]);
      expect(await client.readLeaf(LeafQuery.counter, retry: true), [
        0x61,
        12,
        0,
        0,
        0,
        0,
        42,
      ]);
      expect(await client.readLeaf(LeafQuery.decreases, retry: true), [
        0x61,
        0x69,
        3,
        0,
        1,
        0x22,
        2,
      ]);
      expect(radio.commands.where((c) => !c.startsWith('AT')), [
        '2162',
        '2162',
        '210C',
        '210C',
        '2169',
        '2169',
      ]);
      expect(
        client.diagnostics.last,
        contains('повтор после «неверный первый кадр ISO-TP»'),
      );
    });

    test(
      'recording defaults to one request, a scan makes at most two',
      () async {
        final radio = _Radio();
        final client = _client(radio);
        await client.connect();
        radio.onWrite = (cmd) async =>
            radio.send(cmd.startsWith('AT') ? 'OK\r>' : 'NO DATA\r>');
        expect(await client.readLeaf(LeafQuery.pack), isNull);
        expect(await client.readLeaf(LeafQuery.totals, retry: true), isNull);
        expect(radio.commands.where((c) => !c.startsWith('AT')), [
          '2101',
          '2165',
          '2165',
        ]);
        expect(client.diagnostics.last, '2165\tNO DATA (2 попытки)');
      },
    );

    test('no retry for negative, foreign, unknown or mixed replies', () async {
      final radio = _Radio();
      final client = _client(radio);
      await client.connect();
      const responses = [
        '7BB 03 7F 21 31 FF FF FF FF',
        '7BB 03 7F 21 78',
        '7BB 03 61 01 44',
        '7BB 07 61 01 44',
        '7BB 10 1F 61 01 00 01 02 03',
        '763 03 61 62 44',
        'NO DATA\r7BB 03 7F 21 31',
        '7BB 21 01 02 03\r7BB 03 7F 21 31',
        '7BB 21 01 02 03\rprivate',
        'private',
        'CAN ERROR',
        'STOPPED',
        '?',
      ];
      var index = 0;
      radio.onWrite = (cmd) async {
        if (cmd.startsWith('AT')) return radio.send('OK\r>');
        radio.send('${responses[index++]}\r>');
      };
      for (var i = 0; i < responses.length; i++) {
        expect(await client.readLeaf(LeafQuery.usage, retry: true), isNull);
        expect(index, i + 1, reason: responses[i]);
        expect(client.diagnostics.last, isNot(contains('private')));
      }
    });

    for (final event in ['disconnect', 'restart', 'drop']) {
      test(
        '$event during the retry delay suppresses all further writes',
        () async {
          final radio = _Radio();
          final client = _client(radio);
          await client.connect();
          final received = Completer<void>();
          radio.onWrite = (cmd) async {
            if (cmd.startsWith('AT')) return radio.send('OK\r>');
            radio.send('NO DATA\r>');
            received.complete();
          };
          final pending = expectLater(
            client.readLeaf(LeafQuery.usage, retry: true),
            event == 'restart'
                ? completion(isNull)
                : _fails(ElmError.disconnected),
          );
          await received.future;
          await Future<void>.delayed(Duration.zero);
          expect(client.diagnostics.last, contains('NO DATA'));
          await expectLater(client.readVoltage(), _fails(ElmError.busy));
          if (event == 'restart') {
            radio.send('ELM327 v1.5\r>', size: 2);
            expect(client.leafBlocked, isTrue);
          } else if (event == 'drop') {
            radio.drop();
          } else {
            await client.disconnect();
          }
          await pending;
          expect(radio.commands.where((c) => !c.startsWith('AT')), ['2162']);
        },
      );
    }

    for (final error in [ElmError.bleOff, ElmError.timedOut]) {
      test(
        'no BLE retry after $error, including an unacknowledged NO DATA',
        () async {
          final radio = _Radio();
          final client = _client(
            radio,
            timeout: const Duration(milliseconds: 100),
          );
          await client.connect();
          radio.onWrite = (cmd) async {
            if (cmd.startsWith('AT')) return radio.send('OK\r>');
            if (error == ElmError.timedOut) {
              radio.send('NO DATA\r'); // No prompt.
            } else {
              radio.send('NO DATA\r>');
              throw ElmException(error);
            }
          };
          await expectLater(
            client.readLeaf(LeafQuery.counter, retry: true),
            _fails(error),
          );
          expect(radio.commands.where((c) => !c.startsWith('AT')), ['210C']);
          expect(radio.closes, 1);
        },
      );
    }

    for (final remote in [false, true]) {
      test(
        '${remote ? "remote drop" : "local close"} interrupts an incomplete reply',
        () async {
          final radio = _Radio();
          final client = _client(radio);
          await client.connect();
          final received = Completer<void>();
          radio.onWrite = (_) async {
            radio.send('10.');
            received.complete();
          };
          final pending = expectLater(
            client.readVoltage(),
            _fails(ElmError.disconnected),
          );
          await received.future;
          if (remote) {
            radio.drop();
          } else {
            await client.disconnect();
          }
          await pending;
          radio.send('1V\r>');
          await expectLater(
            client.readVoltage(),
            _fails(ElmError.disconnected),
          );
          expect(radio.closes, 1);
          expect(radio.commands, ['ATI', 'ATRV', 'ATRV']);
        },
      );
    }

    test(
      'GATT error takes precedence over an early valid notification',
      () async {
        final radio = _Radio();
        radio.onWrite = (_) async {
          radio.send('ELM327 v1.5\r>');
          throw const ElmException(ElmError.bleOff);
        };
        await expectLater(_client(radio).connect(), _fails(ElmError.bleOff));
        expect(radio.closes, 1);
        expect(radio.commands, ['ATI']);
      },
    );

    test(
      'partial notification without a prompt times out and releases the radio',
      () async {
        final radio = _Radio();
        radio.onWrite = (_) async => radio.send('ELM327 v1.5\r');
        final client = _client(
          radio,
          timeout: const Duration(milliseconds: 50),
        );
        await expectLater(client.connect(), _fails(ElmError.timedOut));
        expect(radio.closes, 1);
      },
    );

    test('unknown ATI stops before ATRV or vehicle commands', () async {
      final radio = _Radio();
      radio.onWrite = (_) async => radio.send('ATI\rSerial UART\r>');
      await expectLater(
        _client(radio).connect(),
        _fails(ElmError.unrecognizedAdapter),
      );
      expect(radio.commands, ['ATI']);
      expect(radio.closes, 1);
    });

    test('ambiguous ATI blocks all vehicle requests', () async {
      final radio = _Radio();
      radio.onWrite = (cmd) async =>
          radio.send(cmd == 'ATI' ? 'ELM327 v1.5\rERROR\r>' : '12.8V\r>');
      final client = _client(radio);
      expect((await client.connect()).voltage, 12.8);
      expect(client.leafBlocked, isTrue);
      expect(await client.readLeaf(LeafQuery.milestones), isNull);
      expect(radio.commands, ['ATI', 'ATRV']);
    });
  });

  group('BLE platform channel', () {
    const channel = MethodChannel('leaflink/ble');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Future<void> emit(String method, Object data) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, data)),
        null,
      );
    }

    test(
      'manual scan keeps unnamed and unrelated devices, one row per ID',
      () async {
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'scan');
          expect(call.arguments, {'includeUnnamed': true});
          return [
            {'name': 'Viecar', 'id': 'V', 'rssi': -90},
            {'name': ' Clock ', 'id': 'C', 'rssi': -35},
            {'name': '  ', 'id': 'A', 'rssi': -24},
            {'name': '', 'id': 'B', 'rssi': -24},
            {'name': null, 'id': 'D', 'rssi': -70},
            {'id': 'E', 'rssi': -80},
            {'name': '', 'id': 'C', 'rssi': -40},
            {'name': 'Other', 'id': '', 'rssi': -20},
          ];
        });
        expect(await discoverBle(manual: true), [
          (id: 'A', name: '', rssi: -24),
          (id: 'B', name: '', rssi: -24),
          (id: 'C', name: 'Clock', rssi: -40),
          (id: 'D', name: '', rssi: -70),
          (id: 'E', name: '', rssi: -80),
          (id: 'V', name: 'Viecar', rssi: -90),
        ]);
      },
    );

    test('scan filters, deduplicates and sorts OBD names before stronger unrelated signals', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'scan');
        expect(call.arguments, isNull);
        return [
          {'name': 'Headphones', 'id': 'H', 'rssi': -20},
          {'name': 'Viecar', 'id': 'V', 'rssi': -90},
          {'name': ' ELM327 ', 'id': 'E', 'rssi': -60},
          {'name': 'Viecar', 'id': 'V', 'rssi': -50},
          {'name': ' ', 'id': 'X', 'rssi': -10},
          {'name': 'OBD', 'id': '', 'rssi': -12},
          {'name': 'OBD', 'id': 'Y'},
        ];
      });
      expect(await discoverBle(), [
        (id: 'V', name: 'Viecar', rssi: -50),
        (id: 'E', name: 'ELM327', rssi: -60),
        (id: 'H', name: 'Headphones', rssi: -20),
      ]);
    });

    test('connect uses the saved ID, write and bytes use typed data, drop releases the owner', () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'connect') {
          expect(call.arguments, 'V');
          return 'Viecar FFF1/FFF2';
        }
        if (call.method == 'write') {
          expect(call.arguments, isA<Uint8List>());
          final cmd = String.fromCharCodes(call.arguments as Uint8List);
          expect(cmd, anyOf('ATI\r', 'ATRV\r'));
          final answer = cmd == 'ATI\r' ? 'ELM327 v1.5\r' : '12.4V\r';
          await emit('bytes', Uint8List.fromList(answer.codeUnits));
          await emit('bytes', Uint8List.fromList([62]));
        }
        return null;
      });
      final client = _client(BlePort('V'));
      expect((await client.connect()).voltage, 12.4);
      await expectLater(_client(BlePort('X')).connect(), _fails(ElmError.busy));
      await emit('disconnected', 'BLE');
      await expectLater(client.readVoltage(), _fails(ElmError.disconnected));
      expect(calls, ['connect', 'write', 'write', 'close']);
      final next = _client(BlePort('V'));
      expect((await next.connect()).voltage, 12.4);
      await next.disconnect();
      expect(calls.where((s) => s == 'close'), hasLength(2));
    });

    for (final entry in {
      'denied': ElmError.bleDenied,
      'off': ElmError.bleOff,
      'notFound': ElmError.bleNotFound,
      'unsupported': ElmError.bleUnsupported,
      'timeout': ElmError.timedOut,
      'disconnected': ElmError.disconnected,
    }.entries) {
      test(
        'native ${entry.key} maps consistently for scan and connect',
        () async {
          final calls = <String>[];
          messenger.setMockMethodCallHandler(channel, (call) async {
            calls.add(call.method);
            if (call.method == 'close') return null;
            throw PlatformException(code: entry.key);
          });
          await expectLater(discoverBle(), _fails(entry.value));
          await expectLater(
            _client(BlePort('V')).connect(),
            _fails(entry.value),
          );
          expect(calls, ['scan', 'connect', 'close']);
        },
      );
    }
  });
}
