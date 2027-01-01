import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/elm327.dart';
import 'package:leaf_link/lbc_date.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/ze1.dart';

const _format = ['ATL0', 'ATS0'];
const _setup = [..._format, 'ATSP6', 'ATST96', 'ATCAF1', 'ATCFC1', 'ATH1'];
List<String> _route(String tx, String rx) => [
  'ATSH$tx',
  'ATCRA$rx',
  'ATFCSH$tx',
  'ATFCSD30000A',
  'ATFCSM1',
];

// Put a different code at the neighbouring page's offset, so a misplaced
// read cannot pass by accidentally seeing the same value.
List<int> _pack(int raw) => List<int>.filled(53, 0)
  ..[0] = 0x61
  ..[1] = 0x01
  ..[20] = 0x8c
  ..[21] = 0xa0
  ..[24] = raw >> 8
  ..[25] = raw & 0xff
  ..[26] = 0x03
  ..[27] = 0xfe;

List<int> _isolation(int raw) => List<int>.filled(79, 0)
  ..[0] = 0x61
  ..[1] = 0x05
  ..[24] = 0x03
  ..[25] = 0xff
  ..[26] = raw >> 8
  ..[27] = raw & 0xff
  ..[78] = 0x12;

String _hex(List<int> data) =>
    data.map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase();

