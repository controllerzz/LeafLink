import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/ecu_catalogue.dart';
import 'package:leaf_link/ecu_map.dart';
import 'package:leaf_link/ecu_scanner.dart';
import 'package:leaf_link/elm327.dart';
import 'package:leaf_link/glass.dart';
import 'package:leaf_link/main.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/vin_privacy.dart';

const _frame = 'ZE1-203456';
const _frameHex = '5A 45 31 2D 32 30 33 34 35 36';

class _Session extends LeafSession {
  Object? link = Object();
  bool _occupied = false;
  void occupy(bool value) {
    _occupied = value;
    notifyListeners();
  }

  final cleared = <String>[];
  final reads = <(String, String)>[];
  Completer<void>? holdScan;
  @override
  Object? get diagnosticLink => link;
  @override
  bool get canDiagnose => link != null && !_occupied;
  @override
  bool get canSendUds => canDiagnose;
  @override
  Future<EcuReply> sendUds(UdsRequest request) =>
      ecuRead(request.tx, request.rx, request.request);

  void newAdapter() {
    link = Object();
    notifyListeners();
  }

  void loseAdapter() {
    link = null;
    notifyListeners();
  }

  @override
  Future<EcuReply> ecuRead(String tx, String rx, String cmd) async {
    reads.add((tx, cmd));
    if (cmd == '1902FF' && holdScan != null) await holdScan!.future;
    if (cmd == '221308') return (bytes: [0x62, 0x13, 8, 1, 0], status: 'OK');
    if (cmd == '2183' && tx == '797') {
      return (bytes: [0x61, 0x83, ...List.filled(22, 0x30)], status: 'OK');
    }
    if (cmd == '2181' && tx == '797') {
      return (
        bytes: [0x61, 0x81, ..._frame.codeUnits, ...List.filled(7, 0)],
        status: 'OK',
      );
    }
    if (cmd == '22F190') {
      return (bytes: [0x62, 0xf1, 0x90, ..._frame.codeUnits], status: 'OK');
    }
    if (cmd == '1902FF' && ['797', '740', '79B'].contains(tx)) {
      return (
        bytes: [
          0x59,
          2,
          0xff,
          if (tx == '797' && !cleared.contains(tx)) ...[0x0a, 0xa6, 0x1a, 9],
          if (tx == '740' && !cleared.contains(tx)) ...[0x41, 0, 0x11, 8],
        ],
        status: 'OK',
      );
    }
    if (cmd == '1902FF' && tx == '752') {
      return (
        bytes: null,
        status: 'отрицательный ответ 7F 19 11, служба не поддерживается',
      );
    }
    return (bytes: null, status: 'NO DATA');
  }

  @override
  Future<EcuReply> ecuClear(String tx, String rx) async {
    cleared.add(tx);
    return (bytes: [0x54], status: 'OK');
  }
}

Future<void> _tap(WidgetTester t, Finder finder) async {
  await t.ensureVisible(finder.first);
  await t.tap(finder.first);
  await t.pump();
  await t.pump(const Duration(milliseconds: 350));
  await _loaded(t);
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}

Future<void> _doubleTap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target.first);
  await t.tap(target.first);
  await t.pump(const Duration(milliseconds: 80));
  await t.tap(target.first);
  await t.pumpAndSettle();
}

void _expectHiddenVin() {
  final sensitive = RegExp(
    '$_frame|$_frameHex|${_frameHex.replaceAll(' ', '')}',
  );
  expect(find.byType(VinMask), findsWidgets);
  expect(find.textContaining(sensitive, findRichText: true), findsNothing);
  expect(find.bySemanticsLabel(sensitive), findsNothing);
  expect(
    find.byWidgetPredicate(
      (w) => w is SelectableText && sensitive.hasMatch(w.data ?? ''),
    ),
    findsNothing,
  );
}

Future<void> _loaded(WidgetTester t) async {
  for (
    int n = 0;
    n < 150 && find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
    n++
  ) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await t.pump(const Duration(milliseconds: 20));
  }
  expect(find.byType(CircularProgressIndicator), findsNothing);
}

