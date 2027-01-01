import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/diagnostics.dart';
import 'package:leaf_link/elm327.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/settings.dart';

typedef _Result = ({List<int>? bytes, String status});

class _Session extends LeafSession {
  final requests = <UdsRequest>[];
  late final reply = Completer<_Result>();
  bool ready = false, recoveringLink = false, trip = false;
  int starts = 0, stops = 0;
  @override
  bool get recovering => recoveringLink;
  @override
  bool get tripPaused => recoveringLink && trip;
  @override
  bool get canSendUds => ready;
  @override
  Future<_Result> sendUds(UdsRequest request) {
    requests.add(request);
    return reply.future;
  }

  @override
  Future<void> connectSaved({bool onlySelected = false}) async => starts++;
  @override
  Future<void> stop({
    String? error,
    bool byUser = true,
    bool? retryLink,
  }) async => stops++;
  void refresh() => notifyListeners();
}

Future<void> _mount(WidgetTester t, Widget page) async {
  t.view.physicalSize = const Size(320, 620);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(home: Scaffold(body: page)));
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, Finder f) async {
  if (f.hitTestable().evaluate().isEmpty) {
    await t.ensureVisible(f);
    await t.pumpAndSettle();
  }
  await t.tap(f);
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}

Finder _field(String name) => find.byKey(ValueKey(name));
Finder _reply(String text) =>
    find.byWidgetPredicate((w) => w is SelectableText && w.data == text);

