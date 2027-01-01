import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'electrical.dart';
import 'elm327.dart' show LeafQuery;
import 'load_trace.dart';
import 'temperature.dart';
import 'trip_cells.dart';
import 'trip_channels.dart';
import 'vehicle.dart';
import 'ze1.dart';

part 'trip_telemetry.dart';

typedef TracePoint = ({DateTime time, double value});
typedef RelaySessions = ({int count, DateTime at});
typedef IsolationReading = ({
  DateTime time,
  double mohm,
  int? contactors,
  IsolationSource source,
});
typedef IsolationPoint = ({DateTime time, double? mohm, double? kw});

enum IsolationSource {
  lbc,
  vcm;

  String get label => this == lbc ? 'LBC' : 'VCM';
}

enum RunKind {
  scan('Проверка'),
  trip('Поездка'),
  ac('Зарядка AC'),
  dc('Зарядка DC'),
  manual('Вручную');

  final String label;
  const RunKind(this.label);
  bool get charging => this == ac || this == dc;
  bool get recording => charging || this == trip;
}

/// One local observation. No fabricated zeroes for pages the adapter failed to read.
class BatteryRun with _TripTelemetry {
  BatteryRun({
    required this.start,
    required this.kind,
    String? vin,
    DateTime? end,
    Map<String, num>? values,
    Map<String, String>? pages,
    this._relaySessionsAtStart,
    this._tripLayoutKwh,
    this.isolationSource = IsolationSource.lbc,
    this.complete = false,
    this.observedSeconds = 0,
  }) : end = end ?? start,
       vin = VehicleId.normalize(vin),
       values = values ?? {},
       pages = pages ?? {};
  @override
  final DateTime start;
  final String? vin;
  @override
  DateTime end;
  @override
  final RunKind kind;
  IsolationSource isolationSource;
  @override
  final Map<String, num> values;
  final Map<String, String> pages;
  // 2165 is an archive read, too long for the trip polling loop. Preserve
  // its source time separately, without creating a sample at the trip start.
  final RelaySessions? _relaySessionsAtStart;
  final int? _tripLayoutKwh;
  RelaySessions? get relaySessions {
    final count = values['hvRelaySessions'];
    if (count is int && count >= 0 && count <= 0xffff) {
      return (count: count, at: receivedAt['hvRelaySessions'] ?? end);
    }
    return kind == RunKind.trip ? _relaySessionsAtStart : null;
  }

  final List<TracePoint> socTrace = [];
  final List<TracePoint> tempTrace = [];
  final List<TracePoint> voltageTrace = [];
  // Positive power is battery output. The LBC uses the opposite sign for current.
  final List<TracePoint> powerTrace = [];
  final List<IsolationPoint> isolationTrace = [];
  // Each measurement carries its own source and adjacent relay sample.
  // Never apply the last state in a trip to earlier measurements.
  final List<IsolationReading> isolationReadings = [];

  String get circuit => switch (values['contactors']) {
    1 => 'Контакторы замкнуты, батарея и внешняя цепь',
    0 => 'Контакторы разомкнуты, батарея отдельно',
    _ => 'Состояние контакторов неизвестно',
  };
  void _restoreReadings(Object? data) {
    if (data is! List) return;
    for (final item in data) {
      if (item case [int micros, num mohm, int? state, String source]) {
        final block = IsolationSource.values
            .where((s) => s.name == source)
            .firstOrNull;
        if (block == null ||
            micros < 0 ||
            micros > end.difference(start).inMicroseconds ||
            !mohm.isFinite ||
            mohm <= 0 ||
            mohm > 10 ||
            (state != null && state != 0 && state != 1)) {
          continue;
        }
        final at = start.add(Duration(microseconds: micros));
        if (isolationReadings.isNotEmpty &&
            at.isBefore(isolationReadings.last.time)) {
          continue;
        }
        isolationReadings.add((
          time: at,
          mohm: mohm.toDouble(),
          contactors: state,
          source: block,
        ));
      }
    }
  }

  IsolationPoint? _minIsolation, _maxIsolation;
  IsolationPoint? get minIsolation => _minIsolation;
  IsolationPoint? get maxIsolation => _maxIsolation;
  @override
  final Map<String, DateTime> receivedAt = {};
  final loadTrace = LoadTrace();
  final tripCells = TripCells();
  bool get hasLoadTrace => loadTrace.points.isNotEmpty;
  final _breaks = <DateTime>[];
  List<DateTime> get tripBreaks => List.unmodifiable(_breaks);
  bool _pausedForReconnect = false;
  @override
  bool get pausedForReconnect => _pausedForReconnect;
  DateTime? _resumedAt;

  // Each boundary is the last actual sample before the interruption. The
  // disconnect notification can arrive much later, even after an app restart.
  @override
  bool hasPauseBetween(DateTime earlier, DateTime later) {
    if (_breaks.isEmpty ||
        earlier.isAfter(_breaks.last) ||
        !later.isAfter(_breaks.first)) {
      return false;
    }
    int lo = 0, hi = _breaks.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (_breaks[mid].isBefore(earlier)) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo < _breaks.length && _breaks[lo].isBefore(later);
  }

