part of 'session.dart';

// One extra read per cycle at most. Fetch all selected fields from the
// same reply and reuse automatic polls before borrowing any adapter time.
class _TripPoll {
  List<TripChannel> channels = const [];
  int cursor = 0;
  LeafQuery speed = LeafQuery.speed;
  int _nextSpeed = 0, _misses = 0;
  DateTime? modeAt;
  bool get chargeModeDue {
    final at = modeAt;
    if (at == null) return true;
    final elapsed = DateTime.now().difference(at);
    return elapsed.isNegative || elapsed >= const Duration(seconds: 6);
  }

  final _slow = <(String, String)>{};
  bool canReuseTiming(TripChannel c) => !_slow.contains((c.tx, c.command));
  // Give a missed read its full timeout on its next turn, never retry
  // within the same cycle or slow down unrelated measurements.
  void slowDown(TripChannel c) => _slow.add((c.tx, c.command));
  void reset() {
    modeAt = null;
    _slow.clear();
    cursor = 0;
    speed = LeafQuery.speed;
    _nextSpeed = _misses = 0;
  }

  bool speedDue(int tick) => tick >= _nextSpeed;
  void speedResult(BatteryRun run, int tick, bool valid) {
    if (valid) {
      _misses = 0;
      return;
    }
    run.missSpeed();
    speed = speed == LeafQuery.speed ? LeafQuery.preciseSpeed : LeafQuery.speed;
    if (++_misses >= 2) _nextSpeed = tick + 5;
  }

  TripChannel? next(Set<(String, String)> served) {
    final groups = <(String, String), TripChannel>{};
    for (final c in channels) {
      groups[(c.tx, c.command)] = c;
    }
    if (groups.isEmpty) return null;
    final entries = groups.entries.toList();
    for (var i = 0; i < entries.length; i++) {
      final item = entries[cursor++ % entries.length];
      if (!served.contains(item.key)) return item.value;
    }
    return null;
  }

  void record(
    BatteryRun run,
    String tx,
    String cmd,
    DateTime at,
    List<int>? bytes,
  ) {
    // READY count uses exactly two data bytes. Match the startup counter.
    if (tx == '797' &&
        cmd == '221201' &&
        bytes != null &&
        (bytes.length != 5 || bytes[3] == 255 && bytes[4] == 255)) {
      bytes = null;
    }
    for (final c in channels) {
      if (c.tx == tx && c.command == cmd) {
        run.addChannel(c, at, c.decode(bytes));
      }
    }
  }
}

extension _TripChannelStore on LeafSession {
  Future<void> _restoreChannels() async {
    final file = File('${log!.directory.path}/trip-channels.json');
    if (!await file.exists()) return;
    try {
      _tripPoll.channels = await TripChannel.restoreSelection(
        jsonDecode(await file.readAsString()),
      );
    } on Exception {
      _event('Поездка', 'Не удалось загрузить параметры графиков', error: true);
    }
  }
}
