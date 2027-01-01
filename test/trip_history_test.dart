import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/history.dart';
import 'package:leaf_link/session.dart';

BatteryRun trip(int day, {bool complete = true, Map<String, num>? values}) {
  final start = DateTime(2026, 8, day, 9, 15);
  return BatteryRun(
    kind: RunKind.trip,
    start: start,
    end: start.add(const Duration(hours: 1, minutes: 7)),
    values: values ?? {'tripMaxTemp': 26},
    complete: complete,
  );
}

Future<void> showHistory(
  WidgetTester tester, {
  LeafSession? session,
  VoidCallback? openSessions,
  List<VoltageSession> records = const [],
}) async {
  tester.view.physicalSize = const Size(320, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: HistoryPage(
          records: records,
          session: session,
          onDelete: (_) {},
          sessions: openSessions ?? () {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Пустая история работает без LeafSession', (tester) async {
    await showHistory(tester);
    expect(find.text('История пока пуста'), findsOneWidget);
    expect(find.text('Поездки'), findsNothing);
    expect(find.text('Сеансы батареи'), findsOneWidget);
  });

  testWidgets('Последние поездки открывают правильную запись на экране 320', (
    tester,
  ) async {
    final session = LeafSession()
      ..reading = trip(12)
      ..batteryRecords.addAll([
        BatteryRun(kind: RunKind.scan, start: DateTime(2026, 8, 11)),
        trip(10, values: {'maxSagVolts': 8.25, 'tripMaxTemp': 33}),
        trip(9, complete: false),
        trip(8, values: {'temp': 21.3}),
        trip(7),
      ]);
    var opens = 0;
    await showHistory(tester, session: session, openSessions: () => opens++);
    expect(find.text('Поездки'), findsOneWidget);
    expect(find.byIcon(Icons.directions_car_rounded), findsNWidgets(3));
    expect(find.text('10.08.2026, 09:15'), findsOneWidget);
    expect(find.text('1 ч 7 мин, просадка до 8,25 В'), findsOneWidget);
    expect(find.text('1 ч 7 мин, до 26,0 °C, прервана'), findsOneWidget);
    expect(find.text('1 ч 7 мин, 21,3 °C'), findsOneWidget);
    expect(find.textContaining('07.08.2026'), findsNothing);
    expect(find.textContaining('12.08.2026'), findsNothing);
    expect(find.text('История пока пуста'), findsNothing);
    expect(find.text('Питание адаптера'), findsNothing);
    await tester.tap(find.text('Сеансы батареи'));
    expect(opens, 1);
    await tester.tap(find.text('10.08.2026, 09:15'));
    await tester.pumpAndSettle();
    expect(find.text('10.08.2026, 09:15:00'), findsOneWidget);
    expect(find.text('Поездка'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Все поездки'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Полный список прокручивается и обновляется после удаления', (
    tester,
  ) async {
    final trips = [for (var day = 25; day >= 1; day--) trip(day)];
    final session = LeafSession()..batteryRecords.addAll(trips);
    await showHistory(tester, session: session);
    await tester.tap(find.text('Все поездки'));
    await tester.pumpAndSettle();
    final last = find.text('01.08.2026, 09:15');
    await tester.scrollUntilVisible(last, 300);
    await tester.pumpAndSettle();
    await tester.tap(last);
    await tester.pumpAndSettle();
    expect(find.text('01.08.2026, 09:15:00'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await session.removeRun(trips.last);
    await tester.pumpAndSettle();
    expect(last, findsNothing);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('25.08.2026, 09:15'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Журнал адаптера раскрывается отдельно от поездок', (
    tester,
  ) async {
    final start = DateTime(2026, 8, 2);
    final records = [
      VoltageSession(
        start: start,
        identity: 'ELM327',
        samples: [(time: start, value: 12.5)],
      ),
    ];
    final session = LeafSession()..batteryRecords.add(trip(3));
    await showHistory(tester, session: session, records: records);
    expect(find.text('Все поездки'), findsNothing);
    expect(find.text('12,5 В'), findsNothing);
    await tester.tap(find.text('Питание адаптера'));
    await tester.pumpAndSettle();
    expect(find.text('12,5 В'), findsOneWidget);
    await tester.tap(find.text('Питание адаптера'));
    await tester.pumpAndSettle();
    expect(find.text('12,5 В'), findsNothing);
    await session.removeRun(session.batteryRecords.first);
    await tester.pumpAndSettle();
    expect(find.text('Поездки'), findsNothing);
    expect(find.text('12,5 В'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