  // Preserve the first and newest points, limiting disk writes during
  // a long charge. Power integration still uses every valid reading.
  void _trace(List<TracePoint> trace, DateTime at, num? value) {
    if (value == null) return;
    if (trace.isNotEmpty && trace.last.time == at) {
      trace.removeLast();
    } else if (trace.length >= 2 &&
        !hasPauseBetween(trace[trace.length - 2].time, at) &&
        trace.last.time.difference(trace[trace.length - 2].time) <
            const Duration(seconds: 10) &&
        at.difference(trace.last.time) < const Duration(seconds: 10)) {
      trace.removeLast();
    }
    trace.add((time: at, value: value.toDouble()));
  }

  @override
  List<List<num>> _series(List<TracePoint> trace) => [
    for (final point in trace)
      [point.time.difference(start).inMicroseconds, point.value],
  ];
  @override
  void _restore(List<TracePoint> trace, List<dynamic>? items) {
    for (final item in items ?? const []) {
      if (item case [int delta, num value]) {
        if (delta < 0 ||
            delta > end.difference(start).inMicroseconds ||
            !value.isFinite) {
          continue;
        }
        final at = start.add(Duration(microseconds: delta));
        if (trace.isNotEmpty && !at.isAfter(trace.last.time)) continue;
        trace.add((time: at, value: value.toDouble()));
      }
    }
  }

  @override
  bool complete;
  double observedSeconds;
  DateTime? _lastPower, _lastTemp;
  double? _watts;
  bool _previousPlugged = false;

  // Direction alone cannot distinguish a plugged-in stationary car from
  // braking. Only use fresh VCM evidence at the time of this pack sample.
  bool _plugged(DateTime at, Map<String, num> frame) {
    final mode = frame['chargeMode'] ?? values['chargeMode'];
    final seen = receivedAt['chargeMode'];
    return (mode == 1 || mode == 2 || mode == 3) &&
        seen != null &&
        !at.isBefore(seen) &&
        at.difference(seen) <= modeFreshness;
  }

  // Ephemeral lower bound for the battery-side charge current average.
  DateTime? chargingSince;
  static const modeFreshness = Duration(seconds: 12);
  static const chargeKinds = ['ac', 'dc'];
  String? _lastCharger;

  // Only consecutive measured frames in the same confirmed VCM mode count.
  // Never project the result onto unobserved parts of a charging session.
  void _chargeInterval(DateTime at, Map<String, num> frame) {
    final mode = values['chargeMode'];
    final channel = switch (mode) {
      1 || 2 => 'ac',
      3 => 'dc',
      _ => null,
    };
    final confirmed = receivedAt['chargeMode'];
    final since = chargingSince;
    final volts = frame['volts'], amps = frame['amps'];
    if (channel == null ||
        since == null ||
        confirmed == null ||
        at.difference(confirmed) > modeFreshness ||
        volts == null ||
        !volts.isFinite ||
        volts < 100 ||
        volts > 450 ||
        amps == null ||
        !amps.isFinite ||
        amps < .1 ||
        amps > 600 ||
        frame['soc'] == null) {
      _lastCharger = null;
      return;
    }
    final samples = loadTrace.points;
    if (samples.length >= 2 && _lastCharger == channel) {
      final a = samples[samples.length - 2], b = samples.last;
      if (b.time == at &&
          b.joins(a) &&
          !a.time.isBefore(since) &&
          a.amps != null &&
          a.volts != null &&
          a.amps! > 0) {
        final seconds = at.difference(a.time).inMicroseconds / 1e6;
        final power = (a.volts! * a.amps! + volts * amps) / 2;
        final kwh = '${channel}InputKwh', time = '${channel}InputSeconds';
        values[kwh] = (values[kwh] ?? 0) + power * seconds / 3600000;
        values[time] = (values[time] ?? 0) + seconds;
      }
    }
    _lastCharger = channel;
  }

  String get key => '${start.microsecondsSinceEpoch}-${kind.name}';

  // Both measurements must come from the same complete 2161 reply. Other
  // pages and manual readings may refer to a different moment or pack.
  // https://github.com/philipkocanda/canair/blob/main/profiles/nissan-leaf-ze1-ev/ecus/lbc.yaml#L625-L633
  int? get estimatedKwh {
    final page = _pageBytes(pages[LeafQuery.health.request]);
    if (page == null) return kind == RunKind.trip ? _tripLayoutKwh : null;
    final health = Ze1.decode(LeafQuery.health, page);
    final ah = health['ah'], soh = health['soh'];
    if (ah == null || soh == null || soh <= 0) return null;
    final nominal = ah * 100 / soh;
    // Include both ends of the ±3% window despite floating-point rounding.
    bool near(double ref) => (nominal - ref).abs() <= ref * .03 + 1e-10;
    if (near(115.4)) return 40;
    if (near(176.4)) return 62;
    return null;
  }

  static List<int>? _pageBytes(String? raw) {
    if (raw == null ||
        raw.length > 1244 ||
        raw.length.isOdd ||
        raw.contains(RegExp('[^a-fA-F0-9]'))) {
      return null;
    }
    return [
      for (var i = 0; i < raw.length; i += 2)
        int.parse(raw.substring(i, i + 2), radix: 16),
    ];
  }

