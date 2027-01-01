import 'elm327.dart';

/// One ELM transaction at a time. A slow reply consumes the time budget
/// of the current cycle, never queues another poll behind it.
class OverviewCadence {
  static const target = Duration(milliseconds: 650);
  final Stopwatch _clock = Stopwatch()..start();
  final _cells = _Intervals();
  final _voltage = _Intervals();
  final _current = _Intervals();
  int _cursor = 0;
  int _badFrames = 0;
  int _nextRelayTick = 0;
  bool _relayAnswered = false;
  int? _modeTick;
  Duration _modeAt = Duration.zero;
  bool _modeSlot = false;
  int _lastCycleMs = 0;
  int _localCycles = 0;
  int _electricalLimit = 1;
  // Give two consecutive bad cycles one full-length ELM timeout. Holding
  // ATST96 for every subsequent command can cost seconds per cycle on BLE.
  // Don't keep re-entering recovery for an unsupported 2102.
  bool get fast => _badFrames != 2;

  // Defer optional route switches during a brief outage, but keep the
  // user-selected isolation source and keep rotating auxiliary PIDs if
  // cell pages remain unavailable for longer.
  bool deferAuxiliary(bool damaged) => !fast || (damaged && _badFrames < 2);

  bool checkRelay(int tick) => tick >= _nextRelayTick;

  void relayReply(int tick, {required bool received}) {
    // A single lost frame on a previously working 2103 should not cost
    // fifteen future isolation samples. Store eligibility only, never the
    // actual contactor bits, which must be fresh in the same cycle.
    _nextRelayTick = tick + (received || _relayAnswered ? 1 : 15);
    _relayAnswered = received;
  }

  // The trip to 797 and back includes six adapter commands. When the
  // battery reads alone already consume a large part of a second, read
  // another 96-group snapshot before leaving 79B.
  bool get refreshBeforeSwitch => _sinceCells(220);

  // The temperature page alone takes 120–180 ms on a Viecar. Once
  // the serial round trip is this long, split the LBC work with 2102.
  bool get refreshAfterTemperature => _sinceCells(100);

  bool _sinceCells(int milliseconds) {
    final at = _cells.last;
    return fast &&
        at != null &&
        (_clock.elapsed - at).inMilliseconds >= milliseconds;
  }

  void cellsReceived() => _cells.add(_clock.elapsed);

  void electricalReceived(LeafQuery query) {
    if (query == LeafQuery.battery12Volts) _voltage.add(_clock.elapsed);
    if (query == LeafQuery.battery12Amps) _current.add(_clock.elapsed);
  }

  String? get summary => _cells.report('2102');
  List<String> get auxSummaries => [
    ?_voltage.report('221103'),
    ?_current.report('221183'),
  ];

  // Use elapsed time on slower links and a cycle cap on faster ones.
  // An unsupported DID also consumes its slot rather than being retried
  // on every pack reading.
  void chargeModeAttempt(int tick) {
    _modeTick = tick;
    _modeAt = _clock.elapsed;
  }

  void resetChargeMode() => _modeTick = null;

  /// Shorten only the optional VCM part of subsequent cycles if the serial
  /// link is saturated. Rotate instead of starving the last sensor.
  List<LeafQuery> electrical({
    required bool vcm,
    required int tick,
    bool checkCharge = false,
  }) {
    final previous = _modeTick;
    final due =
        checkCharge &&
        (previous == null ||
            tick - previous >= 5 ||
            _clock.elapsed - _modeAt >= const Duration(seconds: 4));
    // Reserve an existing optional slot. Retain the displaced sensor at
    // the head of the queue, even with a one-DID budget on a slow bridge.
    final limited = vcm
        ? _lastCycleMs > 825 && tick % 3 != 0
        : _localCycles > 0;
    if (!vcm && _localCycles > 0) _localCycles--;
    if (limited && !due) return const [];
    final signals = LeafQuery.electrical.toList(growable: false);
    final result = <LeafQuery>[if (due) LeafQuery.chargeMode];
    final budget = limited ? 1 : _electricalLimit;
    _modeSlot = due && budget == 1;
    while (result.length < budget) {
      result.add(signals[_cursor]);
      _cursor = (_cursor + 1) % signals.length;
    }
    return result;
  }

  void finish(
    Duration elapsed, {
    required bool damaged,
    required bool electrical,
  }) {
    _lastCycleMs = elapsed.inMilliseconds;
    _badFrames = damaged ? _badFrames + 1 : 0;
    if (!electrical) return;
    // Give the displaced PID a turn before the next charge-mode deadline.
    if (_lastCycleMs > 925) _localCycles = _modeSlot ? 1 : 3;
    _modeSlot = false;
    if (_lastCycleMs > 855 && _electricalLimit > 1) {
      _electricalLimit = (_electricalLimit + 1) ~/ 2;
    } else if (_lastCycleMs < 650 &&
        _cells.samples.length > 1 &&
        _electricalLimit < LeafQuery.electrical.length) {
      _electricalLimit++;
    }
  }

  static Duration pause(Duration elapsed, Duration period) =>
      elapsed < period ? period - elapsed : Duration.zero;
}

/// Count successful readings only. Misses increase the measured interval.
class _Intervals {
  Duration? last;
  final samples = <int>[];

  void add(Duration at) {
    final previous = last;
    last = at;
    if (previous == null) return;
    if (samples.length == 30) samples.removeAt(0);
    samples.add((at - previous).inMilliseconds);
  }

  String? report(String command) {
    if (samples.isEmpty) return null;
    final average = samples.reduce((a, b) => a + b) / samples.length;
    final max = samples.reduce((a, b) => a > b ? a : b);
    return 'Интервалы $command (${samples.length})  Среднее ${average.round()} мс, макс. $max мс, последний ${samples.last} мс';
  }
}
