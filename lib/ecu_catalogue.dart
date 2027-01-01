import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'i18n.dart';

typedef EcuAddress = ({String tx, String rx});

class EcuProfile {
  EcuProfile._(List row)
    : id = row[0],
      reference = row[1],
      label = row[2],
      routes = [
        for (final p in row[3]) (tx: p[0] as String, rx: p[1] as String),
      ],
      probe = row[4];
  final String id, label, probe;
  // Every profile using these part-number probes also defines the
  // diagnostic version DID. It can be the only identification reply.
  List<String> get probes => [
    probe,
    if (probe == '22F187' || probe == '22F191') '22F1A0',
  ];
  // Detected on the car from the two CONSULT logs only.
  final bool reference;
  final List<EcuAddress> routes;
}

class EcuDefinition {
  EcuDefinition._(List row)
    : code = row[0],
      title = row[1],
      english = row[2],
      detail = row[3],
      source = row[4],
      profiles = List<String>.from(row[5]),
      conditional = row[6];
  final String code, title, english, detail, source;
  final bool conditional;
  final List<String> profiles;
  bool applies(String profile) =>
      profiles.isEmpty || profiles.contains(profile);
  String get description {
    if (LeafLanguage.isEnglish && english.isNotEmpty && english != '—') {
      return english;
    }
    return title.isEmpty || title == '—' ? english : title;
  }

  bool matches(String term) =>
      '$code $title $english $detail'.toUpperCase().contains(term);
}

class EcuFamily {
  EcuFamily._(List row, List definitions)
    : id = row[0],
      short = row[1],
      name = row[2],
      profiles = [for (final p in row[3]) EcuProfile._(p)],
      dictionary = [for (final p in definitions) EcuDefinition._(p)] {
    profiles.sort(
      (a, b) => a.reference == b.reference ? 0 : (a.reference ? -1 : 1),
    );
  }
  final String id, short, name;
  final List<EcuProfile> profiles;
  final List<EcuDefinition> dictionary;
  late final routes = <EcuAddress>{for (final p in profiles) ...p.routes}
      .toList();
  List<EcuProfile> variants(EcuAddress address) => [
    for (final p in profiles)
      if (p.routes.contains(address)) p,
  ];
  late final _codes = _index();
  Map<String, List<EcuDefinition>> _index() {
    final codes = <String, List<EcuDefinition>>{};
    for (final d in dictionary) {
      (codes[d.code] ??= []).add(d);
    }
    return codes;
  }

  List<EcuDefinition> lookup(EcuFault fault, String profile) {
    // Never use another group's name, or invent a subtype for a base DTC.
    final exact = <EcuDefinition>[], generic = <EcuDefinition>[];
    for (final key in [fault.code, fault.base]) {
      final rows = _codes[key];
      if (rows == null) continue;
      for (final d in rows) {
        if (!d.applies(profile) || d.conditional && fault.status & 9 == 0) {
          continue;
        }
        (key == fault.code ? exact : generic).add(d);
      }
    }
    // Full Russian text in the service manual often expands a very short
    // display label. Do not silently substitute a different battery variant.
    final full = exact.where((e) => e.source == 'ESM' && e.detail.isEmpty);
    return [...full, ...exact.where((e) => !full.contains(e)), ...generic];
  }
}

class EcuCatalogue {
  EcuCatalogue._(this.families);
  final List<EcuFamily> families;
  late final routes = [
    for (final width in [3, 8])
      for (final f in families)
        for (final a in f.routes)
          if (a.tx.length == width) a,
  ];
  late final owners = {
    for (final f in families)
      for (final r in f.routes) r: f,
  };
  static Future<EcuCatalogue>? _instance;
  static Future<EcuCatalogue> load() => _instance ??= _read();
  static Future<EcuCatalogue> _read() async {
    try {
      final bytes = await rootBundle.load('assets/ecu_catalogue.json.gz');
      return await compute(unpack, Uint8List.sublistView(bytes));
    } catch (_) {
      _instance = null;
      rethrow;
    }
  }

  static EcuCatalogue unpack(Uint8List bytes) {
    final data = jsonDecode(utf8.decode(gzip.decode(bytes)));
    return EcuCatalogue._([
      for (final row in data[0]) EcuFamily._(row, data[1][row[0]]),
    ]);
  }
}

String ecuByte(int n) => n.toRadixString(16).padLeft(2, '0').toUpperCase();

class EcuFault {
  const EcuFault(this.base, this.subtype, this.rawStatus, this.supported);
  final String base;
  final int subtype, rawStatus, supported;
  String get code => '$base-${ecuByte(subtype)}';
  int get status => rawStatus & supported;
  bool get active => status & 1 != 0;
  bool get incompleteOnly => status & 0xAF == 0;
  String get label => active
      ? 'Активная'
      : status & 2 != 0
      ? 'В этом цикле'
      : status & 4 != 0
      ? 'Ожидает подтверждения'
      : status & 8 != 0
      ? 'Подтверждена'
      : status & 32 != 0
      ? 'В памяти'
      : status & 128 != 0
      ? 'Запрошен индикатор'
      : 'Проверка не завершена';
  List<String> get flags => [
    if (active) 'Проверка не пройдена',
    if (status & 2 != 0) 'Сбой в этом цикле',
    if (status & 4 != 0) 'Ожидает подтверждения',
    if (status & 8 != 0) 'Ошибка подтверждена',
    if (status & 16 != 0) 'Нет результата после сброса',
    if (status & 32 != 0) 'Был сбой после сброса',
    if (status & 64 != 0) 'Проверка в цикле не завершена',
    if (status & 128 != 0) 'Запрошен индикатор',
  ];
}

/// 59 02, status availability mask, zero or more 3-byte DTCs + status.
/// Only a complete and interpretable positive reply can produce green.
class EcuCodes {
  EcuCodes._(this.supported, this.faults, this.incomplete);
  final int supported, incomplete;
  final List<EcuFault> faults;
  static EcuCodes? parse(List<int>? data) {
    if (data == null ||
        data.length < 3 ||
        data[0] != 0x59 ||
        data[1] != 2 ||
        (data.length - 3) % 4 != 0 ||
        data.any((b) => b < 0 || b > 255)) {
      return null;
    }
    final mask = data[2];
    if (mask & 0xAF == 0) return null;
    final codes = <String, EcuFault>{};
    int incomplete = 0;
    for (int i = 3; i < data.length; i += 4) {
      final hi = data[i];
      final prefix = 'PCBU'[hi >> 6];
      final base = '$prefix${ecuByte(hi & 63)}${ecuByte(data[i + 1])}';
      final fault = EcuFault(base, data[i + 2], data[i + 3], mask);
      if (fault.status == 0 ||
          hi == 0 && data[i + 1] == 0 && data[i + 2] == 0 ||
          hi == 255 && data[i + 1] == 255 && data[i + 2] == 255) {
        return null;
      }
      if (fault.incompleteOnly) {
        incomplete++;
        continue;
      }
      final previous = codes[fault.code];
      if (previous != null && previous.status != fault.status) return null;
      codes[fault.code] = fault;
    }
    return EcuCodes._(mask, codes.values.toList(), incomplete);
  }
}
