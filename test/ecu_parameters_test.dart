import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/ecu_catalogue.dart';
import 'package:leaf_link/ecu_parameters.dart';
import 'package:leaf_link/ecu_parameter_data.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Every ECU profile has offline definitions, no trace samples or source paths', () async {
    final files = Directory('assets/ecu_params')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json.gz'));
    expect(files.length, 41);
    final catalog = EcuCatalogue.unpack(
      File('assets/ecu_catalogue.json.gz').readAsBytesSync(),
    );
    final probes = {
      for (final family in catalog.families)
        for (final profile in family.profiles) profile.id: profile.probes,
    };
    final ids = <String>{};
    int bindings = 0;
    for (final file in files) {
      final text = utf8.decode(gzip.decode(await file.readAsBytes()));
      expect(text.contains('"meas"'), isFalse);
      expect(text.contains('"measures"'), isFalse);
      expect(text.contains('"source"'), isFalse);
      expect(text.contains('://'), isFalse);
      final book = jsonDecode(text);
      final profiles = (book['profiles'] as List).cast<String>();
      final params = book['rows'] as List;
      for (final p in params) {
        bindings += p['copies'] as int? ?? 1;
      }
      for (final id in profiles) {
        ids.add(id);
        for (final cmd in probes[id]!.skip(1)) {
          expect(
            params.any(
              (p) =>
                  p['profiles'].contains(id) &&
                  p['category'].startsWith('Идентификация') &&
                  p['op'] != null &&
                  p['request']?.replaceAll(' ', '') == cmd,
            ),
            isTrue,
            reason: '$id $cmd',
          );
        }
        expect(
          params.any(
            (p) =>
                p['profiles'].contains(id) &&
                p['category'].startsWith('Идентификация'),
          ),
          isTrue,
        );
      }
    }
    expect(ids.length, 146);
    expect(bindings, 39007);
    await expectLater(loadEcuParameters('HCM', '925'), throwsFormatException);
    await expectLater(
      loadEcuParameters('../HCM', '1036'),
      throwsFormatException,
    );
  });

  test(
    'Positive service, echoed DID, big endian voltage and exact relay bits',
    () async {
      final rows = await loadEcuParameters('HCM', '1036');
      final voltage = rows.singleWhere((p) => p.key == 'PR2581');
      expect(voltage.matches('0x1247'), isTrue);
      expect(voltage.matches('high voltage'), isTrue);
      expect(voltage.matches('22 12 47'), isTrue);
      expect(voltage.decode([0x62, 0x12, 0x47, 3, 11]), '389,5 V');
      expect(voltage.decode([0x62, 0x12, 0x47, 0, 20]), '10 V');
      expect(voltage.decode([0x62, 0x12, 0x47, 0, 0]), '0 V');
      expect(voltage.references.single['condition'], 'Питание включено');
      for (final bad in [
        [0x62, 0x12, 0x47, 3],
        [0x62, 0x12, 0x48, 3, 11],
        [0x61, 0x12, 0x47, 3, 11],
        [0x62, 0x12, 0x47, 3, 256],
        [0x7f, 0x22, 0x12],
      ]) {
        expect(voltage.decode(bad), isNull);
      }
      final contacts = {
        for (final p in rows)
          if (p.command == '221308')
            p.key: p.decode([0x62, 0x13, 8, 0x25, 0xff]),
      };
      expect(contacts, {
        'ET01562': 'Вкл',
        'ET01563': 'OK',
        'ET01564': 'Вкл',
        'ET01565': 'OK',
        'ET01566': 'Выкл',
        'ET01567': 'НЕПР.',
      });
      final unclear = rows.firstWhere((p) => p.command == '221146');
      expect(unclear.readable, isTrue);
      expect(unclear.decode([0x62, 0x11, 0x46, 0, 15]), isNull);
    },
  );

  test(
    'Signed 32-bit LBC current, field size limits and ASCII part number',
    () async {
      final rows = await loadEcuParameters('Lithium_Battery_Control', '925');
      final current = rows.singleWhere((p) => p.key == 'PR4136');
      final resistance = rows.singleWhere((p) => p.key == 'PR4279');
      expect(resistance.unverifiedUnit, 'мВ');
      expect(resistance.hasDecoder, isFalse);
      expect(resistance.unit, isEmpty);
      final bytes = ByteData(53)
        ..setUint16(0, 0x6101)
        ..setInt32(8, -12345);
      expect(current.decode(bytes.buffer.asUint8List()), '-12,345 A');
      expect(current.decode(bytes.buffer.asUint8List().sublist(0, 11)), isNull);
      final id = rows.singleWhere((p) => p.key == 'ID00175');
      expect(id.priority, 0);
      expect(id.decode([0x61, 0x83, ...ascii.encode('ABCDE')]), '293A0-ABCDE');
      expect(id.decode([0x61, 0x83, ...List.filled(5, 255)]), isNull);
      expect(
        rows
            .where((p) => p.readable)
            .every(
              (p) => p.command.startsWith('21') || p.command.startsWith('22'),
            ),
        isTrue,
      );
      expect(
        rows
            .where((p) => p.wire.contains('Входов'))
            .every((p) => !p.hasDecoder),
        isTrue,
      );
    },
  );

  Future<void> show(
    WidgetTester t,
    EcuParameterReader? read, {
    bool identification = false,
    bool autoIdentify = false,
    VoidCallback? cancelPending,
    int link = 1,
    ({String request, List<int> data})? identity,
  }) async {
    t.view.physicalSize = const Size(320, 648);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
            child: EcuParameters(
              familyId: 'HCM',
              profile: '1036',
              read: read,
              identificationOnly: identification,
              autoIdentify: autoIdentify,
              cancelPending: cancelPending,
              link: link,
              identity: identity,
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 80 && find.byType(TextField).evaluate().isEmpty; ++i) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(find.byType(TextField), findsOneWidget);
  }

  testWidgets(
    'One read per action, filter by command, discard old samples on link change',
    (t) async {
      int calls = 0;
      Future<({List<int>? bytes, String status})> read(String request) async {
        calls++;
        expect(request, '221308');
        return (bytes: [0x62, 0x13, 8, 5, 0], status: 'OK');
      }

      await show(t, read);
      expect(calls, 0);
      await t.enterText(find.byType(TextField), '221308');
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Прочитать 22 13 08').first);
      await t.pumpAndSettle();
      expect(calls, 1);
      expect(find.text('Вкл'), findsWidgets);
      await t.enterText(find.byType(TextField), 'et01562');
      await t.pumpAndSettle();
      await t.tap(find.text('Вкл'));
      await t.pumpAndSettle();
      expect(find.text('62 13 08 05 00'), findsOneWidget);
      expect(find.text('Формула'), findsOneWidget);
      await show(t, null, link: 2);
      expect(find.text('Вкл'), findsNothing);
      expect(find.text('62 13 08 05 00'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Only a matching identity probe is reused and can be invalidated',
    (t) async {
      final pdu = [0x61, 0x83, ...ascii.encode('ABCDE')];
      await show(
        t,
        null,
        identification: true,
        identity: (request: '2183', data: pdu),
      );
      expect(find.text('237D0-ABCDE'), findsWidgets);
      expect(find.text('Из ответа блока'), findsWidgets);
      await show(t, null, identification: true);
      expect(find.text('237D0-ABCDE'), findsNothing);
      await show(
        t,
        null,
        identification: true,
        identity: (request: '2181', data: pdu),
      );
      expect(find.text('237D0-ABCDE'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'A hidden identity tab ignores late replies and retries only on return',
    (t) async {
      final pending = Completer<({List<int>? bytes, String status})>();
      final calls = <String>[];
      var cancelled = 0;
      Future<void> tab(bool visible) => show(
        t,
        visible
            ? (cmd) async {
                calls.add(cmd);
                if (calls.length == 1) return pending.future;
                return (bytes: null, status: 'NO DATA');
              }
            : null,
        identification: true,
        autoIdentify: true,
        cancelPending: () => cancelled++,
      );
      await tab(true);
      expect(calls, ['2183']);
      await tab(false);
      expect(cancelled, 1);
      pending.complete((
        bytes: [0x61, 0x83, ...ascii.encode('ABCDE')],
        status: 'OK',
      ));
      await t.pumpAndSettle();
      expect(find.text('237D0-ABCDE'), findsNothing);
      expect(calls, ['2183']);
      await tab(true);
      await t.pumpAndSettle();
      expect(calls, ['2183', '2183', '2181']);
      expect(find.text('Обновить'), findsOneWidget);
    },
  );

  testWidgets('Explicit stop does not replay the automatic identification', (
    t,
  ) async {
    final pending = Completer<({List<int>? bytes, String status})>();
    final calls = <String>[];
    await show(
      t,
      (cmd) {
        calls.add(cmd);
        return pending.future;
      },
      identification: true,
      autoIdentify: true,
    );
    await t.pump();
    await t.tap(find.byKey(const ValueKey('ecu-stop-identity')));
    await t.pump();
    pending.complete((bytes: null, status: 'NO DATA'));
    await t.pumpAndSettle();
    expect(calls, ['2183']);
    expect(find.byKey(const ValueKey('ecu-read-id')), findsOneWidget);
  });

  testWidgets(
    'Identification starts with part numbers and ignores late replies',
    (t) async {
      final pending = Completer<({List<int>? bytes, String status})>();
      await show(t, (hex) => pending.future, identification: true);
      expect(find.text('ECU Part Number'), findsWidgets);
      await t.tap(find.byKey(const ValueKey('ecu-read-id')));
      await t.pump();
      await show(t, null, identification: true, link: 2);
      pending.complete((
        bytes: [0x61, 0x83, ...ascii.encode('ABCDE')],
        status: 'OK',
      ));
      await t.pumpAndSettle();
      expect(find.text('237D0-ABCDE'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );
}
