import 'dart:typed_data';

import 'battery_run.dart';

/// Each entry is one minute counter in 2165 or one day counter in 2167.
/// The four tables are independent views over overlapping periods.
enum LbcTimeTable {
  hotSoc(22, 52, 30),
  hot(142, 202, 9),
  coldSoc(178, 247, 30),
  cold(298, 397, 9);

  const LbcTimeTable(this.minuteOffset, this.dayOffset, this.count);
  final int minuteOffset, dayOffset, count;
  bool get withSoc => count == 30;

  // Signed temperature means truncate towards zero. Thresholds belong
  // to the next range. 5SF1B, FD579, FD064 and FD146.
  List<int> get thresholds => withSoc
      ? const [0, 11, 20, 27, 33, 38, 42, 46, 50]
      : const [0, 12, 22, 30, 37, 42, 46, 50];
  static const socLabels = ['<45', '45–84', '85+'];

  String range(int row) {
    final t = thresholds;
    if (row == 0) return '<0';
    if (row == t.length) return '${t.last}+';
    return '${t[row - 1]}–${t[row] - 1}';
  }
}

enum LbcTimeStatus { cumulative, closed, current, unknown }

class LbcTimePeriod {
  LbcTimePeriod._(this.observation, this.period, this.status, this._data);
  static const years = [0, 1, 2, 3, 5, 8];
  static const yearMinutes = 365 * 1440;
  final DateTime observation;
  final int? period;
  final LbcTimeStatus status;
  final ByteData _data;
  String get unit => period == null ? 'мин' : 'сут';
  String get request => period == null ? '2165' : '2167';
  String get title {
    final index = period;
    return index == null
        ? 'За всё время'
        : '${years[index]}–${years[index + 1]} г.';
  }

  int get limit => period == null ? 0xffffffff : 255;

  // The byte array is laid out as [period][temperature][SOC].
  List<int> values(LbcTimeTable table) => [
    for (int j = 0; j < table.count; j++)
      if (period == null)
        _data.getUint32(table.minuteOffset + 4 * j)
      else
        _data.getUint8(table.dayOffset + table.count * period! + j),
  ];

  bool earlierLimit(LbcTimeTable table) {
    for (int j = 0; j < (period ?? 0) * table.count; j++) {
      if (_data.getUint8(table.dayOffset + j) == 255) return true;
    }
    return false;
  }

  static ByteData? _page(String? hex, int length, int id) {
    if (hex == null ||
        hex.length != length * 2 ||
        hex.contains(RegExp('[^a-fA-F0-9]'))) {
      return null;
    }
    final bytes = Uint8List(length);
    for (int i = 0; i < length; i++) {
      bytes[i] = int.parse(hex.substring(2 * i, 2 * i + 2), radix: 16);
    }
    if (bytes[0] != 0x61 ||
        bytes[1] != id ||
        bytes.skip(2).every((b) => b == 255) ||
        bytes.skip(2).every((b) => b == 0)) {
      return null;
    }
    return ByteData.sublistView(bytes);
  }

  /// Pick the latest complete page for each request. Age for a partial
  /// period must be from the very same observation as the 2167 page.
  static List<LbcTimePeriod> fromRuns(List<BatteryRun> runs) {
    LbcTimePeriod? lifetime;
    List<LbcTimePeriod>? archive;
    final vin = runs.firstOrNull?.vin;
    final records =
        runs
            .where(
              (r) =>
                  r.kind != RunKind.manual &&
                  r.vin == vin &&
                  (r.pages.containsKey('2165') || r.pages.containsKey('2167')),
            )
            .toList()
          ..sort((a, b) => b.start.compareTo(a.start));
    for (final run in records) {
      final totals = _page(run.pages['2165'], 380, 0x65);
      if (totals != null) {
        lifetime ??= LbcTimePeriod._(
          run.start,
          null,
          LbcTimeStatus.cumulative,
          totals,
        );
      }
      if (archive == null) {
        final page = _page(run.pages['2167'], 622, 0x67);
        if (page != null) {
          archive = [];
          final rawAge = totals?.getUint32(374);
          final age = rawAge == 0 || rawAge == 0xffffffff ? null : rawAge;
          for (int i = 0; i < years.length - 1; i++) {
            if (age != null && age < years[i] * yearMinutes) break;
            final state = age == null
                ? LbcTimeStatus.unknown
                : age >= years[i + 1] * yearMinutes
                ? LbcTimeStatus.closed
                : LbcTimeStatus.current;
            final item = LbcTimePeriod._(run.start, i, state, page);
            // Empty time arrays alone are not evidence of a period. Conversely
            // a nonzero current slot can precede its SOH and Hx snapshots.
            if (LbcTimeTable.values.any(
              (table) => item.values(table).any((n) => n > 0),
            )) {
              archive.add(item);
            }
          }
        }
      }
      if (lifetime != null && archive != null) break;
    }
    return [?lifetime, ...?archive];
  }
}

/// A period reports minutes (2165) or complete days (2167). Keep aggregates
/// in that native unit until presentation so small durations are never lost.
typedef ThermalCount = ({int units, bool limited});

class ThermalDistribution {
  ThermalDistribution(this.period, this.table)
    : values = period.values(table),
      earlierLimit = period.earlierLimit(table);

  final LbcTimePeriod period;
  final LbcTimeTable table;
  final List<int> values;
  final bool earlierLimit;
  bool get days => period.period != null;
  bool get withSoc => table.withSoc;
  int get columns => withSoc ? 3 : 1;
  int get rows => table.thresholds.length + 1;
  List<int> get thresholds => table.thresholds.sublist(withSoc ? 4 : 3);
  late final ThermalCount total = _aggregate(0, values.length);
  bool get reliableShares => total.units > 0 && !total.limited && !earlierLimit;

  ThermalCount _aggregate(int start, int end, [int step = 1]) {
    var count = 0;
    var clipped = false;
    for (int i = start; i < end; i += step) {
      count += values[i];
      if (values[i] == period.limit) clipped = true;
    }
    return (units: count, limited: clipped);
  }

  ThermalCount bin(int i) => _aggregate(i, i + 1);
  ThermalCount row(int index) =>
      _aggregate(index * columns, (index + 1) * columns);

  // SOC bands partition the same time as the temperature rows.
  ThermalCount column(int index) {
    RangeError.checkValidIndex(index, values, 'index', columns);
    return _aggregate(index, values.length, columns);
  }

  /// No interpolation within bins. An unsupported request is not a zero.
  ThermalCount? exposure(int degrees, {bool highSoc = false}) {
    final boundary = table.thresholds.indexOf(degrees);
    if (boundary < 0 || (highSoc && !withSoc)) return null;
    final start = (boundary + 1) * columns;
    return highSoc
        ? _aggregate(start + 2, values.length, 3)
        : _aggregate(start, values.length);
  }

  double? fraction(ThermalCount n) =>
      reliableShares && !n.limited ? n.units / total.units : null;
  int minutes(ThermalCount n) => n.units * (days ? 1440 : 1);
}
