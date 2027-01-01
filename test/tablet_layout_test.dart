import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/ecu_catalogue.dart';
import 'package:leaf_link/glass.dart';
import 'package:leaf_link/i18n.dart';
import 'package:leaf_link/main.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/settings.dart';

final _scene = find.byKey(const ValueKey('vehicle-tablet-scene'));
final _readings = find.byKey(const ValueKey('vehicle-tablet-readings'));

Future<void> _open(WidgetTester t, Size size, LeafSession session) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(LeafApp(session: session));
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}

Future<void> _tap(WidgetTester t, Finder target) async {
  expect(target.hitTestable(), findsOneWidget);
  await t.tap(target.hitTestable());
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}

void _expectSplit(WidgetTester t) {
  final left = t.getRect(_scene);
  final right = t.getRect(_readings);
  // The split should extend beyond the phone width limit.
  expect(left.width + right.width, greaterThan(620));
  expect(left.right, lessThanOrEqualTo(right.left));
  expect(left.center.dy, inInclusiveRange(right.top, right.bottom));
  expect(left.left, greaterThanOrEqualTo(0));
  expect(right.right, lessThanOrEqualTo(t.view.physicalSize.width));
}

void main() {
  for (final size in [const Size(1280, 800), const Size(960, 600)]) {
    testWidgets('Car retains the cell layer across tablet rotation at $size', (
      t,
    ) async {
      final run = BatteryRun(
        kind: RunKind.scan,
        start: DateTime(2026, 12, 31),
        complete: true,
        values: {for (var i = 0; i < 96; i++) 'cell$i': 3800 + i, 'delta': 95},
      );
      final session = LeafSession()..batteryRecords.add(run);
      await session.setPackLayout(run, 62);
      await _open(t, size, session);
      _expectSplit(t);
      await _tap(t, find.text(tr('Ячейки')));
      _expectSplit(t);
      await _tap(t, find.text(tr('± от среднего')));
      final summary = find.byKey(const ValueKey('relative-summary'));
      expect(summary, findsOneWidget);
      expect(
        find.descendant(of: summary, matching: find.text(tr('3847,5 мВ'))),
        findsOneWidget,
      );

      t.view.physicalSize = size.flipped;
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(_scene, findsNothing);
      expect(_readings, findsNothing);
      expect(summary, findsOneWidget);
      await _tap(t, find.byTooltip(tr('Настройки')));
      expect(find.byType(AdapterSheet), findsOneWidget);
      expect(find.text(tr('Подключиться')).hitTestable(), findsOneWidget);
      t.view.physicalSize = size;
      await t.pumpAndSettle();
      expect(find.text(tr('Найти по Bluetooth')).hitTestable(), findsOneWidget);
      await _tap(t, find.text('Wi-Fi'));
      expect(find.text('192.168.0.10').hitTestable(), findsOneWidget);
      await _tap(t, find.byTooltip(tr('Закрыть')));
      expect(summary, findsOneWidget);
      await _tap(t, find.text(tr('Энергия')));
      _expectSplit(t);
    });

    testWidgets('Tablet navigation and adapter controls at $size', (t) async {
      await t.runAsync(EcuCatalogue.load);
      final session = LeafSession()
        ..device = (id: 'bench', name: 'obdii', rssi: -70)
        ..phase = LinkPhase.connected
        ..reading = BatteryRun(kind: RunKind.scan, start: DateTime.now())
        ..scanStatus = 'Нет связи по CAN';
      await _open(t, size, session);
      _expectSplit(t);
      await _tap(t, find.byTooltip(tr('Настройки')));
      for (final action in [
        'Сменить адаптер',
        'Переподключиться',
        'Отключиться',
      ]) {
        expect(find.text(tr(action)).hitTestable(), findsOneWidget);
      }
      await _tap(t, find.text(tr('Отключиться')));
      expect(find.text(tr('Подключиться')).hitTestable(), findsOneWidget);
      await _tap(t, find.byTooltip(tr('Закрыть')));

      final nav = find.byType(GlassNavigation);
      for (final tab in [...AppTab.values.skip(1), AppTab.car]) {
        final button = find.descendant(
          of: nav,
          matching: find.text(tr(tab.label)),
        );
        expect(button.hitTestable(), findsOneWidget);
        await t.tap(button);
        await t.pump();
        if (tab == AppTab.blocks) {
          // The cached catalogue completes outside the widget test clock.
          await t.runAsync(() async {
            await EcuCatalogue.load();
          });
        }
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(t.widget<GlassNavigation>(nav).index, tab.index);
      }
      _expectSplit(t);
    });
  }

  testWidgets('Landscape splits only once both tablet dimensions are met', (
    t,
  ) async {
    await _open(t, const Size(899, 600), LeafSession());
    expect(_scene, findsNothing);
    expect(_readings, findsNothing);
    t.view.physicalSize = const Size(960, 599);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(_scene, findsNothing);
    expect(_readings, findsNothing);
    expect(find.byTooltip(tr('Настройки')).hitTestable(), findsOneWidget);
    t.view.physicalSize = const Size(900, 600);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    _expectSplit(t);
  });
}
