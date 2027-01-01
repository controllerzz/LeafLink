import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/elm327.dart';
import 'package:leaf_link/session.dart';

class _Elm implements ElmPort {
  final sent = <String>[];
  final reply = <String, String>{
    'ATI': 'ELM327 v1.5',
    'ATRV': '12.8V',
    '22112A': '79A 04 62 11 2A 03',
    '221102': '79A 04 62 11 02 00',
    '1902FF': '760 07 59 02 AF 40 02 11 08',
    '14FFFFFF': '760 01 54 00 00 00 00 00 00',
  };
  late void Function(List<int>) receive;
  void Function(String)? onWrite;
  @override
  Future<void> open(
    void Function(List<int>) data,
    void Function() disconnected,
  ) async {
    receive = data;
  }

  String handle(String cmd) {
    sent.add(cmd);
    onWrite?.call(cmd);
    return reply[cmd] ?? (cmd.startsWith('AT') ? 'OK' : 'NO DATA');
  }

  @override
  Future<void> write(List<int> data) async {
    final cmd = String.fromCharCodes(data).trim();
    final body = handle(cmd);
    receive('$cmd\r$body\r>'.codeUnits);
  }

  @override
  void close() {}
}

String _longList(String rx, int count) {
  final pdu = [
    0x59,
    2,
    0xff,
    for (int i = 0; i < count; i++) ...[0x40, i % 256, 0, 8],
  ];
  String line(List<int> data) =>
      '$rx ${data.map((v) => v.toRadixString(16).padLeft(2, '0')).join(' ')}';
  return [
    line([0x10 | (pdu.length >> 8), pdu.length & 255, ...pdu.take(6)]),
    for (int i = 6, n = 1; i < pdu.length; i += 7, n++)
      line([0x20 | (n & 15), ...pdu.skip(i).take(7)]),
  ].join('\r');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Elm radio;
  late ElmClient client;
  bool active = true;
  const gateway = '18DAD0F1', gatewayRx = '18DAF1D0';
  final faults = EcuCommand.read('740', '760', '19 02 ff');
  final reset = EcuCommand.clearDtc('740', '760');
  Future<({List<int>? bytes, String status})> send(EcuCommand command) =>
      client.exchangeEcu(command, stillActive: () => active);

  setUp(() async {
    active = true;
    radio = _Elm();
    client = ElmClient(host: '', port: 0, radio: radio);
    addTearDown(client.disconnect);
    await client.connect();
  });
  test(
    'Catalogue uses only vetted pairs, no free-form write or functional target',
    () {
      expect(EcuCommand.routes, hasLength(44));
      for (final r in EcuCommand.routes.entries) {
        expect(EcuCommand.clearDtc(r.key, r.value).request, '14FFFFFF');
        expect(EcuCommand.read(r.key, r.value, '1902ff').request, '1902FF');
      }
      for (final (tx, rx) in [
        ('7DF', '7E8'),
        ('740', '765'),
        ('740\rATZ', '760'),
        ('18DB33F1', gatewayRx),
        (gateway, '18DAF1D4'),
      ]) {
        expect(() => EcuCommand.clearDtc(tx, rx), throwsFormatException);
        expect(() => EcuCommand.read(tx, rx, '1902FF'), throwsFormatException);
      }
      for (final body in [
        '14FFFFFF',
        '14000000',
        '22F190\nATZ',
        '3101AA',
        '1003',
        '',
      ]) {
        expect(
          () => EcuCommand.read('740', '760', body),
          throwsFormatException,
        );
        expect(
          () => UdsRequest.parse('740', '760', body),
          throwsFormatException,
        );
      }
    },
  );

  test('Gateway responses support 29-bit headers and extended lists, then full 11-bit setup', () async {
    radio.reply['1902FF'] = _longList('18 DA F1 D0', 1000);
    final list = await send(EcuCommand.read(gateway, gatewayRx, '1902FF'));
    expect(list.bytes, hasLength(4003));
    expect(
      radio.sent,
      containsAllInOrder([
        'ATSP7',
        'ATSH$gateway',
        'ATCRA$gatewayRx',
        'ATFCSH$gateway',
        '1902FF',
      ]),
    );
    radio.reply['14FFFFFF'] = '18DAF1D0 01 54';
    expect((await send(EcuCommand.clearDtc(gateway, gatewayRx))).bytes, [0x54]);
    expect(
      radio.sent,
      containsAllInOrder([
        'ATSP6',
        'ATSH797',
        '22112A',
        '221102',
        'ATSP7',
        'ATSH$gateway',
        '14FFFFFF',
      ]),
    );
    await client.readLeaf(LeafQuery.pack);
    expect(
      radio.sent,
      containsAllInOrder([
        '14FFFFFF',
        'ATSP6',
        'ATSH79B',
        'ATCRA7BB',
        'ATFCSH79B',
        '2101',
      ]),
    );
  });
  test('Old ELM uses priority plus short header. Unsupported setup never sends a PDU', () async {
    final cmd = EcuCommand.read(gateway, gatewayRx, '22F187');
    radio.reply['ATSH$gateway'] = '?';
    radio.reply['22F187'] = '18DAF1D0 04 62 F1 87 AB';
    expect((await send(cmd)).bytes?.last, 0xab);
    expect(
      radio.sent,
      containsAllInOrder(['ATCP18', 'ATSHDAD0F1', 'ATCRA$gatewayRx']),
    );
    await send(faults);
    radio.reply['ATSP7'] = '?';
    radio.sent.clear();
    expect((await send(cmd)).bytes, isNull);
    expect(radio.sent, isNot(contains('22F187')));
    expect(client.leafBlocked, isFalse);
    await send(faults);
    expect(
      radio.sent,
      containsAllInOrder(['ATSP7', 'ATSP6', 'ATSH740', '1902FF']),
    );
  });
  test(
    'NRC must match service and ECU. Pending with final reply is accepted',
    () async {
      radio.reply['1902FF'] = '760037F1911';
      expect(
        (await send(faults)).status,
        startsWith('отрицательный ответ 7F 19 11'),
      );
      for (final invalid in [
        '760037F2211',
        '761037F1911',
        '760065902AF400200',
        '760037F1911\r760035902FF',
        '760037F2278\r760035902FF',
        '761037F1978\r760035902FF',
        '760047F197800\r760035902FF',
        '760037F1978F\r760035902FF',
        '760037F1978ZZ\r760035902FF',
        '760037F1978\r>761035902FF',
        '760037F1978\r>760035901FF',
        '760100B5902AF400200\r760037F1978\r76021010AA61A080000',
      ]) {
        radio.reply['1902FF'] = invalid;
        final r = await send(faults);
        expect(r.bytes, isNull);
        expect(r.status, isNot(contains('7F 19 11')));
      }
      radio.reply['1902FF'] = '760037F1978\r760035902FF';
      expect((await send(faults)).bytes, [0x59, 2, 255]);
      radio.reply['1902FF'] = '760075902AF7F197808';
      expect((await send(faults)).bytes, [0x59, 2, 175, 127, 25, 120, 8]);
    },
  );
  test('Extended headers and long DTC lists survive multiple pending frames', () async {
    radio.reply['1902FF'] =
        '18 DA F1 D0 03 7F 19 78 FF FF FF FF\r>18DAF1D0037F1978\r${_longList(gatewayRx, 100)}';
    final result = await send(EcuCommand.read(gateway, gatewayRx, '1902FF'));
    expect(result.bytes, hasLength(403));
    expect(radio.sent.where((s) => !s.startsWith('AT')), ['1902FF']);
  });
  test(
    'A cancelled DTC read drains its late list without authorizing a clear',
    () async {
      final sent = Completer<void>();
      radio.onWrite = (cmd) {
        if (cmd == '1902FF') sent.complete();
      };
      radio.reply['1902FF'] = '760037F1978';
      final read = send(faults);
      await sent.future;
      active = false;
      radio.receive('760075902AF40021108\r>'.codeUnits);
      expect((await read).status, 'Запрос отменён');
      active = true;
      expect((await send(reset)).bytes, isNull);
      expect(radio.sent.where((s) => !s.startsWith('AT')), ['1902FF']);
    },
  );
  test('No stale authorization after missing, malformed, empty or test-incomplete status list', () async {
    final valid = radio.reply['1902FF']!;
    for (final bad in [
      'NO DATA',
      '760035902AF',
      '760075902FF40020050',
      '7600759020140020008',
      '760075902AF00000001',
      '760075902AF400200',
    ]) {
      radio.reply['1902FF'] = valid;
      await send(faults);
      radio.reply['1902FF'] = bad;
      await send(faults);
      expect((await send(reset)).bytes, isNull);
    }
    expect(radio.sent, isNot(contains('14FFFFFF')));
  });
  test('Physical clear consumes the current per-ECU list. No repetition on missing or ambiguous receipt', () async {
    await send(faults);
    expect((await send(EcuCommand.clearDtc('797', '79A'))).bytes, isNull);
    expect((await send(reset)).bytes, [0x54]);
    expect((await send(reset)).bytes, isNull);
    expect(radio.sent.where((s) => !s.startsWith('AT')), [
      '1902FF',
      '22112A',
      '221102',
      '14FFFFFF',
    ]);
    for (final bad in [
      'NO DATA',
      '760037F1478',
      '760037F1422',
      '79A0154',
      '760025400',
      '7600154\r7600154',
    ]) {
      await send(faults);
      radio.reply['14FFFFFF'] = bad;
      radio.sent.clear();
      expect((await send(reset)).bytes, isNull);
      expect((await send(reset)).bytes, isNull);
      expect(radio.sent.where((s) => s == '14FFFFFF'), hasLength(1));
    }
  });
  test('Moving, non-P, stale, unconfirmed or malformed speed and gear block any outbound clear', () async {
    for (final (cmd, response) in [
      ('22112A', '79A0462112A02'),
      ('22112A', '79A0562112A0300'),
      ('22112A', 'NO DATA'),
      ('221102', '79A0462110201'),
      ('221102', '7600462110200'),
      ('221102', '79A056211020000'),
      ('221102', 'NO DATA'),
    ]) {
      final original = radio.reply[cmd]!;
      radio.reply[cmd] = response;
      await send(faults);
      expect((await send(reset)).status, startsWith('Сброс отменён'));
      radio.reply[cmd] = original;
      expect((await send(reset)).bytes, isNull);
    }
    expect(radio.sent, isNot(contains('14FFFFFF')));
  });
  test('Cancellation during final ELM setup prevents the write', () async {
    await send(faults);
    radio.onWrite = (cmd) {
      if (cmd == 'ATFCSH740') active = false;
    };
    expect((await send(reset)).bytes, isNull);
    expect(radio.sent, containsAllInOrder(['22112A', '221102', 'ATFCSH740']));
    expect(radio.sent, isNot(contains('14FFFFFF')));
  });
  test('The initial inventory yields to a scanner chain. No requests survive a reconnect', () async {
    const channel = MethodChannel('leaflink/ble');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final session = LeafSession()..setUdsConsoleOpen(true);
    addTearDown(() {
      session.dispose();
      messenger.setMockMethodCallHandler(channel, null);
    });
    final gate = Completer<void>(), reached = Completer<void>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'connect':
          return 'Viecar';
        case 'close':
          return null;
        case 'write':
          final cmd = String.fromCharCodes(call.arguments as Uint8List).trim();
          if (cmd == '2101' && !reached.isCompleted) {
            reached.complete();
            await gate.future;
          }
          final answer = radio.handle(cmd);
          final body = Uint8List.fromList('$answer\r>'.codeUnits);
          await messenger.handlePlatformMessage(
            channel.name,
            channel.codec.encodeMethodCall(MethodCall('bytes', body)),
            null,
          );
          return null;
        default:
          fail('Unexpected operation');
      }
    });
    Future<void> connect() => session.connect(
      '',
      0,
      mode: RunKind.scan,
      via: (id: 'fake', name: 'fake', rssi: -60),
      continuous: true,
    );
    expect(session.canDiagnose, isFalse);
    await connect();
    await reached.future.timeout(const Duration(seconds: 2));
    final identity = session.diagnosticLink;
    expect(identity, isNotNull);
    expect(session.canDiagnose, isTrue);
    expect(session.monitoringReady, isFalse);
    final first = session.ecuRead('740', '760', '1902FF');
    expect(session.canDiagnose, isFalse);
    expect((await session.ecuRead('740', '760', '221102')).bytes, isNull);
    gate.complete();
    expect((await first).bytes, isNotNull);
    expect((await session.ecuRead('740', '760', '1902FF')).bytes, isNotNull);
    expect((await session.ecuClear('740', '760')).bytes, [0x54]);
    expect((await session.ecuRead('740', '760', '1902FF')).bytes, isNotNull);
    expect(
      radio.sent.where((s) => !s.startsWith('AT')).toList().reversed.take(6),
      ['1902FF', '14FFFFFF', '221102', '22112A', '1902FF', '1902FF'],
    );
    final cancelled = session.ecuClear('740', '760');
    await session.stop();
    expect((await cancelled).bytes, isNull);
    expect(session.diagnosticLink, isNull);
    await connect();
    expect(session.diagnosticLink, isNot(same(identity)));
    expect((await session.ecuClear('740', '760')).bytes, isNull);
    expect(radio.sent.where((s) => s == '14FFFFFF'), hasLength(1));
    await session.stop();
  });
}