  /// Age is counted by the controller, never derived from registration
  /// date, model year, phone clock, or another scan.
  List<int> get archiveYears {
    final elapsed = values['elapsedMin'];
    return [
      for (final year in Ze1.lbcYears)
        if ((elapsed == null || elapsed <= 0 || elapsed >= year * 365 * 1440) &&
            (values.containsKey('sohY$year') || values.containsKey('hxY$year')))
          year,
    ];
  }

  bool get hasRecord => hasData || pages.isNotEmpty;
  bool get hasData =>
      values.isNotEmpty || speedTrace.isNotEmpty || channelTraces.isNotEmpty;
  bool get hasBattery =>
      values.containsKey('soh') ||
      values.containsKey('volts') ||
      values.containsKey('ac') ||
      values.containsKey('temp') ||
      values.containsKey('delta') ||
      values.containsKey('resistance');

  // Storage schema 1 uses kΩ for manual, LBC and VCM readings.
  double? get isolationMohm {
    if (isolationUnavailable) return null;
    final kohm = values['resistance'];
    return kohm == null ? null : kohm / 1000;
  }

  // A missed reply leaves the previous raw page available for diagnostics,
  // without showing the previous resistance as a current measurement.
  bool isolationUnavailable = false;
  bool get _hasIsolationPage =>
      const [LeafQuery.pack, LeafQuery.isolation, LeafQuery.vcmIsolation].any(
        (q) =>
            pages.containsKey(q.request) ||
            pages.containsKey('start_${q.request}'),
      );
  bool get hasIsolationSource =>
      isolationUnavailable ||
      isolationSource == IsolationSource.vcm ||
      values.containsKey('resistance') ||
      _hasIsolationPage;

  double? get isolationVpp {
    if (isolationUnavailable) return null;
    final raw = values['isolation'];
    return raw is int ? Ze1.isolationVolts(raw) : null;
  }

  // Other fields are merged incrementally. In particular 0x03FF must
  // invalidate the previous reading even when voltage and SOC are valid.
  void clearIsolation() {
    if (kind == RunKind.manual) return;
    values.remove('contactors');
    values.remove('isolation');
    values.remove('resistance');
  }

  // Keep the entire 2101 sequence, including gaps. Equal extrema retain the
  // first load and timestamp. Use the same reducer for live and stored trips.
  void _appendIsolation(IsolationPoint point) {
    if (point.time.isBefore(start) ||
        (isolationTrace.isNotEmpty &&
            point.time.isBefore(isolationTrace.last.time))) {
      return;
    }
    isolationTrace.add(point);
    final value = point.mohm;
    if (value == null) return;
    if (value < (_minIsolation?.mohm ?? double.infinity)) _minIsolation = point;
    if (value > (_maxIsolation?.mohm ?? double.negativeInfinity)) {
      _maxIsolation = point;
    }
  }

  void _sampleIsolation(DateTime at, Map<String, num> data) {
    clearIsolation();
    final volts = data['volts']?.toDouble(), amps = data['amps']?.toDouble();
    final resistance = data['resistance'];
    final kw =
        volts != null &&
            volts.isFinite &&
            volts > 0 &&
            amps != null &&
            amps.isFinite
        ? -volts * amps / 1000
        : null;
    _appendIsolation((
      time: at,
      mohm: resistance != null && resistance.isFinite && resistance > 0
          ? resistance / 1000
          : null,
      kw: kw,
    ));
  }

  void _restoreIsolation(Object? series) {
    if (series is! List) return;
    final elapsed = end.difference(start).inMicroseconds;
    for (final item in series) {
      if (item case [int delta, num? mohm, num? kw]) {
        // A final failed request may follow the last successful measurement.
        // It must not extend the recorded duration or bridge a missing reply.
        if (delta < 0 ||
            (delta > elapsed && (mohm != null || kw != null)) ||
            (mohm != null && (!mohm.isFinite || mohm <= 0)) ||
            (kw != null && !kw.isFinite)) {
          continue;
        }
        _appendIsolation((
          time: start.add(Duration(microseconds: delta)),
          mohm: mohm?.toDouble(),
          kw: kw?.toDouble(),
        ));
      }
    }
    // A cached raw page can predate a terminal missing reply.
    if (isolationTrace.isNotEmpty && isolationTrace.last.mohm == null) {
      clearIsolation();
    }
  }

  // Short load peaks can fall between the ten-second SOC samples.
  // Keep the original timestamps and all trip voltage and power samples.
  void _tripPoint(List<TracePoint> trace, DateTime at, double value) {
    if (trace.isNotEmpty && trace.last.time == at) trace.removeLast();
    trace.add((time: at, value: value));
  }

