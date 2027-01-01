part of 'vehicle_view.dart';

enum FlowBranch { port, motor, climate, battery }

/// A branch connects its component to the high voltage junction.
class PowerFlow {
  PowerFlow._(num? power, this._hue, {this.toBus = false})
    : watts = power != null && power.isFinite && power >= _minimum
          ? power.toDouble()
          : 0;

  // The upstream line feeds both sinks. Its visual weight uses the sum of
  // the displayed loads, not a measurement of wall or generator power.
  // The numeric readout stays equal to net input at the battery.
  factory PowerFlow._source(num? input, num? ac) {
    final supplied = input != null && input >= _minimum
        ? input + (ac != null && ac.isFinite && ac >= _minimum ? ac : 0)
        : null;
    return PowerFlow._(supplied, _FlowHue.input, toBus: true);
  }

  static const _minimum = 5;
  final double watts;
  final bool toBus;
  final _FlowHue _hue;
  bool get active => watts > 0;
  // Match the hundredth of a kW shown on screen. Use one scale for all
  // consumers so small loads stay visible alongside traction power.
  late final double level =
      math.log(1 + math.min(watts, 120000) / 1400) /
      math.log(1 + 120000 / 1400);
  double get width => active ? 10.5 + 15.5 * level : 4.5;
  // Keep the full-power stroke inside the terminal rings, even when the
  // vehicle has to shrink to fit the phone in landscape.
  double _sceneWidth(double scale) =>
      width * (scale / .26).clamp(.84, 1.08) / scale;
  Color get ink => active ? _hue.ink : const Color(0xff626e7c);
  Color get start => active
      ? Color.lerp(_hue.light, _hue.solid, .12 + .48 * level)!
      : const Color(0xffb3bec9);
  Color get end => active
      ? Color.lerp(_hue.solid, _hue.deep, .25 + .72 * level)!
      : const Color(0xff939fac);
}

enum _FlowHue {
  input(
    Color(0xff00765f),
    Color(0xff51e4c2),
    Color(0xff00b88d),
    Color(0xff007358),
  ),
  traction(
    Color(0xffb64408),
    Color(0xffffc568),
    Color(0xffff831e),
    Color(0xffe04305),
  ),
  cooling(
    Color(0xff075da6),
    Color(0xff75dcff),
    Color(0xff179ff0),
    Color(0xff1552cc),
  );

  const _FlowHue(this.ink, this.light, this.solid, this.deep);
  final Color ink, light, solid, deep;
}

// Separate repaint layer: a moving glint should never redraw 96 groups or
// the body image. All paths use the same local coordinates as the pack.
const _bus = Offset(512, 427);
const _ends = {
  FlowBranch.port: Offset(512, 93),
  FlowBranch.motor: Offset(512, 244),
  FlowBranch.climate: Offset(313, 427),
  FlowBranch.battery: Offset(512, 676),
};
const _symbols = {
  FlowBranch.port: Icons.power_rounded,
  FlowBranch.motor: Icons.electric_bolt_rounded,
  FlowBranch.climate: Icons.ac_unit_rounded,
  FlowBranch.battery: Icons.battery_std_rounded,
};

class _Wire {
  _Wire(this.flow, this.path, this.stops);
  final PowerFlow flow;
  final Path path;
  final List<double> stops;
  late final ui.PathMetric metric = path.computeMetrics().single;
  late final shader = ui.Gradient.linear(
    metric.getTangentForOffset(0)!.position,
    metric.getTangentForOffset(metric.length)!.position,
    [
      flow.active && !flow.toBus ? flow._hue.solid : flow.start,
      flow.active && flow.toBus ? flow._hue.solid : flow.end,
    ],
  );

  static _Wire route(FlowBranch branch, VehicleFrame data) {
    final flow = data.flow(branch);
    final end = _ends[branch]!;
    if (branch == FlowBranch.port) {
      // Approach the junction from the right, clear of the A/C branch.
      return _Wire(
        flow,
        Path()
          ..moveTo(end.dx, end.dy)
          ..lineTo(635, end.dy)
          ..quadraticBezierTo(704, end.dy, 704, 162)
          ..lineTo(704, 358)
          ..quadraticBezierTo(704, _bus.dy, 635, _bus.dy)
          ..lineTo(_bus.dx, _bus.dy),
        const [.16, .50, .84],
      );
    }
    return _Wire(
      flow,
      Path()..addPolygon(flow.toBus ? [end, _bus] : [_bus, end], false),
      branch == FlowBranch.battery ? const [.32, .66] : const [.45],
    );
  }
}

