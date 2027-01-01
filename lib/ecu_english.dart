part of 'ecu_parameter_data.dart';

// The export combines localized strings and engineering units. These are
// typographic aliases only, never scale or convert the measured value here.
String _tableUnit(String unit) => switch (unit) {
  'мВ' => 'mV',
  'мA' => 'mA',
  'км/ч' || 'KPH' => 'km/h',
  'MПa' => 'MPa',
  'кВт' => 'kW',
  'кОм' => 'kΩ',
  'Гц' => 'Hz',
  'м/с2' || 'm/s^2' => 'm/s²',
  'сек' || 'сек.' => 's',
  'мсек' => 'ms',
  'usec' || 'Мкс.' => 'µs',
  'мин.' || 'мин' || 'Min' || 'mn' => 'min',
  'часы' || 'час' || 'hour' => 'h',
  'дней' || 'день' => 'days',
  'месяц' => 'month',
  'бар' => 'bar',
  'Н' => 'N',
  'KN' => 'kN',
  'град.' || 'deg' => '°',
  'deg/s' => '°/s',
  'deg/s2' => '°/s²',
  'мрад' => 'mrad',
  'шаг' || 'ШАГ' => 'steps',
  'раз' || 'Сч' => 'count',
  'Циклы' => 'cycles',
  'пикс.' => 'px',
  'ед.' => 'units',
  'Лит' => 'L',
  'W/m^2' => 'W/m²',
  'мм3/ст' => 'mm³/st',
  // Source placeholders and instructions are not units.
  '?' || '-' || 'ПВМТ' || 'ID РЕГ ПЛ2' || 'мм3/' => '',
  _ when unit.startsWith('(TBD)') || unit.length > 16 => '',
  _ => unit,
};