void main() {
  group('LeafSession scan over loopback', () {
    late Directory directory;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('leaf_link_scan_');
    });

    tearDown(() async {
      await directory.delete(recursive: true);
    });

    LeafSession newSession() {
      final session = LeafSession(log: LocalLog(directory));
      addTearDown(session.dispose);
      return session;
    }

    Future<LeafSession> scan(_Peer peer, {bool fallback = true}) async {
      final session = newSession();
      final done = Completer<void>();
      BatteryRun? live;
      void observe() {
        live ??= session.reading;
        if (!done.isCompleted &&
            (session.phase == LinkPhase.idle ||
                session.phase == LinkPhase.failed)) {
          done.complete();
        }
      }

      session.addListener(observe);
      await session.connect(
        peer.client.host,
        peer.client.port,
        mode: RunKind.scan,
      );
      // connect starts the poll asynchronously. Wait for the final store write.
      await done.future.timeout(const Duration(seconds: 10));
      session.removeListener(observe);
      expect(live?.kind, RunKind.scan);
      expect(session.reading, isNull);
      expect(session.active, isFalse);
      expect(session.storageWarning, isNull);
      expect(peer.commands.where((c) => !c.startsWith('AT')), [
        '2181',
        '2101',
        if (fallback) '2105',
        '2104',
        '2161',
        '2162',
        '2163',
        '210C',
        '2169',
        '2165',
        '2167',
        '2102',
        '220E01',
        '221205',
        '221203',
        '221103',
        '221183',
        '221247',
        '221261',
        '221146',
      ]);
      return session;
    }

    Future<void> checkIsolation(
      LeafSession session,
      String key,
      List<int> page,
    ) async {
      expect(session.phase, LinkPhase.idle);
      final run = session.batteryRecords.single;
      expect(run.pages[key], _hex(page));
      expect(run.values['isolation'], 901);
      expect(run.values['resistance'], closeTo(4981.432015885023, 1e-9));
      expect(run.isolationMohm, closeTo(4.981432015885023, 1e-12));
      final saved = (await RunStore(directory).load()).single;
      expect(saved.toJson(), run.toJson());
    }

    test('2163 retains only the original PDU across app restarts', () async {
      final peer = await _Peer.start(
        (cmd) => switch (cmd) {
          '2101' => _frames(_pack(907)).join('\r'),
          '2163' => '7BB 04 61 63 20 02 FF FF FF',
          _ => null,
        },
      );
      final session = await scan(peer, fallback: false);
      expect(session.batteryRecords.single.pages['2163'], '61632002');
      final next = newSession();
      await next.restore();
      final saved = next.batteryRecords.single;
      expect(saved.pages['2163'], '61632002');
      expect(LbcDate.commissioned(saved)?.label, '02.2020');
    });

    for (final raw in [0x0385, 0x03ff, 0x0400]) {
      test('complete 2101 with raw $raw never requests 2105', () async {
        final pack = _pack(raw);
        final peer = await _Peer.start(
          (cmd) => switch (cmd) {
            '2101' => _frames(pack).join('\r'),
            '2105' => _frames(_isolation(0x0123)).join('\r'),
            _ => null,
          },
        );
        final session = await scan(peer, fallback: false);
        final run = session.batteryRecords.single;
        expect(run.pages, {'2101': _hex(pack)});
        expect(run.values['volts'], 360);
        if (raw == 0x0385) {
          await checkIsolation(session, '2101', pack);
        } else {
          expect(run.values['isolation'], isNull);
          expect(run.values['resistance'], isNull);
          final saved = (await RunStore(directory).load()).single;
          expect(saved.toJson(), run.toJson());
        }
      });
    }

    final pack = _pack(0x0123);
    for (final (label, reply) in [
      ('missing', 'NO DATA'),
      ('truncated', _frames(pack).take(7).join('\r')),
      ('wrong length', _frames(pack.sublist(0, 52)).join('\r')),
    ]) {
      test(
        '$label 2101 falls back once to 2105 and saves resistance in kΩ',
        () async {
          final isolation = _isolation(0x0385);
          final peer = await _Peer.start(
            (cmd) => switch (cmd) {
              '2101' => reply,
              '2105' => _frames(isolation).join('\r\n'),
              _ => null,
            },
          );
          final session = await scan(peer);
          await checkIsolation(session, '2105', isolation);
          expect(session.batteryRecords.single.values['volts'], isNull);
          expect(session.adapterReport, contains('2105\tOK, 79 байт'));
        },
      );
    }

    test('invalid 2105 code is retained only in the raw reply', () async {
      final page = _isolation(0x03ff);
      final peer = await _Peer.start(
        (cmd) => cmd == '2105' ? _frames(page).join('\r') : null,
      );
      final session = await scan(peer);
      final restored = (await RunStore(directory).load()).single;
      expect(restored.pages, {'2105': _hex(page)});
      expect(restored.values, isEmpty);
      expect(restored.toJson(), session.batteryRecords.single.toJson());
    });

    for (final mode in [RunKind.trip, RunKind.ac, RunKind.dc]) {
      test('missing 2101 never requests 2105 during ${mode.name}', () async {
        final peer = await _Peer.start(
          (cmd) =>
              cmd == '2105' ? _frames(_isolation(0x0385)).join('\r') : null,
        );
        final session = newSession();
        final ready = Completer<void>();
        session.addListener(() {
          if (session.monitoringReady && !ready.isCompleted) ready.complete();
        });
        await session.connect(peer.client.host, peer.client.port, mode: mode);
        await ready.future.timeout(const Duration(seconds: 5));
        await session.stop();
        expect(peer.commands, contains('2101'));
        expect(peer.commands, isNot(contains('2105')));
        expect(peer.commands, isNot(contains('2163')));
      });
    }

    test('a later 03FF removes the previous live reading and stays absent after reload', () async {
      var packs = 0;
      final peer = await _Peer.start(
        (cmd) => cmd == '2101'
            ? _frames(_pack(++packs == 1 ? 0x0385 : 0x03ff)).join('\r')
            : null,
      );
      final session = newSession();
      final updated = Completer<void>();
      double? first;
      session.addListener(() {
        if (!session.monitoringReady) return;
        if (packs == 1) first = session.reading?.isolationMohm;
        if (packs >= 2 && !updated.isCompleted) updated.complete();
      });
      await session.connect(
        peer.client.host,
        peer.client.port,
        mode: RunKind.scan,
        continuous: true,
      );
      await updated.future.timeout(const Duration(seconds: 6));
      expect(first, closeTo(4.981432015885023, 1e-12));
      expect(session.reading!.isolationMohm, isNull);
      await session.stop();
      final saved = (await RunStore(directory).load()).single;
      expect(peer.commands.where((c) => c == '2163'), hasLength(1));
      expect(saved.pages['2101'], _hex(_pack(0x03ff)));
      expect(saved.values['isolation'], isNull);
      expect(saved.isolationMohm, isNull);
      expect(peer.commands, isNot(contains('2105')));
    });

    test('truncated 2105 does not leak partial isolation values or block other ECUs', () async {
      final frames = _frames(_isolation(0x0385))..removeLast();
      final peer = await _Peer.start(
        (cmd) => switch (cmd) {
          '2105' => frames.join('\r'),
          '220E01' => '763 06 62 0E 01 00 00 11 FF',
          _ => null,
        },
      );
      final session = await scan(peer);
      expect(session.adapterReport, contains('2105\tнеполный ответ'));
      final saved = (await RunStore(directory).load()).single;
      expect(saved.pages, {'220E01': '620E01000011'});
      expect(saved.values['odo'], 17);
      expect(saved.values['resistance'], isNull);
      expect(saved.values['isolation'], isNull);
    });

    test(
      '5SF1B archive crosses five frame counter wraps, survives restart',
      () async {
        final totals = [0x61, 0x65, ...List.filled(378, 0)]..[21] = 77;
        final data = [0x61, 0x67, ...List.filled(620, 0)]
          ..[612] = 0x23
          ..[613] = 0x28;
        expect(_frames(data).length, 89);
        expect(_frames(data).first, startsWith('7BB 12 6E 61 67'));
        final peer = await _Peer.start(
          (cmd) => switch (cmd) {
            '2165' => _frames(totals).join('\r\n'),
            '2167' => _frames(data).join('\r\n'),
            '2169' => '7BB 07 61 69 03 00 01 22 02',
            _ => null,
          },
        );
        final s = await scan(peer);
        final v = s.batteryRecords.single.values;
        expect(v['lbcKm'], 77);
        expect(v['sohY1'], 90);
        expect(v['dropCount'], 3);
        expect(v['dropKm'], 0x12202);
        final saved = (await RunStore(directory).load()).single;
        expect(saved.values, v);
        expect(saved.pages['2167']?.length, 1244);
      },
    );

    test(
      'missing frame in 2167 rejects the page and retains other groups',
      () async {
        final frames = _frames([0x61, 0x67, ...List.filled(620, 0)])
          ..removeAt(65);
        final peer = await _Peer.start(
          (cmd) => switch (cmd) {
            '2167' => frames.join('\r'),
            '2169' => '7BB 07 61 69 00 00 00 00 00',
            '220E01' => '763 06 62 0E 01 00 00 11 FF',
            _ => null,
          },
        );
        final s = await scan(peer);
        expect(
          s.batteryRecords.single.pages.keys,
          unorderedEquals(['2169', '220E01']),
        );
        expect(s.batteryRecords.single.values['odo'], 17);
        expect(s.batteryRecords.single.values['dropCount'], 0);
      },
    );

    test('a lone 210C response survives a restart as raw hex only', () async {
      final peer = await _Peer.start(
        (cmd) => cmd == '210C' ? '7BB 07 61 0C 00 AB CD 01 EF' : null,
      );
      final session = await scan(peer);
      expect(session.phase, LinkPhase.idle);
      expect(session.message, isNull);
      final run = session.batteryRecords.single;
      expect(run.kind, RunKind.scan);
      expect(run.hasRecord, isTrue);
      expect(run.hasData, isFalse);
      expect(run.pages, {'210C': '610C00ABCD01EF'});

      final restored = newSession();
      await restored.restore();
      expect(restored.phase, LinkPhase.idle);
      expect(restored.reading, isNull);
      expect(restored.batteryRecords.single.toJson(), run.toJson());
      expect(peer.connections, 1);
    });

    test(
      'mixed ECU replies preserve decoded values and complete raw pages',
      () async {
        final health = [
          0x61,
          0x61,
          0x20,
          0x00,
          0x23,
          0x28,
          ...List.filled(325, 0),
        ];
        final peer = await _Peer.start(
          (cmd) => switch (cmd) {
            '2161' => _frames(health).join('\r'),
            '220E01' => '763 06 62 0E 01 00 30 39 FF',
            '221205' => '79A 05 62 12 05 00 2A FF FF',
            '221203' => '79A 05 62 12 03 00 07 FF FF',
            _ => null,
          },
        );
        final session = await scan(peer);
        expect(session.phase, LinkPhase.idle);
        final run = session.batteryRecords.single;
        expect(run.complete, isTrue);
        expect(run.values['soh'], 90);
        expect(run.values['hx'], 81.92);
        expect(run.values['odo'], 12345);
        expect(run.values['vcmAc'], 42);
        expect(run.values['vcmDc'], 7);
        expect(run.values, isNot(contains('batteryKm')));
        expect(run.pages, {
          '2161': '616120002328'.padRight(662, '0'),
          '220E01': '620E01003039',
          '221205': '621205002A',
          '221203': '6212030007',
        });
        final saved = await RunStore(directory).load();
        expect(saved.single.toJson(), run.toJson());
      },
    );

    test('negative replies and NO DATA leave no battery run', () async {
      final peer = await _Peer.start(
        (cmd) => cmd == '210C' ? '7BB 03 7F 21 31 FF FF FF FF' : null,
      );
      final session = await scan(peer);
      expect(session.phase, LinkPhase.failed);
      expect(session.message, isNotEmpty);
      expect(session.batteryRecords, isEmpty);
      expect(await RunStore(directory).load(), isEmpty);
    });

    test('an unsupported setup command stops the scan, preserving a report after restart', () async {
      final peer = await _Peer.start((cmd) => cmd == 'ATFCSH79B' ? '?' : null);
      final session = newSession();
      final failed = Completer<void>();
      session.addListener(() {
        if (session.phase == LinkPhase.failed && !failed.isCompleted) {
          failed.complete();
        }
      });
      await session.connect(
        peer.client.host,
        peer.client.port,
        mode: RunKind.scan,
      );
      await failed.future.timeout(const Duration(seconds: 5));
      expect(peer.commands.last, 'ATFCSH79B');
      expect(peer.commands.where((c) => !c.startsWith('AT')), ['2181']);
      expect(session.batteryRecords, isEmpty);
      expect(session.adapterReport, contains('ATFCSH79B'));
      expect(session.adapterReport, isNot(contains('2101')));
      final restored = newSession();
      await restored.restore();
      expect(restored.adapterReport, session.adapterReport);
      expect(restored.batteryRecords, isEmpty);
    });
  });

  test(
    '2105 requires 79 ISO-TP bytes from the battery and ignores padding',
    () async {
      final page = _isolation(0x0385);
      final frames = _frames(page);
      expect(frames, hasLength(12));
      expect(frames.first, startsWith('7BB 10 4F 61 05'));
      expect(frames.last, '7BB 2B 00 00 12 AA AA AA AA');
      final valid = frames.join('\r');
      final bad = [
        valid.replaceFirst('61 05', '61 01'),
        valid.replaceFirst('7BB 23', '79A 23'),
        valid.replaceFirst('7BB 25', '7BB 26'),
        valid.replaceFirst(frames.last, '7BB 2B 00 00'),
        _frames(page.sublist(0, 78)).join('\r'),
        _frames([...page, 0]).join('\r'),
        '7BB 03 7F 21 31',
      ];
      var index = 0;
      final peer = await _Peer.start((cmd) {
        if (cmd != '2105') return null;
        return index < bad.length ? bad[index++] : valid;
      });
      await peer.client.connect();
      for (final invalid in bad) {
        expect(
          await peer.client.readLeaf(LeafQuery.isolation),
          isNull,
          reason: invalid,
        );
      }
      expect(await peer.client.readLeaf(LeafQuery.isolation), page);
      expect(peer.connections, 1);
      expect(peer.commands, [
        'ATI',
        'ATRV',
        ..._setup,
        ..._route('79B', '7BB'),
        ...List.filled(bad.length + 1, '2105'),
      ]);
    },
  );

  test(
    'only read queries, full setup when switching an ECU, no SF padding',
    () async {
      const responses = {
        '2101': '7BB 03 61 01 10 FF FF FF FF',
        '2102': '7bb 03 61 02 11 ff ff ff ff',
        '2104': '7BB03610412',
        '2162': '7BB 03 61 62 13',
        '220E01': '763 06 62 0E 01 01 23 45 00',
        '221205': '79A 05 62 12 05 00 FF AA AA',
        '221203': '79A 05 62 12 03 00 07',
      };
      final peer = await _Peer.start((command) => responses[command]);
      final client = peer.client;
      await client.connect();
      expect(peer.commands, ['ATI', 'ATRV']);
      expect(await client.readLeaf(LeafQuery.pack), [0x61, 1, 0x10]);
      expect(await client.readLeaf(LeafQuery.cells), [0x61, 2, 0x11]);
      expect(await client.readLeaf(LeafQuery.temperatures), [0x61, 4, 0x12]);
      expect(await client.readLeaf(LeafQuery.usage), [0x61, 0x62, 0x13]);
      expect(await client.readLeaf(LeafQuery.odometer), [
        0x62,
        14,
        1,
        1,
        0x23,
        0x45,
      ]);
      expect(await client.readLeaf(LeafQuery.ac), [0x62, 0x12, 5, 0, 255]);
      expect(await client.readLeaf(LeafQuery.dc), [0x62, 0x12, 3, 0, 7]);
      expect(await client.readLeaf(LeafQuery.pack), [0x61, 1, 0x10]);
      expect(peer.commands, [
        'ATI',
        'ATRV',
        ..._setup,
        ..._route('79B', '7BB'),
        '2101',
        '2102',
        '2104',
        '2162',
        ..._route('743', '763'),
        '220E01',
        ..._route('797', '79A'),
        '221205',
        '221203',
        ..._route('79B', '7BB'),
        '2101',
      ]);
    },
  );

  test(
    '331-byte health reply, split TCP, counter rollover and final padding',
    () async {
      final payload = [0x61, 0x61, ...List.generate(329, (i) => i & 0xff)];
      final frames = _frames(payload);
      expect(frames.first, startsWith('7BB 11 4B 61 61'));
      expect(frames[16], startsWith('7BB 20 '));
      expect(frames[32], startsWith('7BB 20 '));
      final peer = await _Peer.start(
        (cmd) =>
            cmd == '2161' ? ['SEARCHING...', ...frames].join('\r\n') : null,
      );
      await peer.client.connect();
      expect(await peer.client.readLeaf(LeafQuery.health), payload);
      expect(peer.commands.last, '2161');
      expect(
        peer.client.diagnostics.join('\n'),
        contains('2161\tOK, 331 байт'),
      );
    },
  );

  test('Wi-Fi keeps 10 ms pacing for 96 cells and the next temperature read in fast mode', () async {
    final cells = [
      0x61,
      2,
      for (var i = 0; i < 96; i++) ...[0x0f, 0x90 + i],
      0x96,
      0,
      0x96,
      0,
    ];
    final temperatures = [
      0x61,
      4,
      for (final t in [15, 16, 15, 15]) ...[2, 0x10, t],
      ...List.filled(17, 0),
    ];
    final frames = _frames(cells);
    var paced = false, stale = false, forceOverflow = true;
    final peer = await _Peer.start((cmd) {
      if (cmd.startsWith('ATFCSD')) paced = cmd == 'ATFCSD30000A';
      // Model a bridge whose serial queue overflows on an unpaced 2102.
      // Force one such failure even with pacing, then resume normal polls.
      if (cmd == '2102') {
        if (!paced || forceOverflow) {
          forceOverflow = false;
          stale = true;
          return [...frames.take(9), 'BUFFER FULL'].join('\r');
        }
        return frames.join('\r').replaceAll(' ', '');
      }
      if (cmd == '2104') {
        final lines = [if (stale) frames[9], ..._frames(temperatures)];
        stale = false;
        return lines.join('\r').replaceAll(' ', '');
      }
      return null;
    });
    final client = peer.client;
    await client.connect();
    expect(await client.readLeaf(LeafQuery.cells, retry: true), isNull);
    expect(client.diagnostics, contains('2102\tBUFFER FULL'));
    expect(await client.readLeaf(LeafQuery.temperatures, retry: true), isNull);
    for (final fast in [false, true, true]) {
      final page = await client.readLeaf(LeafQuery.cells, fast: fast);
      expect(page, cells);
      final values = Ze1.decode(LeafQuery.cells, page!);
      expect([
        for (var i = 0; i < 96; i++) values['cell$i'],
      ], List.generate(96, (i) => 3984 + i));
      final sensors = await client.readLeaf(LeafQuery.temperatures, fast: fast);
      expect(sensors, temperatures);
      expect(Ze1.decode(LeafQuery.temperatures, sensors!)['temp'], 15.25);
    }
    expect(peer.connections, 1);
    expect(peer.commands.where((c) => !c.startsWith('AT')), [
      for (var i = 0; i < 4; i++) ...['2102', '2104'],
    ]);
    expect(peer.commands.where((c) => c.startsWith('ATST')), [
      'ATST96',
      'ATST10',
    ]);
    expect(peer.commands, containsAllInOrder(_format));
  });

  test('Wi-Fi accepts a bridge with fixed spaces and line endings', () async {
    final peer = await _Peer.start((cmd) {
      if (_format.contains(cmd)) return '?';
      if (cmd == '2101') return _frames(_pack(907)).join('\r\n');
      return null;
    });
    await peer.client.connect();
    expect(await peer.client.readLeaf(LeafQuery.pack), _pack(907));
    expect(peer.commands, [
      'ATI',
      'ATRV',
      ..._setup,
      ..._route('79B', '7BB'),
      '2101',
    ]);
  });

  test(
    'retry is ignored on Wi-Fi even for a missing or partial page',
    () async {
      final peer = await _Peer.start(
        (cmd) => switch (cmd) {
          '210C' => 'NO DATA',
          '2162' => '7BB 10 1F 61 62 00 01 02 03',
          _ => null,
        },
      );
      await peer.client.connect();
      expect(
        await peer.client.readLeaf(LeafQuery.counter, retry: true),
        isNull,
      );
      expect(await peer.client.readLeaf(LeafQuery.usage, retry: true), isNull);
      expect(peer.commands.where((c) => !c.startsWith('AT')), ['210C', '2162']);
    },
  );

  test('refuses incomplete, switched, duplicate, malformed and negative replies, then recovers', () async {
    final payload = [0x61, 2, ...List.generate(192, (i) => i)];
    final frames = _frames(payload);
    final replies = [
      '',
      'NO DATA',
      '7BB 03 7F 21 31',
      '7BB 03 61 01 AB',
      '763 03 61 02 01',
      '7BB 04 61 02 00',
      '7BB 03 61 02 0G',
      '7BB 03 61 02 0',
      '7BB 02 61 02',
      '7BB 21 61 02 01',
      '7BB 10 07 61 02 00 00 00 00',
      '7BB 03 61 02 01\r7BB 03 61 02 01',
      frames.take(frames.length - 1).join('\r'),
      [frames.first, ...frames.skip(2)].join('\r'),
      [frames.first, frames[1], ...frames.skip(1)].join('\r'),
      frames.join('\r').replaceFirst('7BB 21', '79A 21'),
      frames.join('\r').replaceFirst('7BB 20', '7BB 2F'),
      frames.join('\r').replaceFirst(frames[1], '7BB 21 01 02'),
      '${frames.join('\r')}\rBUFFER FULL',
    ];
    var next = 0;
    final peer = await _Peer.start(
      (cmd) => cmd == '2102'
          ? next < replies.length
                ? replies[next++]
                : frames.join('\r')
          : null,
    );
    await peer.client.connect();
    for (var i = 0; i < replies.length; i++) {
      expect(
        await peer.client.readLeaf(LeafQuery.cells),
        isNull,
        reason: 'invalid reply $i',
      );
    }
    expect(await peer.client.readLeaf(LeafQuery.cells), payload);
    expect(await peer.client.readVoltage(), 12.5);
    expect(peer.connections, 1);
  });

  test(
    'a falsely short health reply is unavailable even with a matching prefix',
    () async {
      final peer = await _Peer.start(
        (cmd) => cmd == '2161' ? '7BB 06 61 61 00 00 24 68' : null,
      );
      await peer.client.connect();
      expect(await peer.client.readLeaf(LeafQuery.health), isNull);
      expect(await peer.client.readVoltage(), 12.5);
    },
  );

  test(
    'a failed configuration blocks all vehicle reads for that session',
    () async {
      for (final failed in [
        ..._setup.skip(_format.length),
        ..._route('79B', '7BB'),
      ]) {
        final peer = await _Peer.start((cmd) => cmd == failed ? '?' : null);
        await peer.client.connect();
        expect(await peer.client.readLeaf(LeafQuery.pack), isNull);
        expect(await peer.client.readLeaf(LeafQuery.dc), isNull);
        expect(peer.commands.last, failed);
        expect(peer.commands.where((c) => !c.startsWith('AT')), isEmpty);
        expect(peer.client.leafBlocked, isTrue);
        expect(
          peer.client.diagnostics.join('\n'),
          contains('$failed\tкоманда не принята'),
        );
        expect(await peer.client.readVoltage(), 12.5);
        await peer.client.disconnect();
        expect(peer.client.leafBlocked, isTrue);
        expect(peer.client.diagnostics.join('\n'), isNot(contains('2101')));
      }
    },
  );

  test(
    'failure after changing header cannot reuse earlier ECU settings',
    () async {
      final peer = await _Peer.start(
        (cmd) => switch (cmd) {
          '2101' => '7BB 03 61 01 11',
          'ATCRA763' => 'OK\rERROR',
          _ => null,
        },
      );
      await peer.client.connect();
      expect(await peer.client.readLeaf(LeafQuery.pack), [0x61, 1, 17]);
      expect(await peer.client.readLeaf(LeafQuery.odometer), isNull);
      expect(await peer.client.readLeaf(LeafQuery.pack), isNull);
      expect(peer.commands.last, 'ATCRA763');
      expect(peer.commands.where((c) => !c.startsWith('AT')), ['2101']);
    },
  );

  test('unrecognized device cannot receive a diagnostic command', () async {
    final peer = await _Peer.start((cmd) => cmd == 'ATI' ? 'UNKNOWN' : null);
    await expectLater(peer.client.connect(), throwsA(isA<ElmException>()));
    await expectLater(
      peer.client.readLeaf(LeafQuery.health),
      throwsA(isA<ElmException>()),
    );
    expect(peer.commands, ['ATI']);
    expect(peer.client.leafBlocked, isTrue);
    expect(peer.client.diagnostics, ['ATI\tадаптер не распознан']);
  });

  test(
    'diagnostics keep only bounded, sanitized results of sent commands',
    () async {
      final peer = await _Peer.start(
        (cmd) => switch (cmd) {
          '2101' => 'NO DATA',
          '2102' => '7BB 03 7F 21 31 FF FF FF FF',
          '2104' => '7BB 10 1F 61 04 00 01 02 03',
          '2161' => 'BUFFER FULL',
          '2162' => 'private unsolicited text',
          _ => null,
        },
      );
      final client = peer.client;
      await client.connect();
      for (final query in [
        LeafQuery.pack,
        LeafQuery.cells,
        LeafQuery.temperatures,
        LeafQuery.health,
        LeafQuery.usage,
      ]) {
        expect(await client.readLeaf(query), isNull);
      }
      final snapshot = client.diagnostics;
      final report = snapshot.join('\n');
      for (final part in [
        'ATI\tELM327 v1.5',
        'ATRV\t12,50 В',
        'ATSP6',
        'ATFCSM1',
        '2101\tNO DATA',
        '2102\tотрицательный ответ 7F 21 31',
        '2104\tнеполный ответ, 6 из 31 байт',
        '2161\tBUFFER FULL',
        '2162\tневерный формат CAN-кадра',
      ]) {
        expect(report, contains(part));
      }
      expect(report, isNot(contains('private')));
      expect(report, isNot(contains('220E01')));
      for (var i = 0; i < 15; i++) {
        await client.readLeaf(LeafQuery.pack);
        await client.readVoltage();
      }
      expect(client.diagnostics, snapshot);
      expect(client.leafBlocked, isFalse);
      await client.disconnect();
      expect(client.diagnostics, snapshot);
      expect(client.leafBlocked, isFalse);
    },
  );

  test('nonstandard ATI never leaks peer text or authorizes CAN', () async {
    final peer = await _Peer.start(
      (cmd) => cmd == 'ATI' ? 'ELM327 v1.5\rprivate identifier' : null,
    );
    await peer.client.connect();
    expect(peer.client.leafBlocked, isTrue);
    expect(await peer.client.readLeaf(LeafQuery.pack), isNull);
    expect(peer.commands, ['ATI', 'ATRV']);
    expect(peer.client.diagnostics.join('\n'), isNot(contains('private')));
  });

  test(
    'startup banner during ATRV prevents reuse of an active CAN route',
    () async {
      var voltageReads = 0;
      final peer = await _Peer.start((cmd) {
        if (cmd == 'ATRV' && ++voltageReads == 2) return 'ELM327 v1.5';
        if (cmd == '2101') return '7BB 03 61 01 10';
        return null;
      });
      final client = peer.client;
      await client.connect();
      expect(await client.readLeaf(LeafQuery.pack), isNotNull);
      expect(await client.readVoltage(), isNull);
      expect(client.leafBlocked, isTrue);
      expect(await client.readLeaf(LeafQuery.cells), isNull);
      expect(peer.commands.last, 'ATRV');
      expect(client.diagnostics.join('\n'), contains('перезапуск'));
    },
  );

  test(
    'idle split startup banner locks CAN until a fresh connection',
    () async {
      final peer = await _Peer.start(
        (cmd) => cmd == '2101' ? '7BB 03 61 01 10' : null,
      );
      final client = peer.client;
      await client.connect();
      expect(await client.readLeaf(LeafQuery.pack), isNotNull);
      final socket = peer.sockets.single;
      socket.add(ascii.encode('\rELM'));
      await socket.flush();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      socket.add(ascii.encode('327 v1.5\r>'));
      await socket.flush();
      for (var i = 0; i < 400 && !client.leafBlocked; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(client.leafBlocked, isTrue);
      expect(await client.readLeaf(LeafQuery.cells), isNull);
      expect(peer.commands.last, '2101');
      await client.disconnect();
      expect(client.leafBlocked, isTrue);
      await client.connect();
      expect(client.leafBlocked, isFalse);
      expect(client.diagnostics.join('\n'), isNot(contains('перезапуск')));
      expect(await client.readLeaf(LeafQuery.pack), isNotNull);
      expect(peer.commands.where((cmd) => cmd == 'ATSP6').length, 2);
    },
  );
}

