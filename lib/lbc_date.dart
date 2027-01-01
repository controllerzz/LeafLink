import 'battery_run.dart';
import 'elm327.dart' show LeafQuery;
import 'ze1.dart';

/// Keep the candidate commissioning field separate from accounting estimates.
final class LbcDate {
  const LbcDate._(this.label, this.source);

  final String label;
  final String source;

  // Recheck stored pages if present, including scans saved before the clock
  // was decoded. A damaged page must not resurrect stale derived values.
  static Map<String, num> _read(BatteryRun run, LeafQuery query) {
    final hex = run.pages[query.request];
    if (hex == null) return run.values;
    if (hex.length != 2 * query.exactLength! ||
        hex.contains(RegExp('[^a-fA-F0-9]'))) {
      return const {};
    }
    return Ze1.decode(query, [
      for (var i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ]);
  }

  static LbcDate? commissioned(BatteryRun run) {
    const query = LeafQuery.commissioning;
    if (run.kind != RunKind.scan || !run.pages.containsKey(query.request)) {
      return null;
    }
    final data = _read(run, query);
    final year = data['commissioningYear'], month = data['commissioningMonth'];
    if (year is! int || month is! int) return null;
    final limit = run.start;
    if (year > limit.year || year == limit.year && month > limit.month) {
      return null;
    }
    return LbcDate._(
      '${month.toString().padLeft(2, '0')}.$year',
      'LBC 2163, формат ГГ ММ предположительный',
    );
  }

  /// A reset or storage can shift this estimate away from actual first use.
  static LbcDate? estimate(BatteryRun run) {
    if (run.kind == RunKind.manual) return null;
    final health = _read(run, LeafQuery.health);
    final elapsed = _read(run, LeafQuery.totals)['elapsedMin'];
    final sampled = Ze1.lbcSeconds(run.start);
    final clock = health['lbcClockSeconds'];
    // Allow a calendar-day offset between the car and the recording device.
    // An older clock can belong to a replayed recording.
    final hasClock =
        clock is int && clock >= _first && clock <= sampled + 86400;
    if (elapsed is int && elapsed > 0 && elapsed < 0xffffffff) {
      final result = _fromSeconds(
        (hasClock ? clock : sampled) - elapsed * 60,
        hasClock ? 'Оценка по счётчику LBC' : 'Оценка по дате замера',
      );
      if (result != null) return result;
    }

    // The model can cap an individual idle interval at 24 h. Use this
    // fallback only with the model's own timestamp from the same run.
    final days = health['modelDays'];
    if (!hasClock ||
        days == null ||
        !days.isFinite ||
        days <= 0 ||
        days * 86400 >= 0xffffffff) {
      return null;
    }
    return _fromSeconds(clock - (days * 86400).round(), 'Оценка по модели LBC');
  }

  // Reject dates before ZE1 and after the last valid six-bit calendar year.
  static const _first = (2017 - Ze1.lbcEpoch) * 365 * 86400;

  static LbcDate? _fromSeconds(int seconds, String source) {
    if (seconds < _first || seconds >= 63 * 365 * 86400) return null;
    final days = seconds ~/ 86400;
    final year = Ze1.lbcEpoch + days ~/ 365;
    final month =
        Ze1.lbcMonthStarts.lastIndexWhere((day) => day <= days % 365) + 1;
    return LbcDate._('${month.toString().padLeft(2, '0')}.$year', source);
  }
}