const _measurementNames = <String, String>{
  'HIGH VOLTAGE BATTERY LEVEL': 'High Voltage Battery SOC',
  'BATT ELECTRIC CURRENT': 'High Voltage Battery Current',
  'BATTERY CURRENT (NARRW)': 'Battery Current (Narrow Range)',
  'BATTERY CURRENT (WIDE)': 'Battery Current (Wide Range)',
  '12V BATTERY CURRENT AVERAGE': 'Average 12V Battery Current',
  'TOTAL BATTERY VOLTAGE': 'Total Battery Voltage',
  'INTERNAL RESISTANCE': 'Internal Battery Resistance',
  'PRESENT FULL CAPACITY': 'Current Full Capacity',
  'GRADUAL CAP LOSS COEF': 'Gradual Capacity Loss Factor',
  'IR SEN SHORT PULSE': 'Insulation Sensor Signal',
  'IR SENSOR SIGNAL': 'Insulation Sensor Signal',
  'IR SENSOR SIGNAL P-P VOLTAGE': 'Insulation Sensor Peak-to-Peak Voltage',
  'QUICK CHG COUNT': 'DC Charge Count',
  'NORMAL CHG COUNT': 'AC Charge Count',
  'NORML CHRGE COUNTER': 'AC Charge Count',
  'QUICK CHARGE COUNTER': 'DC Charge Count',
  'INTEG Q/CHG TIME': 'Total DC Charge Time',
  'INTEG N/CHG TIME': 'Total AC Charge Time',
  'INTEGRATED READY TIME': 'Total READY Time',
  'BATTERY SERIAL NO': 'Battery Serial Number',
  'HV P MAIN RELAY ACTIVE': 'HV+ Main Contactor',
  'HV N MAIN RELAY ACTIVE': 'HV− Main Contactor',
  'HV P MAIN RELAY ACTIVE MONITOR': 'HV+ Main Contactor Feedback',
  'HV N MAIN RELAY ACTIVE MONITOR': 'HV− Main Contactor Feedback',
  'PLUS SIDE MAIN RLY STATUS': 'HV+ Main Contactor',
  'HV PRE CHARGE RELAY ACTIVE': 'Precharge Contactor',
  'HV PRE CHG RELAY ACTIVE MONITOR': 'Precharge Contactor Feedback',
  'QUICK CHARGE RELAY +': 'DC+ Charge Relay',
  'QUICK CHARGE RELAY −': 'DC− Charge Relay',
  'QUICK CHARGE RELAY -': 'DC− Charge Relay',
  'DC/DC CONV REQ VOLT': 'DC/DC Converter Target Voltage',
  'ESTMT PWR CNSM (A/C COMP)': 'Estimated A/C Compressor Power',
  'ESTMT PWR CNSM (PTC HEATER)': 'Estimated PTC Heater Power',
  'MOT REGENERABLE PWR MAX': 'Maximum Regenerative Motor Power',
  'AVAILABLE MOT OUTPUT MAX': 'Maximum Available Motor Output',
  'COOL FAN INTEG OPE TIME': 'Total Cooling Fan Run Time',
  'REGE TORQ LIMIT VAL (INVERTER)': 'Inverter Regenerative Torque Limit',
  'ODO OUTPUT': 'Odometer',
  'METER/M&A': 'Instrument Cluster',
  'MULTI AV': 'Multimedia',
  'LANE CAM': 'Lane Camera',
  'STRG': 'Steering',
  'BUSOFF DIAG': 'Bus-Off Diagnostics',
  'TRANSMIT DIAG': 'Transmission Diagnostics',
  'SIDE RADAR LEFT': 'Left Side Radar',
  'SIDE RADAR RIGHT': 'Right Side Radar',
  'VCM POWER SUPPLY (ACT)': 'VCM Supply Voltage',
  'W/P 1 CURRENT SPEED DUTY': 'Water Pump 1 Speed Duty',
  'F/S RELAY VOLTAGE': 'Fail-Safe Relay Voltage',
  'CHG CONNECTOR LOCK RELAY VOLT': 'Charge Connector Lock Relay Voltage',
  'CHG CONECTR LOCK ACTUATOR DUTY': 'Charge Connector Lock Actuator Duty',
  'CHG CONECTOR LOCK VOLT (TYPE2)': 'Type 2 Connector Lock Voltage',
  'POWER CONSUMPTION (A/C)': 'A/C Power',
  'POWER CONSUMPTION (AUXS)': 'Auxiliary Power',
  'PROTECTION CONTROL OPERATE HIST': 'Protection Control History',
  'CHARGEABLE PWR MAX': 'Maximum Charging Power',
  'ENABLE OBC OUTPUT POWER': 'Available Onboard Charger Power',
  'OBC OUTPUT POWER': 'Onboard Charger Output Power',
  'OBC OUT PWR': 'Onboard Charger Output Power',
  'CHARGER/PD MODULE': 'Onboard Charger / PDM',
  'MOTOR PWR LIMIT REQ (INVERTER)': 'Inverter Motor Power Limit Request',
  'PRESENT DIFFUSION RESISTANCE': 'Diffusion Resistance',
  '12V BATTERY VOLTAGE': '12V Battery Voltage',
  '12V BATTERY TEMPERATURE': '12V Battery Temperature',
  'THE NUMBER OF REMAINING SEGMENT': 'Remaining Segments',
};

const _bins = {
  'CHARG MODE HIGH TEMP': 'Peak Charging Temperature',
  'CHRG MODE START SOC': 'SOC at Charge Start',
  'CHRG MODE STRT TEMP': 'Temperature at Charge Start',
  'END OF CHARG SOC': 'SOC at Charge End',
  'RUN MODE HIG TEMP': 'Peak Driving Temperature',
  'RUN MODE START SOC': 'SOC at Drive Start',
  'RUN MODE START TEMP': 'Temperature at Drive Start',
};

