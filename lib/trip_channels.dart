import 'ecu_catalogue.dart';
import 'ecu_parameter_data.dart';
import 'elm327.dart';
import 'ze1.dart';

/// A live channel must be created from a matching catalogue entry. Archived
/// labels are display-only and never become sources for CAN requests.
class TripChannel {
  static const int limit = 8;
  const TripChannel._(
    this.familyId,
    this.profileId,
    this.tx,
    this.rx,
    this.command,
    this.key,
    this.field,
    this.block,
    this.title,
    this.unit,
    this._parameter,
  );

  final String familyId,
      profileId,
      tx,
      rx,
      command,
      key,
      field,
      block,
      title,
      unit;
  final EcuParameter? _parameter;
  String get id => '$familyId/$profileId/$tx/$command/$key/$field';
  bool get live => _parameter != null;

  factory TripChannel.from(
    EcuFamily family,
    EcuAddress route,
    EcuProfile profile,
    EcuParameter parameter,
  ) {
    if (!parameter.chartable ||
        !family.profiles.contains(profile) ||
        !profile.routes.contains(route) ||
        !parameter.belongsTo(family.id, profile.id) ||
        EcuCommand.routes[route.tx] != route.rx) {
      throw ArgumentError('Invalid trip parameter');
    }
    return TripChannel._(
      family.id,
      profile.id,
      route.tx,
      route.rx,
      parameter.command,
      parameter.key,
      parameter.field,
      family.short,
      parameter.englishTitle,
      parameter.tableUnit,
      parameter,
    );
  }

  double? decode(List<int>? pdu) {
    if (pdu == null || !live) return null;
    // Apply the same frame and unavailable-value checks as the built-in
    // speed trace when this signal was also selected in the catalogue.
    if (tx == LeafQuery.speed.tx && unit == 'km/h') {
      for (final q in const [LeafQuery.speed, LeafQuery.preciseSpeed]) {
        if (command == q.request) {
          return Ze1.decode(q, pdu)['speed']?.toDouble();
        }
      }
    }
    return _parameter?.chartValue(pdu);
  }

  List<String> toJson() => [
    familyId,
    profileId,
    tx,
    rx,
    command,
    key,
    field,
    block,
    title,
    unit,
  ];

  static TripChannel? archived(Object? raw) {
    if (raw case [
      String family,
      String profile,
      String tx,
      String rx,
      String command,
      String key,
      String field,
      String block,
      String title,
      String unit,
    ]) {
      if (EcuCommand.routes[tx] == rx &&
          RegExp(r'^(?:21[0-9A-F]{2}|22[0-9A-F]{4})$').hasMatch(command) &&
          [family, profile, key, field, block, title, unit].every(
            (v) => v.length <= 256 && !v.contains(RegExp(r'[\x00-\x1f]')),
          )) {
        return TripChannel._(
          family,
          profile,
          tx,
          rx,
          command,
          key,
          field,
          block,
          title,
          unit,
          null,
        );
      }
    }
    return null;
  }

  /// Reload the parameter definition from the trusted app bundle. A saved
  /// descriptor cannot override an ECU address, command, formula or unit.
  static Future<List<TripChannel>> restoreSelection(Object? raw) async {
    if (raw is! List || raw.isEmpty) return const [];
    final catalog = await EcuCatalogue.load();
    final cache = <(String, String), List<EcuParameter>>{};
    final found = <String, TripChannel>{};
    for (final row in raw.take(limit)) {
      final saved = archived(row);
      if (saved == null) continue;
      final route = (tx: saved.tx, rx: saved.rx);
      final family = catalog.owners[route];
      if (family == null || family.id != saved.familyId) continue;
      final profile = family
          .variants(route)
          .where((p) => p.id == saved.profileId)
          .firstOrNull;
      if (profile == null) continue;
      final rows = cache[(family.id, profile.id)] ??= await loadEcuParameters(
        family.id,
        profile.id,
      );
      for (final p in rows) {
        if (p.key != saved.key ||
            p.field != saved.field ||
            p.command != saved.command ||
            !p.chartable) {
          continue;
        }
        final channel = TripChannel.from(family, route, profile, p);
        found[channel.id] = channel;
        break;
      }
    }
    return List.unmodifiable(found.values);
  }
}
