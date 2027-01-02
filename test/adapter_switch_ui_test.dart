import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/i18n.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/settings.dart';

class _SwitchSession extends LeafSession {
  final disconnectGate = Completer<void>();
  final actions = <String>[];

  @override
  Future<void> disconnectAdapter() async {
    actions.add('disconnect');
    await disconnectGate.future;
    await super.disconnectAdapter();
    actions.add('disconnected');
  }

  @override
  Future<void> connectSaved({bool onlySelected = false}) async {
    expect(onlySelected, isTrue);
    actions.add('connect ${device?.id}');
  }
}

Future<_SwitchSession> _show(
  WidgetTester t, {
  bool trip = false,
  List<Map<String, Object>>? replies,
}) async {
  t.view.physicalSize = const Size(360, 750);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final s = _SwitchSession()
    ..device = (id: 'car', name: 'obdii', rssi: -65)
    ..reading = BatteryRun(
      kind: trip ? RunKind.trip : RunKind.scan,
      start: DateTime(2026, 12, 31),
    )
    ..phase = LinkPhase.connected
    ..scanStatus = 'Нет связи по CAN'
    ..settingsOpen(true);
  addTearDown(s.dispose);
  const channel = MethodChannel('leaflink/ble');
  final messenger = t.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async {
    s.actions.add(call.method);
    if (call.method == 'scan') {
      expect(call.arguments, {'includeUnnamed': true});
      return replies ??
          [
            {'id': 'bench', 'name': 'Viecar', 'rssi': -42},
          ];
    }
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  await t.pumpWidget(
    MaterialApp(
      home: Scaffold(body: AdapterSheet(session: s)),
    ),
  );
  await t.pumpAndSettle();
  return s;
}

Future<void> _tap(WidgetTester t, String label) async {
  final button = find.text(label);
  expect(button, findsOneWidget);
  await t.ensureVisible(button);
  await t.pumpAndSettle();
  await t.tap(button);
  await t.pump();
}

void main() {
  testWidgets('manual search shows every radio and selects an unnamed ID', (
    t,
  ) async {
    const first = 'FA:CD:12:34:56:78';
    const second = '93D4078A-00C9-4187-BFA4-B48056785678';
    final s = await _show(
      t,
      replies: [
        {'id': first, 'name': '', 'rssi': -47},
        {'id': second, 'name': ' ', 'rssi': -70},
        {'id': 'clock', 'name': 'Desk clock', 'rssi': -60},
        {'id': 'car', 'name': '', 'rssi': -63},
      ],
    );
    s.disconnectGate.complete();
    await _tap(t, 'Сменить адаптер');
    await t.pumpAndSettle();
    expect(find.text('Без имени'), findsNWidgets(2));
    expect(find.text('Desk clock'), findsOneWidget);
    expect(find.text('Другие устройства'), findsNothing);
    expect(find.text('OBD-адаптеры не найдены'), findsNothing);
    expect(find.text('obdii'), findsOneWidget);
    expect(find.text('#12345678, -47 дБм'), findsOneWidget);
    expect(find.text('#56785678, -70 дБм'), findsOneWidget);
    final locale = LeafLanguage.current.value;
    addTearDown(() => LeafLanguage.current.value = locale);
    LeafLanguage.current.value = LeafLanguage.locales.first;
    await t.pumpAndSettle();
    expect(find.text('Unnamed device'), findsNWidgets(2));
    await _tap(t, '#56785678, -70 dBm');
    await _tap(t, 'Connect');
    expect(s.actions.last, 'connect $second');
    expect(s.device?.name, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('Switch from an OBDII with no CAN to a nearby Viecar', (t) async {
    final s = await _show(t);
    expect(find.text('Нет связи по CAN'), findsOneWidget);
    expect(find.text('Отключиться'), findsOneWidget);
    expect(find.text('Переподключиться'), findsOneWidget);
    await _tap(t, 'Сменить адаптер');
    // Scanning in the native BLE plugin closes the existing connection.
    // Wait until the session has finished saving it before scanning.
    expect(s.actions, ['disconnect']);
    s.disconnectGate.complete();
    await t.pumpAndSettle();
    expect(s.actions, ['disconnect', 'disconnected', 'scan']);
    expect(find.text('Wi-Fi'), findsOneWidget);
    expect(find.text('Нет связи по CAN'), findsNothing);
    await _tap(t, 'Viecar');
    await _tap(t, 'Подключиться');
    expect(s.actions.last, 'connect bench');
    expect(s.device?.name, 'Viecar');
    expect(t.takeException(), isNull);
  });

  testWidgets('Reconnect waits until the current link has closed', (t) async {
    final s = await _show(t);
    await _tap(t, 'Переподключиться');
    expect(s.actions, ['disconnect']);
    s.disconnectGate.complete();
    await t.pumpAndSettle();
    expect(s.actions, ['disconnect', 'disconnected', 'connect car']);
    expect(t.takeException(), isNull);
  });

  testWidgets('A connected trip can disconnect but cannot switch adapters', (
    t,
  ) async {
    final s = await _show(t, trip: true);
    expect(find.text('Сменить адаптер'), findsNothing);
    expect(find.text('Отключиться'), findsOneWidget);
    expect(s.actions, isEmpty);
    expect(s.onTrip, isTrue);
    expect(s.device?.id, 'car');
  });
}