  void _trip(DateTime at, Map<String, num> data) {
    void minimum(String key, num? value) {
      if (value != null &&
          value.isFinite &&
          value < (values[key] ?? double.infinity)) {
        values[key] = value;
      }
    }

    void maximum(String key, num? value) {
      if (value != null &&
          value.isFinite &&
          value > (values[key] ?? double.negativeInfinity)) {
        values[key] = value;
      }
    }

    final cold = data['tempMin'], hot = data['tempMax'];
    minimum('tripMinTemp', cold);
    maximum('tripMaxTemp', hot);
    if (cold != null && hot != null && hot >= cold) {
      maximum('tripMaxTempDelta', hot - cold);
    }

    if (!loadTrace.hasReference) values.remove('sagVolts');
    final volts = data['volts']?.toDouble(), amps = data['amps']?.toDouble();
    // Temperature and odometer replies arrive separately from pack samples.
    if (volts == null && amps == null) return;
    values.remove('sagVolts');
    if (volts == null || !volts.isFinite || volts <= 0) {
      gap();
      return;
    }
    minimum('tripMinVolts', volts);
    maximum('tripMaxVolts', volts);
    _tripPoint(voltageTrace, at, volts);
    if (amps == null || !amps.isFinite) {
      gap();
      return;
    }
    final kw = -volts * amps / 1000;
    _tripPoint(powerTrace, at, kw);
    maximum('peakDrawKw', math.max(0, kw));
    maximum('peakInputKw', math.max(0, -kw));
    final point = loadTrace.points.lastOrNull;
    final drop = point?.sag;
    if (point == null || point.time != at || drop == null) return;
    values['sagVolts'] = drop;
    if (drop <= (values['maxSagVolts'] ?? 0)) return;
    values['maxSagVolts'] = drop;
    values['sagBaseVolts'] = point.reference!.volts!;
    values['sagLowVolts'] = volts;
    values['sagPeakAt'] = at.difference(start).inMicroseconds / 1e6;
    values['sagPeakAmps'] = amps;
  }

  void add(
    DateTime at,
    Map<String, num> data, {
    bool? packSample,
    LoadPoint? cellLoad,
  }) {
    if (complete ||
        pausedForReconnect ||
        at.isBefore(end) ||
        (_resumedAt != null && at.isBefore(_resumedAt!))) {
      return;
    }
    end = at;
    if (data['chargeMode'] case final mode?) {
      final lastMode = receivedAt['chargeMode'];
      if (mode != 1 && mode != 2 && mode != 3) {
        chargingSince = null;
      } else if (values['chargeMode'] != mode ||
          lastMode == null ||
          at.difference(lastMode) > modeFreshness) {
        chargingSince = at;
      }
    }
    for (final key in data.keys) {
      receivedAt[key] = at;
    }
    if (kind != RunKind.manual) {
      loadTrace.expire(at);
      if (packSample ??
          (data.containsKey('volts') || data.containsKey('amps'))) {
        loadTrace.add(at, data['volts'], data['amps']);
        if (kind == RunKind.scan) _chargeInterval(at, data);
      }
    }
    if (kind == RunKind.trip) {
      if (data['speed'] case final num speed when speed >= 0 && speed < 255) {
        _tripPoint(speedTrace, at, speed.toDouble());
      }
      if (data.containsKey('delta')) {
        tripCells.add(at, data, load: cellLoad);
        final last = tripCells.latest;
        if (last != null &&
            last.time == at &&
            last.spread > (values['tripMaxSpread'] ?? -1)) {
          values['tripMaxSpread'] = last.spread;
        }
      }
      if (packSample ??
          (data.containsKey('volts') ||
              data.containsKey('amps') ||
              data.containsKey('isolation') ||
              data.containsKey('resistance'))) {
        _sampleIsolation(at, data);
      }
      _trip(at, data);
    }
    if (kind.recording || kind == RunKind.scan) {
      _trace(socTrace, at, data['soc']);
      _trace(tempTrace, at, data['temp']);
    }
    final initial = at.difference(start) <= const Duration(seconds: 35);
    if (data.containsKey('temp')) {
      _lastTemp = at;
      if (initial) values.putIfAbsent('startTemp', () => data['temp']!);
    }
    if (data.containsKey('soc') && initial) {
      values.putIfAbsent('startSoc', () => data['soc']!);
    }
    if (data.containsKey('odo')) {
      values.putIfAbsent('startOdo', () => data['odo']!);
    }
    if (kind.recording &&
        data.containsKey('volts') &&
        data.containsKey('amps')) {
      final power = data['volts']!.toDouble() * data['amps']!;
      // Integrate intervals, splitting at a sign change. Never join samples
      // separated by a timeout or by switching to another session.
      if (_lastPower != null && _watts != null) {
        final seconds = at.difference(_lastPower!).inMicroseconds / 1e6;
        if (seconds > 0 && seconds <= 8) {
          double positiveArea(double a, double b) {
            if (a <= 0 && b <= 0) return 0;
            if (a >= 0 && b >= 0) return (a + b) / 2;
            final peak = math.max(a, b);
            return .5 * peak * peak / (a - b).abs();
          }

          final input = positiveArea(_watts!, power) * seconds / 3600000;
          final output = positiveArea(-_watts!, -power) * seconds / 3600000;
          values['inKwh'] = (values['inKwh'] ?? 0) + input;
          values['outKwh'] = (values['outKwh'] ?? 0) + output;
          if (kind == RunKind.trip) {
            // Do not assign charger energy or stationary input to braking.
            // Old adapters missing both signals keep the legacy estimate.
            final exclude =
                _previousPlugged || _plugged(at, data) || speedAt(at) == 0;
            final returned = exclude ? 0.0 : input;
            values['regenKwh'] = (values['regenKwh'] ?? 0) + returned;
            values['peakRegenKw'] = math.max(
              values['peakRegenKw'] ?? 0,
              exclude ? 0 : math.max(_watts!, power) / 1000,
            );
            values['regenFiltered'] = 1;
          }
          observedSeconds += seconds;
        }
      }
      _lastPower = at;
      _previousPlugged = _plugged(at, data);
      _watts = power;
    }
    if (data['resistance'] case final num r when kind != RunKind.manual) {
      values.remove('contactors');
      if (r.isFinite && r > 0 && r <= 10000) {
        isolationUnavailable = false;
        isolationReadings.add((
          time: at,
          mohm: r / 1000,
          contactors: data['contactors']?.toInt(),
          source: isolationSource,
        ));
      }
    }
    values.addAll(data);
  }

