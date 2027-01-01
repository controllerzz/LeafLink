import 'dart:typed_data';

import 'battery_run.dart';
import 'elm327.dart' show LeafQuery;
import 'ze1.dart';

/// Original integer fields from the two validated replies in this run.
/// A previous scan, a manual reading or a derived value cannot supply them.
final class LbcCounters {
  const LbcCounters._({
    this.calendar,
    this.cycling,
    this.relay,
    this.equivalentSeconds,
    this.inputs,
  });

  /// Losses in hundredths of a percentage point.
  final int? calendar, cycling;

  /// HV relay sessions. 65535 is a saturated counter.
  final int? relay;
  final int? equivalentSeconds;

  /// Three raw model inputs in wire order, with no assigned physical units.
  final List<int>? inputs;

  factory LbcCounters.from(BatteryRun run) {
    if (run.kind == RunKind.manual) return const LbcCounters._();
    // Ze1 only emits both loss fields after checking the base and the
    // corrected SOH. Reading the original words avoids floating-point rounding.
    final health = _page(run, LeafQuery.health, const ['calendar', 'cycling']);
    final totals = _page(run, LeafQuery.totals, const ['hvRelaySessions']);
    final seconds = health?.getUint32(179);
    final raw = health == null
        ? null
        : [
            for (final offset in const [183, 187, 191])
              health.getUint32(offset),
          ];
    return LbcCounters._(
      calendar: health?.getUint16(197),
      cycling: health?.getUint16(195),
      relay: totals?.getUint16(378),
      equivalentSeconds: seconds == 0xffffffff ? null : seconds,
      inputs: raw == null || raw.contains(0xffffffff)
          ? null
          : List.unmodifiable(raw),
    );
  }

  static final _invalidHex = RegExp('[^a-fA-F0-9]');
  static ByteData? _page(BatteryRun run, LeafQuery query, List<String> keys) {
    final hex = run.pages[query.request];
    if (hex == null ||
        hex.length != 2 * query.exactLength! ||
        hex.contains(_invalidHex)) {
      return null;
    }
    final bytes = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    final decoded = Ze1.decode(query, bytes);
    return keys.every(decoded.containsKey) ? ByteData.sublistView(bytes) : null;
  }
}
