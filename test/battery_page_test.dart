import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/main.dart';
import 'package:leaf_link/session.dart';

void main() {
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  Future<void> openBattery(WidgetTester tester, LeafSession session) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(LeafApp(session: session));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Батарея').last);
    await tester.pumpAndSettle();
    expect(find.text('Сводка'), findsOneWidget);
  }

  Future<void> closeDetails(WidgetTester tester, String label) async {
    Navigator.of(tester.element(find.text(label))).pop();
    await tester.pumpAndSettle();
    expect(find.text(label), findsNothing);
    expect(find.text('Сеансы'), findsOneWidget);
  }

  testWidgets('Сводка и динамика SOH и Hx по годам при ширине 360', (
    tester,
  ) async {
    final session = LeafSession()
      ..batteryRecords.addAll([
        BatteryRun(
          kind: RunKind.scan,
          start: DateTime(2025, 10, 4),
          complete: true,
          values: {'soh': 90.15, 'hx': 94.77, 'odo': 42380, 'ah': 159.02},
        ),
        BatteryRun(
          kind: RunKind.manual,
          start: DateTime(2022, 1, 21),
          complete: true,
          values: {'soh': 96.85, 'hx': 104.5, 'odo': 10500, 'batteryKm': 8000},
        ),
      ]);
    await openBattery(tester, session);
    expect(find.text('90,15 %'), findsOneWidget);
    expect(find.text('94,77 %'), findsOneWidget);
    expect(find.text('Пробег батареи'), findsOneWidget);
    expect(find.text('39 880 км'), findsOneWidget);

    await tap(tester, 'По годам');
    expect(find.text('Изменение за 2022–2025'), findsOneWidget);
    expect(find.text('96,85 %'), findsOneWidget);
    expect(find.text('90,15 %'), findsOneWidget);
    expect(find.text('2023'), findsNothing);
    await tap(tester, 'SOH');
    await tap(tester, 'Hx');
    expect(find.text('104,50 %'), findsOneWidget);
    expect(find.text('94,77 %'), findsOneWidget);
    expect(find.text('96,85 %'), findsNothing);
    await tap(tester, 'Сводка');
    expect(find.text('Ёмкость'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: ios);

  testWidgets('Гистограммы контроллера и записей при ширине 360', (
    tester,
  ) async {
    final session = LeafSession()
      ..batteryRecords.addAll([
        BatteryRun(
          kind: RunKind.scan,
          start: DateTime(2025, 10, 4),
          complete: true,
          values: {
            'ac': 314,
            'dc': 46,
            for (final key in [
              'chargeStart',
              'chargePeak',
              'chargeSoc',
              'driveSoc',
              'driveStart',
            ])
              for (int i = 0; i < 8; i++) '$key$i': 10 * (i + 1),
          },
        ),
        BatteryRun(
          kind: RunKind.dc,
          start: DateTime(2025, 10, 3, 10),
          end: DateTime(2025, 10, 3, 10, 37),
          complete: true,
          values: {'startSoc': 22, 'startTemp': 15, 'endTemp': 26},
        ),
      ]);
    await openBattery(tester, session);
    await tap(tester, 'Гистограммы');
    expect(find.text('314'), findsOneWidget);
    expect(find.text('Всего 360'), findsNWidgets(3));
    expect(find.text('Пиковая температура, °C'), findsOneWidget);
    await tap(tester, 'Поездка');
    expect(find.text('SOC в начале поездки, %'), findsOneWidget);
    await tap(tester, 'Зарядка');
    await tap(tester, 'Записи');
    expect(find.text('Температура в конце, °C'), findsOneWidget);
    expect(find.text('314'), findsNothing);
    expect(find.text('37 мин'), findsOneWidget);
    expect(find.text('Всего 1'), findsNWidgets(3));
    await tap(tester, 'Время');
    expect(find.text('Быстрые зарядки DC, мин'), findsOneWidget);
    await tap(tester, 'Контроллер');
    expect(find.text('Время'), findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: ios);

  testWidgets('До первого замера нет показаний, графиков или сеансов', (
    tester,
  ) async {
    final session = LeafSession();
    await openBattery(tester, session);
    expect(find.text('Нет замеров'), findsOneWidget);
    expect(find.text('Нет данных'), findsNothing);
    await tap(tester, 'По годам');
    expect(find.text('Нет замеров'), findsOneWidget);
    await tap(tester, 'Гистограммы');
    expect(find.text('Пока нет измерений'), findsOneWidget);
    await tap(tester, 'Записи');
    expect(find.text('Пока нет измерений'), findsOneWidget);
    await tap(tester, 'Сеансы');
    expect(find.text('Нет замеров'), findsOneWidget);
    expect(find.byTooltip('Добавить замер'), findsOneWidget);
    expect(find.text('Проверка'), findsNothing);
    expect(session.batteryRecords, isEmpty);
    expect(tester.takeException(), isNull);
  }, variant: ios);

  testWidgets('Ручной замер без HEX удаляется только после подтверждения', (
    tester,
  ) async {
    final session = LeafSession();
    await openBattery(tester, session);
    final record = BatteryRun(
      kind: RunKind.manual,
      start: DateTime(2024, 2, 10),
      complete: true,
      values: {'soh': 89.25},
    );
    await session.addManual(record);
    await tester.pumpAndSettle();
    expect(find.text('89,25 %'), findsOneWidget);
    await tap(tester, 'Сеансы');
    await tap(tester, 'Вручную');
    expect(find.text('Скопировать данные'), findsNothing);
    expect(find.text('Исходные ответы'), findsNothing);
    await tap(tester, 'Удалить запись');
    await tap(tester, 'Отмена');
    expect(session.batteryRecords, [record]);
    await tap(tester, 'Удалить запись');
    await tap(tester, 'Удалить');
    expect(session.batteryRecords, isEmpty);
    expect(find.text('Нет замеров'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: ios);

  testWidgets('На графиках видны датчики даже без показаний SOC', (
    tester,
  ) async {
    final start = DateTime(2025, 6, 9, 14, 30);
    final run = BatteryRun(kind: RunKind.scan, start: start)
      ..add(start, {'temp': 21.3});
    final session = LeafSession()..reading = run;
    await openBattery(tester, session);
    await tap(tester, 'Графики');
    expect(find.text('Температура батареи'), findsOneWidget);
    expect(find.text('21,3 °C'), findsWidgets);
    expect(find.text('Заряд батареи (SOC)'), findsNothing);
    run.add(start.add(const Duration(seconds: 4)), {'soc': 62.3, 'temp': 22});
    session.enableAuto(false);
    await tester.pumpAndSettle();
    expect(find.text('Заряд батареи (SOC)'), findsOneWidget);
    expect(find.text('62,3 %'), findsWidgets);
    expect(find.text('22,0 °C'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: ios);

  testWidgets('Текущая проверка открывается и обновляется до отключения', (
    tester,
  ) async {
    final start = DateTime(2025, 6, 9, 14, 30);
    final run = BatteryRun(kind: RunKind.scan, start: start)
      ..add(start, {'soc': 62, 'temp': 21, 'volts': 360});
    final session = LeafSession()..reading = run;
    await openBattery(tester, session);
    await tap(tester, 'Сеансы');
    await tap(tester, 'Подключено');
    expect(find.text('62 %'), findsOneWidget);
    expect(find.text('Удалить запись'), findsNothing);
    expect(find.text('Запись прервана'), findsNothing);
    run.add(start.add(const Duration(seconds: 4)), {'soc': 62.3, 'temp': 22});
    session.enableAuto(false);
    await tester.pumpAndSettle();
    expect(find.text('62,3 %'), findsOneWidget);
    await tap(tester, 'График за сеанс');
    expect(find.text('Заряд батареи (SOC)'), findsOneWidget);
    expect(find.text('Температура батареи'), findsOneWidget);
    run.add(start.add(const Duration(seconds: 8)), {'soc': 62.4, 'temp': 23});
    session.enableAuto(false);
    await tester.pumpAndSettle();
    expect(find.text('62,4 %'), findsWidgets);
    expect(find.text('23,0 °C'), findsOneWidget);
    await tap(tester, 'Назад');
    expect(find.text('62,4 %'), findsOneWidget);
    session.reading = null;
    session.batteryRecords.add(run);
    session.enableAuto(false);
    await tester.pumpAndSettle();
    expect(find.text('Удалить запись'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: ios);

  testWidgets('Сеанс Wi-Fi копирует в JSON только свои данные при ширине 360', (
    tester,
  ) async {
    final run = BatteryRun(
      kind: RunKind.scan,
      start: DateTime(2025, 6, 9, 14, 30),
      complete: true,
      values: {'odo': 12345},
      pages: {'210C': '610C00ABCD01EF', '220E01': '620E01003039'},
    );
    final earlier = BatteryRun(
      kind: RunKind.trip,
      start: DateTime(2025, 6, 8, 11),
      complete: true,
      values: {'odo': 12325},
      pages: {'210C': '610C00ABCD01EE'},
    );
    final session = LeafSession()..batteryRecords.addAll([run, earlier]);
    final clipboard = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard.add(call.arguments['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await openBattery(tester, session);
    await tap(tester, 'Сеансы');
    expect(find.textContaining('09.06.2025'), findsOneWidget);
    expect(find.textContaining('09.06.2025, 14:30'), findsOneWidget);
    expect(find.textContaining('HEX'), findsNothing);
    await tap(tester, 'Проверка');
    expect(find.text('Одометр автомобиля'), findsOneWidget);
    await tester.drag(find.byType(ListView).last, const Offset(0, -470));
    await tester.pumpAndSettle();
    expect(find.textContaining('Изменено 1 Б'), findsOneWidget);
    await tester.drag(find.byType(ListView).last, const Offset(0, 600));
    await tester.pumpAndSettle();
    expect(clipboard, isEmpty);
    const copy = 'Скопировать данные';
    await tap(tester, copy);
    final report = jsonDecode(clipboard.single) as Map<String, dynamic>;
    expect(report['session'], run.toJson());
    expect(find.text('Данные скопированы'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await closeDetails(tester, copy);
    expect(find.textContaining('09.06.2025'), findsOneWidget);
    expect(session.batteryRecords, [run, earlier]);
    expect(tester.takeException(), isNull);
  }, variant: ios);
}
