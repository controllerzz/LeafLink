import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/manual_reading.dart';

void main() {
  Future<void> open(WidgetTester tester, List<BatteryRun?> output) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => output.add(await manualReading(context)),
              child: const Text('Открыть'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Открыть'));
    await tester.pumpAndSettle();
  }

  Future<void> enter(WidgetTester tester, String key, String value) async {
    final field = find.byKey(ValueKey('manual-$key'));
    await tester.ensureVisible(field);
    await tester.enterText(field, value);
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'manual fields, decimal commas, Hx over 100 and exact separate distances',
    (tester) async {
      final result = <BatteryRun?>[];
      await open(tester, result);
      await enter(tester, 'date', '29.02.2024');
      await enter(tester, 'soh', '89,35');
      await enter(tester, 'hx', '105.1');
      await enter(tester, 'batteryKm', '60 900');
      await enter(tester, 'odo', '72100');
      await enter(tester, 'calendar', '4,5');
      await enter(tester, 'cycling', '6,15');
      await enter(tester, 'resistance', '1,9256');
      expect(find.text('МОм'), findsOneWidget);
      expect(find.textContaining('кОм'), findsNothing);
      await save(tester);
      final run = result.single!;
      expect(run.kind, RunKind.manual);
      expect(run.complete, isTrue);
      expect(run.pages, isEmpty);
      expect(DateUtils.dateOnly(run.start), DateTime(2024, 2, 29));
      expect(run.start, run.end);
      expect(run.values, {
        'soh': 89.35,
        'hx': 105.1,
        'batteryKm': 60900,
        'odo': 72100,
        'calendar': 4.5,
        'cycling': 6.15,
        'resistance': 1925.6,
      });
    },
  );

  testWidgets(
    'manual MΩ keeps precision and existing kΩ records stay unchanged',
    (tester) async {
      final result = <BatteryRun?>[];
      await open(tester, result);
      await enter(tester, 'resistance', '4.981432');
      await save(tester);

      final run = result.single!;
      expect(run.values, {'resistance': closeTo(4981.432, 1e-9)});
      expect(BatteryRun.fromJson(run.toJson()).values, run.values);

      final legacy = run.toJson()..['values'] = {'resistance': 1925.6};
      final restored = BatteryRun.fromJson(legacy);
      expect(restored.kind, RunKind.manual);
      expect(restored.values, {'resistance': 1925.6});
      expect(restored.pages, isEmpty);
    },
  );

  testWidgets('reject invalid or overflowing MΩ before saving any fields', (
    tester,
  ) async {
    final result = <BatteryRun?>[];
    await open(tester, result);
    await enter(tester, 'soh', '92,5');
    for (final invalid in ['-1', 'NaN', '1,2.3', '1'.padRight(307, '0')]) {
      await enter(tester, 'resistance', invalid);
      await save(tester);
      expect(result, isEmpty, reason: invalid);
      expect(find.text('Укажите число от 0'), findsOneWidget);
    }
    await enter(tester, 'resistance', '0,01');
    await save(tester);
    expect(result.single!.values, {'soh': 92.5, 'resistance': 10});
  });

  testWidgets(
    'one known number is enough, other metrics stay absent on a narrow phone',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final result = <BatteryRun?>[];
      await open(tester, result);
      await save(tester);
      expect(find.text('Введите хотя бы один показатель'), findsOneWidget);
      expect(result, isEmpty);
      tester.view.viewInsets = const FakeViewPadding(bottom: 250);
      await tester.pumpAndSettle();
      await enter(tester, 'date', '01012019');
      await enter(tester, 'batteryKm', '0');
      await save(tester);
      final run = result.single!;
      expect(DateUtils.dateOnly(run.start), DateTime(2019, 1, 1));
      expect(run.values, {'batteryKm': 0});
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'reject impossible, out-of-range and future dates, or invalid numbers',
    (tester) async {
      final result = <BatteryRun?>[];
      await open(tester, result);
      await enter(tester, 'soh', '81,4');
      for (final date in ['29.02.2023', '31.12.2018', '01.01.9999', '2100']) {
        await enter(tester, 'date', date);
        await save(tester);
        expect(find.text('С 01.01.2019 по сегодня'), findsOneWidget);
        expect(result, isEmpty);
      }
      await enter(tester, 'date', '30.11.2020');
      await enter(tester, 'soh', '100,1');
      await enter(tester, 'hx', '-1');
      await enter(tester, 'odo', '5,75');
      await enter(tester, 'resistance', 'Infinity');
      await save(tester);
      expect(result, isEmpty);
      expect(find.text('Допустимо до 100 %'), findsOneWidget);
      expect(find.text('Укажите целое число от 0'), findsOneWidget);
      await tester.tap(find.byTooltip('Отменить'));
      await tester.pumpAndSettle();
      expect(result, [null]);
    },
  );

  testWidgets(
    'saving twice for the same date retains distinct run identifiers',
    (tester) async {
      final result = <BatteryRun?>[];
      await open(tester, result);
      for (final value in ['90', '91']) {
        await enter(tester, 'soh', value);
        await save(tester);
        if (result.length == 1) {
          await tester.tap(find.text('Открыть'));
          await tester.pumpAndSettle();
        }
      }
      expect(result.first!.key, isNot(result.last!.key));
      expect(result.first!.values, {'soh': 90});
      expect(result.last!.values, {'soh': 91});
    },
  );
}