const _identificationNames = <String, String>{
  'SUPPLIER #': 'Supplier Number',
  'DIAG ID': 'Diagnostic ID',
  'HARDWARE #': 'Hardware Number',
  'SOFTWARE #': 'Software Number',
  'MANUFACTURE': 'Manufacturer',
  'OTHER SYSTEM': 'Other System',
  'CALIB #': 'Calibration Number',
  'EDITION #': 'Edition Number',
  'ECU PART NUMBER': 'ECU Part Number',
  'SERIAL #': 'Serial Number',
  'SUPPLIER SOFTWARE #': 'Supplier Software Number',
  'SUPPLIER VERSION #': 'Supplier Version Number',
  'V.I.N': 'VIN',
  'VIN CODE': 'VIN',
  'VIN#': 'VIN',
  'HARDWARE PART NUMBER': 'Hardware Part Number',
};

const _fields = <String, String>{
  '_MANUFACTURE_ID': 'Manufacturer ID',
  '_MANUFACTURE_ID_DC': 'Manufacturer ID (DC)',
  '_DIAG_ID': 'Diagnostic ID',
  '_DIAG_ID_DC': 'Diagnostic ID (DC)',
  '_MANUFACTURER_IDENTIFICATION_CODE_REPROG': 'Manufacturer ID',
  '_NO__OF_REPROGRAMMED_REPROG': 'Reprogramming Count',
  '_CRC_REPROG': 'Reprogramming Checksum',
  '_SUPPLIER_NUMBER_REPROG': 'Supplier Number',
  '_ECUSERIALNUMBER': 'ECU Serial Number',
  '_LBC_SERIAL_ID': 'LBC Serial ID',
  '_RESPONSE': 'ECU Response',
  '_RAPID_CHARGE_TIMES_INTEGRATED_VALUE': 'DC Charge Count',
  '_USUALLY_THE_NUMBER_OF_TIMES_CHARGING_INTEGRATED_VALUE': 'AC Charge Count',
  '_RAPID_CHARGING_TIME_INTEGRATED_VALUE': 'Total DC Charge Time',
  '_NORMAL_CHARGING_TIME_INTEGRATED_VALUE': 'Total AC Charge Time',
};

const _words = <String, String>{
  'TEMP': 'Temperature',
  'TEMPERTURE': 'Temperature',
  'BTTERY': 'Battery',
  'BATT': 'Battery',
  'BAT': 'Battery',
  'CHG': 'Charge',
  'CHARG': 'Charge',
  'CHRG': 'Charge',
  'PWR': 'Power',
  'VOLT': 'Voltage',
  'RLY': 'Relay',
  'MAX': 'Maximum',
  'MIN': 'Minimum',
  'TRG': 'Target',
  'TORQ': 'Torque',
  'REQ': 'Request',
  'SEN': 'Sensor',
  'SENS': 'Sensor',
  'SPD': 'Speed',
  'GND': 'Ground',
  'SW': 'Switch',
  'SIG': 'Signal',
  'FRONT': 'Front',
  'REAR': 'Rear',
  'REGE': 'Regenerative',
  'MOT': 'Motor',
  'STRG': 'Steering',
  'W/P': 'Water Pump',
  'STRT': 'Start',
  'HIG': 'High',
  'DIAG': 'Diagnostic',
  'HIST': 'History',
  'CONV': 'Converter',
  'CONCTR': 'Connector',
  'CONECTR': 'Connector',
  'CONECTOR': 'Connector',
  'ACCEL': 'Accelerator',
  'AVG': 'Average',
};

