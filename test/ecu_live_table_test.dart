import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/ecu_parameters.dart';

typedef _Reply = ({List<int>? bytes, String status});

const _volts = (bytes: <int>[0x62, 0x12, 0x47, 3, 11], status: 'OK');
const _noData = (bytes: null, status: 'NO DATA');
const _cycle = Duration(milliseconds: 400);

Finder _key(String key) => find.byKey(ValueKey('ecu-$key'));

Widget _page(EcuParameterReader? read, Object? link, double scale) =>
    MaterialApp(
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(
            size: scale > 1 ? const Size(320, 540) : const Size(430, 1080),
            textScaler: TextScaler.linear(scale),
          ),
          child: EcuParameters(
            familyId: 'HCM',
            profile: '1036',
            read: read,
            link: link,
          ),
        ),
      ),
    );

Future<void> _open(
  WidgetTester t,
  EcuParameterReader read, {
  bool compact = false,
}) async {
  t.view.physicalSize = compact ? const Size(320, 540) : const Size(430, 1080);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(_page(read, Object(), compact ? 1.3 : 1));
  for (int i = 0; i < 80 && _key('param-query').evaluate().isEmpty; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await t.pump(const Duration(milliseconds: 16));
  }
  expect(_key('param-query'), findsOneWidget);
}

Future<void> _filter(WidgetTester t, String command) async {
  await t.enterText(_key('param-query'), command);
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, String key) async {
  final b = _key(key);
  expect(b, findsOneWidget);
  await t.ensureVisible(b);
  await t.tap(b);
  // No pumpAndSettle during a continuous read.
  await t.pump();
  await t.pump(const Duration(milliseconds: 16));
}

bool _canStart(WidgetTester t) =>
    t.widget<FilledButton>(_key('start-poll')).onPressed != null;

Future<void> _startVoltage(WidgetTester t) async {
  await _filter(t, '221247');
  await t.tap(find.byType(Checkbox).first);
  await t.pump();
  expect(_canStart(t), isTrue);
  await _tap(t, 'start-poll');
}