void main() {
  late _Session s;
  String? copied;
  setUp(() {
    s = _Session();
    copied = null;
  });
  tearDown(() => s.dispose());

  void clipboard(WidgetTester t) {
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
  }

  testWidgets(
    'Offline log filters errors by link, pauses the view and copies only filtered events',
    (t) async {
      clipboard(t);
      final at = DateTime(2026, 12, 31, 10, 4, 17, 8);
      s.events.value = [
        DiagnosticEntry(at, 'BLE', 'Канал открыт'),
        DiagnosticEntry(at, 'BLE', 'Потеря связи', isError: true),
        DiagnosticEntry(at, 'UDS', '210B NO DATA', isError: true),
      ];
      await _mount(t, AdapterSheet(session: s));
      await _tap(t, find.text('Журнал'));
      expect(find.text('Канал открыт'), findsOneWidget);
      expect(find.textContaining('10:04:17.008'), findsNWidgets(3));
      expect(
        t.getTopLeft(find.text('210B NO DATA')).dy,
        lessThan(t.getTopLeft(find.text('Канал открыт')).dy),
      );
      await _tap(t, find.text('Ошибки'));
      expect(find.text('Канал открыт'), findsNothing);
      await _tap(t, find.byTooltip('Источник событий'));
      await _tap(
        t,
        find.descendant(
          of: find.byType(PopupMenuItem<String>),
          matching: find.text('BLE'),
        ),
      );
      expect(find.text('210B NO DATA'), findsNothing);
      await _tap(t, find.byTooltip('Приостановить показ'));
      s.events.value = [
        ...s.events.value,
        DiagnosticEntry(at, 'BLE', 'Разрыв', isError: true),
      ];
      await t.pump();
      expect(find.text('Разрыв'), findsNothing);
      await _tap(t, find.byTooltip('Скопировать журнал'));
      expect(copied, contains('Потеря связи'));
      expect(copied, isNot(contains('210B')));
      expect(copied, isNot(contains('Канал открыт')));
      expect(copied, isNot(contains('Разрыв')));
      await _tap(t, find.byTooltip('Продолжить показ'));
      expect(find.text('Разрыв'), findsOneWidget);
      await _tap(t, find.byTooltip('Очистить журнал'));
      await _tap(t, find.text('Отмена'));
      expect(s.events.value, hasLength(4));
      await _tap(t, find.byTooltip('Очистить журнал'));
      await _tap(t, find.text('Очистить'));
      expect(s.events.value, isEmpty);
    },
  );

  testWidgets(
    'Custom UDS fields survive tab changes. Single send and copy without logging the payload',
    (t) async {
      clipboard(t);
      await _mount(t, AdapterSheet(session: s));
      await _tap(t, find.text('Запрос UDS'));
      expect(find.text('Подключите адаптер'), findsOneWidget);
      expect(
        t
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Отправить'),
            )
            .onPressed,
        isNull,
      );
      expect(find.text('79B'), findsOneWidget);
      await _tap(t, find.text('VCM'));
      expect(find.text('797'), findsOneWidget);
      expect(find.text('79A'), findsOneWidget);
      expect(find.text('22 12 4F'), findsOneWidget);
      await _tap(t, find.text('Панель'));
      expect(find.text('22 0E 01'), findsOneWidget);
      await _tap(t, find.text('Свой'));
      await t.enterText(_field('TX'), '7a1');
      await t.enterText(_field('RX'), '7a9');
      await t.enterText(_field('Запрос HEX'), '22 01 0f');
      await _tap(t, find.text('Журнал'));
      await _tap(t, find.text('Запрос UDS'));
      expect(find.text('7a1'), findsOneWidget);
      s.ready = true;
      s.phase = LinkPhase.connected;
      s.refresh();
      await t.pumpAndSettle();
      await _tap(t, find.text('Отправить'));
      expect(find.text('Ожидание ответа'), findsOneWidget);
      expect(s.requests.single.tx, '7A1');
      expect(s.requests.single.rx, '7A9');
      expect(s.requests.single.request, '22010F');
      expect(
        t
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Ожидание ответа'),
            )
            .onPressed,
        isNull,
      );
      s.reply.complete((bytes: [0x62, 1, 15, 173], status: 'OK'));
      await t.pumpAndSettle();
      expect(_reply('62 01 0F AD'), findsOneWidget);
      await _tap(t, find.byTooltip('Скопировать ответ'));
      expect(copied, '62 01 0F AD');
      expect(s.events.value, isEmpty);
      await t.enterText(_field('TX'), '7A2');
      await t.pump();
      expect(_reply('62 01 0F AD'), findsNothing);
    },
  );

  testWidgets(
    'UDS rejects invalid input before sending and shows negative replies',
    (t) async {
      s.ready = true;
      s.phase = LinkPhase.connected;
      await _mount(
        t,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showDiagnostics(context, s, uds: true),
            child: const Text('Open'),
          ),
        ),
      );
      await _tap(t, find.text('Open'));
      await t.enterText(_field('Запрос HEX'), '11 01');
      await _tap(t, find.text('Отправить'));
      expect(find.text('Ошибка'), findsOneWidget);
      expect(s.requests, isEmpty);
      await _tap(t, find.text('LBC'));
      s.reply.complete((bytes: null, status: '7F 21 31'));
      await _tap(t, find.text('Отправить'));
      expect(_reply('7F 21 31'), findsOneWidget);
      expect(s.requests.single.request, '2101');
      expect(find.byTooltip('Скопировать ответ'), findsNothing);
    },
  );

  testWidgets('A landscape keyboard leaves the manual editor usable', (
    t,
  ) async {
    await _mount(t, AdapterSheet(session: s));
    await _tap(t, find.text('Запрос UDS'));
    await t.enterText(_field('Запрос HEX'), '21 04');
    t.view.physicalSize = const Size(640, 320);
    t.view.viewInsets = const FakeViewPadding(bottom: 190);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    t.view.resetViewInsets();
    await t.pumpAndSettle();
    expect(find.text('21 04'), findsOneWidget);
  });

  testWidgets(
    'Recovery offers retry and stops connection attempts separately from trip controls',
    (t) async {
      s.recoveringLink = true;
      await _mount(
        t,
        ListenableBuilder(
          listenable: s,
          builder: (_, _) => AdapterConnectButton(session: s),
        ),
      );
      await _tap(t, find.text('Подключить сейчас'));
      expect(s.starts, 1);
      expect(find.text('Остановить попытки'), findsOneWidget);
      s.trip = true;
      s.phase = LinkPhase.connecting;
      s.refresh();
      await t.pumpAndSettle();
      expect(find.text('Подключить сейчас'), findsNothing);
      await _tap(t, find.text('Остановить попытки'));
      expect(s.stops, 1);
    },
  );
}
