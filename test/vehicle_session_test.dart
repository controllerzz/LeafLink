import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/graphs.dart';
import 'package:leaf_link/main.dart';
import 'package:leaf_link/session.dart';
import 'package:leaf_link/vin_privacy.dart';

const _a = 'ZE1-123456', _b = '1N4BZ1CP8LC300123';

BatteryRun _run(String? vin, int n) {
  final start = DateTime(2026, 1, n);
  final run = BatteryRun(kind: RunKind.scan, start: start, vin: vin);
  run.add(start, {'soc': n + 34});
  run.finish(byUser: true, at: start);
  return run;
}

void main() {
  test(
    'VIN display preference survives a restart and does not change run IDs',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'vehicle_privacy',
      );
      addTearDown(() => directory.delete(recursive: true));
      final log = LocalLog(directory);
      await RunStore(directory).save(_run(_a, 2));
      final first = LeafSession(log: log);
      addTearDown(first.dispose);
      await first.restore();
      expect(first.vinHidden.value, isFalse);
      first.toggleVinPrivacy();
      first.enableAuto(false);
      await log.saveReport('test'); // Wait for the queued preferences write.
      final next = LeafSession(log: log);
      addTearDown(next.dispose);
      await next.restore();
      expect(next.vinHidden.value, isTrue);
      expect(next.selectedVin, _a);
      expect(next.batteryRecords.single.vin, _a);
      next.toggleVinPrivacy();
      await log.saveReport('test');
      expect(await log.preferences(), isNot(contains('hideVin')));
    },
  );

  testWidgets('Double tap hides all identifiers, without opening the picker', (
    t,
  ) async {
    t.view.physicalSize = const Size(375, 750);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final s = LeafSession()
      ..enableAuto(false)
      ..batteryRecords.addAll([_run(_a, 4), _run(_b, 3)])
      ..reading = _run(_a, 5)
      ..phase = LinkPhase.connected;
    s.selectVehicle(_a);
    await t.pumpWidget(LeafApp(session: s));
    await t.pumpAndSettle();
    Future<void> doubleTap(Finder label) async {
      await t.tap(label);
      await t.pump(const Duration(milliseconds: 80));
      await t.tap(label);
      await t.pumpAndSettle();
    }

    expect(find.text('Автомобиль'), findsOneWidget);
    await doubleTap(find.textContaining(_a));
    expect(s.vinHidden.value, isTrue);
    expect(find.byType(VinMask), findsOneWidget);
    expect(find.textContaining(_a, skipOffstage: false), findsNothing);
    expect(s.reading!.vin, _a);
    await t.tap(find.text('Графики').last);
    await t.pumpAndSettle();
    expect(find.byType(VinMask), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('vehicle-picker')));
    await t.pump(const Duration(milliseconds: 350));
    await t.pumpAndSettle();
    expect(find.text('Автомобиль'), findsOneWidget);
    expect(find.textContaining(_a), findsNothing);
    expect(find.textContaining(_b), findsNothing);
    await t.tap(find.byKey(const ValueKey('vehicle-$_b')));
    await t.pump(const Duration(milliseconds: 350));
    await t.pumpAndSettle();
    expect(s.selectedVin, _b);
    await doubleTap(find.byType(VinMask));
    expect(find.text('Автомобиль'), findsNothing);
    expect(find.textContaining(_b), findsOneWidget);
    expect(s.vinHidden.value, isFalse);
    await doubleTap(find.textContaining(_b));
    expect(find.text('Автомобиль'), findsNothing);
    expect(find.textContaining(_b), findsNothing);
    expect(s.vinHidden.value, isTrue);
    expect(t.takeException(), isNull);
  });

  test(
    'voltage archives, battery logs and old untagged files remain independent',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'vehicle_archive',
      );
      addTearDown(() => directory.delete(recursive: true));
      final log = LocalLog(directory);
      final store = RunStore(directory);
      final time = DateTime(2025);
      for (final (id, value) in [(_a, 12.4), (_b, 13.1)]) {
        final sample = (time: time, value: value);
        final v = VoltageSession(
          start: time,
          identity: 'ELM327',
          samples: [sample],
          vin: id,
        );
        await log.append(v, sample);
      }
      await File('${directory.path}/${time.microsecondsSinceEpoch}.jsonl')
          .writeAsString('"ELM327"\n[${time.millisecondsSinceEpoch},11.9]\n');
      for (final r in [_run(_a, 3), _run(_b, 2), _run(null, 1)]) {
        await store.save(r);
      }
      final session = LeafSession(log: log);
      addTearDown(session.dispose);
      await session.restore();
      expect(session.vehicles, [_a, _b, null]);
      expect(session.selectedVin, _a);
      for (final (id, voltage) in [(_a, 12.4), (_b, 13.1), (null, 11.9)]) {
        session.selectVehicle(id);
        expect(session.visibleVoltage.single.vin, id);
        expect(session.graphSamples.single.value, voltage);
        expect(session.runs.single.vin, id);
        expect(session.overviewRuns.single.vin, id);
      }
      session.selectVehicle(_b);
      await session.delete(session.visibleVoltage.single);
      expect(session.graphSamples, isEmpty);
      expect((await log.load()).map((r) => r.vin), unorderedEquals([_a, null]));
      await session.removeRun(session.runs.single);
      expect(session.selectedVin, _a);
    },
  );

  testWidgets(
    'VIN and session pickers filter the graphs, not the live recorder',
    (tester) async {
      tester.view.physicalSize = const Size(320, 690);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final s = LeafSession()
        ..enableAuto(false)
        ..batteryRecords.addAll([
          _run(_a, 4),
          _run(_a, 3),
          _run(_b, 2),
          _run(null, 1),
        ])
        ..reading = _run(_a, 5)
        ..phase = LinkPhase.connected;
      s.selectVehicle(_a);
      await tester.pumpWidget(LeafApp(session: s));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Графики').last);
      await tester.pumpAndSettle();
      GraphsPage page() => tester.widget<GraphsPage>(find.byType(GraphsPage));
      expect(page().recordings.map((r) => r.vin), [_a, _a, _a]);
      expect(find.byKey(const ValueKey('graph-recording')), findsOneWidget);
      for (final id in [_b, null, _a]) {
        await tester.tap(find.byKey(const ValueKey('vehicle-picker')));
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('vehicle-${id ?? "unknown"}')));
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        expect(s.selectedVin, id);
        expect(s.overviewVin, _a);
        expect(s.reading!.vin, _a);
        expect(page().recordings.every((e) => e.vin == id), isTrue);
        expect(page().recordings, hasLength(id == _a ? 3 : 1));
        expect(tester.takeException(), isNull);
      }
    },
  );
}
