import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/ecu_catalogue.dart';
import 'package:leaf_link/ecu_parameter_data.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<EcuParameter> vcm, battery;
  setUpAll(() async {
    vcm = await loadEcuParameters('HCM', '1036');
    battery = await loadEcuParameters('Lithium_Battery_Control', '925');
  });

  test('English names and both source labels stay searchable', () {
    final voltage = vcm.singleWhere((p) => p.key == 'PR2581');
    expect(voltage.englishTitle, 'High Voltage Battery Voltage');
    expect(voltage.matches('напряжение тяговой батареи'), isTrue);
    expect(voltage.matches('high voltage battery'), isTrue);
    expect(voltage.matches('221247'), isTrue);
    final relay = vcm.singleWhere((p) => p.key == 'ET01562');
    expect(relay.englishTitle, 'HV+ Main Contactor');
    expect(relay.matches('main contactor'), isTrue);
    expect(relay.matches('HV P main relay active'), isTrue);
    expect(relay.matches('главный контактор'), isTrue);
    expect(
      vcm.singleWhere((p) => p.key == 'PR2580').englishTitle,
      'High Voltage Battery SOC',
    );
    final temperatures = battery
        .where(
          (p) =>
              p.command == '2104' &&
              p.englishTitle.startsWith('Battery Temperature'),
        )
        .map((p) => p.englishTitle);
    expect(
      temperatures,
      unorderedEquals([for (int i = 1; i <= 4; i++) 'Battery Temperature $i']),
    );
  });

  test('Separate value and unit without changing the existing decoder', () {
    final voltage = vcm.singleWhere((p) => p.key == 'PR2581');
    const data = [0x62, 0x12, 0x47, 3, 11];
    expect(voltage.tableValue(data), (value: '389,5', unit: 'V'));
    expect(voltage.decode(data), '389,5 V');
    expect(voltage.tableValue([0x62, 0x12, 0x47, 0, 0]), (
      value: '0',
      unit: 'V',
    ));
    expect(voltage.tableValue([0x62, 0x12, 0x47, 0]), isNull);
    expect(voltage.tableValue([0x62, 0x12, 0x48, 3, 11]), isNull);
    final current = battery.singleWhere((p) => p.key == 'PR4136');
    final pdu = ByteData(53)
      ..setUint16(0, 0x6101)
      ..setInt32(8, -12345);
    expect(current.tableValue(pdu.buffer.asUint8List()), (
      value: '-12,345',
      unit: 'A',
    ));
    final relay = vcm.singleWhere((p) => p.key == 'ET01562');
    expect(relay.tableValue([0x62, 0x13, 0x08, 1, 0]), (
      value: 'Вкл',
      unit: '',
    ));
    final ambiguous = battery.singleWhere((p) => p.key == 'PR4279');
    expect(ambiguous.tableValue([0x62, 0x14, 0x10, 0, 20]), isNull);
    expect(ambiguous.tableUnit, isEmpty);
    final targetPower = vcm.singleWhere((p) => p.key == 'PR2516');
    expect(targetPower.tableUnit, isEmpty);
    expect(targetPower.tableValue([0x62, 0x14, 0x0C, 0, 20]), isNull);
  });

  test('Cell names use the CONSULT number, units use Latin mV', () {
    final labels = battery.where(
      (p) => p.command == '2102' && p.englishTitle.startsWith('Cell '),
    );
    expect(
      labels.map((p) => p.englishTitle),
      unorderedEquals([
        for (int i = 1; i <= 96; i++)
          'Cell ${i.toString().padLeft(2, '0')} Voltage',
      ]),
    );
    final first = labels.singleWhere(
      (p) => p.englishTitle == 'Cell 01 Voltage',
    );
    expect(first.matches('mV'), isTrue);
    expect(first.matches('мВ'), isTrue);
    final pdu = [0x61, 0x02, 0x10, 0x00, ...List.filled(194, 0)];
    expect(first.tableValue(pdu), (value: '4096', unit: 'mV'));
    expect(first.decode(pdu), '4096 мВ');
  });

  test('Only identical identification fields share the same row', () {
    final part = battery.where(
      (p) =>
          p.command == '2183' &&
          p.hasDecoder &&
          p.englishTitle == 'ECU Part Number',
    );
    expect(part.length, 2);
    expect(part.map((p) => p.tableIdentity).toSet().length, 1);
    expect(part.first.tableValue([0x61, 0x83, ...ascii.encode('A B C')]), (
      value: '293A0-A B C',
      unit: '',
    ));
    final fields = vcm.where(
      (p) => p.command == '2181' && p.hasDecoder && p.identification,
    );
    expect(fields.map((p) => p.tableIdentity).toSet().length, 2);
    final vin = fields.singleWhere((p) => p.englishTitle == 'VIN');
    expect(
      vin.tableValue([
        0x61,
        0x81,
        ...ascii.encode('ZE1-203456'),
        ...List.filled(9, 0xff),
      ]),
      (value: 'ZE1-203456', unit: ''),
    );
    expect(vin.tableValue([0x61, 0x81, ...ascii.encode('ZE1-000000')]), isNull);
    final id = battery.singleWhere((p) => p.key == 'ID00176');
    expect(id.englishTitle, 'Diagnostic ID');
    expect(id.tableValue([0x61, 0x83, 0, 0, 0, 0, 0, 0x5a]), (
      value: '5A',
      unit: '',
    ));
  });

  test(
    'Every ECU profile includes nonempty English labels for all tables',
    () async {
      final c = EcuCatalogue.unpack(
        File('assets/ecu_catalogue.json.gz').readAsBytesSync(),
      );
      int profiles = 0;
      final wrong = RegExp(r'[А-Яа-яЁё]|^UNKNOWN$|^_|^\(TBD\)');
      for (final family in c.families) {
        for (final profile in family.profiles) {
          final rows = await loadEcuParameters(family.id, profile.id);
          final incorrect = rows.where(
            (p) =>
                p.englishTitle.trim().isEmpty || wrong.hasMatch(p.englishTitle),
          );
          expect(
            incorrect.map((p) => p.englishTitle),
            isEmpty,
            reason: '${family.id} ${profile.id}',
          );
          profiles++;
        }
      }
      expect(profiles, 146);
    },
  );
}