  void gap({DateTime? missingPackAt}) {
    _lastPower = null;
    _previousPlugged = false;
    _lastCharger = null;
    _watts = null;
    loadTrace.gap(
      !complete && missingPackAt != null && !missingPackAt.isBefore(end)
          ? missingPackAt
          : null,
    );
    if (kind == RunKind.trip) {
      if (!complete && missingPackAt != null && !missingPackAt.isBefore(end)) {
        _sampleIsolation(missingPackAt, const {});
      }
      values.remove('sagVolts');
    }
  }

  // Keep the raw pages, including start_* and the last usable reply for
  // diagnostics. Replaying a saved page must not revive expired live values.
  void _expireTripReadings() {
    const liveKeys = {
      ...Temperature.keys,
      ...Electrical.keys,
      'volts',
      'amps',
      'auxVolts',
      'busVolts',
      'soc',
      'delta',
      'relayState',
      'contactors',
      'isolation',
      'resistance',
      'chargeMode',
      'sagVolts',
      'speed',
    };
    final deltaAt = receivedAt['delta'];
    values.removeWhere((key, _) {
      final cell = key.startsWith('cell');
      if (!cell && !liveKeys.contains(key)) return false;
      final time = cell ? deltaAt : receivedAt[key];
      return time == null || !time.isAfter(_breaks.last);
    });
    receivedAt.removeWhere((key, _) => !values.containsKey(key));
  }

  /// Suspend this trip in place. Retries without any new data share a single
  /// gap. Neither a disconnect nor a retry advances [end] or the integrals.
  void pauseForReconnect(DateTime at) {
    if (kind != RunKind.trip || complete || pausedForReconnect) return;
    _pausedForReconnect = true;
    tripCells.gap();
    _lastTemp = null;
    chargingSince = null;
    if (_breaks.isEmpty || end.isAfter(_breaks.last)) _breaks.add(end);
    final last = isolationTrace.lastOrNull;
    final needGap = last != null && (last.mohm != null || last.kw != null);
    gap(missingPackAt: needGap ? (at.isBefore(end) ? end : at) : null);
    _expireTripReadings();
    isolationUnavailable = true;
  }

  /// The session validates the vehicle identity before resuming the trip.
  void resumeAfterReconnect(DateTime at) {
    if (!pausedForReconnect || complete) return;
    _pausedForReconnect = false;
    _resumedAt = at;
    // Also reset the idle baseline rebuilt by LoadTrace.restore.
    gap();
  }

  void finish({required bool byUser, required DateTime at}) {
    if (complete) return;
    final recent = at.difference(end);
    complete =
        byUser &&
        hasData &&
        !recent.isNegative &&
        (recent <= const Duration(seconds: 15) ||
            (_breaks.isNotEmpty && _breaks.last == end));
    _pausedForReconnect = false;
    if (complete &&
        kind.charging &&
        _lastTemp != null &&
        at.difference(_lastTemp!) <= const Duration(seconds: 20)) {
      values['endTemp'] = values['temp']!;
    }
    gap();
  }

