import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/ecu_catalogue.dart';
import 'package:leaf_link/ecu_map.dart';
import 'package:leaf_link/ecu_scanner.dart';
import 'package:leaf_link/elm327.dart';
import 'package:leaf_link/session.dart';

const _vcm = (tx: '797', rx: '79A');
const _abs = (tx: '740', rx: '760');
const _srs = (tx: '752', rx: '772');
const _eps = (tx: '742', rx: '762');
const _parkingBrake = (tx: '755', rx: '775');
const _lbc = (tx: '79B', rx: '7BB');
const _gateway = (tx: '18DAD0F1', rx: '18DAF1D0');
const _list = '1902FF';
const _clear = 'clear';
const _none = (bytes: <int>[0x59, 2, 0xff], status: 'OK');
const _isolation = (
  bytes: <int>[0x59, 2, 0xff, 0x0a, 0xa6, 0x1a, 9],
  status: 'OK',
);
const _brakes = (bytes: <int>[0x59, 2, 0xff, 0x41, 0, 0x11, 8], status: 'OK');
const _noData = (bytes: null, status: 'NO DATA');
const _nrc = (
  bytes: null,
  status: 'отрицательный ответ 7F 19 11, служба не поддерживается',
);
const _idNrc = (bytes: null, status: 'отрицательный ответ 7F 22 31');
const _diagId = (bytes: <int>[0x62, 0xf1, 0xa0, 0x37], status: 'OK');
const _accepted = (bytes: <int>[0x54], status: 'OK');

class _Session extends LeafSession {
  Object? link = Object();
  int cancellations = 0;
  final trace = <(EcuAddress, String)>[];
  final replies = <(EcuAddress, String), FutureOr<EcuReply>>{};
  final codes = <EcuAddress, EcuReply>{};
  final ids = <EcuAddress, EcuReply>{};
  final acks = <EcuAddress, EcuReply>{};
  final after = <EcuAddress, EcuReply>{};
  Completer<EcuReply>? pause;
  Completer<EcuReply>? pendingClear;

  @override
  Object? get diagnosticLink => link;
  @override
  bool get canDiagnose => link != null;
  void reconnect(Object? next) {
    link = next;
    notifyListeners();
  }

  @override
  Future<EcuReply> ecuRead(String tx, String rx, String hex) async {
    final r = (tx: tx, rx: rx);
    trace.add((r, hex));
    if (pause case final wait?) return wait.future;
    final custom = replies[(r, hex)];
    if (custom != null) return custom;
    return hex == _list ? codes[r] ?? _none : ids[r] ?? _noData;
  }

  @override
  Future<EcuReply> ecuClear(String tx, String rx) async {
    final r = (tx: tx, rx: rx);
    trace.add((r, _clear));
    if (pendingClear case final wait?) return wait.future;
    final ack = acks[r] ?? _accepted;
    if (ack == _accepted) codes[r] = after[r] ?? _none;
    return ack;
  }

  @override
  void cancelEcuOperation() {
    cancellations++;
  }
}

