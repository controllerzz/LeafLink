import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/lbc_counters.dart';

// Only the fields under test are populated. No captured vehicle pages.
ByteData _health() => ByteData(331)
  ..setUint16(0, 0x6161)
  ..setUint16(4, 8907)
  ..setUint16(148, 9313)
  ..setInt16(158, -406)
  ..setUint32(179, 96261539)
  ..setUint32(183, 24232043)
  ..setUint32(187, 21142988)
  ..setUint32(191, 11360514)
  ..setUint16(195, 48)
  ..setUint16(197, 639);

ByteData _totals(int count) => ByteData(380)
  ..setUint16(0, 0x6165)
  ..setUint32(374, 55)
  ..setUint16(378, count);

String _hex(ByteData page) => page.buffer
    .asUint8List()
    .map((b) => b.toRadixString(16).padLeft(2, '0'))
    .join();

BatteryRun _run(Map<String, String> pages, {RunKind kind = RunKind.scan}) =>
    BatteryRun(
      kind: kind,
      start: DateTime.utc(2025),
      pages: pages,
      values: {'calendar': 1.1, 'cycling': 2.2, 'hvRelaySessions': 99},
    );

void _noHealth(LbcCounters data) {
  expect(data.calendar, isNull);
  expect(data.cycling, isNull);
  expect(data.equivalentSeconds, isNull);
  expect(data.inputs, isNull);
}

void main() {
  test('reads big-endian integers even when cached values disagree', () {
    final run = _run({
      '2161': _hex(_health()),
      '2165': _hex(_totals(9558)).toUpperCase(),
    });
    for (final source in [run, BatteryRun.fromJson(run.toJson())]) {
      final values = LbcCounters.from(source);
      expect(values.calendar, 639);
      expect(values.cycling, 48);
      expect(values.relay, 9558);
      expect(values.equivalentSeconds, 96261539);
      expect(values.inputs, [24232043, 21142988, 11360514]);
      expect(() => values.inputs!.clear(), throwsUnsupportedError);
    }
  });

  test(
    'neither cached fields, manual entries nor carried relay counts qualify',
    () {
      final trip = BatteryRun(
        kind: RunKind.trip,
        start: DateTime.utc(2025),
        relaySessionsAtStart: (at: DateTime.utc(2024), count: 72),
      );
      expect(trip.relaySessions?.count, 72);
      for (final run in [
        trip,
        _run({}),
        _run({
          '2161': _hex(_health()),
          '2165': _hex(_totals(90)),
        }, kind: RunKind.manual),
        _run({'start_2161': _hex(_health()), 'start_2165': _hex(_totals(90))}),
      ]) {
        final counters = LbcCounters.from(run);
        _noHealth(counters);
        expect(counters.relay, isNull);
      }
      trip.pages['2165'] = _hex(_totals(73));
      expect(LbcCounters.from(trip).relay, 73);
    },
  );

  test('each SOH consistency check is required independently of the relay', () {
    for (final page in [
      _health()..setUint16(195, 47),
      _health()..setInt16(158, -405),
      _health()..setUint16(197, 0xffff),
      _health()..setUint16(0, 0x6162),
    ]) {
      final data = LbcCounters.from(
        _run({'2161': _hex(page), '2165': _hex(_totals(3))}),
      );
      _noHealth(data);
      expect(data.relay, 3);
    }
  });

  test(
    'malformed, incomplete, padded or blank replies never use fallback data',
    () {
      for (final invalid in [
        (String s) => s.substring(0, s.length - 1),
        (String s) => s.substring(0, s.length - 2),
        (String s) => '${s}00',
        (String s) => s.replaceRange(10, 12, '+1'),
        (String s) => s.replaceRange(6, 8, ' g'),
        (String s) => s.replaceRange(0, 4, '6101'),
        (String s) => s.substring(0, 4) + '0' * (s.length - 4),
        (String s) => s.substring(0, 4) + 'F' * (s.length - 4),
      ]) {
        final data = LbcCounters.from(
          _run({
            '2161': invalid(_hex(_health())),
            '2165': invalid(_hex(_totals(55))),
          }),
        );
        _noHealth(data);
        expect(data.relay, isNull);
      }
    },
  );

  test(
    'zero losses, zero seconds, unsigned inputs and saturated relay are valid',
    () {
      final page = _health()
        ..setUint16(4, 10000)
        ..setUint16(148, 10000)
        ..setInt16(158, 0)
        ..setUint16(195, 0)
        ..setUint16(197, 0)
        ..setUint32(179, 0)
        ..setUint32(183, 0)
        ..setUint32(187, 0x80000000)
        ..setUint32(191, 0xfffffffe);
      for (final count in [0, 0xffff]) {
        final data = LbcCounters.from(
          _run({'2161': _hex(page), '2165': _hex(_totals(count))}),
        );
        expect(data.calendar, 0);
        expect(data.cycling, 0);
        expect(data.equivalentSeconds, 0);
        expect(data.inputs, [0, 0x80000000, 0xfffffffe]);
        expect(data.relay, count);
      }
    },
  );

  test('an unavailable model input invalidates only its group', () {
    for (final offset in [179, 183, 187, 191]) {
      final page = _health()..setUint32(offset, 0xffffffff);
      final data = LbcCounters.from(_run({'2161': _hex(page)}));
      expect(data.equivalentSeconds, offset == 179 ? null : 96261539);
      expect(
        data.inputs,
        offset == 179 ? [24232043, 21142988, 11360514] : null,
      );
      expect(data.calendar, 639);
      expect(data.cycling, 48);
      expect(data.relay, isNull);
    }
  });
}
