import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/main.dart';
import 'package:leaf_link/cell_chart.dart';
import 'package:leaf_link/session.dart';

void main() {
  for (final width in [320.0, 360.0, 402.0]) {
    testWidgets(
      'remembered adapter shows name and BLE instead of a TCP endpoint at $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 860);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final session = LeafSession()
          ..device = (id: 'test', name: 'Viecar', rssi: -55);
        await tester.pumpWidget(LeafApp(session: session));
        await tester.pumpAndSettle();
        expect(find.text('Обзор'), findsNothing);
        expect(find.text('Viecar'), findsOneWidget);
        expect(find.text('192.168.0.10:35000'), findsNothing);
        expect(find.text('Подключиться'), findsNothing);
      },
    );
    testWidgets('Пустой журнал и настройка Wi-Fi при ширине $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, width == 320 ? 640 : 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final model = LeafSession();
      await tester.pumpWidget(LeafApp(session: model));
      await tester.pumpAndSettle();
      expect(find.text('Обзор'), findsNothing);
      expect(find.text('Автомобиль'), findsOneWidget);
      expect(find.text('Подключиться'), findsNothing);
      expect(find.byType(CellChart), findsNothing);
      expect(find.text('91,4%'), findsNothing);
      expect(find.text('Демо'), findsNothing);
      await tester.tap(find.text('Графики').last);
      await tester.pumpAndSettle();
      expect(find.text('Нет измерений'), findsOneWidget);
      await tester.tap(find.text('6 ч'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('История').last);
      await tester.pumpAndSettle();
      expect(find.text('История пока пуста'), findsOneWidget);
      await tester.tap(find.text('Авто').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Настройки'));
      await tester.pumpAndSettle();
      expect(find.text('Автоподключение'), findsOneWidget);
      expect(find.text('Подключиться'), findsOneWidget);
      await tester.tap(find.text('Wi-Fi'));
      await tester.pumpAndSettle();
      expect(find.text('192.168.0.10'), findsOneWidget);
      expect(find.text('35000'), findsOneWidget);
      expect(find.text('Открыть демо'), findsNothing);
      expect(find.textContaining('снимок'), findsNothing);
      expect(find.textContaining('зарядка'), findsNothing);
      expect(find.textContaining('·'), findsNothing);
      expect(find.text('Сохранить'), findsOneWidget);
      expect(model.batteryRecords, isEmpty);
      expect(model.records, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'Показания одного загруженного снимка и интерактивный выбор группы',
    (tester) async {
      tester.view.physicalSize = const Size(402, 874);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final run = BatteryRun(
        kind: RunKind.scan,
        start: DateTime(2026, 1, 1),
        complete: true,
        values: {
          'soh': 87.43,
          'hx': 94.01,
          'volts': 371.2,
          'soc': 66.1,
          'delta': 9,
          for (var i = 0; i < 96; i++) 'cell$i': 3800 + i % 10,
        },
      );
      final model = LeafSession()..batteryRecords.add(run);
      await tester.pumpWidget(LeafApp(session: model));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Батарея').last);
      await tester.pumpAndSettle();
      expect(find.text('87,43 %'), findsOneWidget);
      expect(find.text('94,01 %'), findsOneWidget);
      await Scrollable.ensureVisible(
        tester.element(find.byType(CellChart)),
        alignment: .5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(CellChart));
      await tester.pumpAndSettle();
      expect(find.textContaining('Группа №'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Отчёт можно скопировать даже без единого ответа', (
    tester,
  ) async {
    final s = LeafSession();
    await s.connect('bad', 0, mode: RunKind.scan);
    expect(s.phase, LinkPhase.failed);
    expect(s.batteryRecords, isEmpty);
    expect(s.adapterReport, contains('IP'));
    await tester.pumpWidget(LeafApp(session: s));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Отчёт подключения').first);
    await tester.pumpAndSettle();
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.tap(find.text('Скопировать отчёт'));
    await tester.pumpAndSettle();
    expect(copied, s.adapterReport);
  });
}
