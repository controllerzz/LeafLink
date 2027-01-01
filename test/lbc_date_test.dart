import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/elm327.dart';
import 'package:leaf_link/lbc_date.dart';
import 'package:leaf_link/ze1.dart';

String _hex(ByteData data) => data.buffer
    .asUint8List()
    .map((n) => n.toRadixString(16).padLeft(2, '0'))
    .join();

ByteData _health({
  int age = 208523546,
  List<int> clock = const [11, 10, 4, 17, 27, 34],
}) {
  final page = ByteData(331)
    ..setUint16(0, 0x6161)
    ..setUint16(4, 8905)
    ..setUint16(148, 9311)
    ..setUint32(150, age)
    ..setInt16(158, -406)
    ..setUint16(195, 49)
    ..setUint16(197, 640);
  page.buffer.asUint8List().setRange(160, 166, clock);
  return page;
}

BatteryRun _run({ByteData? health, int? minutes, DateTime? start}) =>
    BatteryRun(
      kind: RunKind.scan,
      start: start ?? DateTime.utc(2026, 12, 29),
      pages: {
        if (health != null) '2161': _hex(health),
        if (minutes != null)
          '2165': _hex(
            ByteData(380)
              ..setUint16(0, 0x6165)
              ..setUint32(374, minutes),
          ),
      },
    );

void main() {
  test('2163 uses only the raw BCD pair and respects the recording month', () {
    LbcDate? read(String? raw, {RunKind kind = RunKind.scan}) =>
        LbcDate.commissioned(
          BatteryRun(
            kind: kind,
            start: DateTime.utc(2025, 9, 13),
            pages: {'2163': ?raw},
            values: {'commissioningYear': 2018, 'commissioningMonth': 2},
          ),
        );
    expect(read('61632002')?.label, '02.2020');
    expect(read('61632012')?.label, '12.2020');
    expect(read('61632509')?.label, '09.2025');
    expect(read('61632002')?.source, contains('2163'));
    expect(read('61632002', kind: RunKind.manual), isNull);
    expect(read('61632002', kind: RunKind.trip), isNull);
    expect(
      LbcDate.commissioned(_run(health: _health(), minutes: 3481575)),
      isNull,
    );
    for (final raw in [
      null,
      '6163200',
      '61632002FF',
      '61622002',
      '6163zz02',
      '61630000',
      '6163FFFF',
      '6163200A',
      '61631A02',
      '61632000',
      '61632013',
      '61631612',
      '61632510',
      '61632601',
    ]) {
      expect(read(raw), isNull, reason: raw);
    }
  });

  test('2161 replay retains the LBC clock even if the recording is later', () {
    final run = _run(health: _health());
    final estimate = LbcDate.estimate(run)!;
    expect(estimate.label, '02.2020');
    expect(estimate.source, 'Оценка по модели LBC');
    final restored = BatteryRun.fromJson(run.toJson());
    expect(restored.values['modelDays'], 208523546 / 86400);
    expect(
      restored.values['lbcClockSeconds'],
      Ze1.lbcSeconds(DateTime.utc(2026, 10, 4, 17, 27, 34)),
    );
    expect(LbcDate.estimate(restored)?.label, estimate.label);
    // The same fields can be used after normal live decoding.
    restored.pages.clear();
    expect(LbcDate.estimate(restored)?.label, estimate.label);
  });

  test('two observations 733 seconds apart give a stable month', () {
    for (final (age, clock) in [
      (253588305, [11, 10, 21, 14, 6, 23]),
      (253589038, [11, 10, 21, 14, 18, 36]),
    ]) {
      final run = _run(
        health: _health(age: age, clock: clock),
      );
      expect(LbcDate.estimate(run)?.label, '10.2018');
    }
  });

  test('2165 takes priority and uses the 2161 clock from this run', () {
    final run = _run(health: _health(), minutes: 8 * 365 * 1440);
    final estimate = LbcDate.estimate(run)!;
    expect(estimate.label, '10.2018');
    expect(estimate.source, 'Оценка по счётчику LBC');
    final restored = BatteryRun.fromJson(run.toJson());
    expect(LbcDate.estimate(restored)?.label, estimate.label);
    restored.pages.remove('2165');
    restored.values.remove('elapsedMin');
    expect(LbcDate.estimate(restored)?.label, '02.2020');
  });

  test('LBC years have 365 days, even across a leap year', () {
    final run = _run(
      health: _health(clock: [9, 3, 1, 0, 0, 0]),
      minutes: 365 * 1440,
    );
    expect(LbcDate.estimate(run)?.label, '03.2023');
    final previous = _run(
      health: _health(clock: [9, 3, 1, 0, 0, 0]),
      minutes: 365 * 1440 + 1,
    );
    expect(LbcDate.estimate(previous)?.label, '02.2023');
  });

  test('only elapsed minutes permit an estimate using the recorded date', () {
    final run = _run(minutes: 365 * 1440, start: DateTime(2024, 3, 1));
    expect(LbcDate.estimate(run)?.label, '03.2023');
    expect(LbcDate.estimate(run)?.source, 'Оценка по дате замера');
    final noClock = _run(health: _health(clock: List.filled(6, 0)));
    expect(LbcDate.estimate(noClock), isNull);
    expect(LbcDate.estimate(_run()), isNull);
    expect(
      LbcDate.estimate(
        BatteryRun(
          kind: RunKind.manual,
          start: DateTime(2025),
          values: {'elapsedMin': 500000},
        ),
      ),
      isNull,
    );
  });

  test(
    'clock bytes must be Gregorian valid, in range and not in the future',
    () {
      for (final clock in [
        [0, 1, 30, 0, 0, 0],
        [63, 1, 1, 0, 0, 0],
        [11, 0, 1, 0, 0, 0],
        [11, 13, 1, 0, 0, 0],
        [11, 10, 0, 0, 0, 0],
        [11, 2, 29, 0, 0, 0],
        [11, 4, 31, 0, 0, 0],
        [11, 10, 4, 24, 0, 0],
        [11, 10, 4, 0, 60, 0],
        [11, 10, 4, 0, 0, 60],
        [12, 2, 1, 0, 0, 0],
        List.filled(6, 0xff),
      ]) {
        expect(
          LbcDate.estimate(_run(health: _health(clock: clock))),
          isNull,
          reason: clock.toString(),
        );
      }
      final leap = _health(clock: [9, 2, 29, 10, 0, 0]);
      expect(
        Ze1.decode(LeafQuery.health, leap.buffer.asUint8List()),
        contains('lbcClockSeconds'),
      );
    },
  );

  test('impossible ages, saturated counters and damaged formats cannot produce a date', () {
    for (final n in [0, 0xffffffff, 0xfffffffe, 11 * 365 * 86400]) {
      expect(LbcDate.estimate(_run(health: _health(age: n))), isNull);
      expect(LbcDate.estimate(_run(minutes: n)), isNull);
      expect(
        LbcDate.estimate(_run(health: _health(), minutes: n))?.label,
        '02.2020',
      );
    }
    final wrongLayout = _health()..setUint16(195, 50);
    expect(LbcDate.estimate(_run(health: wrongLayout)), isNull);
    final run = BatteryRun.fromJson(
      _run(health: _health(), minutes: 100).toJson(),
    );
    run.pages['2161'] = '6100${run.pages['2161']!.substring(4)}';
    run.pages['2165'] = '6165';
    expect(LbcDate.estimate(run), isNull);
    run.pages['2161'] = 'XX${run.pages['2161']!.substring(2)}';
    expect(LbcDate.estimate(run), isNull);
  });
}
