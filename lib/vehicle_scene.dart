part of 'vehicle_view.dart';

/// The transparent body is fixed. The battery, sensor locations, drive
/// unit and energy paths are drawn separately from each decoded frame.
class _VehicleScene extends StatelessWidget {
  const _VehicleScene({
    required this.data,
    required this.relative,
    required this.balance,
    required this.layout,
    required this.layer,
    required this.group,
    required this.height,
    required this.pulse,
    required this.choose,
    required this.expand,
  });
  final VehicleFrame data;
  final bool relative;
  final PackBalance? balance;
  final PackLayout? layout;
  final VehicleLayer layer;
  final int? group;
  final double height;
  final Animation<double> pulse;
  final ValueChanged<int> choose;
  final VoidCallback expand;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final width = c.maxWidth;
      // The full asset's aspect ratio is 2:3. Sides include transparent margin.
      final extent = math.min(width * 1.5, height);
      final scale = extent / 1536;
      final origin = Offset(width / 2 - 512 * scale, (height - extent) / 2);
      final energy = layer == VehicleLayer.energy;
      final aux = data.battery12Volts;
      final amps = data.battery12Amps;
      final selectedModule = group == null ? null : layout?.moduleFor(group!);
      final spread = selectedModule == null
          ? null
          : balance?.spread(selectedModule.id);
      final offset = selectedModule == null
          ? null
          : balance?.deviation(selectedModule.id);
      final pad = math.min(108.0, (width - 590 * scale) / 2 + 7);
      void hit(Offset p) {
        if (layer != VehicleLayer.cells ||
            data.cells.isEmpty ||
            layout == null) {
          return;
        }
        final n = layout!.hit((p - origin) / scale);
        if (n == null) return;
        if (balance == null) {
          choose(n);
          return;
        }
        final md = layout!.moduleFor(n);
        if (group == null || !md.contains(group!)) choose(data.lowestGroup(md));
      }

