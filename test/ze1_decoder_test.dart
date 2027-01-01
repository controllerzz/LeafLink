import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/elm327.dart' show LeafQuery;
import 'package:leaf_link/ze1.dart';

// Synthetic complete ISO-TP payloads. ByteData writes big endian by default.
ByteData _page(int size, int group) =>
    ByteData(size)..setUint16(0, 0x6100 | group);

void main() {
  test('2163 checks framing and rejects malformed BCD', () {
    const query = LeafQuery.commissioning;
    expect(query.exactLength, 4);
    expect(Ze1.decode(query, [0x61, 0x63, 0x20, 0x02]), {
      'commissioningYear': 2020,
      'commissioningMonth': 2,
    });
    for (final bytes in [
      [0x61, 0x63, 0x20],
      [0x61, 0x63, 0x20, 2, 0],
      [0x62, 0x63, 0x20, 2],
      [0x61, 0x63, 0x20, 10],
      [0x61, 0x63, 0x2a, 2],
      [0x61, 0x63, 0x99, 2],
    ]) {
      expect(Ze1.decode(query, bytes), isEmpty);
    }
  });

  test('2101 picks second current, with signed net input to the pack', () {
    final page = _page(53, 1)
      ..setInt32(2, -1024)
      ..setInt32(8, 10752)
      ..setUint16(20, 36501)
      ..setUint16(22, 13057)
      ..setUint16(24, 1023)
      ..setUint32(32, 675000)
      ..setUint32(36, 0x8018b165);
    final bytes = page.buffer.asUint8List();
    expect(Ze1.decode(LeafQuery.pack, bytes), {
      'volts': 365.01,
      'auxVolts': 13.057,
      'packAh': 0x18b165 / 10000,
      'amps': 10.752,
      'soc': 67.5,
    });
    page.setUint16(30, 9401);
    expect(Ze1.decode(LeafQuery.pack, bytes)['hx'], 94.01);
    page.setInt32(8, -2304);
    expect(Ze1.decode(LeafQuery.pack, bytes)['amps'], -2.304);
    page.setInt32(8, 0);
    expect(Ze1.decode(LeafQuery.pack, bytes)['amps'], 0);
    expect(Ze1.decode(LeafQuery.pack, bytes.sublist(0, 44)), isEmpty);
  });

  test('2101 checks auxiliary supply, capacity and LBC SOC limits', () {
    final page = _page(53, 1)
      ..setInt32(8, -1)
      ..setUint16(24, 0x03ff)
      ..setUint16(22, 6000)
      ..setUint32(32, 1000000)
      ..setUint32(36, 2000000);
    final bytes = page.buffer.asUint8List();
    expect(Ze1.decode(LeafQuery.pack, bytes), {
      'soc': 100,
      'packAh': 200,
      'ah': 200,
    });
    page.setUint16(22, 20000);
    page.setUint32(36, 2000001);
    expect(Ze1.decode(LeafQuery.pack, bytes), {'soc': 100});
    bytes.fillRange(2, 53, 255);
    expect(Ze1.decode(LeafQuery.pack, bytes), isEmpty);
  });

  test('2101 omits impossible measurements and placeholders', () {
    final page = _page(53, 1)
      ..setInt32(8, -1)
      ..setUint16(20, 65535)
      ..setUint16(24, 1024)
      ..setUint32(32, 1000001);
    expect(Ze1.decode(LeafQuery.pack, page.buffer.asUint8List()), isEmpty);
    page.setInt32(8, -601 * 1024);
    expect(Ze1.decode(LeafQuery.pack, page.buffer.asUint8List()), isEmpty);
  });

  test('2161 has independent Hx, SOH and capacity on the e+', () {
    final page = _page(331, 0x61)
      ..setUint16(2, 10711)
      ..setUint16(4, 9273)
      ..setUint32(14, 1632456);
    final bytes = page.buffer.asUint8List();
    expect(Ze1.decode(LeafQuery.health, bytes), {
      'hx': 107.11,
      'soh': 92.73,
      'ah': 163.2456,
    });
    page.setUint16(4, 10001);
    page.setUint32(14, 0xffffffff);
    expect(Ze1.decode(LeafQuery.health, bytes), {'hx': 107.11});
  });

  test('2104 uses sensors 1, 2 and 4 and accepts subzero temperatures', () {
    final page = _page(31, 4)
      ..setUint16(2, 510)
      ..setInt8(4, -12)
      ..setUint16(5, 400)
      ..setInt8(7, -1)
      ..setInt8(10, 70)
      ..setUint16(11, 280)
      ..setInt8(13, 25);
    final bytes = page.buffer.asUint8List();
    expect(Ze1.decode(LeafQuery.temperatures, bytes), {
      't1': -12,
      't2': -1,
      't4': 25,
      'therm1': 510,
      'therm2': 400,
      'therm4': 280,
      'temp': 4,
      'tempMin': -12,
      'tempMax': 25,
      'tempDelta': 37,
    });
    page.setUint16(5, 0xffff);
    page.setInt8(13, 125);
    expect(Ze1.decode(LeafQuery.temperatures, bytes), {
      't1': -12,
      'therm1': 510,
    });
    bytes.fillRange(2, 31, 255);
    expect(Ze1.decode(LeafQuery.temperatures, bytes), isEmpty);
  });

  test('2102 requires all 96 cells for a voltage spread', () {
    final page = _page(198, 2)..setUint32(194, 0xffffffff);
    for (var i = 0; i < 96; i++) {
      page.setUint16(2 + 2 * i, 3750 + i);
    }
    final bytes = page.buffer.asUint8List();
    expect(Ze1.decode(LeafQuery.cells, bytes), {
      for (var i = 0; i < 96; i++) 'cell$i': 3750 + i,
      'delta': 95,
      'cellMin': 3750,
      'cellMinNo': 1,
      'cellMax': 3845,
      'cellMaxNo': 96,
      'cellMean': 3797.5,
    });
    page.setUint16(50, 0xffff);
    final partial = Ze1.decode(LeafQuery.cells, bytes);
    expect(partial, hasLength(95));
    expect(partial.containsKey('cell24'), isFalse);
    expect(partial.containsKey('delta'), isFalse);
  });

  test('2102 distinguishes total and bus voltage, first tied cell wins', () {
    final page = _page(198, 2)
      ..setUint16(194, 36000)
      ..setUint16(196, 3000);
    final bytes = page.buffer.asUint8List();
    expect(Ze1.decode(LeafQuery.cells, bytes), {
      'cellSumVolts': 360,
      'busVolts': 30,
    });
    for (var i = 0; i < 96; i++) {
      page.setUint16(2 + 2 * i, 3750);
    }
    final cells = Ze1.decode(LeafQuery.cells, bytes);
    expect(cells['cellMinNo'], 1);
    expect(cells['cellMaxNo'], 1);
    expect(cells['delta'], 0);
    expect(cells['cellMean'], 3750);
    bytes.fillRange(2, 198, 255);
    expect(Ze1.decode(LeafQuery.cells, bytes), isEmpty);
  });

  test('210C uses a separate flag and a saturated unsigned 32-bit counter', () {
    final page = _page(7, 0x0c)
      ..setUint8(2, 1)
      ..setUint32(3, 0x123456);
    final bytes = page.buffer.asUint8List();
    expect(Ze1.decode(LeafQuery.counter, bytes), {
      'lbcCounter': 0x123456,
      'lbcFlag': 1,
    });
    page.setUint8(2, 0);
    page.setUint32(3, 0);
    expect(Ze1.decode(LeafQuery.counter, bytes), {
      'lbcCounter': 0,
      'lbcFlag': 0,
    });
    page.setUint8(2, 255);
    page.setUint32(3, 0xfffffe);
    expect(Ze1.decode(LeafQuery.counter, bytes), {'lbcCounter': 0xfffffe});
    page.setUint8(2, 1);
    for (final invalid in [0xffffff, 0x01000000, 0xffffffff]) {
      page.setUint32(3, invalid);
      expect(Ze1.decode(LeafQuery.counter, bytes), isEmpty);
    }
    expect(Ze1.decode(LeafQuery.counter, bytes.sublist(0, 6)), isEmpty);
  });

  test('2162 separates AC, DC, start temperature, peak and SOC bins', () {
    final page = _page(120, 0x62);
    for (var offset = 2; offset < 120; offset += 2) {
      page.setUint16(offset, 500 + offset);
    }
    final bytes = page.buffer.asUint8List();
    expect(Ze1.decode(LeafQuery.usage, bytes), {
      'ac': 502,
      'dc': 504,
      'dcSubset': 506,
      for (var i = 0; i < 8; i++) 'driveStart$i': 508 + 2 * i,
      for (var i = 0; i < 8; i++) 'chargeStart$i': 524 + 2 * i,
      for (var i = 0; i < 8; i++) 'drivePeak$i': 540 + 2 * i,
      for (var i = 0; i < 8; i++) 'signalSoc$i': 604 + 2 * i,
      for (var i = 0; i < 8; i++) 'chargePeak$i': 556 + 2 * i,
      for (var i = 0; i < 8; i++) 'driveSoc$i': 572 + 2 * i,
      for (var i = 0; i < 8; i++) 'chargeSoc$i': 588 + 2 * i,
    });
    bytes.fillRange(2, 120, 255);
    page.setUint16(4, 0);
    page.setUint16(102, 3);
    expect(Ze1.decode(LeafQuery.usage, bytes), {'dc': 0, 'chargeSoc7': 3});
  });

  test('cluster odometer and VCM fallback counters have separate keys', () {
    expect(Ze1.decode(LeafQuery.odometer, [0x62, 14, 1, 1, 0x23, 0x45]), {
      'odo': 74565,
    });
    expect(
      Ze1.decode(LeafQuery.odometer, [0x62, 14, 1, 255, 255, 255]),
      isEmpty,
    );
    expect(Ze1.decode(LeafQuery.ac, [0x62, 0x12, 5, 1, 2]), {'vcmAc': 258});
    expect(Ze1.decode(LeafQuery.dc, [0x62, 0x12, 3, 0, 17]), {'vcmDc': 17});
    expect(Ze1.decode(LeafQuery.ac, [0x62, 0x12, 3, 0, 17]), isEmpty);
    expect(Ze1.decode(LeafQuery.dc, [0x62, 0x12, 3, 255, 255]), isEmpty);
  });

  test('reject malformed replies before extracting even partial values', () {
    for (final query in LeafQuery.values) {
      expect(Ze1.decode(query, []), isEmpty);
      expect(Ze1.decode(query, [0x7f, 0x21, 0x31]), isEmpty);
    }
    final usage = _page(120, 0x62).buffer.asUint8List();
    for (final invalid in [
      usage.sublist(0, 119),
      [...usage, 0],
      [...usage]..[0] = 0x62,
      [...usage]..[1] = 0x61,
      [...usage]..[10] = -1,
      [...usage]..[60] = 256,
    ]) {
      expect(Ze1.decode(LeafQuery.usage, invalid), isEmpty);
    }
  });
}