void main() {
  late EcuCatalogue catalogue;
  late EcuScanner scanner;
  late _Session s;
  setUpAll(() {
    catalogue = EcuCatalogue.unpack(
      File('assets/ecu_catalogue.json.gz').readAsBytesSync(),
    );
  });
  setUp(() {
    s = _Session();
    scanner = EcuScanner(s, catalogue);
  });
  tearDown(() {
    scanner.dispose();
    s.dispose();
  });

  test(
    '41 families, all 146 profiles and exactly the 44 vetted physical pairs',
    () {
      expect(catalogue.families, hasLength(41));
      final profiles = catalogue.families.expand((f) => f.profiles);
      expect(profiles, hasLength(146));
      expect(profiles.map((p) => p.id).toSet(), hasLength(146));
      expect(profiles.where((p) => p.reference), hasLength(28));
      expect(catalogue.routes, hasLength(44));
      expect(catalogue.owners, hasLength(44));
      expect({for (final r in catalogue.routes) r.tx: r.rx}, EcuCommand.routes);
      expect(catalogue.routes.where((r) => r.tx.length == 8), hasLength(7));
      expect(catalogue.routes.take(37).every((r) => r.tx.length == 3), isTrue);
      for (final f in catalogue.families) {
        expect(f.dictionary, isNotEmpty, reason: f.id);
        for (final p in f.profiles) {
          expect(p.routes, isNotEmpty);
          for (final r in p.routes) {
            expect(catalogue.owners[r], same(f));
            expect(
              EcuCommand.read(r.tx, r.rx, p.probe).request,
              startsWith('2'),
            );
            if (p.reference) expect(scanner.profile(r), same(p));
          }
        }
      }
      const a = (tx: '70E', rx: '70F'), b = (tx: '18DAE2F1', rx: '18DAF1E2');
      expect(scanner.profile(a).id, '594');
      expect(scanner.profile(b).id, '1314');
      scanner.useProfile(a, '1314');
      expect(scanner.profile(a).id, '594');
      expect(scanner.profile(_gateway).id, '1162');
      expect(scanner.results, isEmpty);
      expect(scanner.plan(), isNull);
    },
  );
  test('VCM 1036 maps P0AA6-1A exactly and never borrows a different FTB or controller', () {
    final parsed = EcuCodes.parse(_isolation.bytes)!;
    final fault = parsed.faults.single;
    expect(fault.base, 'P0AA6');
    expect(fault.code, 'P0AA6-1A');
    expect(fault.active, isTrue);
    expect(fault.flags, hasLength(2));
    expect(scanner.profile(_vcm).id, '1036');
    expect(
      scanner.description(_vcm, fault).toLowerCase(),
      contains('изоляция'),
    );
    final family = catalogue.owners[_vcm]!;
    expect(
      family.lookup(fault, '1036').map((d) => d.code),
      contains('P0AA6-1A'),
    );
    expect(family.lookup(const EcuFault('P0AA6', 0, 9, 255), '1036'), isEmpty);
    expect(catalogue.owners[_abs]!.lookup(fault, '1030'), isEmpty);
  });
  test('Status mask controls which DTCs qualify, incomplete checks alone do not count', () {
    final list = EcuCodes.parse([
      0x59,
      2,
      0xfe,
      0x40,
      2,
      0,
      0x50,
      0x80,
      1,
      7,
      9,
      0xc0,
      2,
      3,
      4,
      0xc0,
      2,
      3,
      4,
    ])!;
    expect(list.faults.map((d) => d.code), ['B0001-07', 'U0002-03']);
    expect(list.faults.first.status, 8);
    expect(list.faults.first.active, isFalse);
    expect(list.incomplete, 1);
    expect(EcuCodes.parse(_brakes.bytes)!.faults.single.code, 'C0100-11');
    for (final bits in [1, 2, 4, 8, 32, 128]) {
      expect(
        EcuCodes.parse([0x59, 2, 0xff, 0, 1, 0, bits])!.faults.single.status,
        bits,
      );
    }
    for (final bad in <List<int>?>[
      null,
      [],
      [0x59, 1, 255],
      [0x59, 2, 0],
      [0x59, 2, 80],
      [0x59, 2, 255, 1, 2, 3],
      [0x59, 2, 1, 0, 1, 2, 8],
      [0x59, 2, 255, 0, 0, 0, 8],
      [0x59, 2, 255, 255, 255, 255, 1],
      [0x59, 2, 255, 0, 1, 2, 1, 0, 1, 2, 8],
      [0x59, 2, 255, 256, 1, 2, 1],
    ]) {
      expect(EcuCodes.parse(bad), isNull, reason: '$bad');
    }
  });
  test('Scan distinguishes a positive list, an NRC, an identification-only reply and silence', () async {
    const absent = (tx: '707', rx: '727');
    const invalid = (tx: '742', rx: '762');
    s.codes.addAll({
      _vcm: _isolation,
      _abs: _nrc,
      _gateway: _noData,
      absent: _noData,
      invalid: (bytes: [0x59, 2, 0], status: 'OK'),
    });
    s.ids[_gateway] = (bytes: [0x61, 0x83, 1], status: 'OK');
    await scanner.scan();
    expect(scanner.done, 44);
    expect(scanner.results, hasLength(44));
    expect(scanner.faultCount, 1);
    expect(
      s.trace.where((c) => c.$2 == _list).map((c) => c.$1),
      catalogue.routes,
    );
    expect(
      s.trace.where((c) => c.$2 != _list).map((c) => c.$1),
      unorderedEquals([absent, _gateway]),
    );
    expect(scanner.results[_vcm]!.mark, EcuMark.fault);
    expect(scanner.results[_lbc]!.mark, EcuMark.healthy);
    expect(scanner.results[_abs]!.mark, EcuMark.present);
    expect(scanner.results[_gateway]!.mark, EcuMark.present);
    expect(
      scanner.identities[_gateway]!.request,
      scanner.profile(_gateway).probe,
    );
    expect(scanner.results[absent]!.mark, EcuMark.missing);
    expect(scanner.results[invalid]!.mark, EcuMark.present);
    expect(scanner.marker(catalogue.owners[_vcm]!).state, EcuMark.fault);
    expect(scanner.report(), contains('P0AA6-1A'));
    expect(scanner.plan()!.items.keys, [_vcm]);
  });
  for (final (r, primary) in [(_abs, '22F191'), (_srs, '22F187')]) {
    test(
      '${r.tx} falls back to DIAG ID and invalidates only the matching cached read',
      () async {
        s.codes[r] = _noData;
        s.replies[(r, '22F1A0')] = _diagId;
        await scanner.scan(only: r);
        expect(s.trace, [(r, _list), (r, primary), (r, '22F1A0')]);
        expect(scanner.results[r]!.mark, EcuMark.present);
        expect(scanner.results[r]!.codes, isNull);
        expect(scanner.identities[r]!.request, '22F1A0');
        expect(scanner.identities[r]!.data, _diagId.bytes);

        s.trace.clear();
        s.replies[(r, primary)] = _idNrc;
        expect((await scanner.read(r, primary)).bytes, isNull);
        expect(scanner.identities[r]!.request, '22F1A0');
        expect(scanner.identities[r]!.data, _diagId.bytes);
        s.replies[(r, '22F1A0')] = _idNrc;
        expect((await scanner.read(r, '22F1A0')).bytes, isNull);
        expect(scanner.identities.containsKey(r), isFalse);
        expect(s.trace, [(r, primary), (r, '22F1A0')]);
      },
    );
  }
  for (final r in [_eps, _parkingBrake]) {
    test(
      '${r.tx} trusts an empty 190209 only when 09 covers all available fault bits',
      () async {
        s.codes[r] = _noData;
        s.replies[(r, '190209')] = (bytes: [0x59, 2, 9], status: 'OK');
        await scanner.scan(only: r);
        expect(s.trace, [(r, _list), (r, '190209')]);
        expect(scanner.results[r]!.mark, EcuMark.healthy);
        expect(scanner.results[r]!.codes!.supported, 9);

        s.trace.clear();
        s.replies[(r, '190209')] = _none;
        await scanner.scan(only: r);
        expect(s.trace, [(r, _list), (r, '190209')]);
        expect(scanner.results[r]!.mark, EcuMark.present);
        expect(scanner.results[r]!.codes, isNull);
      },
    );
  }
  test(
    'A matching NRC ends the scan at the current query without further probes',
    () async {
      s.codes[_eps] = _nrc;
      s.codes[_parkingBrake] = _noData;
      s.replies[(_parkingBrake, '190209')] = _nrc;
      s.codes[_abs] = _noData;
      s.replies[(_abs, '22F191')] = _idNrc;
      for (final r in [_eps, _parkingBrake, _abs]) {
        await scanner.scan(only: r);
        expect(scanner.results[r]!.mark, EcuMark.present);
      }
      expect(s.trace, [
        (_eps, _list),
        (_parkingBrake, _list),
        (_parkingBrake, '190209'),
        (_abs, _list),
        (_abs, '22F191'),
      ]);
      expect(scanner.identities, isEmpty);
    },
  );
  for (final (r, request, status) in [
    (_eps, _list, 'Нет итогового ответа после 7F 19 78'),
    (_parkingBrake, _list, 'Нет итогового ответа после 7F 19 78'),
    (_abs, '22F191', 'Нет итогового ответа после 7F 22 78'),
  ]) {
    test(
      '${r.tx} stays present after a $request timeout without probes or a clear plan',
      () async {
        s.codes[r] = _brakes;
        await scanner.scan(only: r);
        expect(scanner.plan(only: r), isNotNull);

        s.trace.clear();
        s.codes[r] = _noData;
        s.replies[(r, request)] = (bytes: null, status: status);
        await scanner.scan(only: r);

        expect(s.trace, [(r, _list), if (request != _list) (r, request)]);
        final result = scanner.results[r]!;
        expect(result.mark, EcuMark.present);
        expect(result.codes, isNull);
        expect(result.message, status);
        expect(scanner.identities, isEmpty);
        expect(scanner.plan(only: r), isNull);
        expect(scanner.plan(), isNull);
      },
    );
  }
  test('Cancelling a pending request prevents each type of fallback', () async {
    for (final (r, request) in [(_eps, _list), (_abs, '22F191')]) {
      s.trace.clear();
      s.codes[r] = _noData;
      final wait = Completer<EcuReply>();
      s.replies[(r, request)] = wait.future;
      final scanning = scanner.scan(only: r);
      await Future<void>.delayed(Duration.zero);
      expect(s.trace.last, (r, request));
      scanner.cancel();
      wait.complete(_noData);
      await scanning;
      expect(s.trace, [(r, _list), if (request != _list) (r, request)]);
      expect(scanner.results, isEmpty);
      expect(scanner.identities, isEmpty);
    }
  });
  test('Read-only parameter API, profile choice scoped to a route and its identity', () async {
    final family = catalogue.owners[_gateway]!;
    final id = scanner.profile(_gateway);
    s.ids[_gateway] = (bytes: [0x61, 0x83, 1], status: 'OK');
    for (final forbidden in [
      '14 FF FF FF',
      'ATZ',
      '2E0102',
      '1902FF',
      '21 00\nATZ',
    ]) {
      expect((await scanner.read(_gateway, forbidden)).bytes, isNull);
    }
    expect(s.trace, isEmpty);
    await scanner.read(_gateway, id.probe);
    expect(scanner.identities[_gateway]!.request, id.probe);
    expect(scanner.results[_gateway]!.mark, EcuMark.present);
    final alternate = family.variants(_gateway).firstWhere((p) => p != id);
    scanner.useProfile(_gateway, alternate.id);
    expect(scanner.profile(_gateway), same(alternate));
    expect(scanner.identities, isEmpty);
    s.reconnect(Object());
    expect(scanner.profile(_gateway), same(id));
    expect(scanner.results, isEmpty);
  });
  test('Cancellation prevents later probes and a delayed response cannot replace newer data', () async {
    final wait = s.pause = Completer<EcuReply>();
    final scanning = scanner.scan();
    expect(scanner.busy, isTrue);
    expect(scanner.plan(), isNull);
    expect(s.trace, hasLength(1));
    expect(
      scanner.marker(catalogue.owners[scanner.current]!).state,
      EcuMark.scanning,
    );
    scanner.cancel();
    expect(s.cancellations, 1);
    s.pause = null;
    await scanner.scan(only: _vcm);
    wait.complete(_isolation);
    await scanning;
    expect(s.trace, hasLength(2));
    expect(scanner.results.keys, [_vcm]);
    expect(scanner.results[_vcm]!.mark, EcuMark.healthy);
  });
  test(
    'Disconnect invalidates in-flight scan, old selections and clear approvals',
    () async {
      s.codes[_vcm] = _isolation;
      await scanner.scan(only: _vcm);
      final stale = scanner.plan()!;
      final wait = s.pause = Completer<EcuReply>();
      final scanning = scanner.scan(only: _abs);
      s.reconnect(null);
      expect(scanner.available, isFalse);
      s.reconnect(Object());
      wait.complete(_isolation);
      await scanning;
      await scanner.clear(stale);
      expect(s.trace, [(_vcm, _list), (_abs, _list)]);
      expect(scanner.results, isEmpty);
      expect(scanner.busy, isFalse);
    },
  );
  Future<void> prepare() async {
    s.codes.addAll({_vcm: _isolation, _abs: _brakes, _lbc: _nrc});
    for (final r in [_vcm, _abs, _lbc, _gateway]) {
      await scanner.scan(only: r);
    }
    s.trace.clear();
  }

  test('Clear all only visits approved faulty physical ECUs and verifies each independently', () async {
    await prepare();
    final plan = scanner.plan()!;
    expect(plan.count, 2);
    expect(plan.items.keys, [_vcm, _abs]);
    expect(plan.items.clear, throwsUnsupportedError);
    expect(scanner.plan(only: _gateway), isNull);
    await scanner.clear(plan);
    expect(s.trace, [
      for (final r in [_vcm, _abs]) ...[(r, _list), (r, _clear), (r, _list)],
    ]);
    expect(scanner.beforeClear, contains('P0AA6-1A'));
    expect(scanner.beforeClear, contains('C0100-11'));
    expect(scanner.hasFaults, isFalse);
    expect(scanner.results[_lbc]!.mark, EcuMark.present);
    expect(scanner.done, 2);
    expect(scanner.plan(), isNull);
    await scanner.clear(plan);
    expect(s.trace, hasLength(6));
  });
  test('Clear one block leaves the other DTC list intact and reports persistent codes', () async {
    await prepare();
    final existing = scanner.results[_abs];
    s.after[_vcm] = _isolation;
    await scanner.clear(scanner.plan(only: _vcm)!);
    expect(s.trace, [(_vcm, _list), (_vcm, _clear), (_vcm, _list)]);
    expect(scanner.outcomes[_vcm], contains('остались'));
    expect(scanner.results[_vcm]!.mark, EcuMark.fault);
    expect(scanner.results[_abs], same(existing));
  });
  test(
    'Stale plan or changed list before clear stops the group without any write',
    () async {
      await prepare();
      final stale = scanner.plan()!;
      await scanner.scan(only: _abs);
      s.trace.clear();
      await scanner.clear(stale);
      expect(s.trace, isEmpty);
      s.codes[_vcm] = (
        bytes: [0x59, 2, 255, 0x0a, 0xa6, 0x1b, 9],
        status: 'OK',
      );
      await scanner.clear(scanner.plan()!);
      expect(s.trace, [(_vcm, _list)]);
      expect(scanner.results[_vcm]!.faults.single.code, 'P0AA6-1B');
      expect(scanner.outcomes[_vcm], contains('отменён'));
    },
  );
  test('No false success on an NRC, missing verification or unexpected acknowledgement', () async {
    for (final ack in <EcuReply>[
      (bytes: null, status: 'отрицательный ответ 7F 14 22'),
      (bytes: [0x54, 0], status: 'OK'),
      _accepted,
    ]) {
      await prepare();
      s.acks[_vcm] = ack;
      s.after[_vcm] = _noData;
      await scanner.clear(scanner.plan(only: _vcm)!);
      expect(s.trace, [(_vcm, _list), (_vcm, _clear), (_vcm, _list)]);
      expect(scanner.outcomes[_vcm], isNot(contains('Сброс подтверждён')));
      expect(scanner.results[_vcm]!.mark, isNot(EcuMark.healthy));
    }
  });
  test('Transport interlock stops the group before a second ECU', () async {
    await prepare();
    s.acks[_vcm] = (
      bytes: null,
      status: 'Сброс отменён. Не подтверждено положение P',
    );
    await scanner.clear(scanner.plan()!);
    expect(s.trace, [(_vcm, _list), (_vcm, _clear)]);
    expect(scanner.notice, contains('положение P'));
    expect(scanner.faultCount, 2);
  });
  test('Cancel pending clear invalidates its result even if the late reply is positive', () async {
    await prepare();
    final waiting = s.pendingClear = Completer<EcuReply>();
    final task = scanner.clear(scanner.plan()!);
    await Future<void>.delayed(Duration.zero);
    expect(s.trace, [(_vcm, _list), (_vcm, _clear)]);
    scanner.cancel();
    waiting.complete(_accepted);
    await task;
    expect(s.trace, hasLength(2));
    expect(scanner.results[_vcm]!.mark, EcuMark.present);
    expect(scanner.results[_abs]!.mark, EcuMark.fault);
    expect(scanner.busy, isFalse);
  });
}
