import 'electrical.dart';
import 'temperature.dart';
import 'elm327.dart' show LeafQuery;

/// Decodes one complete, unpadded ISO-TP reply. Offsets start at the positive
/// service byte (0x61 or 0x62). Community mappings and the 5SF1B data format. See LBC-5SF1B.md.
///
/// https://github.com/philipkocanda/canair/tree/main/profiles/nissan-leaf-ze1-ev/ecus
/// https://github.com/dalathegreat/Battery-Emulator/pull/2955
/// https://github.com/OBDb/Nissan-Leaf/tree/main/tests/test_cases/2019/commands
/// https://github.com/OBDb/Nissan-Leaf/tree/main/tests/test_cases/2020/commands
abstract final class Ze1 {
  static const lbcYears = [1, 2, 3, 5, 8];
  static const packLength = 53;

  // 5SF1B 19656 and 6A10E use 365-day years and the table at FD2C4.
  // The year offset is inferred from dated ZE1 captures. The clock marks
  // the latest model update, never production or installation.
  static const lbcEpoch = 2015;
  static const lbcMonthStarts = [
    0,
    31,
    59,
    90,
    120,
    151,
    181,
    212,
    243,
    273,
    304,
    334,
  ];

  static int lbcSeconds(DateTime date) {
    final days =
        (date.year - lbcEpoch) * 365 +
        lbcMonthStarts[date.month - 1] +
        date.day -
        1;
    return days * 86400 + date.hour * 3600 + date.minute * 60 + date.second;
  }

  static int? _modelClock(List<int> bytes) {
    final year = bytes[160], month = bytes[161], day = bytes[162];
    final hour = bytes[163], minute = bytes[164], second = bytes[165];
    if (year < 2 ||
        year >= 63 ||
        month < 1 ||
        month > 12 ||
        day < 1 ||
        day > 31 ||
        hour > 23 ||
        minute > 59 ||
        second > 59) {
      return null;
    }
    // UTC keeps the six calendar fields independent of the phone's zone.
    final date = DateTime.utc(
      lbcEpoch + year,
      month,
      day,
      hour,
      minute,
      second,
    );
    if (date.day != day) return null;
    return lbcSeconds(date);
  }

  // LBC 5SF1B and VCM DID 124F both return a 10-bit Vpp amplitude code.
  // The R5F72531D calibration in lbc_resist.txt and vcm_resist.txt is
  // piecewise linear in volts and kΩ.
  static const _isolationCurve = <(double, double)>[
    (1.495, 10),
    (2.879, 230),
    (2.918, 240),
    (2.957, 250),
    (2.994, 260),
    (3.030, 270),
    (3.064, 280),
    (3.118, 300),
    (3.388, 400),
    (3.587, 500),
    (3.740, 600),
    (3.861, 700),
    (3.959, 800),
    (4.040, 900),
    (4.107, 1000),
    (4.768, 10000),
  ];

  static double? isolationVolts(int raw) =>
      raw < 0 || raw >= 0x03ff ? null : raw * 5 / 1024;

  static double? isolationMegaohms(int raw) {
    final voltage = isolationVolts(raw);
    if (voltage == null) return null;
    if (voltage <= _isolationCurve.first.$1) {
      return _isolationCurve.first.$2 / 1000;
    }
    for (var i = 1; i < _isolationCurve.length; i++) {
      final (v1, r1) = _isolationCurve[i];
      if (voltage > v1) continue;
      final (v0, r0) = _isolationCurve[i - 1];
      final t = (voltage - v0) / (v1 - v0);
      return (r0 + t * (r1 - r0)) / 1000;
    }
    return _isolationCurve.last.$2 / 1000;
  }

