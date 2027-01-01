import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/ecu_catalogue.dart';
import 'package:leaf_link/ecu_map.dart';

final _ids = EcuCatalogue.unpack(
  File('assets/ecu_catalogue.json.gz').readAsBytesSync(),
).families.map((f) => f.id).toList();

List<EcuMarker> _markers({EcuMark? lbc}) => [
  for (final (index, id) in _ids.indexed)
    EcuMarker(
      id: id,
      label: 'Блок $id',
      state: lbc != null && id == 'LBC'
          ? lbc
          : EcuMark.values[index % EcuMark.values.length],
      faults: 2,
    ),
];

Widget _page(
  List<EcuMarker> items,
  ValueChanged<String> open, {
  double width = 288,
}) => MaterialApp(
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(1.7)),
      child: Center(
        child: SizedBox(
          width: width,
          child: ListView(
            children: [EcuMap(items: items, onOpen: open)],
          ),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('Each ZE1 family gets a distinct status and accessible zone', (
    t,
  ) async {
    final markers = _markers();
    expect(markers, hasLength(41));
    expect(
      markers.map((m) => ecuZoneLabel(m.id)),
      isNot(contains('Другие системы')),
    );
    for (final width in [258.0, 288.0, 364.0, 600.0]) {
      await t.pumpWidget(_page(markers, (_) {}, width: width));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      for (final m in markers) {
        final finder = find.byKey(ValueKey('ecu-dot-${m.id}'));
        final icon = t.widget<Icon>(finder);
        expect(icon.color, m.state.color);
        expect(icon.icon, m.state.icon);
      }
    }
  });

  testWidgets('The two rear radar zones open the correct side', (t) async {
    final opened = <String>[];
    await t.pumpWidget(_page(_markers(), opened.add));
    await t.tap(find.text('Радар Л'));
    await t.pumpAndSettle();
    await t.tap(find.text('Радар П'));
    await t.pumpAndSettle();
    expect(opened, ['SIDE_RADAR_LEFT', 'SIDE_RADAR_RIGHT']);
  });

  testWidgets('A marker on the vehicle opens the same zone as its label', (
    t,
  ) async {
    final opened = <String>[];
    await t.pumpWidget(_page(_markers(), opened.add));
    final box = t.getRect(find.byKey(const ValueKey('ecu-zone-diagram')));
    final leftRadar =
        box.topCenter + const Offset(-217, 1395) * (box.height / 1536);
    await t.tapAt(leftRadar);
    await t.pumpAndSettle();
    expect(opened, ['SIDE_RADAR_LEFT']);
    await t.tapAt(
      box.topCenter + const Offset(-139, 1016) * (box.height / 1536),
    );
    await t.pumpAndSettle();
    expect(find.text('Тяговая батарея'), findsOneWidget);
    await t.tap(find.text('Блок Lithium_Battery_Control'));
    await t.pumpAndSettle();
    expect(opened, ['SIDE_RADAR_LEFT', 'Lithium_Battery_Control']);
  });

  testWidgets('Open zone follows the scan before navigating', (t) async {
    final opened = <String>[];
    await t.pumpWidget(_page(_markers(lbc: EcuMark.scanning), opened.add));
    await t.tap(find.text('Батарея'));
    await t.pumpAndSettle();
    expect(find.text('Блок Lithium_Battery_Control'), findsOneWidget);
    expect(find.text('Блок LBC'), findsOneWidget);
    expect(opened, isEmpty);
    await t.pumpWidget(_page(_markers(lbc: EcuMark.fault), opened.add));
    await t.pumpAndSettle();
    expect(find.text('Кодов DTC  2'), findsOneWidget);
    await t.tap(find.text('Блок LBC'));
    await t.pumpAndSettle();
    expect(opened, ['LBC']);
    expect(find.text('Блок LBC'), findsNothing);
    expect(t.takeException(), isNull);
  });
}
