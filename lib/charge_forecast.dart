import 'battery_run.dart';

/// Battery-side estimate, independent of charger ratings and inferred kWh.
/// The Ah reported by 2101/2161 already reflects ageing. SOC is LBC SOC.
final class ChargeForecast {
  const ChargeForecast._(
    this.measuredAt,
    this.soc,
    this.ah,
    this.amps,
    this.volts,
    this.averageAmps,
    this.seconds,
    this.dc,
  );

  final DateTime measuredAt;
  final double soc, ah, amps, volts, averageAmps, seconds;
  final bool dc;
  double get kw => volts * amps / 1000;
  static const modeFreshness = BatteryRun.modeFreshness;
  static const frameFreshness = Duration(seconds: 5);
  static const window = Duration(seconds: 30);

  static ChargeForecast? calculate(BatteryRun run, DateTime now) {
    final values = run.values;
    final mode = values['chargeMode'];
    final at = run.receivedAt['amps'], state = run.receivedAt['chargeMode'];
    if (run.kind == RunKind.manual ||
        (mode != 1 && mode != 2 && mode != 3) ||
        at == null ||
        state == null ||
        at.isAfter(now) ||
        state.isAfter(now) ||
        now.difference(at) > frameFreshness ||
        now.difference(state) > modeFreshness ||
        at != run.receivedAt['volts'] ||
        at != run.receivedAt['soc']) {
      return null;
    }
    final soc = values['soc']?.toDouble(),
        volts = values['volts']?.toDouble(),
        amps = values['amps']?.toDouble();
    final ah = (values['ah'] ?? values['packAh'])?.toDouble();
    if (ah == null ||
        !ah.isFinite ||
        ah <= 1 ||
        ah > 200 ||
        soc == null ||
        !soc.isFinite ||
        soc < 0 ||
        soc > 100 ||
        volts == null ||
        !volts.isFinite ||
        volts < 100 ||
        volts > 450 ||
        amps == null ||
        !amps.isFinite ||
        amps < .1 ||
        amps > 600) {
      return null;
    }
    // Never bridge a missing frame, a discharge or a change in charging mode.
    final points = run.loadTrace.points;
    final last = points.lastOrNull;
    if (last == null ||
        last.time != at ||
        last.amps != amps ||
        last.volts != volts) {
      return null;
    }
    final cutoff = at.subtract(window);
    double seconds = 0, area = 0;
    for (int i = points.length - 1; i > 0; i--) {
      final b = points[i], a = points[i - 1];
      if (!b.joins(a) ||
          a.time.isBefore(cutoff) ||
          a.time.isBefore(run.chargingSince ?? state) ||
          a.volts == null ||
          a.amps == null ||
          a.amps! < .1 ||
          a.amps! > 600 ||
          !a.amps!.isFinite) {
        break;
      }
      final step = b.time.difference(a.time).inMicroseconds / 1e6;
      if (step <= 0) break;
      area += (a.amps! + b.amps!) * .5 * step;
      seconds += step;
    }
    return ChargeForecast._(
      at,
      soc,
      ah,
      amps,
      volts,
      seconds > 0 ? area / seconds : amps,
      seconds,
      mode == 3,
    );
  }

  /// Nonzero estimates show at least one minute. Zero means the target has
  /// actually been reached, including a target below the current SOC.
  Duration to(int target) {
    if (target < 1 || target > 100) throw RangeError.range(target, 1, 100);
    if (target <= soc) return Duration.zero;
    final minutes = (target - soc) * ah * .6 / averageAmps;
    return Duration(minutes: minutes.round().clamp(1, 0x7fffffff));
  }

  DateTime finish(int target) => measuredAt.add(to(target));
}
