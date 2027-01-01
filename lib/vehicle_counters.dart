import 'battery_run.dart';
import 'elm327.dart';

/// One-shot counters in the ZE1 catalogue. SBW 963 calls this field
/// "(TBD)IGN ON number of times", so show it separately as provisional.
/// Never add 21 02 from SBW to the LBC page map (same local ID as cells).
Future<void> readVehicleCounters(
  ElmClient client,
  BatteryRun run,
  bool Function() active,
) async {
  for (final (tx, rx, pdu, prefix, key, width, bodyLength) in const [
    ('797', '79A', '221201', [0x62, 0x12, 0x01], 'readyCount', 2, 2),
    // SBW 963 has D0..D30 in this record. D0..D2 form the counter.
    ('79D', '7BD', '2102', [0x61, 0x02], 'ignitionCount', 3, 31),
  ]) {
    if (!active()) return;
    if (EcuCommand.routes[tx] != rx) continue;
    final result = await client.exchangeEcu(
      EcuCommand.read(tx, rx, pdu),
      stillActive: active,
    );
    if (!active()) return;
    final bytes = result.bytes;
    if (bytes == null ||
        bytes.length != prefix.length + bodyLength ||
        !prefix.indexed.every((entry) => bytes[entry.$1] == entry.$2)) {
      continue;
    }
    final value = bytes
        .skip(prefix.length)
        .take(width)
        .fold<int>(0, (a, b) => a * 256 + b);
    if (value == (1 << (width * 8)) - 1) continue;
    run.add(DateTime.now(), {key: value});
  }
}
