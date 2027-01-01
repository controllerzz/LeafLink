/// VIN or Japanese domestic-market LEAF chassis number from VCM service 21 81.
/// Accept padding only at the edges, never between identifier characters.
abstract final class VehicleId {
  static final _padding = RegExp(r'^[\x00\x1b\x20\xff]+|[\x00\x1b\x20\xff]+$');
  static final _vin = RegExp(r'^[A-HJ-NPR-Z0-9]{17}$');
  static final _frame = RegExp(r'^(?:ZE1|ZE0|AZE0)-[0-9]{6}$');

  static String? decode(List<int> pdu) {
    if (pdu.length < 2 ||
        pdu[0] != 0x61 ||
        pdu[1] != 0x81 ||
        pdu.any((b) => b < 0 || b > 255)) {
      return null;
    }
    return normalize(String.fromCharCodes(pdu.skip(2)));
  }

  static String? normalize(Object? vin) {
    if (vin is! String) return null;
    final text = vin.replaceAll(_padding, '');
    // Do not turn non-ASCII lookalikes or Unicode case expansions into IDs.
    if (text.isEmpty || text.codeUnits.any((b) => b > 127)) return null;
    final id = text.toUpperCase();
    if (_frame.hasMatch(id)) return id.endsWith('-000000') ? null : id;
    if (!_vin.hasMatch(id) ||
        id.codeUnits.every((b) => b == id.codeUnitAt(0))) {
      return null;
    }
    return id;
  }
}
