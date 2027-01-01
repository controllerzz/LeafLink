import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'theme.dart';
import 'i18n.dart';

enum EcuMark {
  unknown('Не проверен', Color(0xff8895a4), Icons.circle_outlined),
  scanning('Идёт опрос', Color(0xff196dbe), Icons.sync_rounded),
  missing('Нет ответа', Color(0xff79828a), Icons.remove_circle_outline_rounded),
  present('Коды не прочитаны', Color(0xffaf6600), Icons.help_outline_rounded),
  healthy('Без ошибок', Color(0xff008062), Icons.check_circle_rounded),
  fault('Есть ошибки', Color(0xffc42b30), Icons.error_rounded);

  const EcuMark(this.caption, this.color, this.icon);
  final String caption;
  final Color color;
  final IconData icon;
}

@immutable
class EcuMarker {
  const EcuMarker({
    required this.id,
    required this.label,
    required this.state,
    required this.faults,
  });

  final String id, label;
  final EcuMark state;
  final int faults;
}

// Callouts refer to functional areas of this right-hand-drive illustration.
// They are not mounting coordinates. Distributed systems have no leader line.
enum _Zone {
  front('Спереди', 'Передние датчики', Offset(450, 96)),
  drive('Привод', 'Привод и питание', Offset(614, 244)),
  view('Обзор', 'Обзор и помощь водителю', Offset(476, 405)),
  driver('Водитель', 'Место водителя', Offset(674, 568)),
  battery('Батарея', 'Тяговая батарея', Offset(373, 1016)),
  interior('Салон', 'Системы салона', Offset(536, 759)),
  left('Радар Л', 'Задний радар слева', Offset(295, 1395)),
  right('Радар П', 'Задний радар справа', Offset(729, 1395)),
  chassis('Шасси', 'Шасси и тормоза'),
  body('Кузов', 'Кузовные системы'),
  network('Связь', 'Шлюзы и телематика'),
  other('Прочие', 'Другие системы');

  const _Zone(this.title, this.full, [this.anchor]);
  final String title, full;
  final Offset? anchor;
}

_Zone _zone(String id) => switch (id) {
  'LASER' ||
  'TBDSide_Obstacle_Warning_Front_Left' ||
  'TBDSide_Obstacle_Warning_Front_Right' => _Zone.front,
  'HCM' ||
  'TBD_OBC' ||
  'Motoro_Control_Unit' ||
  'IPDM_ER' ||
  'ENGINE' => _Zone.drive,
  'TBDAVM' || 'ADAS_sub' || 'TBDADAS_ICC' || 'LDW' || 'SONAR' => _Zone.view,
  'METER' || 'ACCELE_PEDAL_ACT' || 'EPS' || 'SBW' => _Zone.driver,
  'Lithium_Battery_Control' || 'LBC' => _Zone.battery,
  'HVAC' ||
  'MULTI_AV' ||
  'Wireless_Charger_Smartphone' ||
  'AIRBAG' => _Zone.interior,
  'SIDE_RADAR_LEFT' => _Zone.left,
  'SIDE_RADAR_RIGHT' => _Zone.right,
  'ABS' ||
  'CHASSIS_CONTROL' ||
  'ENERGY_FLOW' ||
  'EACT' ||
  'AIR_PRESSURE_MONITOR' ||
  'E_SUS' => _Zone.chassis,
  'BCM' ||
  'Digital_Sound_Controller' ||
  'TBDESS_CONTROLLER' ||
  'INTELLIGENT_KEY' => _Zone.body,
  'CAN_GATEWAY2' ||
  'CAN_GATEWAY3' ||
  'TBDSecurity_Gateway_Gen3' ||
  'Gateway' ||
  'TBDA_IVCRenault_common' ||
  'DCM' => _Zone.network,
  _ => _Zone.other,
};

String ecuZoneLabel(String id) => _zone(id).full;

EcuMark _summary(List<EcuMarker> group) {
  final states = {for (final item in group) item.state};
  if (states.length == 1) return states.first;
  for (final mark in [EcuMark.fault, EcuMark.scanning, EcuMark.present]) {
    if (states.contains(mark)) return mark;
  }
  // One successful reply cannot establish the state of the entire group.
  return EcuMark.unknown;
}

class EcuMap extends StatefulWidget {
  const EcuMap({super.key, required this.items, required this.onOpen});
  final List<EcuMarker> items;
  final ValueChanged<String> onOpen;

  @override
  State<EcuMap> createState() => _EcuMapState();
}

class _EcuMapState extends State<EcuMap> {
  final _revision = ValueNotifier<int>(0);
  bool _showing = false;

