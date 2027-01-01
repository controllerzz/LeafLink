/// Read-only VCM data, request 797, response 79A. See the 2020 vectors in
/// https://github.com/OBDb/Nissan-Leaf/tree/main/tests/test_cases/2020/commands
/// The optional 1247 layout comes from the supplied VCM decoder, not those
/// vectors. A missing VCM voltage never invalidates a fresh LBC measurement.
abstract final class Electrical {
  // Only signals polled by the standard electrical rotation. Charge mode
  // is a separate, on-demand VCM observation.
  static const keys = <String>{
    'battery12Volts',
    'battery12Amps',
    'acWatts',
    'motorWatts',
    'vcmVolts',
    'acAmpsEstimate',
    'inverterAmpsEstimate',
  };

  // Same plausibility bounds as the ZE1 LBC decoder.
  static bool _validVolts(num? v) => v != null && v >= 100 && v <= 450;
  static const _maxAmps = 600;
  static const _maxMotorWatts = 450 * _maxAmps;

  /// PDU includes the 62 xx xx prefix, without CAN headers, PCI or padding.
  /// In particular the 7-byte legacy 1146 response uses a different scale.
  static Map<String, num> decode(String request, List<int> pdu) {
    if (pdu.any((b) => b < 0 || b > 255)) return {};
    switch ((request, pdu)) {
      case ('22114E', [0x62, 0x11, 0x4e, final mode]):
        // ZE1 VCM 114E, OBDb LEAF_CHARGE_MODE. Zero means no active
        // charging, not unplugged. 1 = AC L1, 2 = AC L2, 3 = quick DC.
        return mode <= 3 ? {'chargeMode': mode} : {};
      case ('221103', [0x62, 0x11, 0x03, final raw]):
        final volts = raw * 0.08;
        return volts > 6 && volts < 20 ? {'battery12Volts': volts} : {};
      case ('221183', [0x62, 0x11, 0x83, final hi, final lo]):
        // Positive is charging, like the LBC traction battery current.
        final raw = (hi << 8) | lo;
        return raw == 0xffff ? {} : {'battery12Amps': raw.toSigned(16) / 256};
      case ('221261', [0x62, 0x12, 0x61, final raw]):
        // VCM estimate for A/C. 1151 also includes PTC and is not equivalent.
        return raw == 0xff ? {} : {'acWatts': raw * 50};
      case ('221146', [0x62, 0x11, 0x46, final hi, final lo]):
        final watts = ((hi << 8) | lo) * 40;
        return watts <= _maxMotorWatts ? {'motorWatts': watts} : {};
      case ('221247', [0x62, 0x12, 0x47, final hi, final lo]):
        final raw = (hi << 8) | lo;
        final volts = raw / 2;
        return raw != 0x03ff && _validVolts(volts) ? {'vcmVolts': volts} : {};
      default:
        return {};
    }
  }

  /// Returns only the derived estimates. Pass one fresh polling batch, never
  /// values accumulated across batches. These are HV-side power equivalents.
  static Map<String, num> calculate(Map<String, num> data) {
    final vcm = data['vcmVolts'];
    final volts = _validVolts(vcm) ? vcm : data['volts'];
    if (volts == null || !_validVolts(volts)) return {};
    final ac = data['acWatts'], motor = data['motorWatts'];
    final amps = data['amps'];
    return {
      if (ac != null && ac >= 0 && ac <= 254 * 50) 'acAmpsEstimate': ac / volts,
      // 1146 does not reliably report regeneration on newer Leaf models.
      // Require a simultaneous discharge, including when motor power is zero.
      if (amps != null &&
          amps < 0 &&
          amps >= -_maxAmps &&
          motor != null &&
          motor >= 0 &&
          motor <= volts * _maxAmps)
        'inverterAmpsEstimate': motor / volts,
    };
  }
}