void main() {
  testWidgets(
    'Select all respects search, deselect all never sends a request',
    (t) async {
      final requests = <String>[];
      await _open(t, (cmd) async {
        requests.add(cmd);
        return _noData;
      });
      expect(_canStart(t), isFalse);
      await _filter(t, '221308');
      await _tap(t, 'select-all');
      expect(_canStart(t), isTrue);
      Iterable<Checkbox> checked() => t
          .widgetList<Checkbox>(find.byType(Checkbox))
          .where((b) => b.value == true);
      expect(checked(), hasLength(6));
      await _tap(t, 'select-none');
      expect(_canStart(t), isFalse);
      expect(checked(), isEmpty);
      await t.pump(const Duration(seconds: 1));
      expect(requests, isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('All six selected relay fields share one read in each cycle', (
    t,
  ) async {
    final requests = <String>[];
    await _open(t, (cmd) async {
      requests.add(cmd);
      return (bytes: [0x62, 0x13, 0x08, 0x25, 0xff], status: 'OK');
    });
    await _filter(t, '221308');
    await _tap(t, 'select-all');
    await _tap(t, 'start-poll');
    expect(requests, ['221308']);
    for (final header in ['Параметр', 'Значение', 'Ед.']) {
      expect(find.text(header), findsOneWidget);
    }
    expect(find.text('Вкл'), findsNWidgets(2));
    expect(find.text('Выкл'), findsOneWidget);
    expect(find.text('OK'), findsNWidgets(2));
    expect(find.text('НЕПР.'), findsOneWidget);
    await t.pump(_cycle);
    await t.pump();
    expect(requests, ['221308', '221308']);
    await _tap(t, 'stop-poll');
    await t.pump(const Duration(seconds: 2));
    expect(requests, hasLength(2));
    await _tap(t, 'edit-poll');
    expect(_canStart(t), isTrue);
    await _tap(t, 'select-none');
    expect(_canStart(t), isFalse);
    expect(requests, hasLength(2));
  });

  testWidgets(
    'A stopped read cannot update the table or schedule another cycle',
    (t) async {
      final pending = Completer<_Reply>();
      int calls = 0;
      await _open(t, (cmd) {
        calls++;
        return pending.future;
      });
      await _startVoltage(t);
      expect(calls, 1);
      await t.pump(const Duration(seconds: 2));
      expect(calls, 1);
      await _tap(t, 'stop-poll');
      pending.complete(_volts);
      await t.pump();
      await t.pump(const Duration(seconds: 2));
      expect(find.text('389,5'), findsNothing);
      expect(calls, 1);
      expect(_key('resume-poll'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Compact table separates units, reports missing data, then resumes on demand',
    (t) async {
      final requests = <String>[];
      await _open(t, (cmd) async {
        requests.add(cmd);
        return requests.length == 2 ? _noData : _volts;
      }, compact: true);
      await _startVoltage(t);
      expect(find.text('389,5'), findsOneWidget);
      expect(find.text('V'), findsOneWidget);
      expect(find.text('389,5 V'), findsNothing);
      await t.pump(_cycle);
      await t.pump();
      expect(find.text('Нет ответа'), findsWidgets);
      expect(find.text('389,5'), findsNothing);
      await _tap(t, 'stop-poll');
      await t.pump(const Duration(seconds: 2));
      expect(requests, ['221247', '221247']);
      await _tap(t, 'resume-poll');
      expect(requests, ['221247', '221247', '221247']);
      expect(find.text('389,5'), findsOneWidget);
      expect(find.text('Нет ответа'), findsNothing);
      await _tap(t, 'stop-poll');
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Disconnect discards results and a pending reply without replay on a new link',
    (t) async {
      final pending = Completer<_Reply>();
      int oldCalls = 0, newCalls = 0;
      await _open(t, (cmd) {
        oldCalls++;
        return oldCalls == 1 ? Future.value(_volts) : pending.future;
      });
      await _startVoltage(t);
      expect(find.text('389,5'), findsOneWidget);
      await t.pump(_cycle);
      expect(oldCalls, 2);
      await t.pumpWidget(_page(null, null, 1));
      expect(find.text('389,5'), findsNothing);
      await t.pumpWidget(
        _page(
          (cmd) async {
            newCalls++;
            return _volts;
          },
          Object(),
          1,
        ),
      );
      pending.complete((bytes: [0x62, 0x12, 0x47, 3, 20], status: 'OK'));
      await t.pump();
      await t.pump(const Duration(seconds: 2));
      expect(find.text('394'), findsNothing);
      expect(find.text('389,5'), findsNothing);
      expect(oldCalls, 2);
      expect(newCalls, 0);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('Leaving the page while waiting does not start the next read', (
    t,
  ) async {
    int calls = 0;
    await _open(t, (cmd) async {
      calls++;
      return _volts;
    });
    await _startVoltage(t);
    expect(calls, 1);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 2));
    expect(calls, 1);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'One battery page feeds all 96 cells, first and last stay aligned',
    (t) async {
      t.view.physicalSize = const Size(375, 750);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final calls = <String>[];
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EcuParameters(
              familyId: 'Lithium_Battery_Control',
              profile: '925',
              link: Object(),
              read: (request) async {
                calls.add(request);
                return (
                  bytes: [
                    0x61,
                    0x02,
                    for (int i = 0; i < 96; i++) ...[0x0F, i],
                    0,
                    0,
                    0,
                    0,
                  ],
                  status: 'OK',
                );
              },
            ),
          ),
        ),
      );
      for (int i = 0; i < 80 && _key('param-query').evaluate().isEmpty; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await t.pump(const Duration(milliseconds: 16));
      }
      await _filter(t, '2102');
      await _tap(t, 'select-all');
      await _tap(t, 'start-poll');
      await _tap(t, 'stop-poll');
      expect(calls, ['2102']);
      expect(find.text('Cell 01 Voltage'), findsOneWidget);
      expect(find.text('3840'), findsOneWidget);
      expect(find.text('mV'), findsWidgets);
      await t.scrollUntilVisible(
        find.text('Cell 96 Voltage'),
        510,
        scrollable: find.byType(Scrollable).first,
        maxScrolls: 20,
      );
      await t.pumpAndSettle();
      expect(find.text('3935'), findsOneWidget);
      expect(calls, ['2102']);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'An all-fields cycle yields to regular polling, can stop during a batch and does not enqueue more',
    (t) async {
      final calls = <String>[];
      await _open(t, (cmd) async {
        calls.add(cmd);
        return _noData;
      });
      await _tap(t, 'select-all');
      await _tap(t, 'start-poll');
      expect(calls.length, 6);
      await t.pump(const Duration(milliseconds: 120));
      expect(calls.length, 12);
      expect(calls.toSet().length, 12);
      await _tap(t, 'stop-poll');
      await t.pump(const Duration(seconds: 1));
      expect(calls.length, 12);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('Backgrounding stops without restarting when resumed', (t) async {
    final calls = <String>[];
    await _open(t, (cmd) async {
      calls.add(cmd);
      return _volts;
    });
    await _startVoltage(t);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pump(const Duration(seconds: 1));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump(const Duration(seconds: 1));
    expect(calls, ['221247']);
    expect(_key('resume-poll'), findsOneWidget);
  });
}
