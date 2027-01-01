import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/vehicle_view.dart';

void main() {
  test('contactors use fresh 2103 only, even without isolation', () {
    final at = DateTime(2026, 12, 30, 11, 42);
    final run = BatteryRun(kind: RunKind.scan, start: at)
      ..add(at, {'relayState': 1, 'hvRelaySessions': 9319});
    VehicleFrame frame(int ms, {bool live = true}) => VehicleFrame(
      run,
      live: live,
      stale: false,
      now: at.add(Duration(milliseconds: ms)),
    );
    expect(frame(50).relayClosed, isTrue);
    expect(run.isolationMohm, isNull);
    expect(frame(3100).relayClosed, isNull);
    expect(frame(3100, live: false).relayClosed, isTrue);
    run.add(at.add(const Duration(seconds: 4)), {
      'contactors': 1,
      'resistance': 3200,
    });
    expect(frame(4100).relayClosed, isNull);
    expect(frame(4100, live: false).relayClosed, isNull);
    run.add(at.add(const Duration(seconds: 5)), {'relayState': 0});
    expect(frame(5100).relayClosed, isFalse);
    run.values.remove('relayState');
    expect(frame(5110).relayClosed, isNull);
    expect(run.relaySessions, (count: 9319, at: at));
  });

  test('a trip keeps only the dated LBC count, including after a break', () {
    final at = DateTime(2026, 12, 30, 11, 42);
    final start = at.add(const Duration(minutes: 1));
    final run = BatteryRun(
      kind: RunKind.trip,
      start: start,
      relaySessionsAtStart: (count: 12, at: at),
    );
    expect(run.hasRecord, isFalse);
    run.add(start, {'relayState': 1, 'volts': 390, 'amps': 30});
    run.pauseForReconnect(start.add(const Duration(seconds: 1)));
    final restored = BatteryRun.fromJson(run.toJson());
    expect(restored.relaySessions, (count: 12, at: at));
    expect(restored.values.containsKey('relayState'), isFalse);
    expect(restored.values.containsKey('hvRelaySessions'), isFalse);
    for (final invalid in [
      [-1, at.toIso8601String()],
      [0x10000, at.toIso8601String()],
      [1, 'bad'],
    ]) {
      final bad = run.toJson()..['relaySessionsAtStart'] = invalid;
      expect(BatteryRun.fromJson(bad).relaySessions, isNull);
    }
  });

  testWidgets('status and session count fit a narrow screen without moving', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 675);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final now = DateTime.now();
    final run = BatteryRun(kind: RunKind.scan, start: now)
      ..add(now, {'relayState': 1, 'hvRelaySessions': 9319});
    final s = LeafSession()
      ..enableAuto(false)
      ..reading = run
      ..phase = LinkPhase.connected;
    await t.pumpWidget(
      MaterialApp(
        home: VehicleView(session: s, settings: () {}, initialCapacity: 62),
      ),
    );
    await t.pumpAndSettle();
    final badge = find.byKey(const ValueKey('vehicle-contactors'));
    expect(badge.hitTestable(), findsOneWidget);
    final rect = t.getRect(badge);
    expect(find.text('Замкнуты'), findsOneWidget);
    expect(find.text('9 319 сеансов'), findsOneWidget);
    await t.tap(badge);
    await t.pumpAndSettle();
    expect(find.text('Включения контактора'), findsOneWidget);
    expect(find.textContaining('Зарядки'), findsOneWidget);
    expect(find.textContaining('процент износа'), findsOneWidget);
    Navigator.of(t.element(find.text('Включения контактора'))).pop();
    await t.pumpAndSettle();
    for (final (count, text) in [
      (0, '0 сеансов'),
      (1, '1 сеанс'),
      (2, '2 сеанса'),
      (11, '11 сеансов'),
      (0xffff, '≥ 65 535 сеансов'),
    ]) {
      run.add(DateTime.now(), {'relayState': 0, 'hvRelaySessions': count});
      await t.pump(const Duration(seconds: 1));
      expect(find.text(text), findsOneWidget);
      expect(find.text('Разомкнуты'), findsOneWidget);
      expect(t.getRect(badge), rect);
    }
    run.values.clear();
    await t.pump(const Duration(seconds: 1));
    expect(
      find.descendant(of: badge, matching: find.text('Нет данных')),
      findsOneWidget,
    );
    expect(t.getRect(badge), rect);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    s.dispose();
  });
}
