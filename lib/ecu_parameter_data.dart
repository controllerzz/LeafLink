import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'vehicle.dart';

part 'ecu_english.dart';

/// Definitions come from the offline CONSULT export. No measurements, source
/// paths, executable expressions or script content are included in these assets.
typedef _Json = Map<String, dynamic>;

class EcuParameter {
  EcuParameter._(this._data, this.references, this._family, this._profile);
  final String _family, _profile;
  bool belongsTo(String family, String profile) =>
      family == _family && profile == _profile;
  final _Json _data;
  final List<Map<String, String>> references;
  String get name => _data['name'] as String;
  String get english => _data['en'] as String? ?? '';
  String get key => _data['key'] as String;
  String get category => _data['category'] as String;
  String get field => _data['field'] as String;
  String get unit => _data['unit'] as String? ?? '';
  String? get unverifiedUnit => _data['unverifiedUnit'] as String?;
  String get formula => _data['formula'] as String? ?? '';
  String get states => _data['states'] as String? ?? '';
  String get wire => _data['wire'] as String? ?? '';
  String get request => _data['request'] as String? ?? '';
  String get service => _data['sid'] as String? ?? '';
  String get identifier => _data['identifier'] as String? ?? '';
  int get copies => _data['copies'] as int? ?? 1;
  bool get identification => category.startsWith('Идентификация');
  bool get hasDecoder => _data['op'] != null;
  late final String command = request.replaceAll(' ', '');
  late final bool readable =
      _allowed.hasMatch(command) && command == '$service$identifier';
  static final _allowed = RegExp(r'^(?:21[0-9A-F]{2}|22[0-9A-F]{4})$');

  static const _idLabels = {
    'SUPPLIER #': 'Номер поставщика',
    'DIAG ID': 'Идентификатор диагностики',
    'HARDWARE #': 'Номер оборудования',
    'SOFTWARE #': 'Номер ПО',
    'MANUFACTURE': 'Изготовитель',
    'OTHER SYSTEM': 'Прочие системы',
    'CALIB #': 'Номер калибровки',
    'EDITION #': 'Редакция',
    'Номер детали ECU': 'Номер детали блока',
    'SERIAL #': 'Серийный номер',
    '_MANUFACTURE_ID': 'Код изготовителя',
    '_MANUFACTURE_ID_DC': 'Код изготовителя DC',
    '_DIAG_ID': 'Идентификатор диагностики',
    '_DIAG_ID_DC': 'Идентификатор диагностики DC',
    '_EDITION_NUMBER_DC': 'Редакция DC',
    '_Manufacturer_Identification_Code_Reprog': 'Код изготовителя',
    '_No__of_Reprogrammed_Reprog': 'Число перепрограммирований',
    '_CRC_Reprog': 'Контрольная сумма',
    '_Supplier_Number_Reprog': 'Номер поставщика',
    '_RESPONSE': 'Ответ блока',
  };

  String _title() {
    if (_data['label'] case final String label) return label;
    if (identification) {
      final label = _idLabels[name.replaceFirst(RegExp(r'^\*'), '')];
      if (label != null) return label;
    }
    if (name == 'НЕИЗ' || name.startsWith('_')) {
      if (english.isNotEmpty && english != 'UNKNOWN') return english;
      return field.replaceAll('_', ' ').trim();
    }
    return name;
  }

  late final String title = _title();
  late final String englishTitle = _englishName(this);
  late final String shortTitle = englishTitle.replaceFirst(
    'High Voltage Battery ',
    'HV Battery ',
  );

  /// Aliases in the identification catalogue can read exactly the same bytes
  /// with the same conversion. Never merge by display name alone.
  late final String tableIdentity = jsonEncode([
    command,
    englishTitle,
    _data['op'],
    states,
    unit,
    if (!hasDecoder) ...[key, field],
  ]);
  // One CONSULT freeze frame labels target power in newtons. Its original
  // bytes and source formula stay accessible, never display a guessed unit.
  bool get _inconsistentUnit =>
      unverifiedUnit != null || (field == '_Target_power' && unit == 'Н');
  late final String tableUnit = _inconsistentUnit || _data['op']?[3] == 'hex'
      ? ''
      : _tableUnit(unit);
  late final String _terms = [
    title,
    englishTitle,
    shortTitle,
    name,
    english,
    field,
    key,
    command,
    identifier,
    unit,
    tableUnit,
    formula,
  ].map(normalize).join(' ');
  static final _spaces = RegExp(r'[\s_.\-−]+');
  static String normalize(String s) =>
      s.toLowerCase().replaceAll('ё', 'е').replaceAll(_spaces, '');
  bool matches(String query) {
    final q = normalize(query);
    return _terms.contains(q.startsWith('0x') ? q.substring(2) : q);
  }

  // Part numbers and versions first, even on profiles with hundreds of
  // service fields. Keep source order within each priority.
  int get priority {
    if (!identification || !hasDecoder) return 4;
    if (name == 'Номер детали ECU' && command == '22F012') return 0;
    if (command == '2183' || command.startsWith('22F1')) {
      if (name == 'Номер детали ECU' || command == '22F187') return 0;
      if (name.contains('SOFTWARE') ||
          name.contains('HARDWARE') ||
          command == '22F18C') {
        return 1;
      }
      return 2;
    }
    return 3;
  }

  bool positive(List<int> pdu) {
    if (!readable ||
        pdu.length <= command.length ~/ 2 ||
        pdu.length > 4095 ||
        pdu.any((b) => b < 0 || b > 255)) {
      return false;
    }
    for (int i = 0; i < command.length; i += 2) {
      final expected = int.parse(command.substring(i, i + 2), radix: 16);
      if (pdu[i ~/ 2] != expected + (i == 0 ? 0x40 : 0)) return false;
    }
    return true;
  }