  @override
  void didUpdateWidget(EcuMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_showing) {
      // The modal has its own route, so notify after the parent rebuilds.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _showing) _revision.value++;
      });
    }
  }

  @override
  void dispose() {
    _revision.dispose();
    super.dispose();
  }

  Future<void> _open(_Zone zone, List<EcuMarker> group) async {
    if (_showing || group.isEmpty) return;
    if (group.length == 1) {
      widget.onOpen(group.single.id);
      return;
    }
    _showing = true;
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      showDragHandle: true,
      builder: (context) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .72,
          ),
          child: ValueListenableBuilder<int>(
            valueListenable: _revision,
            builder: (_, _, _) => ListView(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
              shrinkWrap: true,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                  child: Text(tr(zone.full), style: section),
                ),
                for (final marker in (mounted ? widget.items : group))
                  if (_zone(marker.id) == zone)
                    ListTile(
                      key: ValueKey('ecu-marker-${marker.id}'),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                      leading: Icon(
                        marker.state.icon,
                        color: marker.state.color,
                      ),
                      title: Text(
                        tr(marker.label),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        tr(
                          marker.state == EcuMark.fault && marker.faults > 0
                              ? 'Кодов DTC  ${marker.faults}'
                              : marker.state.caption,
                        ),
                        style: smallText.copyWith(color: marker.state.color),
                      ),
                      trailing: const Icon(
                        Icons.chevron_right_rounded,
                        color: muted,
                      ),
                      onTap: () => Navigator.pop(context, marker.id),
                    ),
              ],
            ),
          ),
        ),
      ),
    );
    _showing = false;
    if (mounted && result != null && widget.items.any((m) => m.id == result)) {
      widget.onOpen(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    final groups = {for (final z in _Zone.values) z: <EcuMarker>[]};
    for (final item in widget.items) {
      groups[_zone(item.id)]!.add(item);
    }
    final states = {for (final e in groups.entries) e.key: _summary(e.value)};
    Widget tile(_Zone z) {
      final group = groups[z]!;
      if (group.isEmpty) return const SizedBox.shrink();
      return _Callout(
        zone: z,
        markers: group,
        state: states[z]!,
        onTap: () => _open(z, group),
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        color: Colors.white,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 12, 10, 14),
        child: LayoutBuilder(
          builder: (context, box) {
            final width = box.maxWidth;
            final height = (width * 1.12).clamp(298.0, 412.0);
            final side = math.min(125.0, width * .295);
            final columnCount = width < 430 ? 2 : 3;
            final areas = [
              for (final z in _Zone.values)
                if (groups[z]!.isNotEmpty && z.anchor != null) z,
            ];
            final distributed = [
              for (final z in _Zone.values)
                if (groups[z]!.isNotEmpty && z.anchor == null) z,
            ];
            final diagram = _Schematic(side, {
              for (final z in areas) z: states[z]!,
            });
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (areas.isNotEmpty) ...[
                  SizedBox(
                    height: height,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(18),
                              gradient: const RadialGradient(
                                radius: .68,
                                colors: [Color(0xffddecfa), Colors.white],
                              ),
                            ),
                          ),
                        ),
                        RepaintBoundary(
                          child: Image.asset(
                            'assets/ze1.png',
                            height: height,
                            fit: BoxFit.contain,
                            excludeFromSemantics: true,
                          ),
                        ),
                        Positioned.fill(
                          child: GestureDetector(
                            key: const ValueKey('ecu-zone-diagram'),
                            excludeFromSemantics: true,
                            behavior: HitTestBehavior.opaque,
                            onTapUp: (tap) {
                              final z = diagram.pick(
                                Size(width, height),
                                tap.localPosition,
                              );
                              if (z != null) _open(z, groups[z]!);
                            },
                            child: CustomPaint(painter: diagram),
                          ),
                        ),
                        for (final z in areas)
                          Positioned(
                            top: height * _row(z) - 25,
                            left: z.index.isEven ? 0 : null,
                            right: z.index.isOdd ? 0 : null,
                            width: side,
                            child: tile(z),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                if (distributed.isNotEmpty)
                  Row(
                    children: [
                      for (final z in distributed) ...[
                        if (z != distributed.first) const SizedBox(width: 6),
                        Expanded(child: tile(z)),
                      ],
                    ],
                  ),
                const SizedBox(height: 12),
                Wrap(
                  runSpacing: 4,
                  children: [
                    for (final m in const [
                      EcuMark.healthy,
                      EcuMark.fault,
                      EcuMark.missing,
                      EcuMark.present,
                      EcuMark.unknown,
                      EcuMark.scanning,
                    ])
                      SizedBox(
                        width: width / columnCount - .1,
                        height: 20,
                        child: Row(
                          children: [
                            const SizedBox(width: 3),
                            Icon(m.icon, size: 15, color: m.color),
                            const SizedBox(width: 4),
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  tr(m.caption),
                                  style: smallText.copyWith(fontSize: 12),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 9),
                Text(
                  tr('Расположение показано условно'),
                  textAlign: TextAlign.center,
                  style: smallText.copyWith(fontSize: 12),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Callout extends StatelessWidget {
  const _Callout({
    required this.zone,
    required this.markers,
    required this.state,
    required this.onTap,
  });
  final _Zone zone;
  final List<EcuMarker> markers;
  final EcuMark state;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = state.color;
    final highlight = state == EcuMark.fault || state == EcuMark.scanning;
    final label = markers
        .map((e) => '${e.label}, ${e.state.caption}')
        .join('. ');
    return Semantics(
      button: true,
      label: tr('${zone.full}. $label'),
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: Color.alphaBlend(
          color.withValues(alpha: highlight ? .08 : .025),
          Colors.white,
        ),
        elevation: 2,
        shadowColor: const Color(0x291e3448),
        shape: RoundedRectangleBorder(
          side: BorderSide(
            color: color.withValues(alpha: highlight ? .48 : .22),
          ),
          borderRadius: BorderRadius.circular(14),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('ecu-zone-${zone.name}'),
          onTap: onTap,
          child: SizedBox(
            height: 50,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    height: 21,
                    child: Row(
                      children: [
                        Expanded(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              tr(zone.title),
                              style: TextStyle(
                                color: highlight ? color : ink,
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                              ),
                            ),
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          color: highlight ? color : muted,
                          size: 13,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 3),
                  SizedBox(
                    height: 13,
                    child: FittedBox(
                      alignment: Alignment.centerLeft,
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final (i, m) in markers.indexed) ...[
                            if (i > 0) const SizedBox(width: 1),
                            Icon(
                              m.state.icon,
                              key: ValueKey('ecu-dot-${m.id}'),
                              size: 12,
                              color: m.state.color,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

double _row(_Zone z) => const [.12, .35, .615, .875][z.index ~/ 2];

class _Schematic extends CustomPainter {
  const _Schematic(this.side, this.states);
  final double side;
  final Map<_Zone, EcuMark> states;

  Offset _anchor(Size size, _Zone zone) =>
      Offset(size.width / 2, 0) +
      (zone.anchor! - const Offset(512, 0)) * (size.height / 1536);

  _Zone? pick(Size size, Offset tap) {
    _Zone? nearest;
    double best = 24 * 24;
    for (final z in states.keys) {
      final distance = (_anchor(size, z) - tap).distanceSquared;
      if (distance < best) {
        nearest = z;
        best = distance;
      }
    }
    return nearest;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.height / 1536;
    final cx = size.width / 2;
    Offset project(double x, double y) =>
        Offset(cx + (x - 512) * scale, y * scale);
    final pen = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final pack = RRect.fromRectAndRadius(
      Rect.fromPoints(project(315, 840), project(709, 1160)),
      const Radius.circular(5),
    );
    canvas.drawRRect(pack, pen..color = const Color(0x5086acc5));
    canvas.drawRRect(
      pack,
      pen
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = const Color(0xc9ffffff),
    );
    for (final y in const <double>[920, 1000, 1080]) {
      canvas.drawLine(project(315, y), project(709, y), pen);
    }
    canvas.drawLine(project(512, 840), project(512, 1160), pen);
    canvas.drawCircle(project(674, 568), 66 * scale, pen..strokeWidth = 2);
    canvas.drawLine(project(610, 568), project(738, 568), pen);
    for (final e in states.entries) {
      final z = e.key;
      final color = e.value.color;
      final at = _anchor(size, z);
      final x = z.index.isEven ? side - 2 : size.width - side + 2;
      final y = size.height * _row(z);
      final path = Path()
        ..moveTo(x, y)
        ..lineTo((x + at.dx) / 2, y)
        ..lineTo(at.dx, at.dy);
      canvas.drawPath(
        path,
        pen
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.6
          ..color = Colors.white,
      );
      canvas.drawPath(
        path,
        pen
          ..strokeWidth = 1.5
          ..color = color,
      );
      canvas.drawCircle(
        at,
        9,
        pen
          ..style = PaintingStyle.fill
          ..color = color.withValues(alpha: .21),
      );
      canvas.drawCircle(at, 5.5, pen..color = Colors.white);
      canvas.drawCircle(at, 3.75, pen..color = color);
    }
  }

  @override
  bool shouldRepaint(_Schematic oldDelegate) =>
      oldDelegate.side != side ||
      oldDelegate.states.length != states.length ||
      states.entries.any((e) => oldDelegate.states[e.key] != e.value);
}