const _acronyms = <String>{
  'AC',
  'DC',
  'CAN',
  'ECU',
  'EV',
  'HEV',
  'HV',
  'SOC',
  'SOH',
  'HVAC',
  'VIN',
  'ECM',
  'LBC',
  'VCM',
  'TCU',
  'BCM',
  'LED',
  'ABS',
  'ICC',
  'ADAS',
  'IPDM',
  'OBD',
  'OBC',
  'PTC',
  'SRS',
  'EPS',
  'DTC',
  'AVM',
  'VDC',
  'LIN',
  'CVT',
  'DLC',
  'READY',
  'NFC',
  'USB',
  'PID',
  'VSP',
  'GPS',
  'TPMS',
  'PWM',
  'RPM',
  'VVEL',
  'ICCID',
  'IMEI',
  'IMSI',
  'CRC',
  'ID',
  'ICPN',
  'TCS',
  'CVN',
  'ESC',
  'TBD',
  'ASCD',
  'CHMSL',
  'AEB',
  'NATS',
  'ECO',
  'EGR',
  'LKA',
  'PDM',
};

final _marker = RegExp(r'^(?:\*+|\((?:TBD|DEV)\)\s*)+', caseSensitive: false);
final _unitsInName = RegExp(
  r'\s*\((?:%|mV|V|A|kW|°C|km/h|rpm)\)$',
  caseSensitive: false,
);
final _cell = RegExp(r'^CELL VOLTAGE (\d+)$');
final _technicalName = RegExp(
  r'^(?:_*(?:RDB[CLDI]|DATA_|ATWS_RDB|MNEMO|DM\d*_|CID[0-9A-F]|MI_|ID\d|LID[0-9_])|.+(?:BITLENGTH|_BYTE_?\d))',
  caseSensitive: false,
);
final _separators = RegExp(r'[\s_]+');
final _camel = RegExp(r'([a-z])([A-Z])');
final _token = RegExp(r'[A-Za-z]+(?:/[A-Za-z]+)?');
final _nonLatin = RegExp(r'[А-Яа-яЁё]');

String _englishName(EcuParameter p) {
  final field = p.field.toUpperCase();
  final fallback =
      '${p.identification ? 'Identification Field' : 'Parameter'} ${p.key.replaceAll('_', ' ')}';
  if ((p.command == '2181' || p.command == '22F190') &&
      p._data['op']?[2] == 136) {
    return p._data['op']?[3] == 'hex' ? 'VIN (Hex)' : 'VIN';
  }
  if (_fields[field] case final String label) return label;
  var raw = p.english.trim();
  if (raw.isEmpty || raw.toUpperCase() == 'UNKNOWN') {
    raw = p.field;
    if (_technicalName.hasMatch(raw) ||
        raw.isEmpty ||
        _nonLatin.hasMatch(raw)) {
      return fallback;
    }
  }
  final name = raw
      .replaceFirst(_marker, '')
      .replaceFirst(_unitsInName, '')
      .replaceAll(_separators, ' ')
      .trim();
  final upper = name.toUpperCase();
  if (p.identification) {
    if (_identificationNames[upper] case final String title) return title;
  }
  if (_cell.firstMatch(upper) case final match?) {
    return 'Cell ${match[1]} Voltage';
  }
  if (p.command == '2162') {
    final at = upper.lastIndexOf(' ');
    if (at > 0) {
      final label = _bins[upper.substring(0, at)];
      if (label != null) return '$label (Bin ${upper.substring(at + 1)})';
    }
  }
  final title =
      _measurementNames[upper] ??
      name.replaceAllMapped(_camel, (m) => '${m[1]} ${m[2]}').replaceAllMapped(
        _token,
        (m) {
          final word = m[0]!, code = word.toUpperCase();
          if (_words[code] case final String expanded) return expanded;
          if (_acronyms.contains(code)) return code;
          if (word == code && (word.length <= 3 || code.contains('/'))) {
            return code;
          }
          return code[0] + code.substring(1).toLowerCase();
        },
      );
  if (title.isEmpty || _nonLatin.hasMatch(title)) return fallback;
  if (field.contains('_CRRNT')) return '$title (Current)';
  if (field.contains('_PRSNT')) return '$title (Present)';
  if (field.contains('_PAST')) return '$title (History)';
  if (field.contains('_CAN_TEST')) return '$title (CAN Test)';
  return title;
}