  static Map<String, num> decode(LeafQuery query, List<int> bytes) {
    final (length, prefix) = switch (query) {
      LeafQuery.totals => (380, const [0x61, 0x65]),
      LeafQuery.milestones => (622, const [0x61, 0x67]),
      LeafQuery.decreases => (7, const [0x61, 0x69]),
      LeafQuery.counter => (7, const [0x61, 0x0c]),
      LeafQuery.pack => (packLength, const [0x61, 0x01]),
      LeafQuery.isolation => (79, const [0x61, 0x05]),
      LeafQuery.vcmIsolation => (5, const [0x62, 0x12, 0x4f]),
      LeafQuery.energy => (90, const [0x61, 0x0b]),
      LeafQuery.contactors => (28, const [0x61, 0x03]),
      LeafQuery.cells => (198, const [0x61, 0x02]),
      LeafQuery.temperatures => (31, const [0x61, 0x04]),
      LeafQuery.health => (331, const [0x61, 0x61]),
      LeafQuery.commissioning => (4, const [0x61, 0x63]),
      LeafQuery.usage => (120, const [0x61, 0x62]),
      LeafQuery.speed => (4, const [0x62, 0x11, 0x02]),
      LeafQuery.preciseSpeed => (5, const [0x62, 0x12, 0x1a]),
      LeafQuery.odometer => (6, const [0x62, 0x0e, 0x01]),
      LeafQuery.ac => (5, const [0x62, 0x12, 0x05]),
      LeafQuery.dc => (5, const [0x62, 0x12, 0x03]),
      // These have their own length and service checks.
      LeafQuery.vin ||
      LeafQuery.battery12Volts ||
      LeafQuery.battery12Amps ||
      LeafQuery.vcmVolts ||
      LeafQuery.chargeMode ||
      LeafQuery.acPower ||
      LeafQuery.motorPower => (bytes.length, const <int>[]),
    };
    final values = <String, num>{};
    if (bytes.length != length || bytes.any((b) => b < 0 || b > 255)) {
      return values;
    }
    for (var i = 0; i < prefix.length; i++) {
      if (bytes[i] != prefix[i]) return values;
    }
    int u16(int i) => (bytes[i] << 8) | bytes[i + 1];
    int u24(int i) => (bytes[i] << 16) | u16(i + 1);
    int u32(int i) => (u16(i) << 16) | u16(i + 2);

    void readIsolation(int offset) {
      final raw = u16(offset);
      final megaohms = isolationMegaohms(raw);
      if (megaohms == null) return;
      values['isolation'] = raw;
      // Schema 1 stores resistance in kΩ, including existing manual entries.
      values['resistance'] = megaohms * 1000;
    }

    void count(String key, int index) {
      final raw = u16(index);
      if (raw != 0xffff) values[key] = raw;
    }

    switch (query) {
      // CONSULT HCM 1036: PR2540 = D0 km/h, PR2574 = BE16 × 0.1 km/h.
      case LeafQuery.speed:
        if (bytes[3] != 0xff) values['speed'] = bytes[3];
      case LeafQuery.preciseSpeed:
        final tenths = u16(3);
        if (tenths < 2550) values['speed'] = tenths / 10;
      case LeafQuery.counter:
        // 5SF1B layout. The big-endian counter saturates at 0xFFFFFE.
        // Larger values (including 0xFFFFFFFF) cannot be interpreted with
        // this layout. A separate flag precedes the counter in the reply.
        final counter = u32(3);
        if (counter > 0xfffffe) return values;
        values['lbcCounter'] = counter;
        if (bytes[2] <= 1) values['lbcFlag'] = bytes[2];
      case LeafQuery.isolation:
        readIsolation(26);
      case LeafQuery.vcmIsolation:
        readIsolation(3);
      case LeafQuery.pack:
        readIsolation(24);
        // 5SF1B converts this signed mA field to the 1DB signal by /500
        // (0.5 A units). Positive is input. Reject other page layouts.
        if (bytes.skip(2).every((b) => b == 0)) return values;
        final voltage = u16(20);
        final auxiliary = u16(22);
        final current = u32(8);
        final soc = u24(33);
        final capacity = u24(37);
        if (voltage >= 10000 && voltage <= 45000) {
          values['volts'] = voltage / 100;
        }
        // LBC auxiliary supply voltage is independent of the adapter's ATRV.
        if (auxiliary > 6000 && auxiliary < 20000) {
          values['auxVolts'] = auxiliary / 1000;
        }
        // Keep this reading distinct from the health page's capacity.
        if (capacity > 10000 && capacity <= 2000000) {
          values['packAh'] = capacity / 10000;
          // 5SF1B shares its capacity word with 2161. Only fall back to
          // this layout if the complete 32-bit value also fits.
          if (bytes[36] == 0) values['ah'] = capacity / 10000;
        }
        // 5SF1B 0x2fc24 and 0x30932 both use the same Hx word.
        final hx = u16(30);
        if (hx > 0 && hx <= 20000) values['hx'] = hx / 100;
        final amps = current.toSigned(32) / 1000;
        if (current != 0xffffffff && amps.abs() <= 600) {
          values['amps'] = amps;
        }
        if (soc <= 1000000) values['soc'] = soc / 10000;
      case LeafQuery.health:
        // Hx is also available on 2161. Avoid inferring
        // SOH from a capacity ratio with a pack-specific reference value.
        final hx = u16(2);
        final soh = u16(4);
        final capacity = u32(14);
        if (hx > 0 && hx <= 20000) values['hx'] = hx / 100;
        if (soh > 0 && soh <= 10000) values['soh'] = soh / 100;
        if (capacity > 10000 && capacity <= 2000000) {
          values['ah'] = capacity / 10000;
        }
        // Fixed point model. A matching SOH alone is insufficient to
        // recognise this layout, so verify both independent equations.
        final cycling = u16(195), calendar = u16(197);
        final base = u16(148), correction = u16(158).toSigned(16);
        if (cycling <= 10000 &&
            calendar <= 10000 &&
            (10000 - cycling - calendar).clamp(0, 10000) == base &&
            (base + correction).clamp(1, 10000) == soh) {
          values['cycling'] = cycling / 100;
          values['calendar'] = calendar / 100;
          values['sohBase'] = base / 100;
          values['sohCorrection'] = correction / 100;
          final clock = _modelClock(bytes);
          if (clock != null) values['lbcClockSeconds'] = clock;
          final age = u32(150), update = u32(154), equivalent = u32(179);
          if (age > 0 && age != 0xffffffff) {
            values['modelDays'] = age / 86400;
            if (update <= age && age - update <= 90 * 86400) {
              values['correctionDays'] = (age - update) / 86400;
            }
            if (equivalent != 0xffffffff) {
              values['equivalentDays'] = equivalent / 86400;
            }
          }
        }
      case LeafQuery.energy:
        // 5SF1B 30598..305F8. A930 is stored in 0.01 Wh. The tail of
        // this specific reply is all 0xFF (307AA..307E4). Do not apply
        // this conversion to other leaf group-0B formats.
        final raw = u32(10);
        if (raw <= 6214900 &&
            bytes[8] == 255 &&
            bytes.skip(51).every((v) => v == 255)) {
          values['lbcEnergyAtStart'] = raw / 100000;
        }
      case LeafQuery.contactors:
        // 5SF1B 2FF24..2FF56, byte 27 bits 1 (RLYP) and 3 (BTONFN).
        // Both must agree. These are control/status signals, not a physical
        // test of the relay contacts. Reject blank replies or other formats.
        final high = u16(12), low = u16(14), flags = bytes[27];
        if (high > 5000 || low < 1000 || low > high || flags > 15) return {};
        final mask = flags & 0x0a;
        if (mask == 0 || mask == 10) values['relayState'] = mask == 10 ? 1 : 0;
      case LeafQuery.cells:
        // The final four bytes describe pack/bus voltage, not extra cells.
        int min = 5001, max = 0, minNo = 0, maxNo = 0, sum = 0, count = 0;
        for (var i = 0; i < 96; i++) {
          final mv = u16(2 + 2 * i);
          if (mv < 1000 || mv > 5000) continue;
          values['cell$i'] = mv;
          count++;
          sum += mv;
          // Use one-based cell numbers on screen. Keep the first tie.
          if (mv < min) {
            min = mv;
            minNo = i + 1;
          }
          if (mv > max) {
            max = mv;
            maxNo = i + 1;
          }
        }
        if (count == 96) {
          values['delta'] = max - min;
          values['cellMin'] = min;
          values['cellMinNo'] = minNo;
          values['cellMax'] = max;
          values['cellMaxNo'] = maxNo;
          values['cellMean'] = sum / count;
        }
        // Two independent readings from the page. A disconnected bus can
        // have a much lower voltage than the sum reported for the cells.
        final sumVoltage = u16(194);
        final busVoltage = u16(196);
        if (sumVoltage >= 10000 && sumVoltage <= 45000) {
          values['cellSumVolts'] = sumVoltage / 100;
        }
        if (busVoltage > 0 && busVoltage <= 45000) {
          values['busVolts'] = busVoltage / 100;
        }
      case LeafQuery.temperatures:
        return Temperature.decode(bytes);
      case LeafQuery.vin:
        // Identity is kept outside numeric pages and exported diagnostics.
        return {};
      case LeafQuery.battery12Volts:
      case LeafQuery.battery12Amps:
      case LeafQuery.vcmVolts:
      case LeafQuery.chargeMode:
      case LeafQuery.acPower:
      case LeafQuery.motorPower:
        return Electrical.decode(query.request, bytes);
      case LeafQuery.commissioning:
        // 5SF1B 31356 returns a separate word. Packed BCD is provisional.
        int? bcd(int byte) {
          final tens = byte >> 4, units = byte & 15;
          return tens > 9 || units > 9 ? null : tens * 10 + units;
        }
        final year = bcd(bytes[2]), month = bcd(bytes[3]);
        if (year != null &&
            year >= 17 &&
            month != null &&
            month >= 1 &&
            month <= 12) {
          final now = DateTime.now();
          if (2000 + year > now.year ||
              (2000 + year == now.year && month > now.month)) {
            return values;
          }
          values['commissioningYear'] = 2000 + year;
          values['commissioningMonth'] = month;
        }
      case LeafQuery.usage:
        count('ac', 2);
        count('dc', 4);
        count('dcSubset', 6);
        // ZE1 has an additional counter ahead of the first histogram.
        // T edges: 35,40,45,50,55,60,65 °C. SOC: 20,30,40,50,60,70,85 %.
        // A peak is not an end-of-charge sample. Tables have no dates.
        const tables = {
          'driveStart': 8,
          'chargeStart': 24,
          'drivePeak': 40,
          'chargePeak': 56,
          'driveSoc': 72,
          'chargeSoc': 88,
          'signalSoc': 104,
        };
        for (final entry in tables.entries) {
          for (var bin = 0; bin < 8; bin++) {
            count('${entry.key}$bin', entry.value + 2 * bin);
          }
        }
      case LeafQuery.decreases:
        final km = u32(3);
        // Both independently saturate. 0xff is a valid saturated count.
        if (km <= 999999 && km >= bytes[2] && (bytes[2] == 0) == (km == 0)) {
          values['dropCount'] = bytes[2];
          values['dropKm'] = km;
        }
      case LeafQuery.totals:
        if (bytes.skip(2).every((v) => v == 0) ||
            bytes.skip(2).every((v) => v == 255)) {
          return values;
        }
        // 5SF1B 19970..199AC, saturating count, once per LBC session
        // with HV positive relay active. Includes charging sessions.
        values['hvRelaySessions'] = u16(378);
        for (final (name, offset) in const [
          ('lbcKm', 18),
          ('driveMin', 358),
          ('specialMin', 362),
          ('dcMin', 366),
          ('acMin', 370),
          ('elapsedMin', 374),
        ]) {
          final raw = u32(offset);
          if (raw != 0xffffffff) values[name] = raw;
        }
        // Q32 fixed-point means in 5SF1B. Absolute power cannot
        // distinguish recuperation from output. Keep this experimental.
        for (final (mode, offset) in const [
          ('drive', 2),
          ('special', 6),
          ('dc', 10),
        ]) {
          final mean = u32(offset), minutes = values['${mode}Min'];
          if (mean > 0 &&
              mean != 0xffffffff &&
              minutes != null &&
              minutes > 0) {
            values['${mode}MeanKw'] = mean * 125 / 0x100000000;
          }
        }
        if (values['dcMeanKw'] != null) {
          values['dcEstimateKwh'] = values['dcMeanKw']! * values['dcMin']! / 60;
        }
        // Integral of current, including sign, not an energy meter.
        for (final (name, offset) in const [
          ('driveNetAh', 334),
          ('specialAh', 338),
        ]) {
          if (u32(offset) != 0xffffffff) {
            values[name] = u32(offset).toSigned(32) / 3600;
          }
        }
      case LeafQuery.milestones:
        // Firmware 1C524 uses offsets from the LBC's elapsed minutes, not
        // calendar dates. 1C82C subtracts ALL earlier interval totals.
        // SOH and Hx, in contrast, are snapshots at the interval end.
        var steps = 0;
        var contiguous = true;
        for (var i = 0; i < lbcYears.length; i++) {
          final year = lbcYears[i];
          final hx = u16(462 + 2 * i), soh = u16(612 + 2 * i);
          final hasSoh = soh > 0 && soh <= 10000;
          final hasHx = hx > 0 && hx <= 20000;
          // 1B7CA..1B914 pre-fill every unused slot with 100% in BOTH
          // health fields and zeros in all interval counters. A genuine
          // 100% reading can coexist with activity, even without mileage.
          final unused =
              hx == 10000 &&
              soh == 10000 &&
              const [
                2,
                12,
                22,
                32,
                42,
                442,
                452,
                472,
                482,
                492,
                502,
                512,
                522,
              ].every((base) => u16(base + 2 * i) == 0) &&
              const [
                532,
                552,
                572,
                592,
              ].every((base) => u32(base + 4 * i) == 0);
          if ((!hasSoh && !hasHx) || unused) {
            contiguous = false;
            continue;
          }
          if (hasSoh) values['sohY$year'] = soh / 100;
          if (hasHx) values['hxY$year'] = hx / 100;
          final distance = u16(42 + 2 * i);
          if (distance == 0xffff || steps + distance >= 0xffff) {
            contiguous = false;
          } else {
            values['kmY$year'] = distance * 64 / 10;
            steps += distance;
            if (contiguous) values['sumKmY$year'] = steps * 64 / 10;
          }
          count('dcY$year', 442 + 2 * i);
          count('dcSubsetY$year', 452 + 2 * i);
          // 5SF1B, 1C5F0 / 1C84C / 1CCD6. A step is 720000 A·s.
          // Interval net charge is rounded, not total battery throughput.
          final drive = u16(472 + 2 * i);
          if (drive < 0xffff) values['driveNetAhY$year'] = drive * 200;
          final special = u16(482 + 2 * i).toSigned(16);
          if (special > -32768 && special < 32767) {
            values['specialAhY$year'] = special * 200;
          }
          for (final (name, offset) in const [
            ('driveMin', 532),
            ('specialMin', 552),
            ('dcMin', 572),
            ('acMin', 592),
          ]) {
            final raw = u32(offset + 4 * i);
            if (raw != 0xffffffff) values['${name}Y$year'] = raw;
          }
        }
      case LeafQuery.odometer:
        // Instrument cluster km, not a battery odometer.
        final km = u24(3);
        if (km <= 999999) values['odo'] = km;
      case LeafQuery.ac:
        count('vcmAc', 3);
      case LeafQuery.dc:
        count('vcmDc', 3);
    }
    return values;
  }
}
