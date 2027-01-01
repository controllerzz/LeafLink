import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/electrical.dart';
import 'package:leaf_link/elm327.dart';
import 'package:leaf_link/ze1.dart';

// In-memory reply stream with the ELM prompt in a separate fragment.
class _Replay implements ElmPort {
  final commands = <String>[];
  String response = 'NO DATA';
  late void Function(List<int>) notify;

  @override
  Future<void> open(
    void Function(List<int>) data,
    void Function() disconnected,
  ) async {
    notify = data;
  }

  @override
  Future<void> write(List<int> data) async {
    final command = String.fromCharCodes(data).trim();
    commands.add(command);
    final answer = switch (command) {
      'ATI' => 'ELM327 v1.5',
      'ATRV' => '12.8 V',
      '22114E' => response,
      _ when command.startsWith('AT') => 'OK',
      _ => throw StateError('Unexpected command $command'),
    };
    notify(answer.codeUnits);
    notify([13, 62]);
  }

  @override
  void close() {}
}

void main() {
  const mode = LeafQuery.chargeMode;

  test(
    'VCM 114E is separate from electrical polling and keeps the mode code',
    () {
      // OBDb Nissan-Leaf LEAF_CHARGE_MODE and canair ZE1 vcm.yaml.
      // 0 and 2 also occur in canair's READY and AC charging captures.
      expect(mode.request, '22114E');
      expect(mode.exactLength, 4);
      expect(LeafQuery.electrical, isNot(contains(mode)));
      for (final (raw, label) in [
        (0, 'no charging'),
        (1, 'AC L1'),
        (2, 'AC L2'),
        (3, 'DC'),
      ]) {
        final reply = [0x62, 0x11, 0x4e, raw];
        expect(Electrical.decode(mode.request, reply), {
          'chargeMode': raw,
        }, reason: label);
        expect(Ze1.decode(mode, reply), {'chargeMode': raw}, reason: label);
      }
    },
  );

  test('reject extra bytes, unsupported codes and different DIDs without a default', () {
    for (final reply in [
      [0x62, 0x11, 0x4e],
      [0x62, 0x11, 0x4e, 0, 2],
      [0x62, 0x11, 0x46, 1],
      [0x62, 0x12, 0x34, 2],
      [0x7f, 0x22, 0x31],
      for (int c = 4; c <= 256; c++) [0x62, 0x11, 0x4e, c],
      [0x62, 0x11, 0x4e, -1],
    ]) {
      expect(
        Electrical.decode(mode.request, reply),
        isEmpty,
        reason: reply.toString(),
      );
      expect(Ze1.decode(mode, reply), isEmpty, reason: reply.toString());
    }
  });

  test(
    'ELM selects VCM and accepts exactly one mode byte after the DID',
    () async {
      final io = _Replay();
      final client = ElmClient(radio: io, host: '', port: 0);
      addTearDown(client.disconnect);
      await client.connect();
      expect(io.commands, isNot(contains('22114E')));
      io.response = '79A 04 62 11 4E 02 00 00 00';
      expect(await client.readLeaf(mode), [0x62, 0x11, 0x4e, 2]);
      expect(
        io.commands,
        containsAllInOrder(['ATSH797', 'ATCRA79A', 'ATFCSH797', '22114E']),
      );
      for (final invalid in [
        'NO DATA',
        '79A037F223100000000',
        '7BB0462114E02000000',
        '79A0462114601000000',
        '79A0362114E00000000',
        '79A0562114E00010000',
      ]) {
        io.response = invalid;
        expect(await client.readLeaf(mode), isNull, reason: invalid);
      }
      io.response = '79A0462114E00000000';
      final last = await client.readLeaf(mode);
      expect(Ze1.decode(mode, last!), {'chargeMode': 0});
      expect(client.leafBlocked, isFalse);
    },
  );
}