List<String> _frames(List<int> payload) {
  String frame(List<int> bytes) =>
      '7BB ${bytes.map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase()).join(' ')}';
  final rows = [
    frame([
      0x10 | (payload.length >> 8),
      payload.length & 0xff,
      ...payload.take(6),
    ]),
  ];
  for (int i = 6; i < payload.length; i += 7) {
    final bytes = [
      0x20 | (rows.length & 15),
      ...payload.sublist(i, math.min(i + 7, payload.length)),
    ];
    while (bytes.length < 8) {
      bytes.add(0xaa);
    }
    rows.add(frame(bytes));
  }
  return rows;
}

class _Peer {
  _Peer(this.server, this.reply)
    : client = ElmClient(
        host: InternetAddress.loopbackIPv4.address,
        port: server.port,
        timeout: const Duration(seconds: 3),
      );
  final ServerSocket server;
  final ElmClient client;
  final String? Function(String command) reply;
  final commands = <String>[];
  final sockets = <Socket>[];
  int get connections => sockets.length;

  static Future<_Peer> start(String? Function(String command) reply) async {
    final peer = _Peer(
      await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
      reply,
    );
    peer.server.listen((socket) {
      peer.sockets.add(socket);
      unawaited(peer.serve(socket));
    });
    addTearDown(() async {
      await peer.client.disconnect();
      await peer.server.close();
      for (final socket in peer.sockets) {
        socket.destroy();
      }
    });
    return peer;
  }

  Future<void> serve(Socket socket) async {
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
      final request = StringBuffer();
      await for (final bytes in socket) {
        for (final byte in bytes) {
          if (byte != 13) {
            request.writeCharCode(byte);
            continue;
          }
          final cmd = request.toString();
          request.clear();
          commands.add(cmd);
          final body =
              reply(cmd) ??
              switch (cmd) {
                'ATI' => 'ELM327 v1.5',
                'ATRV' => '12.5V',
                _ => cmd.startsWith('AT') ? 'OK' : 'NO DATA',
              };
          final data = ascii.encode('$cmd\r\n$body\r>');
          if (data.length > 100) {
            socket.add(data.sublist(0, 53));
            await socket.flush();
            await Future<void>.delayed(const Duration(milliseconds: 2));
            socket.add(data.sublist(53));
          } else {
            socket.add(data);
          }
          await socket.flush();
        }
      }
    } on SocketException {
      // Closing this test's local client may interrupt the fake peer.
    } finally {
      socket.destroy();
    }
  }
}