      Widget tag(
        bool left,
        double fraction,
        String title,
        String value,
        Color color,
        IconData icon, {
        int? jumpTo,
        VoidCallback? onTap,
        PowerFlow? flow,
        String? secondLine,
        Key? key,
      }) {
        return Positioned(
          key: key,
          top: height * fraction,
          left: left ? 0 : null,
          right: left ? null : 0,
          width: pad,
          child: GestureDetector(
            onTap:
                onTap ??
                (jumpTo == null
                    ? null
                    : () {
                        choose(jumpTo);
                        expand();
                      }),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 7),
              decoration: BoxDecoration(
                color: const Color(0xfaffffff),
                gradient: flow == null
                    ? null
                    : LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Colors.white,
                          Color.lerp(
                            Colors.white,
                            flow.start,
                            flow.active ? .16 + .25 * flow.level : .11,
                          )!,
                        ],
                      ),
                borderRadius: BorderRadius.circular(15),
                border: Border.all(
                  color: color.withValues(
                    alpha: flow?.active == true ? .32 : .17,
                  ),
                ),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x0f223344),
                    blurRadius: 10,
                    offset: Offset(0, 3),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    height: 18,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        children: [
                          Icon(icon, color: color, size: 14),
                          const SizedBox(width: 3),
                          Text(
                            tr(title),
                            style: smallText.copyWith(fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 3),
                  _readout(
                    value,
                    style: TextStyle(
                      color: color,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                    height: 19,
                  ),
                  if (secondLine != null)
                    _readout(
                      secondLine,
                      style: TextStyle(
                        color: secondLine == '—' ? muted : ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                      height: 18,
                    ),
                ],
              ),
            ),
          ),
        );
      }

      Widget extremum(bool low) {
        final value = low ? data.min : data.max;
        final available = data.cells.isNotEmpty;
        final flat = relative && data.min == data.max;
        final n = available && !flat
            ? data.extreme(value, relative ? group : null)
            : null;
        return tag(
          low,
          low ? .27 : .66,
          n == null
              ? (low ? 'Минимум' : 'Максимум')
              : '${low ? 'Мин' : 'Макс'} №$n',
          !available
              ? '—'
              : relative
              ? '${data.offsetText(value)} мВ'
              : '$value мВ',
          flat ? muted : (low ? _blue : _warm),
          low ? Icons.south : Icons.north,
          jumpTo: n,
          onTap: relative && n != null
              ? () => choose(data.extreme(value, group, next: true))
              : null,
        );
      }

      return SizedBox(
        height: height,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(28),
                  gradient: const RadialGradient(
                    radius: .64,
                    colors: [Color(0xffdce7ed), paper],
                  ),
                ),
              ),
            ),
            Positioned(
              left: origin.dx,
              top: origin.dy,
              width: 1024 * scale,
              height: extent,
              child: RepaintBoundary(
                child: Image.asset(
                  'assets/ze1.png',
                  excludeFromSemantics: true,
                  fit: BoxFit.contain,
                ),
              ),
            ),
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) => hit(d.localPosition),
                onHorizontalDragUpdate: layer == VehicleLayer.cells
                    ? (d) => hit(d.localPosition)
                    : null,
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _ScenePaint(
                      data,
                      balance,
                      relative,
                      layout,
                      layer,
                      group,
                      origin,
                      scale,
                    ),
                  ),
                ),
              ),
            ),
            if (energy) ...[
              Positioned.fill(
                child: IgnorePointer(
                  child: RepaintBoundary(
                    key: const ValueKey('power-paths'),
                    child: CustomPaint(
                      painter: _FlowPaint(data, pulse, origin, scale),
                    ),
                  ),
                ),
              ),
              for (final entry in _ends.entries)
                _FlowConnector(
                  entry.key,
                  data.flow(entry.key),
                  origin + entry.value * scale,
                  (48 * scale).clamp(11.5, 15.0),
                ),
            ],
            if (!energy && layout != null)
              for (final all in [
                false,
                if (layer == VehicleLayer.cells && balance == null) true,
              ])
                Positioned(
                  left: all ? null : 0,
                  right: all ? 0 : null,
                  top: 6,
                  child: FilledButton.icon(
                    key: ValueKey(all ? 'show-all-groups' : 'open-pack-plan'),
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: ink,
                      minimumSize: const Size(0, 42),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      side: const BorderSide(color: rule),
                    ),
                    icon: Icon(
                      all
                          ? Icons.grid_view_rounded
                          : Icons.open_in_full_rounded,
                      size: 16,
                    ),
                    label: Text(
                      tr(all ? 'Все 96' : 'План'),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    onPressed: all
                        ? () => _scrollCells(context, toGrid: true)
                        : expand,
                  ),
                ),
            if (energy) ...[
              // Nose up: the auxiliary battery is on the car's left,
              // beside the drive unit. It is not part of the HV flow path.
              Positioned(
                left: origin.dx + 263 * scale,
                top: origin.dy + 137 * scale,
                width: 111 * scale,
                height: 141 * scale,
                child: const CustomPaint(
                  key: ValueKey('vehicle-aux-battery'),
                  painter: _AuxBatteryPaint(),
                ),
              ),
              tag(
                true,
                .04,
                data._auxVcm == null && data._auxLbc != null
                    ? '12 В LBC'
                    : 'АКБ 12 В',
                aux == null ? '—' : '${_n(aux, 2)} В',
                aux == null && amps == null ? muted : _blue,
                Icons.electrical_services_rounded,
                secondLine: amps == null
                    ? '—'
                    : amps.abs() < .005
                    ? '0,00 А'
                    : '${amps > 0 ? "+" : ""}${_n(amps, 2)} А',
                key: const ValueKey('vehicle-aux-readings'),
              ),
              tag(
                false,
                .012,
                'Разъём',
                data.charger,
                data.flow(FlowBranch.port).ink,
                Icons.ev_station_rounded,
                flow: data.flow(FlowBranch.port),
              ),
              tag(
                false,
                .215,
                data.regenerating ? 'Рекуперация' : 'Мотор',
                _power(data.regenerating ? data.intoBattery : data.motor),
                data.flow(FlowBranch.motor).ink,
                Icons.electric_bolt_rounded,
                flow: data.flow(FlowBranch.motor),
              ),
              tag(
                true,
                .33,
                'Климат',
                _power(data.ac),
                data.flow(FlowBranch.climate).ink,
                Icons.ac_unit_rounded,
                flow: data.flow(FlowBranch.climate),
              ),
              Positioned(
                left: 0,
                top: height * .61,
                width: pad,
                child: _RelayBadge(data),
              ),
              tag(
                false,
                .61,
                'Батарея',
                data.soc == null ? 'Нет данных' : '${_n(data.soc!)} %',
                data.flow(FlowBranch.battery).ink,
                Icons.battery_std_rounded,
                flow: data.flow(FlowBranch.battery),
              ),
            ] else if (balance != null && selectedModule != null) ...[
              tag(
                true,
                .27,
                'MD${selectedModule.id}',
                spread == null ? '—' : '$spread мВ',
                spread == null ? muted : _warm,
                Icons.swap_vert_rounded,
                jumpTo: spread == null ? null : group,
              ),
              tag(
                false,
                .66,
                'К среднему',
                offset == null
                    ? '—'
                    : offset.abs() < .05
                    ? '0,0 мВ'
                    : '${offset > 0 ? "+" : ""}${_n(offset)} мВ',
                offset == null || offset.abs() < .05
                    ? muted
                    : offset < 0
                    ? _blue
                    : _warm,
                Icons.show_chart_rounded,
                jumpTo: offset == null ? null : group,
              ),
            ] else if (layer == VehicleLayer.cells &&
                group != null &&
                layout != null) ...[
              extremum(true),
              extremum(false),
            ] else if (layer == VehicleLayer.temperature && layout != null) ...[
              for (final e in layout!.sensors.entries)
                tag(
                  _leftSensor(layout!, e.key),
                  _sensorY(layout!, e.key),
                  layout!.kwh == 62 && (e.key == 2 || e.key == 4)
                      ? 'T${e.key}  MD${e.value} ?'
                      : 'T${e.key}  MD${e.value}',
                  data.sensors[e.key] == null
                      ? '—'
                      : '${_n(data.sensors[e.key]!, 0)} °C',
                  data.sensors[e.key] == null
                      ? muted
                      : _heat(layout!, data.sensors, data.sensors[e.key]!),
                  Icons.thermostat_outlined,
                  jumpTo: layout!.module(e.value).start,
                ),
            ],
          ],
        ),
      );
    },
  );
}