class _FlowPaint extends CustomPainter {
  _FlowPaint(this.frame, this.pulse, this.origin, this.scale)
    : super(repaint: pulse);
  final VehicleFrame frame;
  final Animation<double> pulse;
  final Offset origin;
  final double scale;
  late final _wires = [
    for (final b in FlowBranch.values) _Wire.route(b, frame),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(origin.dx, origin.dy);
    canvas.scale(scale);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    // Draw the edges together to keep the centre of the junction seamless.
    for (final (color, border) in const [
      (Color(0x4820394b), 4.0),
      (Color(0xfff8fbff), 2.4),
    ]) {
      p.color = color;
      for (final w in _wires) {
        p.strokeWidth = w.flow._sceneWidth(scale) + border / scale;
        canvas.drawPath(w.path, p);
      }
    }
    for (final active in [false, true]) {
      for (final w in _wires) {
        if (w.flow.active != active) continue;
        final width = w.flow._sceneWidth(scale);
        canvas.drawPath(
          w.path,
          p
            ..color = Colors.white
            ..shader = w.shader
            ..strokeWidth = width,
        );
        p.shader = null;
        if (!active) continue;
        _glints(canvas, w, p, width);
        for (final fraction in w.stops) {
          final t = w.metric.getTangentForOffset(w.metric.length * fraction)!;
          canvas.save();
          canvas.translate(t.position.dx, t.position.dy);
          canvas.rotate(-t.angle);
          final a = width * .28;
          final arrow = Path()
            ..moveTo(-a * .55, -a)
            ..lineTo(a * .55, 0)
            ..lineTo(-a * .55, a);
          canvas.drawPath(
            arrow,
            p
              ..color = const Color(0x32002236)
              ..strokeWidth = math.max(3.1 / scale, width * .26),
          );
          canvas.drawPath(
            arrow,
            p
              ..color = Colors.white
              ..strokeWidth = math.max(1.9 / scale, width * .18),
          );
          canvas.restore();
        }
      }
    }
    canvas.restore();
  }

  void _glints(Canvas canvas, _Wire wire, Paint p, double width) {
    final path = wire.metric;
    // Phase is relative to the bus, so a glint travels from the source
    // through the junction to the sink without a speed or phase jump.
    const step = 160.0;
    const radius = step * .37;
    final phase = wire.flow.toBus ? path.length % step : 0.0;
    // Animate along arc length including the bends. The arrow remains
    // legible even with reduced motion or on an archived measurement.
    for (
      double centre = step * (pulse.value - 2) + phase;
      centre < path.length + radius;
      centre += step
    ) {
      final lo = math.max(0.0, centre - radius);
      final hi = math.min(path.length, centre + radius);
      if (hi - lo < 1) continue;
      final start = path.getTangentForOffset(lo)!.position;
      final end = path.getTangentForOffset(hi)!.position;
      final delta = (end - start) / (hi - lo);
      p
        ..shader = ui.Gradient.linear(
          start - delta * (lo - centre + radius),
          end + delta * (centre + radius - hi),
          const [
            Color(0x00ffffff),
            Color(0x38ffffff),
            Color(0x99ffffff),
            Color(0x00ffffff),
          ],
          const [0, .38, .72, 1],
        )
        ..strokeWidth = width * .84
        ..strokeCap = StrokeCap.butt;
      canvas.drawPath(path.extractPath(lo, hi), p);
      p
        ..shader = null
        ..strokeCap = StrokeCap.round;
    }
  }

  @override
  bool shouldRepaint(_FlowPaint old) =>
      frame != old.frame ||
      old.scale != scale ||
      old.origin != origin ||
      old.pulse != pulse;
}

class _FlowConnector extends StatelessWidget {
  const _FlowConnector(this.branch, this.flow, this.at, this.radius);
  final Offset at;
  final double radius;
  final FlowBranch branch;
  final PowerFlow flow;

  @override
  Widget build(BuildContext context) => Positioned(
    top: at.dy - radius,
    left: at.dx - radius,
    width: radius * 2,
    height: radius * 2,
    child: DecoratedBox(
      key: ValueKey('connector-${branch.name}'),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: flow.active
              ? [flow.start, flow.end, flow.ink]
              : const [Color(0xffa4afba), Color(0xff717e8b)],
        ),
        border: Border.all(color: Colors.white, width: 1.55),
        boxShadow: [
          BoxShadow(
            color: flow.ink.withValues(alpha: .28),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Icon(_symbols[branch], size: radius * 1.14, color: Colors.white),
    ),
  );
}
