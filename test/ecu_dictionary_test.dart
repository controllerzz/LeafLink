import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/ecu_catalogue.dart';
import 'package:leaf_link/ecu_dictionary.dart';

final _book = EcuCatalogue.unpack(
  File('assets/ecu_catalogue.json.gz').readAsBytesSync(),
);

Future<void> _show(WidgetTester t, {String? family, String? profile}) async {
  t.view.physicalSize = const Size(320, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      home: EcuDictionary(
        catalogue: _book,
        family: family == null
            ? null
            : _book.families.firstWhere((f) => f.id == family),
        profile: profile,
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> _search(WidgetTester t, String query) async {
  await t.enterText(find.byType(TextField), query);
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, Finder item) async {
  await t.ensureVisible(item);
  await t.tap(item);
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}

void main() {
  testWidgets('A variant from the manual keeps its power rating and scope', (
    t,
  ) async {
    await _show(t, family: 'TBD_OBC', profile: '927');
    await _search(t, 'B2840-01');
    await _tap(t, find.byKey(const ValueKey('dtc-TBD_OBC-B2840-01')));
    expect(find.text('ESM 6 кВт'), findsOneWidget);
    expect(find.text('Профиль 928'), findsNothing);
    expect(find.text('Выбран профиль 927'), findsOneWidget);
    expect(find.text('Профиль не указан'), findsOneWidget);
  });

  testWidgets('A single result presents distinct CONSULT and ESM definitions', (
    t,
  ) async {
    await _show(t);
    final insulation = find.byKey(const ValueKey('dtc-HCM-P0AA6-1A'));
    for (final q in [
      'p0aa6-1a',
      'p0aa61a',
      'Р0АА6 1А',
      'VCM изоляция тяговой',
      'EV/HEV insulation_deterioration_diagnosis_1',
    ]) {
      await _search(t, q);
      expect(insulation, findsOneWidget, reason: q);
    }
    await _tap(t, insulation);
    expect(find.text('Тип неисправности FTB   0x1A'), findsOneWidget);
    expect(find.text('Профиль 1036'), findsOneWidget);
    expect(find.text('ESM'), findsOneWidget);
    expect(find.text('CONSULT'), findsOneWidget);
    expect(
      find.textContaining('EN   HV battery voltage system isolation'),
      findsWidgets,
    );
  });
  testWidgets('Conditional zero subtype belongs only to its own profile', (
    t,
  ) async {
    await _show(t, family: 'TBDAVM', profile: '1050');
    await _search(t, 'C1A00-00');
    expect(find.text('В справочнике нет совпадений'), findsOneWidget);
    await _tap(t, find.text('Профиль 1050'));
    await _tap(t, find.text('Профиль 720'));
    await _tap(t, find.byKey(const ValueKey('dtc-TBDAVM-C1A00-00')));
    expect(find.text('Тип неисправности FTB   0x00'), findsOneWidget);
    expect(find.textContaining('Бит 0 или 3'), findsOneWidget);
    expect(find.text('Выбран профиль 720'), findsOneWidget);
    expect(find.text('TBDCONTROL_UNITABNORMAL'), findsOneWidget);
  });
  testWidgets('Unspecified FTB never matches an explicit subtype', (t) async {
    await _show(t, profile: '1040');
    await _search(t, 'C1A2E-00');
    expect(find.text('В справочнике нет совпадений'), findsOneWidget);
    await _search(t, 'C1A2E');
    await _tap(t, find.byKey(const ValueKey('dtc-ADAS_sub-C1A2E')));
    expect(find.text('EvUtil'), findsOneWidget);
    expect(find.text('Тип неисправности FTB   не указан'), findsOneWidget);
  });
  testWidgets(
    'Leaving a family releases the profile filter and allows a different ECU',
    (t) async {
      await _show(t, family: 'TBDAVM', profile: '720');
      await _search(t, 'P0AA6-1A');
      expect(find.text('В справочнике нет совпадений'), findsOneWidget);
      await _tap(t, find.text('AVM'));
      await _tap(t, find.text('Все блоки'));
      expect(find.byKey(const ValueKey('dtc-HCM-P0AA6-1A')), findsOneWidget);
      await _tap(t, find.byTooltip('Очистить поиск'));
      await t.drag(find.byType(CustomScrollView), const Offset(0, -550));
      await t.pumpAndSettle();
      await _tap(t, find.byTooltip('К поиску'));
      expect(
        t.widget<TextField>(find.byType(TextField)).focusNode?.hasFocus,
        isTrue,
      );
    },
  );
}