bool _leftSensor(PackLayout l, int n) => l.kwh == 62 ? n == 2 : n != 1;
double _sensorY(PackLayout l, int n) => (l.kwh == 62
    ? const {1: .72, 2: .70, 3: .33, 4: .525}
    : const {1: .67, 2: .57, 4: .35})[n]!;
Color _heat(PackLayout layout, Map<int, double> sensors, double t) {
  final values = [
    for (final n in layout.sensors.keys)
      if (sensors[n] != null) sensors[n]!,
  ];
  if (values.isEmpty) return _gray;
  final lo = values.reduce(math.min), hi = values.reduce(math.max);
  if (lo == hi) return _green;
  final p = (t - lo) / (hi - lo);
  return p < .5
      ? Color.lerp(_blue, _green, p * 2)!
      : Color.lerp(_green, _warm, p * 2 - 1)!;
}

double _interpolate(
  Map<int, Offset> points,
  Map<int, double> sensors,
  Offset position,
) {
  assert(points.length >= 2);
  var weights = 0.0, total = 0.0;
  for (final e in points.entries) {
    final weight = 1 / ((e.value - position).distanceSquared + 900);
    weights += weight;
    total += weight * sensors[e.key]!;
  }
  return total / weights;
}

class _ScenePaint extends CustomPainter {
  _ScenePaint(
    this.f,
    this.balance,
    this.relative,
    this.layout,
    this.layer,
    this.group,
    this.origin,
    this.scale,
  );
  final VehicleFrame f;
  final bool relative;
  final PackBalance? balance;
  final PackLayout? layout;
  final VehicleLayer layer;
  final int? group;
  final Offset origin;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(origin.dx, origin.dy);
    canvas.scale(scale);
    final energy = layer == VehicleLayer.energy;
    final l = layout;
    final pack = RRect.fromRectAndRadius(
      const Rect.fromLTRB(234, 505, 790, 1242),
      const Radius.circular(38),
    );
    final p = Paint();
    canvas.drawRRect(pack, p..color = const Color(0xe31b334b));
    canvas.drawRRect(
      pack,
      p
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..color = const Color(0xff859eb4),
    );
    p.style = PaintingStyle.fill;
    for (final x in [244.0, 780.0]) {
      for (var i = 0; i < 9; i++) {
        canvas.drawCircle(
          Offset(x, 556 + i * 80),
          4,
          p..color = const Color(0xffd3dee6),
        );
      }
    }
    if (l != null) {
      final points = <int, Offset>{
        for (final e in l.sensors.entries)
          if (f.sensors.containsKey(e.key)) e.key: l.module(e.value).box.center,
      };
      final temps = layer == VehicleLayer.temperature;
      for (final md in l.modules) {
        final rect = md.box;
        final base = RRect.fromRectAndRadius(rect, const Radius.circular(9));
        canvas.drawRRect(base, p..color = const Color(0xff6a8297));
        if (balance case final b?) {
          final color = _imbalanceColor(b, md.id);
          canvas.drawRRect(base, p..color = color);
          final worst = b.worst.contains(md.id);
          final selected = b.available && group != null && md.contains(group!);
          if (worst || selected) {
            canvas.drawRRect(
              base.deflate(2.5),
              p
                ..style = PaintingStyle.stroke
                ..strokeWidth = 6
                ..color = selected ? Colors.white : const Color(0xffffdc7e),
            );
            p.style = PaintingStyle.fill;
          }
          if (b.spread(md.id) case final mv?) {
            final label = TextPainter(
              text: TextSpan(
                text: tr('$mv'),
                style: const TextStyle(
                  color: Color(0xff10263b),
                  fontSize: 47,
                  fontWeight: FontWeight.w800,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              textDirection: TextDirection.ltr,
            )..layout();
            final turn = rect.width < 60;
            final factor = math.min(
              1.0,
              math.min(
                ((turn ? rect.height : rect.width) - 14) / label.width,
                ((turn ? rect.width : rect.height) - 8) / label.height,
              ),
            );
            canvas.save();
            canvas.translate(rect.center.dx, rect.center.dy);
            if (turn) canvas.rotate(-math.pi / 2);
            canvas.scale(factor);
            label.paint(canvas, Offset(-label.width / 2, -label.height / 2));
            label.dispose();
            canvas.restore();
          }
          continue;
        }
        if (temps) {
          canvas.save();
          canvas.clipRRect(base);
          // Inverse distance weights for display only. Do not invent a
          // thermal field when only one sensor answered.
          if (points.length >= 2) {
            for (var x = rect.left; x < rect.right; x += 12) {
              for (var y = rect.top; y < rect.bottom; y += 12) {
                final value = _interpolate(
                  points,
                  f.sensors,
                  Offset(x + 6, y + 6),
                );
                canvas.drawRect(
                  Rect.fromLTWH(x, y, 13, 13),
                  p..color = _heat(l, f.sensors, value),
                );
              }
            }
          }
          canvas.restore();
        } else {
          for (var j = 0; j < md.count; j++) {
            final g = md.start + j;
            final area = md.stripe(j).deflate(1.6);
            final cell = RRect.fromRectAndRadius(
              area,
              const Radius.circular(3.2),
            );
            if (energy) {
              p.shader = LinearGradient(
                colors: !f.flow(FlowBranch.battery).active
                    ? const [
                        Color(0xff455d72),
                        Color(0xff879bad),
                        Color(0xffb3c5cf),
                        Color(0xff526d82),
                      ]
                    : const [
                        Color(0xff075b68),
                        Color(0xff3aac9b),
                        Color(0xff6aceb1),
                        Color(0xff116b76),
                      ],
              ).createShader(area);
            } else {
              p.color = f.cells.isEmpty
                  ? const Color(0xff637b91)
                  : f.voltageColor(f.cells[g - 1], relative: relative);
            }
            canvas.drawRRect(cell, p);
            p.shader = null;
            if (layer == VehicleLayer.cells && g == group) {
              canvas.drawRRect(
                cell,
                p
                  ..style = PaintingStyle.stroke
                  ..color = Colors.white
                  ..strokeWidth = 5,
              );
              p.style = PaintingStyle.fill;
            }
          }
        }
        if (layer == VehicleLayer.cells &&
            group != null &&
            md.contains(group!)) {
          canvas.drawRRect(
            base.inflate(1),
            p
              ..style = PaintingStyle.stroke
              ..strokeWidth = 7
              ..color = Colors.white,
          );
          p.style = PaintingStyle.fill;
        }
      }
      if (temps) {
        for (final e in points.entries) {
          final pos = e.value;
          final left = _leftSensor(l, e.key);
          final tip = Offset(
            left ? 170 : 854,
            (_sensorY(l, e.key) * size.height + 22 - origin.dy) / scale,
          );
          final path = Path()
            ..moveTo(pos.dx, pos.dy)
            ..lineTo(tip.dx, tip.dy);
          canvas.drawPath(
            path,
            p
              ..color = const Color(0xaa0e2943)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 7,
          );
          canvas.drawPath(
            path,
            p
              ..color = Colors.white
              ..strokeWidth = 3,
          );
          p.style = PaintingStyle.fill;
          canvas.drawCircle(pos, 24, p..color = Colors.white);
          canvas.drawCircle(
            pos,
            14,
            p..color = _heat(l, f.sensors, f.sensors[e.key]!),
          );
        }
      }
      if (balance == null &&
          layer == VehicleLayer.cells &&
          group != null &&
          f.cells.isNotEmpty) {
        for (final (mv, color) in [(f.min, _blue), (f.max, _warm)]) {
          final n = f.extreme(mv, relative ? group : null);
          final m = l.moduleFor(n);
          final at = m.stripe(n - m.start).center;
          if (f.min == f.max) break;
          final to = Offset(
            mv == f.min ? 158 : 866,
            (((mv == f.min ? .27 : .66) * size.height + 22) - origin.dy) /
                scale,
          );
          canvas.drawLine(
            at,
            to,
            p
              ..strokeWidth = 7
              ..color = Colors.white,
          );
          canvas.drawLine(
            at,
            to,
            p
              ..strokeWidth = 4
              ..color = color,
          );
          canvas.drawCircle(at, 16, p..color = Colors.white);
          canvas.drawCircle(at, 9, p..color = color);
        }
      }
    }
    _motor(canvas);
    canvas.restore();
  }

  void _motor(Canvas c) {
    final p = Paint();
    void block(Rect r, List<Color> colors, double radius) {
      final box = RRect.fromRectAndRadius(r, Radius.circular(radius));
      p.shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: colors,
      ).createShader(r);
      c.drawRRect(box, p);
      p.shader = null;
      c.drawRRect(
        box,
        p
          ..style = PaintingStyle.stroke
          ..color = const Color(0xff35495a)
          ..strokeWidth = 3,
      );
      p.style = PaintingStyle.fill;
    }

    const steel = [
      Color(0xff5d758c),
      Color(0xffe6f4fb),
      Color(0xff9aafbe),
      Color(0xff324858),
    ];
    block(const Rect.fromLTWH(226, 224, 572, 26), steel, 9);
    for (final x in [229.0, 738.0]) {
      block(Rect.fromLTWH(x, 155, 57, 168), const [
        Color(0xff0f1926),
        Color(0xff3e5366),
        Color(0xff101e2b),
      ], 17);
    }
    block(const Rect.fromLTRB(393, 174, 638, 305), steel, 24);
    block(const Rect.fromLTRB(408, 187, 479, 297), const [
      Color(0xff2e475b),
      Color(0xff86a4b7),
      Color(0xff1a3347),
    ], 18);
    for (var i = 0; i < 8; i++) {
      final x = 498 + 13.0 * i;
      c.drawLine(
        Offset(x, 181),
        Offset(x, 297),
        p
          ..color = const Color(0xff6c8194)
          ..strokeWidth = 4,
      );
    }
    block(const Rect.fromLTRB(437, 132, 588, 207), steel, 11);
    for (final x in [452.0, 575.0]) {
      for (final y in [145.0, 192.0]) {
        c.drawCircle(Offset(x, y), 5, p..color = const Color(0xff26465b));
      }
    }
    c.drawLine(
      const Offset(464, 167),
      const Offset(555, 167),
      p
        ..color = f.flow(FlowBranch.motor).end
        ..strokeWidth = 12
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_ScenePaint old) => true;
}

/// A small, fixed drawing of the 12 V unit. The posts and case remain
/// identifiable when the car is scaled down to the narrowest phones.
class _AuxBatteryPaint extends CustomPainter {
  const _AuxBatteryPaint();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 137, size.height / 174);
    final p = Paint()..strokeCap = StrokeCap.round;
    void box(Rect rect, double radius, Color color) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(radius)),
        p..color = color,
      );
    }

    const lid = Rect.fromLTRB(5, 5, 132, 169);
    box(const Rect.fromLTWH(0, 0, 137, 174), 15, Colors.white);
    box(lid, 11, const Color(0xff14293f));
    const face = Rect.fromLTRB(10, 10, 127, 159);
    const metal = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color(0xff607f9c), Color(0xff263c54), Color(0xff14283b)],
    );
    p.shader = metal.createShader(face);
    canvas.drawRRect(
      RRect.fromRectAndRadius(face, const Radius.circular(7)),
      p,
    );
    p.shader = null;
    box(const Rect.fromLTRB(10, 49, 127, 57), 3, const Color(0xff101f2e));
    box(const Rect.fromLTRB(21, 71, 116, 128), 5, const Color(0xff389bf5));
    for (var i = 0; i < 6; i++) {
      canvas.drawCircle(
        Offset(23.5 + 18 * i, 143),
        6,
        p..color = const Color(0xff7c92a7),
      );
    }
    for (final x in [30.0, 107.0]) {
      final center = Offset(x, 29);
      final positive = x < 68;
      box(
        Rect.fromCenter(center: center, width: 37, height: 33),
        6,
        positive ? const Color(0xfff44037) : const Color(0xff0a1620),
      );
      p
        ..color = Colors.white
        ..strokeWidth = 6;
      canvas.drawLine(
        center - const Offset(9, 0),
        center + const Offset(9, 0),
        p,
      );
      if (positive) {
        canvas.drawLine(
          center - const Offset(0, 9),
          center + const Offset(0, 9),
          p,
        );
      }
    }
    canvas.drawPath(
      Path()
        ..moveTo(75, 74)
        ..lineTo(44, 104)
        ..lineTo(65, 104)
        ..lineTo(59, 126)
        ..lineTo(93, 94)
        ..lineTo(71, 94)
        ..close(),
      p..color = Colors.white,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_AuxBatteryPaint oldDelegate) => false;
}
