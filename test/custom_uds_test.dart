import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/elm327.dart';

class _Radio implements ElmPort {
  final commands = <String>[];
  final responses = <String, String>{};
  late void Function(List<int>) receive;
  late void Function() drop;
  bool closed = false;
  void Function(String)? intercept;

  @override
  Future<void> open(
    void Function(List<int>) data,
    void Function() disconnected,
  ) async {
    receive = data;
    drop = disconnected;
  }

  @override
  Future<void> write(List<int> data) async {
    expect(closed, isFalse);
    final command = String.fromCharCodes(data.take(data.length - 1));
    commands.add(command);
    expect(data.last, 13);
    if (intercept != null && !command.startsWith('AT')) {
      intercept!(command);
      return;
    }
    final reply =
        responses[command] ??
        switch (command) {
          'ATI' => 'ELM327 v1.5',
          'ATRV' => '12.8V',
          _ when command.startsWith('AT') => 'OK',
          _ => 'NO DATA',
        };
    receive('$command\r$reply\r'.codeUnits);
    receive([62]);
  }

  @override
  void close() {
    closed = true;
  }
}

void main() {
  late _Radio radio;
  late ElmClient client;
  late List<(String, String, bool)> events;
  final request = UdsRequest.parse(' 7e0 ', '7e8', ' 22 f1 90 ');
  setUp(() {
    radio = _Radio();
    events = [];
    client = ElmClient(
      host: '',
      port: 0,
      radio: radio,
      timeout: const Duration(milliseconds: 100),
      onEvent: (key, status, error) => events.add((key, status, error)),
    );
    addTearDown(client.disconnect);
  });

  test('only physical 7xx addresses, one allowed read and exact lengths', () {
    expect((request.tx, request.rx, request.request), ('7E0', '7E8', '22F190'));
    for (final (tx, rx) in [
      ('', '7E0'),
      ('8AB', '7E0'),
      ('7DF', '7E0'),
      ('700', '7FF'),
      ('700', '700'),
      ('700', '7DF'),
      ('07E0', '7E8'),
      ('7E0\rATZ', '7E8'),
      ('7E0', '7E8\n'),
    ]) {
      expect(() => UdsRequest.parse(tx, rx, '2101'), throwsFormatException);
    }
    for (final pdu in [
      '',
      '210',
      '21',
      '210101',
      '2201',
      '22 F1 90 F1 91',
      '7E00322F190',
      '22f19x',
      '2101\rATZ',
      '22 F1 90\n',
      '21\u000001',
      '21 01; 21 02',
      'ATZ',
      '10 01',
      '11 01',
      '14 FF FF FF',
      '19 01',
      '19 02',
      '19 03 FF',
      '19 81 FF',
      '27 01',
      '2E 01 02',
      '31 01 02',
    ]) {
      expect(
        () => UdsRequest.parse('700', '708', pdu),
        throwsFormatException,
        reason: pdu,
      );
    }
    expect(radio.commands, isEmpty);
  });

  test(
    'manual multi-frame reply, redaction and restoration of fast LBC polling',
    () async {
      radio.responses.addAll({
        '2101': '7BB 03 61 01 11',
        '22F190': '7E8 10 0A 62 F1 90 53 45 43\r7E8 21 52 45 54 21 FF FF FF',
      });
      await client.connect();
      expect(await client.readLeaf(LeafQuery.pack, fast: true), [0x61, 1, 17]);
      radio.commands.clear();
      final result = await client.readCustom(request);
      expect(result.bytes, [0x62, 0xF1, 0x90, ...'SECRET!'.codeUnits]);
      expect(result.status, 'OK, 10 байт');
      expect(events.last, ('7E0→7E8 22F190', 'OK, 10 байт', false));
      expect(await client.readLeaf(LeafQuery.pack, fast: true), [0x61, 1, 17]);
      expect(radio.commands, [
        'ATST96',
        'ATSH7E0',
        'ATCRA7E8',
        'ATFCSH7E0',
        'ATFCSD30000A',
        'ATFCSM1',
        '22F190',
        'ATST10',
        'ATSH79B',
        'ATCRA7BB',
        'ATFCSH79B',
        'ATFCSD300003',
        'ATFCSM1',
        '2101',
      ]);
      expect(events.last, ('79B→7BB 2101', 'OK, 3 байт', false));
      expect(
        [events, client.diagnostics].toString(),
        isNot(contains('SECRET')),
      );
      expect(
        [events, client.diagnostics].toString(),
        isNot(contains('53 45 43')),
      );
    },
  );

  test('Manual UDS waits for final data and logs 78 as progress', () async {
    await client.connect();
    radio.responses[request.request] =
        '7E8 03 7F 22 78\r>7E8037F2278\r7E80462F19042';
    final result = await client.readCustom(request);
    expect(result.bytes, [0x62, 0xf1, 0x90, 0x42]);
    expect(events.where((e) => e.$2.contains('7F 22 78')), hasLength(2));
    expect(events.where((e) => e.$3), isEmpty);
    expect(radio.commands.where((c) => !c.startsWith('AT')), ['22F190']);
  });

  test(
    'negative or missing UDS replies never close or retry the BLE link',
    () async {
      await client.connect();
      for (final (line, status) in [
        ('7E8 03 7F 22 31 FF FF FF FF', '7F 22 31'),
        ('7E8 03 7F 22 78', '7F 22 78'),
        ('7E8 03 7F 21 31', 'другой службы'),
        ('7E7 04 62 F1 90 01', 'адрес'),
        ('7E8 04 62 F1 91 01', 'код ответа'),
        ('7E8 10 0A 62 F1 90 53 45 43', 'неполный ответ'),
        ('7E8 10 0A 62 F1 90 53 45 43\r7E8 22 52 45 54 21', 'порядок'),
        ('NO DATA', 'NO DATA'),
        ('CAN ERROR', 'CAN ERROR'),
        ('unexpected private data', 'формат'),
      ]) {
        radio.responses[request.request] = line;
        radio.commands.clear();
        final result = await client.readCustom(request);
        expect(result.bytes, isNull);
        expect(result.status, contains(status));
        expect(events.last, ('7E0→7E8 22F190', result.status, true));
        expect(radio.commands.where((c) => !c.startsWith('AT')), ['22F190']);
        expect(radio.closed, isFalse);
        expect(client.leafBlocked, isFalse);
      }
      expect(events.toString(), isNot(contains('private')));
      expect(await client.readVoltage(), 12.8);
    },
  );

  test(
    '21 returns a raw page, 19 matches subfunction and validates DTC structure',
    () async {
      await client.connect();
      for (final (pdu, response, expected) in [
        ('210B', '7E8 03 61 0B 22', 3),
        ('1901FF', '7E8 06 59 01 FF 01 00 04', 6),
        ('1901FF', '7E8 03 59 01 FF', null),
        ('190280', '7E8 03 59 02 8B', 3),
        ('1902FF', '7E8 07 59 02 FF 01 02 03 08', 7),
        ('1902FF', '7E8 06 59 02 FF 01 02 03', null),
        ('1901FF', '7E8 06 59 02 FF 01 00 04', null),
      ]) {
        radio.responses[pdu] = response;
        final q = UdsRequest.parse('7E0', '7E8', pdu);
        final result = await client.readCustom(q);
        expect(result.bytes?.length, expected, reason: pdu);
      }
      expect(
        client.diagnostics.where((s) => s.startsWith('Ручной UDS')),
        hasLength(1),
      );
    },
  );

  test(
    'a partial route setup cannot send the PDU to a previous controller',
    () async {
      await client.connect();
      await client.readLeaf(LeafQuery.pack);
      radio.responses['ATCRA7E8'] = '?';
      final result = await client.readCustom(request);
      expect(result.bytes, isNull);
      expect(client.leafBlocked, isTrue);
      expect(events.last.$3, isTrue);
      expect(events.last.$1, contains('ATCRA7E8'));
      expect(radio.commands, isNot(contains('22F190')));
      expect(await client.readLeaf(LeafQuery.pack), isNull);
    },
  );

  test('idle peer disconnection is distinct from a manual close', () async {
    await client.connect();
    radio.drop();
    radio.drop();
    expect(events.where((e) => e.$1 == 'BLE' && e.$3), [
      ('BLE', 'соединение потеряно', true),
    ]);
    expect(radio.closed, isTrue);
    await expectLater(client.readCustom(request), throwsA(isA<ElmException>()));
    events.clear();
    await client.disconnect();
    expect(events, isEmpty);
  });

  test('local disconnect is not a peer disconnection', () async {
    await client.connect();
    await client.disconnect();
    radio.drop();
    expect(events.where((e) => e.$3), isEmpty);
  });

  test('manual transaction interlock and genuine BLE drop', () async {
    await client.connect();
    final submitted = Completer<void>();
    radio.intercept = (_) => submitted.complete();
    final operation = client.readCustom(request);
    await submitted.future;
    await expectLater(
      client.readLeaf(LeafQuery.pack),
      throwsA(isA<ElmException>().having((e) => e.code, 'code', ElmError.busy)),
    );
    radio.drop();
    await expectLater(
      operation,
      throwsA(
        isA<ElmException>().having(
          (e) => e.code,
          'code',
          ElmError.disconnected,
        ),
      ),
    );
    expect(events, contains(('BLE', 'соединение потеряно', true)));
    expect(events.last, ('7E0→7E8 22F190', 'соединение закрыто', true));
    expect(radio.commands.last, '22F190');
  });

  test(
    'one broken 2102 drains through the prompt before the next read',
    () async {
      await client.connect();
      final writing = Completer<void>();
      radio.intercept = (cmd) {
        expect(cmd, '2102');
        radio.receive([0x37, 0x42, 0xff]);
        radio.receive('7BB03610245\r'.codeUnits);
        writing.complete();
      };
      final pending = client.readLeaf(LeafQuery.cells, retry: true);
      await writing.future;
      expect(radio.closed, isFalse);
      await expectLater(
        client.readLeaf(LeafQuery.pack),
        throwsA(
          isA<ElmException>().having((e) => e.code, 'code', ElmError.busy),
        ),
      );
      radio.receive([62]);
      expect(await pending, isNull);
      expect(events.last, (
        '79B→7BB 2102',
        'Повреждён ответ, замер пропущен',
        true,
      ));
      radio.intercept = null;
      radio.responses['2102'] = '7BB03610246';
      expect(await client.readLeaf(LeafQuery.cells), [0x61, 0x02, 0x46]);
      expect(radio.commands.where((c) => c == '2102'), hasLength(2));
      expect(radio.closed, isFalse);
    },
  );

  test('draining a bad frame still enforces the transport limit', () async {
    await client.connect();
    radio.intercept = (_) =>
        radio.receive([0xff, ...List.filled(4096, 48), 62]);
    await expectLater(
      client.readLeaf(LeafQuery.cells),
      throwsA(
        isA<ElmException>().having(
          (e) => e.code,
          'code',
          ElmError.invalidResponse,
        ),
      ),
    );
    expect(events, contains(('ELM327', 'Ответ длиннее 4096 байт', true)));
    expect(radio.closed, isTrue);
  });

  test('corruption without a prompt never releases the next request', () async {
    await client.connect();
    radio.intercept = (_) => radio.receive([0xfe]);
    await expectLater(
      client.readLeaf(LeafQuery.cells),
      throwsA(
        isA<ElmException>().having((e) => e.code, 'code', ElmError.timedOut),
      ),
    );
    expect(radio.closed, isTrue);
  });

  test('missing ELM prompt is a transport timeout, not NO DATA', () async {
    await client.connect();
    radio.intercept = (_) => radio.receive('NO DATA\r'.codeUnits);
    await expectLater(
      client.readCustom(request),
      throwsA(
        isA<ElmException>().having((e) => e.code, 'code', ElmError.timedOut),
      ),
    );
    expect(radio.closed, isTrue);
    expect(
      events,
      contains(('ELM327', 'Нет приглашения > после 22F190', true)),
    );
    expect(events.last, ('7E0→7E8 22F190', 'истекло время ожидания', true));
  });
}