  Map<String, dynamic> toJson() => {
    'schema': 1,
    if (vin != null) 'vin': vin,
    // The file name contains an absolute timestamp. A local ISO string
    // without an offset would change its key when the phone changes zone.
    'start': start.toUtc().toIso8601String(),
    'end': end.toUtc().toIso8601String(),
    if (!start.isUtc) 'localTime': true,
    'kind': kind.name,
    'complete': complete,
    if (pausedForReconnect) 'pausedForReconnect': true,
    if (_relaySessionsAtStart case final total?)
      'relaySessionsAtStart': [total.count, total.at.toUtc().toIso8601String()],
    if (_breaks.isNotEmpty)
      'tripBreaks': [
        for (final time in _breaks) time.difference(start).inMicroseconds,
      ],
    'isolationSource': isolationSource.name,
    if (isolationUnavailable) 'isolationUnavailable': true,
    'values': values,
    if (receivedAt.isNotEmpty)
      'timeByField': {
        for (final e in receivedAt.entries)
          if (values.containsKey(e.key) && !e.key.startsWith('cell'))
            e.key: e.value.difference(start).inMicroseconds,
      },
    'seconds': observedSeconds,
    'pages': pages,
    if (socTrace.isNotEmpty) 'socSeries': _series(socTrace),
    if (tempTrace.isNotEmpty) 'temperatureSeries': _series(tempTrace),
    if (hasLoadTrace) 'loadSeries': loadTrace.encode(start),
    if (kind == RunKind.trip) ..._telemetryJson(),
    if (kind == RunKind.trip && _tripLayoutKwh != null)
      'tripLayoutKwh': _tripLayoutKwh,
    if (kind == RunKind.trip && tripCells.points.isNotEmpty)
      'cellSeries': tripCells.encode(start),
    if (voltageTrace.isNotEmpty) 'voltageSeries': _series(voltageTrace),
    if (powerTrace.isNotEmpty) 'powerSeries': _series(powerTrace),
    if (isolationReadings.isNotEmpty)
      'insulationMeasurements': [
        for (final p in isolationReadings)
          [
            p.time.difference(start).inMicroseconds,
            p.mohm,
            p.contactors,
            p.source.name,
          ],
      ],
    if (isolationTrace.isNotEmpty)
      'isolationSeries': [
        for (final point in isolationTrace)
          [point.time.difference(start).inMicroseconds, point.mohm, point.kw],
      ],
  };
  factory BatteryRun.fromJson(Map<String, dynamic> json) {
    if (json['schema'] != 1) throw const FormatException('Unknown run schema');
    final source = json['isolationSource'];
    // Legacy files retain their original DateTime.parse semantics.
    DateTime displayTime(DateTime t) =>
        json['localTime'] == true ? t.toLocal() : t;
    final start = displayTime(DateTime.parse(json['start']));
    RelaySessions? relayTotal;
    if (json['relaySessionsAtStart'] case [int count, String stamp]
        when json['kind'] == RunKind.trip.name &&
            count >= 0 &&
            count <= 0xffff) {
      final at = DateTime.tryParse(stamp);
      if (at != null && !at.isAfter(start)) {
        relayTotal = (count: count, at: displayTime(at));
      }
    }
    final run = BatteryRun(
      start: start,
      relaySessionsAtStart: relayTotal,
      tripLayoutKwh: switch (json['tripLayoutKwh']) {
        40 => 40,
        62 => 62,
        _ => null,
      },
      vin: VehicleId.normalize(json['vin']),
      isolationSource: source == IsolationSource.vcm.name
          ? IsolationSource.vcm
          : IsolationSource.lbc,
      end: displayTime(DateTime.parse(json['end'])),
      kind: RunKind.values.byName(json['kind']),
      complete: json['complete'],
      values: Map<String, num>.from(json['values']),
      pages: Map<String, String>.from(json['pages']),
      observedSeconds: (json['seconds'] as num).toDouble(),
    );
    // Backfill new fields from earlier scans, without changing manual
    // values, rewriting the files or integrating an old sample again.
    if (run.kind != RunKind.manual) {
      // Older versions skipped thermistor 3 and labelled sensor 4 as t3.
      // Rebuild just the instantaneous readings, leaving trip extrema alone.
      if (run.pages.containsKey(LeafQuery.temperatures.request)) {
        run.values.removeWhere((key, _) => Temperature.keys.contains(key));
      }
      // Only pre-VCM LBC logs can have a raw code without an accompanying
      // page. A stored start_* snapshot never serves as a current reading.
      final vcm = run.isolationSource == IsolationSource.vcm;
      final savedRaw = run.values['isolation'];
      final hasPage = run._hasIsolationPage;
      if (vcm || hasPage || savedRaw != null) {
        run.clearIsolation();
        if (!vcm && !hasPage && savedRaw is int) {
          final mohm = Ze1.isolationMegaohms(savedRaw);
          if (mohm != null) {
            run.values['isolation'] = savedRaw;
            run.values['resistance'] = mohm * 1000;
          }
        }
      }
      // Old app builds interpreted initialised 100/100 slots as history.
      // Rebuild these derived values from the original page on each load.
      if (run.pages.containsKey(LeafQuery.milestones.request)) {
        final archiveField = RegExp(
          r'^(soh|hx|km|sumKm|dc|dcSubset|driveNetAh|specialAh|driveMin|specialMin|dcMin|acMin)Y[0-9]+$',
        );
        run.values.removeWhere((key, _) => archiveField.hasMatch(key));
      }
      var completePack = false;
      for (final q in LeafQuery.values) {
        if (q == LeafQuery.vcmIsolation && !vcm) continue;
        if (q == LeafQuery.speed || q == LeafQuery.preciseSpeed) continue;
        if (q == LeafQuery.isolation && (vcm || completePack)) continue;
        final bytes = _pageBytes(run.pages[q.request]);
        if (bytes == null) continue;
        final decoded = Ze1.decode(q, bytes);
        if (q == LeafQuery.pack) {
          // Keep the pack's voltage, current and SOC even with VCM selected.
          if (vcm) {
            decoded.remove('isolation');
            decoded.remove('resistance');
          }
          completePack =
              bytes.length == Ze1.packLength &&
              bytes[0] == 0x61 &&
              bytes[1] == 0x01;
        }
        for (final e in decoded.entries) {
          run.values.putIfAbsent(e.key, () => e.value);
        }
      }
    }
    run._restore(run.socTrace, json['socSeries']);
    run._restore(run.tempTrace, json['temperatureSeries']);
    if (run.kind == RunKind.trip) {
      run._loadTelemetry(json);
      run._restore(run.voltageTrace, json['voltageSeries']);
      run._restore(run.powerTrace, json['powerSeries']);
      run._restoreIsolation(json['isolationSeries']);
    }
    if (run.kind != RunKind.manual) {
      final rows = json['loadSeries'];
      if (rows is List) {
        run.loadTrace.restore(run.start, run.end, rows);
      } else if (run.kind == RunKind.trip) {
        run.loadTrace.restoreLegacy(
          run.voltageTrace,
          run.powerTrace,
          run.isolationTrace.where((p) => p.kw == null).map((p) => p.time),
        );
      }
    }
    // No source field in pre-0.7.1 logs means LBC. Never guess a source
    // for an unknown explicit value in a newer or damaged file.
    run.isolationUnavailable =
        json['isolationUnavailable'] == true ||
        (source != null &&
            !IsolationSource.values.any((s) => s.name == source));
    if (run.isolationUnavailable) run.clearIsolation();
    if (json['timeByField'] case final Map times) {
      final duration = run.end.difference(run.start).inMicroseconds;
      for (final e in times.entries) {
        if (e.key is String &&
            run.values.containsKey(e.key) &&
            e.value is int &&
            e.value >= 0 &&
            e.value <= duration) {
          run.receivedAt[e.key as String] = run.start.add(
            Duration(microseconds: e.value as int),
          );
        }
      }
    }
    run._restoreReadings(json['insulationMeasurements']);
    if (run.isolationReadings.isNotEmpty) {
      final last = run.isolationReadings.last;
      if (last.source == run.isolationSource &&
          last.mohm == run.isolationMohm &&
          last.contactors != null) {
        run.values['contactors'] = last.contactors!;
      }
    }
    if (run.kind == RunKind.trip && json['tripBreaks'] is List) {
      final elapsed = run.end.difference(run.start).inMicroseconds;
      int previous = -1;
      for (final delta in json['tripBreaks'] as List) {
        if (delta is! int || delta <= previous || delta > elapsed) continue;
        run._breaks.add(run.start.add(Duration(microseconds: delta)));
        previous = delta;
      }
      if (run._breaks.isNotEmpty) {
        run._expireTripReadings();
        if (run._breaks.last == run.end) {
          run.gap();
          run._pausedForReconnect =
              !run.complete && json['pausedForReconnect'] == true;
        }
      }
    }
    if (run.kind == RunKind.trip) {
      run.tripCells.restore(
        run.start,
        run.end,
        json['cellSeries'],
        run.loadTrace.points,
      );
      if (run.pausedForReconnect) run.tripCells.gap();
    }
    return run;
  }
  String diagnostics() {
    final session = toJson()..remove('vin');
    // A raw VCM response also contains the identifier. Export only known
    // telemetry requests, including their first samples, and no VIN replies.
    final allowed = {
      for (final q in LeafQuery.values)
        if (q != LeafQuery.vin) q.request,
    };
    final identityReply = RegExp(
      r'^\s*(61\s*81|62\s*F1\s*90|49\s*02)',
      caseSensitive: false,
    );
    session['pages'] = {
      for (final e in pages.entries)
        if (allowed.contains(e.key.replaceFirst(RegExp('^start_'), '')) &&
            !identityReply.hasMatch(e.value))
          e.key: e.value,
    };
    return const JsonEncoder.withIndent('  ')
        .convert({'version': '0.8.23', 'session': session});
  }
}

