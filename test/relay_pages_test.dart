import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/elm327.dart';
import 'package:leaf_link/ze1.dart';

void main() {
  test('2165 reads the last big-endian word including zero and saturation', () {
    final page = ByteData(380)
      ..setUint16(0, 0x6165)
      ..setUint32(374, 0x00123456);
    for (final sessions in [0x2345, 0, 0xfffe, 0xffff]) {
      page.setUint16(378, sessions);
      final values = Ze1.decode(LeafQuery.totals, page.buffer.asUint8List());
      expect(values['hvRelaySessions'], sessions);
      expect(values['elapsedMin'], 0x00123456);
      expect(values.containsKey('relayState'), isFalse);
    }
  });

  test(
    '2165 does not interpret empty, truncated or foreign pages as counts',
    () {
      final valid = [0x61, 0x65, ...List.filled(376, 0), 0x12, 0x34];
      for (final bytes in <List<int>>[
        [],
        [0x61, 0x65, ...List.filled(378, 0)],
        [0x61, 0x65, ...List.filled(378, 0xff)],
        valid.sublist(0, 379),
        [...valid, 0],
        [0x61, 0x67, ...valid.skip(2)],
        [0x62, ...valid.skip(1)],
      ]) {
        expect(Ze1.decode(LeafQuery.totals, bytes), isEmpty);
      }
    },
  );

  test(
    '2103 ignores unrelated flag bits and requires both relay signals to agree',
    () {
      final page = ByteData(28)
        ..setUint16(0, 0x6103)
        ..setUint16(12, 4124)
        ..setUint16(14, 4102);
      for (final otherBits in [0, 1, 4, 5]) {
        for (final (relayBits, state) in [
          (0, 0),
          (10, 1),
          (2, null),
          (8, null),
        ]) {
          page.setUint8(27, otherBits | relayBits);
          final values = Ze1.decode(
            LeafQuery.contactors,
            page.buffer.asUint8List(),
          );
          expect(
            values['relayState'],
            state,
            reason: 'flags ${page.getUint8(27)}',
          );
          expect(values.containsKey('hvRelaySessions'), isFalse);
        }
      }
    },
  );
}
