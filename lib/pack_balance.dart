import 'dart:math' as math;

import 'pack_layout.dart';

/// Millivolts from one complete LBC frame. No values are carried between reads.
class PackBalance {
  factory PackBalance(PackLayout layout, List<int> cells) {
    if (cells.length != 96 || cells.any((v) => v < 1000 || v > 5000)) {
      return const PackBalance._();
    }

    final packMean = cells.reduce((a, b) => a + b) / cells.length;
    final spreads = <int, int>{}, deviations = <int, double>{};
    final left = _Range(), right = _Range(), front = _Range(), rear = _Range();
    var peak = 0;
    for (final m in layout.modules) {
      final values = cells.getRange(m.start - 1, m.end);
      final min = values.reduce(math.min);
      final max = values.reduce(math.max);
      spreads[m.id] = max - min;
      peak = math.max(peak, max - min);
      deviations[m.id] = values.reduce((a, b) => a + b) / m.count - packMean;

      // Top view, nose up. On the 40 kWh layout both decks of each
      // stacked pair stay together, and the rear row splits six per side.
      final center = m.box.center;
      (center.dx < 512 ? left : right).include(min, max);
      (center.dy < 880 ? front : rear).include(min, max);
    }
    final worst = [
      for (final e in spreads.entries)
        if (peak > 0 && e.value == peak) e.key,
    ]..sort();
    return PackBalance._(
      spreads: spreads,
      deviations: deviations,
      peak: peak,
      worst: List.unmodifiable(worst),
      left: left.spread,
      right: right.spread,
      front: front.spread,
      rear: rear.spread,
    );
  }

  const PackBalance._({
    this._spreads = const {},
    this._deviations = const {},
    this.peak,
    this.worst = const [],
    this.left,
    this.right,
    this.front,
    this.rear,
  });

  final Map<int, int> _spreads;
  final Map<int, double> _deviations;
  final int? peak;
  final List<int> worst;

  /// Extrema across all groups on that side, including different modules.
  final int? left, right, front, rear;
  bool get available => peak != null;
  int? spread(int moduleId) => _spreads[moduleId];
  double? deviation(int moduleId) => _deviations[moduleId];
}

class _Range {
  int? _min, _max;

  void include(int low, int high) {
    _min = math.min(_min ?? low, low);
    _max = math.max(_max ?? high, high);
  }

  int? get spread => _min == null ? null : _max! - _min!;
}