class RunStore {
  RunStore(Directory parent)
    : directory = Directory('${parent.path}/runs'),
      _legacy = Directory('${parent.path}/ze1-62');
  final Directory directory;
  final Directory _legacy;
  Future<void> _tail = Future.value();
  Future<void> _schedule(Future<void> Function() task) {
    final result = _tail.then((_) => task());
    _tail = result.catchError((Object _) {});
    return result;
  }

  Directory _folder(BatteryRun run) =>
      Directory('${directory.path}/${run.vin ?? 'unknown'}');

  // A vehicle name is already normalized in BatteryRun. Also refuse to
  // follow links at either directory level when opening previous logs.
  static Future<bool> _directory(Directory dir, {bool create = false}) async {
    Future<FileSystemEntityType> type() =>
        FileSystemEntity.type(dir.path, followLinks: false);
    var kind = await type();
    if (create && kind == FileSystemEntityType.notFound) {
      await dir.create(recursive: true);
      kind = await type();
    }
    if (kind == FileSystemEntityType.directory) return true;
    if (create) throw FileSystemException('Invalid run directory', dir.path);
    return false;
  }

  Future<void> save(BatteryRun run) {
    final body = jsonEncode(run.toJson());
    return _schedule(() async {
      await _directory(directory, create: true);
      final folder = _folder(run);
      await _directory(folder, create: true);
      final path = '${folder.path}/${run.key}.json';
      final temp = File('$path.${DateTime.now().microsecondsSinceEpoch}.tmp');
      await temp.create(exclusive: true);
      try {
        await temp.writeAsString(body, flush: true);
        await temp.rename(path);
      } finally {
        if (await temp.exists()) await temp.delete();
      }
    });
  }

