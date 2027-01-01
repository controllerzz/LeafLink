/// Four physical thermistor positions in the ZE1 LBC's 61 04 response.
/// Indices include both bytes of the positive diagnostic response header.
abstract final class Temperature {
  static const Set<String> keys = {
    't1',
    't2',
    't3',
    't4',
    'therm1',
    'therm2',
    'therm3',
    'therm4',
    'temp',
    'tempMin',
    'tempMax',
    'tempDelta',
  };

  static Map<String, num> decode(List<int> pdu) {
    final values = <String, num>{};
    if (pdu.length != 31 ||
        pdu[0] != 0x61 ||
        pdu[1] != 0x04 ||
        pdu.any((b) => b < 0 || b > 255)) {
      return values;
    }
    final readings = <int>[];
    for (var sensor = 1; sensor <= 4; sensor++) {
      final offset = 2 + 3 * (sensor - 1);
      final raw = (pdu[offset] << 8) | pdu[offset + 1];
      // 0xff as a temperature alone is a valid -1 °C. Test the ADC word.
      if (raw == 0 || raw == 0xffff) continue;
      final celsius = pdu[offset + 2].toSigned(8);
      if (celsius < -40 || celsius > 90) continue;
      values['t$sensor'] = celsius;
      values['therm$sensor'] = raw;
      readings.add(celsius);
    }

    // Retain partial diagnostics, but avoid reporting a battery-wide average
    // or spread from just one or two locations.
    if (readings.length >= 3) {
      readings.sort();
      values['temp'] = readings.reduce((a, b) => a + b) / readings.length;
      values['tempMin'] = readings.first;
      values['tempMax'] = readings.last;
      values['tempDelta'] = readings.last - readings.first;
    }
    return values;
  }
}