Future<_Session> _show(WidgetTester t) async {
  t.view.physicalSize = const Size(320, 680);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final s = _Session();
  await t.runAsync(EcuCatalogue.load);
  await t.pumpWidget(LeafApp(session: s));
  await t.pumpAndSettle();
  await _tap(
    t,
    find.descendant(
      of: find.byType(GlassNavigation),
      matching: find.text('Блоки'),
    ),
  );
  await _loaded(t);
  expect(find.byType(EcuMap), findsOneWidget);
  expect(s.reads, isEmpty);
  await _tap(t, find.text('Сканировать'));
  expect(s.reads.where((e) => e.$2 == '1902FF'), hasLength(44));
  expect(s.cleared, isEmpty);
  return s;
}

void main() {
  testWidgets('Adapter controls are available from the ECU menu', (t) async {
    final s = await _show(t);
    s.phase = LinkPhase.connected;
    final before = s.reads.length;
    await _tap(t, find.byTooltip('Инструменты диагностики'));
    await _tap(t, find.text('Адаптер ELM327'));
    expect(find.text('Отключиться'), findsOneWidget);
    expect(find.text('Переподключиться'), findsOneWidget);
    expect(s.reads, hasLength(before));
    expect(s.cleared, isEmpty);
  });

  const vcmId = [('797', '2183'), ('797', '2181')];

  testWidgets('Opening a block reads its identity once and allows refresh', (
    t,
  ) async {
    final s = await _show(t);
    await _tap(t, find.text('Список'));
    final before = s.reads.length;
    await _tap(t, find.byKey(const ValueKey('ecu-row-HCM-all')));
    expect(s.reads.skip(before), vcmId);
    expect(find.text('Обновить'), findsOneWidget);

    await t.enterText(find.byKey(const ValueKey('ecu-param-query')), 'VIN');
    await t.pumpAndSettle();
    expect(find.text(_frame), findsOneWidget);
    t.view.physicalSize = const Size(390, 844);
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 1));
    expect(s.reads.skip(before), vcmId);

    await _tap(t, find.byKey(const ValueKey('ecu-read-id')));
    expect(s.reads.skip(before), [...vcmId, ...vcmId]);
    await _tap(t, find.text('Параметры'));
    await _tap(t, find.text('Идентификация'));
    await t.enterText(find.byKey(const ValueKey('ecu-param-query')), 'VIN');
    await t.pumpAndSettle();
    expect(find.text(_frame), findsOneWidget);
    expect(s.reads.skip(before), [...vcmId, ...vcmId]);
    expect(s.cleared, isEmpty);
  });

  testWidgets('A double tap masks the VIN row and its open HEX details', (
    t,
  ) async {
    final s = await _show(t);
    await _tap(t, find.text('Список'));
    await _tap(t, find.byKey(const ValueKey('ecu-row-HCM-all')));
    final count = s.reads.length;
    await t.enterText(find.byKey(const ValueKey('ecu-param-query')), 'VIN');
    await t.pumpAndSettle();
    await _tap(t, find.text(_frame));
    expect(find.text('Ответ HEX'), findsOneWidget);
    await _doubleTap(t, find.text(_frame));
    expect(s.vinHidden.value, isTrue);
    _expectHiddenVin();
    expect(find.text('Ответ HEX'), findsNothing);
    await _doubleTap(t, find.byType(VinMask));
    expect(s.vinHidden.value, isFalse);
    expect(find.text('Ответ HEX'), findsOneWidget);
    expect(find.text(_frame), findsWidgets);
    expect(s.reads, hasLength(count));
    s.toggleVinPrivacy();
    await _tap(t, find.text('Параметры'));
    await t.enterText(find.byKey(const ValueKey('ecu-param-query')), '2181');
    await t.pumpAndSettle();
    await _tap(t, find.byTooltip('Прочитать 21 81'));
    expect(s.reads.last, ('797', '2181'));
    _expectHiddenVin();
  });

  testWidgets('Manual VIN replies cannot be copied while hidden', (t) async {
    final s = await _show(t);
    s.toggleVinPrivacy();
    t.view.physicalSize = const Size(390, 900);
    await t.pumpAndSettle();
    await _tap(t, find.byTooltip('Инструменты диагностики'));
    await _tap(t, find.text('Журнал и UDS'));
    await _tap(t, find.text('Запрос UDS'));
    await t.enterText(find.byKey(const ValueKey('Запрос HEX')), '22 f1 90');
    await _tap(t, find.text('Отправить'));
    expect(s.reads.last, ('79B', '22F190'));
    _expectHiddenVin();
    expect(find.byTooltip('Скопировать ответ'), findsNothing);
    await _doubleTap(t, find.byType(VinMask));
    expect(find.textContaining(_frameHex), findsOneWidget);
    expect(find.byTooltip('Скопировать ответ'), findsOneWidget);
    await _doubleTap(t, find.textContaining(_frameHex));
    _expectHiddenVin();
    expect(find.byTooltip('Скопировать ответ'), findsNothing);
  });

  testWidgets('A fault shortcut opens faults without starting identification', (
    t,
  ) async {
    final s = await _show(t);
    final before = s.reads.length;
    await _tap(t, find.text('Ошибки'));
    await _tap(t, find.text('797 → 79A'));
    expect(find.text('Прочитать ошибки'), findsOneWidget);
    expect(find.text('P0AA6-1A'), findsOneWidget);
    expect(s.reads, hasLength(before));
    await _tap(t, find.text('Прочитать ошибки'));
    expect(s.reads.skip(before), [('797', '1902FF')]);
    await _tap(t, find.text('Идентификация'));
    expect(s.reads.skip(before + 1), vcmId);
    expect(s.cleared, isEmpty);
  });

  testWidgets('A manual UDS query can finish before auto identification', (
    t,
  ) async {
    final s = await _show(t);
    final before = s.reads.length;
    s.occupy(true);
    await _tap(t, find.text('Список'));
    await _tap(t, find.byKey(const ValueKey('ecu-row-HCM-all')));
    expect(s.reads, hasLength(before));
    s.occupy(false);
    await t.pumpAndSettle();
    expect(s.reads.skip(before), vcmId);
  });

  testWidgets('Opening a block during a scan shows busy until reads resume', (
    t,
  ) async {
    final s = await _show(t);
    await _tap(t, find.text('Список'));
    s.holdScan = Completer<void>();
    await t.tap(find.byKey(const ValueKey('ecu-action')));
    await t.pump();
    final before = s.reads.length;
    await t.tap(find.byKey(const ValueKey('ecu-row-HCM-all')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await _loaded(t);
    expect(find.text('Идёт опрос блоков'), findsOneWidget);
    expect(find.textContaining('Нет связи'), findsNothing);
    expect(s.reads, hasLength(before));
    await t.tap(find.text('Параметры'));
    await t.pump();
    await _loaded(t);
    expect(find.text('Идёт опрос блоков'), findsOneWidget);
    expect(find.textContaining('Нет связи'), findsNothing);
    await t.tap(find.text('Идентификация'));
    await t.pump();
    s.holdScan!.complete();
    await t.pumpAndSettle();
    expect(find.text('Идёт опрос блоков'), findsNothing);
    expect(find.text('Обновить'), findsOneWidget);
    expect(s.reads.sublist(s.reads.length - 2), vcmId);
    expect(s.cleared, isEmpty);
  });

  testWidgets('An open identity tab waits for a live adapter', (t) async {
    final s = await _show(t);
    s.loseAdapter();
    await t.pumpAndSettle();
    final before = s.reads.length;
    await _tap(t, find.text('Список'));
    await _tap(t, find.byKey(const ValueKey('ecu-row-HCM-all')));
    expect(find.text('Нет связи с блоком'), findsOneWidget);
    expect(s.reads, hasLength(before));

    s.newAdapter();
    await t.pumpAndSettle();
    expect(s.reads.skip(before), vcmId);
    expect(find.text('Обновить'), findsOneWidget);
    s.loseAdapter();
    await t.pumpAndSettle();
    expect(find.text('Нет связи с блоком'), findsOneWidget);
    s.newAdapter();
    await t.pumpAndSettle();
    expect(s.reads.skip(before), [...vcmId, ...vcmId]);
    expect(s.cleared, isEmpty);
  });

  testWidgets(
    'Map, VIN-independent selection, parameters and a confirmed individual clear',
    (t) async {
      final s = await _show(t);
      final marks = t.widget<EcuMap>(find.byType(EcuMap)).items;
      expect(marks, hasLength(41));
      expect(marks.where((m) => m.state == EcuMark.fault), hasLength(2));
      expect(marks.where((m) => m.state == EcuMark.present), hasLength(1));
      expect(marks.where((m) => m.state == EcuMark.healthy), hasLength(1));
      await _tap(t, find.text('Список'));
      await _tap(t, find.byKey(const ValueKey('ecu-row-HCM-all')));
      final tabs = t
          .widgetList<GlassTabs>(find.byType(GlassTabs))
          .singleWhere((s) => s.labels.contains('Идентификация'));
      expect(tabs.selected, 0);
      expect(tabs.labels, ['Идентификация', 'Параметры', 'Ошибки']);
      await _tap(t, find.text('Ошибки'));
      expect(find.text('P0AA6-1A'), findsOneWidget);
      expect(find.textContaining('Изоляция высоковольтной'), findsOneWidget);
      await _tap(t, find.text('Параметры'));
      await _loaded(t);
      await t.enterText(find.byType(TextField), '221308');
      await t.pumpAndSettle();
      await _tap(t, find.byTooltip('Прочитать 22 13 08'));
      expect(s.reads.last, ('797', '221308'));
      expect(find.text('Вкл'), findsOneWidget);
      await _tap(t, find.text('Идентификация'));
      await _loaded(t);
      final start = s.reads.length;
      await _tap(t, find.byKey(const ValueKey('ecu-read-id')));
      expect(s.reads.skip(start), vcmId);
      await _tap(t, find.text('Ошибки'));
      await _tap(t, find.text('Сбросить ошибки блока'));
      expect(s.cleared, isEmpty);
      await _tap(t, find.text('Отмена'));
      expect(s.cleared, isEmpty);
      await _tap(t, find.text('Сбросить ошибки блока'));
      await _tap(t, find.byKey(const ValueKey('confirm-ecu-clear')));
      expect(s.cleared, ['797']);
      expect(find.text('Кодов ошибок нет'), findsOneWidget);
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      await _tap(t, find.text('Ошибки'));
      expect(find.text('C0100-11'), findsOneWidget);
      expect(find.text('P0AA6-1A'), findsNothing);
    },
  );
  testWidgets('Bulk clear is limited to codes present at confirmation', (
    t,
  ) async {
    final s = await _show(t);
    await _tap(t, find.text('Ошибки'));
    await _tap(t, find.text('Сбросить все ошибки'));
    expect(find.textContaining('VCM (797)'), findsOneWidget);
    expect(s.cleared, isEmpty);
    await _tap(t, find.byKey(const ValueKey('confirm-ecu-clear')));
    expect(s.cleared, ['797', '740']);
    expect(find.text('Сбросить все ошибки'), findsNothing);
    expect(find.text('В прочитанных списках ошибок нет'), findsOneWidget);
  });
  testWidgets('A confirmation cannot follow a reconnect', (t) async {
    final s = await _show(t);
    await _tap(t, find.text('Ошибки'));
    await _tap(t, find.text('Сбросить все ошибки'));
    s.newAdapter();
    await t.pumpAndSettle();
    await _tap(t, find.byKey(const ValueKey('confirm-ecu-clear')));
    expect(s.cleared, isEmpty);
    expect(find.text('P0AA6-1A'), findsNothing);
  });

  testWidgets('Remember checkboxes per block while stopping on a tab change', (
    t,
  ) async {
    final s = await _show(t);
    await _tap(t, find.text('Список'));
    await _tap(t, find.byKey(const ValueKey('ecu-row-HCM-all')));
    await _tap(t, find.text('Параметры'));
    await t.enterText(find.byType(TextField), '221308');
    await t.pumpAndSettle();
    await _tap(t, find.byKey(const ValueKey('ecu-select-all')));
    final before = s.reads.length;
    await t.tap(find.byKey(const ValueKey('ecu-start-poll')));
    await t.pump(const Duration(milliseconds: 80));
    expect(s.reads.skip(before), [('797', '221308')]);
    await _tap(t, find.text('Идентификация'));
    await t.pump(const Duration(seconds: 1));
    expect(s.reads.skip(before), [('797', '221308')]);
    await _tap(t, find.text('Параметры'));
    expect(find.text('Выбрано  6'), findsOneWidget);
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    await _tap(t, find.byKey(const ValueKey('ecu-row-HCM-all')));
    await _tap(t, find.text('Параметры'));
    expect(find.text('Выбрано  6'), findsOneWidget);
    expect(s.reads.skip(before), [('797', '221308'), ...vcmId]);
    expect(s.cleared, isEmpty);
  });
}