  Future<void> delete(BatteryRun r) => _schedule(() async {
    Future<void> remove(Directory folder) async {
      if (!await _directory(folder)) return;
      final file = File('${folder.path}/${r.key}.json');
      if (await FileSystemEntity.type(file.path, followLinks: false) ==
          FileSystemEntityType.file) {
        await file.delete();
      }
    }

    if (await _directory(directory)) await remove(_folder(r));
    if (r.vin == null) await remove(_legacy);
  });

  Future<List<BatteryRun>> load() async {
    await _tail;
    final records = <(String?, String), BatteryRun>{};
    Future<void> read(Directory folder, String? vin) async {
      await for (final file in folder.list(followLinks: false)) {
        if (file is! File || !file.path.endsWith('.json')) continue;
        try {
          final run = BatteryRun.fromJson(
            jsonDecode(await file.readAsString()),
          );
          if (run.hasRecord &&
              run.vin == vin &&
              file.path == '${folder.path}/${run.key}.json') {
            records[(vin, run.key)] = run;
          }
        } on FormatException {
          continue;
        } on TypeError {
          continue;
        } on ArgumentError {
          continue;
        }
      }
    }

    // Legacy files have no vehicle ID. A newer snapshot in runs/unknown
    // supersedes its legacy copy without changing the original on disk.
    if (await _directory(_legacy)) await read(_legacy, null);
    if (await _directory(directory)) {
      await for (final folder in directory.list(followLinks: false)) {
        if (folder is! Directory) continue;
        final name = folder.path.split(Platform.pathSeparator).last;
        if (name == 'unknown') {
          await read(folder, null);
        } else if (VehicleId.normalize(name) == name) {
          await read(folder, name);
        }
      }
    }
    return records.values.toList()..sort((a, b) => b.start.compareTo(a.start));
  }
}

typedef Drop = ({DateTime date, int before, int after});

class BatteryStats {
  BatteryStats(List<BatteryRun> source)
    : runs = List.of(source)..sort((a, b) => b.start.compareTo(a.start));
  final List<BatteryRun> runs;
  BatteryRun? latest(String key) {
    for (final r in runs) {
      if (r.values.containsKey(key)) return r;
    }
    return null;
  }

  num? last(String key) => latest(key)?.values[key];
  double? sum(String key) {
    final values = runs.map((r) => r.values[key]).whereType<num>();
    return values.isEmpty ? null : values.fold<double>(0, (s, n) => s + n);
  }

  // These are decreases between observations, not proof of tampering.
  List<Drop> get decreases {
    final result = <Drop>[];
    int? prev;
    for (final run in runs.reversed) {
      for (final key in ['startOdo', 'odo']) {
        final km = run.values[key]?.toInt();
        if (km == null) continue;
        if (prev != null && km < prev) {
          result.add((
            date: key == 'startOdo' ? run.start : run.end,
            before: prev,
            after: km,
          ));
        }
        prev = km;
      }
    }
    return result.reversed.toList();
  }

  // Battery distance must have an explicit, user-supplied reference. Do
  // not equate an odometer or an undocumented controller counter with it.
  ({int km, bool estimated, DateTime at})? get distance {
    final reference = latest('batteryKm');
    if (reference == null) return null;
    final current = latest('odo');
    final baseKm = reference.values['batteryKm']!.toInt();
    final baseOdo = reference.values['odo']?.toInt();
    if (baseOdo != null &&
        current != null &&
        current.start.isAfter(reference.start) &&
        !decreases.any((d) => d.date.isAfter(reference.start)) &&
        current.values['odo']! >= baseOdo) {
      return (
        km: baseKm + current.values['odo']!.toInt() - baseOdo,
        estimated: true,
        at: current.end,
      );
    }
    return (km: baseKm, estimated: false, at: reference.start);
  }

  Map<int, Map<String, num>> get years {
    final result = <int, Map<String, num>>{};
    int? refKm, refOdo, previous;
    for (final r in runs.reversed) {
      final v = r.values;
      final row = result.putIfAbsent(r.start.year, () => {});
      final odo = v['odo']?.toInt();
      final first = v['startOdo']?.toInt() ?? odo;
      if ((previous != null && first != null && first < previous) ||
          (first != null && odo != null && odo < first)) {
        refOdo = null;
      }
      if (v['batteryKm'] != null) {
        refKm = v['batteryKm']!.toInt();
        refOdo = odo;
      }
      if (odo != null) previous = odo;
      if (refKm != null && refOdo != null && odo != null && odo >= refOdo) {
        row['batteryKm'] = refKm + odo - refOdo;
        row['estimated'] = v['batteryKm'] == null ? 1 : 0;
      } else if (v.containsKey('batteryKm')) {
        row['batteryKm'] = v['batteryKm']!;
        row['estimated'] = 0;
      }
      for (final k in [
        'soh',
        'hx',
        'odo',
        'calendar',
        'cycling',
        'resistance',
      ]) {
        if (v[k] != null) row[k] = v[k]!;
      }
    }
    return result;
  }
}