  // Identification, freeze frames, raw strings and diagnostic records
  // are not live numeric measurements.
  late final bool chartable =
      category == 'Параметр CONSULT' &&
      readable &&
      !_inconsistentUnit &&
      const {'signed', 'unsigned'}.contains(_data['op']?[3]);

  double? chartValue(List<int> pdu) {
    if (!chartable || !positive(pdu)) return null;
    final op = _data['op'] as List;
    final start = command.length ~/ 2 + (op[0] as int);
    final size = op[2] as int;
    final end = start + ((size + 7) ~/ 8);
    if (start < 0 || end > pdu.length || size <= 0) return null;
    return _number(op, pdu.sublist(start, end))?.toDouble();
  }

  static num? _number(List op, List<int> bytes) {
    final bit = op[1] as int, size = op[2] as int;
    int raw = 0;
    for (final byte in bytes) {
      raw = (raw << 8) | byte;
    }
    raw = (raw >> bit).toUnsigned(size);
    if (op[3] == 'signed') raw = raw.toSigned(size);
    final value = raw * (op[4] as num) + (op[5] as num);
    return value.isFinite ? value : null;
  }

  String? decode(List<int> pdu) {
    final result = _readValue(pdu);
    if (result == null) return null;
    return result.numeric && unit.isNotEmpty
        ? '${result.value} $unit'
        : result.value;
  }

  /// Keep states and ASCII / hexadecimal identifiers intact. A text value
  /// can contain whitespace, digits or a suffix that looks like a unit.
  ({String value, String unit})? tableValue(List<int> pdu) {
    // The domestic ZE1 can send a short frame number with CAN padding.
    if (command == '2181' && englishTitle == 'VIN') {
      final id = VehicleId.decode(pdu);
      return id == null ? null : (value: id, unit: '');
    }
    final result = _readValue(pdu);
    if (result == null || _inconsistentUnit) return null;
    return (value: result.value, unit: result.numeric ? tableUnit : '');
  }

  /// D0 comes immediately after the service and echoed identifier.
  /// Only generated, unambiguous single-field layouts are decoded.
  ({String value, bool numeric})? _readValue(List<int> pdu) {
    final op = _data['op'] as List?;
    if (op == null || !positive(pdu)) return null;
    final start = command.length ~/ 2 + (op[0] as int);
    final size = op[2] as int;
    final end = start + ((size + 7) ~/ 8);
    if (start < 0 || end > pdu.length || size <= 0) return null;
    final bytes = pdu.sublist(start, end);
    switch (op[3]) {
      case 'hex':
        return (value: hex(bytes), numeric: false);
      case 'ascii':
      case 'utf8':
        while (bytes.isNotEmpty && bytes.last == 0) {
          bytes.removeLast();
        }
        try {
          final text =
              (op[3] == 'utf8' ? utf8.decode(bytes) : ascii.decode(bytes))
                  .trim();
          if (text.isEmpty || RegExp(r'[\x00-\x1f\x7f-\x9f]').hasMatch(text)) {
            return null;
          }
          return (value: '${op[4]}$text', numeric: false);
        } on FormatException {
          return null;
        }
      case 'signed':
      case 'unsigned':
        final value = _number(op, bytes);
        if (value == null) return null;
        final labels = <String>{};
        if (states.isNotEmpty) {
          for (final pair in states.split(' · ')) {
            final at = pair.indexOf(' = ');
            if (at <= 0 || num.tryParse(pair.substring(0, at)) != value) {
              continue;
            }
            final label = pair.substring(at + 3).trim();
            if (label.isNotEmpty) labels.add(label);
          }
        }
        if (labels.length == 1) {
          final label = switch (labels.single) {
            'ON' => 'Вкл',
            'OFF' => 'Выкл',
            final label => label,
          };
          return (value: label, numeric: false);
        }
        final formatted = value
            .toStringAsFixed(8)
            .replaceFirst(RegExp(r'\.?0+$'), '')
            .replaceFirst('.', ',');
        return (value: formatted, numeric: true);
      default:
        return null;
    }
  }

  static String hex(List<int> bytes) => bytes
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join(' ')
      .toUpperCase();
}

List<EcuParameter> _decode(
  ({Uint8List bytes, String id, String profile}) data,
) {
  final book = jsonDecode(utf8.decode(gzip.decode(data.bytes))) as _Json;
  if (book['family'] != data.id ||
      !(book['profiles'] as List).contains(data.profile)) {
    throw const FormatException('Неизвестный профиль');
  }
  final refs = book['references'] as _Json;
  final result = <EcuParameter>[];
  for (final row in (book['rows'] as List).cast<_Json>()) {
    if (!(row['profiles'] as List).contains(data.profile)) continue;
    result.add(
      EcuParameter._(
        row,
        [
          for (final ix in (row['ref'] as List? ?? const []))
            Map<String, String>.from(refs[ix.toString()] as Map),
        ],
        data.id,
        data.profile,
      ),
    );
  }
  return result;
}

Future<List<EcuParameter>> loadEcuParameters(
  String familyId,
  String profile,
) async {
  if (!RegExp(r'^[A-Za-z0-9_]+$').hasMatch(familyId)) {
    throw const FormatException('Неизвестный блок');
  }
  final bytes = await rootBundle.load('assets/ecu_params/$familyId.json.gz');
  return compute(_decode, (
    bytes: Uint8List.sublistView(bytes),
    id: familyId,
    profile: profile,
  ));
}
