import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/ecu_catalogue.dart';
import 'package:leaf_link/i18n.dart';
import 'package:leaf_link/main.dart';
import 'package:leaf_link/session.dart';

void main() {
  setUp(() => LeafLanguage.restore(null));
  tearDown(() => LeafLanguage.current.value = LeafLanguage.locales.last);

  test(
    'English at first launch, latest choice survives restart and invalid data',
    () async {
      final dir = await Directory.systemTemp.createTemp('leaf-language-');
      addTearDown(() => dir.delete(recursive: true));
      await LeafLanguage.restore(dir);
      expect(LeafLanguage.isEnglish, isTrue);
      expect(tr('Скорость  65,3 км/ч'), 'Speed  65.3 km/h');
      expect(tr('14,5 мВ'), '14.5 mV');
      expect(tr('79B 21 02'), '79B 21 02');
      expect(await LeafLanguage.choose(const Locale('ru'), dir), isTrue);
      await LeafLanguage.restore(null);
      await LeafLanguage.restore(dir);
      expect(LeafLanguage.isEnglish, isFalse);
      expect(tr('14,5 мВ'), '14,5 мВ');
      expect(await LeafLanguage.choose(const Locale('en'), dir), isTrue);
      await LeafLanguage.restore(dir);
      expect(LeafLanguage.isEnglish, isTrue);
      await File('${dir.path}/language.txt').writeAsString('unknown');
      await LeafLanguage.restore(dir);
      expect(LeafLanguage.isEnglish, isTrue);
    },
  );

  testWidgets('gear settings update in place without disconnecting the trip', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final run = BatteryRun(
      kind: RunKind.trip,
      start: DateTime.now(),
      values: {'soc': 72.1, 'volts': 352.14},
    );
    final s = LeafSession()
      ..reading = run
      ..phase = LinkPhase.connected;
    await t.pumpWidget(LeafApp(session: s));
    await t.pumpAndSettle();
    expect(find.text('Disconnect'), findsNothing);
    expect(find.text('Battery'), findsWidgets);
    await t.tap(find.byTooltip('Settings'));
    await t.pumpAndSettle();
    expect(find.text('Disconnect'), findsOneWidget);
    await t.tap(find.text('Русский'));
    await t.pumpAndSettle();
    expect(find.text('Отключиться'), findsOneWidget);
    expect(find.text('Адаптер ELM327'), findsOneWidget);
    await t.tap(find.byTooltip('Закрыть'));
    await t.pumpAndSettle();
    expect(find.text('Отключиться'), findsNothing);
    expect(find.text('Обзор'), findsNothing);
    expect(find.text('Авто'), findsOneWidget);
    expect(find.text('Завершить поездку'), findsOneWidget);
    await t.tap(find.byTooltip('Настройки'));
    await t.pumpAndSettle();
    await t.tap(find.text('English'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Close'));
    await t.pumpAndSettle();
    expect(find.text('Overview'), findsNothing);
    expect(find.text('Car'), findsOneWidget);
    expect(find.text('End trip'), findsOneWidget);
    expect(s.reading, same(run));
    expect(s.phase, LinkPhase.connected);
    expect(t.takeException(), isNull);
  });
  testWidgets(
    'new installation has English navigation and a single connection control inside settings',
    (t) async {
      t.view.physicalSize = const Size(360, 780);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.runAsync(EcuCatalogue.load);
      final s = LeafSession();
      await t.pumpWidget(LeafApp(session: s));
      await t.pumpAndSettle();
      expect(find.text('Overview'), findsNothing);
      for (final label in ['Car', 'Battery', 'Charts', 'ECUs', 'History']) {
        expect(find.text(label), findsWidgets);
        await t.tap(find.text(label).last);
        await t.pump();
        if (label == 'ECUs') {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
        }
        await t.pumpAndSettle();
        expect(find.text('Connect'), findsNothing);
        final leftovers = t
            .widgetList<Text>(find.byType(Text))
            .map((w) => w.data ?? '')
            .where((s) => RegExp('[А-Яа-яёЁ]').hasMatch(s));
        expect(leftovers, isEmpty, reason: label);
      }
      await t.tap(find.text('Car').last);
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Settings'));
      await t.pumpAndSettle();
      expect(find.text('Connect'), findsOneWidget);
      expect(find.text('Auto-connect'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
