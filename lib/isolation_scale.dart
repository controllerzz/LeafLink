import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'battery_run.dart';
import 'theme.dart';
import 'i18n.dart';

// Display ranges, in MΩ. The colour reflects a single reading. It does not
// model the VCM's DTC timers or the vehicle's diagnostic enable conditions.
enum IsolationZone {
  low(Color(0xffed4944), Color(0xffba242c), 'Красная зона'),
  middle(Color(0xffffc82c), Color(0xff886000), 'Жёлтая зона'),
  high(Color(0xff19ad76), Color(0xff087650), 'Зелёная зона');

  const IsolationZone(this.color, this.ink, this.label);
  final Color color;
  final Color ink;
  final String label;
  static const redLimit = 0.250;
  static const greenStart = 0.500;

  static IsolationZone? of(double? mohm) {
    if (mohm == null || !mohm.isFinite || mohm < 0) return null;
    if (mohm <= redLimit) return low;
    if (mohm < greenStart) return middle;
    return high;
  }

  // The three ranges are equally wide. Expand the lower part of the last
  // range logarithmically so the entire VCM curve up to 10 MΩ fits.
  double position(double mohm) => switch (this) {
    low => mohm / redLimit / 3,
    middle => (1 + (mohm - redLimit) / (greenStart - redLimit)) / 3,
    high =>
      (2 +
              math.log(math.min(10, mohm) / greenStart) /
                  math.log(10 / greenStart)) /
          3,
  };
}

Color isolationInk(double? mohm) => IsolationZone.of(mohm)?.ink ?? muted;

class IsolationScale extends StatelessWidget {
  const IsolationScale(this.mohm, {this.raw, this.source, super.key});
  factory IsolationScale.forRun(BatteryRun run) => IsolationScale(
    run.isolationMohm,
    raw: run.values['isolation'],
    source: run.kind == RunKind.manual ? null : run.isolationSource,
  );
  final IsolationSource? source;
  final num? raw;
  final double? mohm;

  @override
  Widget build(BuildContext context) {
    final zone = IsolationZone.of(mohm);
    final code = raw;
    final controller = source?.label;
    final label =
        controller != null &&
            zone != null &&
            code is int &&
            code >= 0 &&
            code < 0x03ff
        ? '$controller $code'
        : controller;
    return Semantics(
      label: tr(
        zone == null
            ? 'Нет замера изоляции${label == null ? '' : ', $label'}'
            : '${zone.label}. ${label ?? ''} Красная до 250 кОм включительно, зелёная от 500 кОм.',
      ),
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: double.infinity,
              height: 20,
              child: CustomPaint(painter: _Gauge(mohm)),
            ),
            // Keep the ticks in place when a controller starts reporting
            // a raw code and its label must scale down to fit.
            SizedBox(
              height: 18,
              child: Row(
                children: [
                  const Spacer(),
                  const _Tick('250 кОм'),
                  const _Tick('500 кОм'),
                  if (label == null)
                    const Spacer()
                  else
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text(
                          tr(label),
                          style: const TextStyle(
                            color: muted,
                            fontSize: 11,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Tick extends StatelessWidget {
  const _Tick(this.label);
  final String label;
  @override
  Widget build(BuildContext context) => Expanded(
    flex: 2,
    child: Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          tr(label),
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            height: 1.3,
            color: muted,
          ),
        ),
      ),
    ),
  );
}

class _Gauge extends CustomPainter {
  const _Gauge(this.mohm);
  final double? mohm;

  @override
  void paint(Canvas canvas, Size size) {
    final zone = IsolationZone.of(mohm);
    final third = size.width / 3;
    if (third <= 2) return;
    final paint = Paint();
    for (final section in IsolationZone.values) {
      final left = third * section.index;
      final rect = Rect.fromLTWH(left + 1, size.height / 2 - 4, third - 2, 8);
      paint.color = zone == null ? rule : section.color;
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(4)),
        paint,
      );
    }
    if (zone == null) return;
    final center = Offset(size.width * zone.position(mohm!), size.height / 2);
    canvas.drawCircle(center, 8, paint..color = ink);
    canvas.drawCircle(center, 6, paint..color = Colors.white);
    canvas.drawCircle(center, 4, paint..color = zone.color);
  }

  @override
  bool shouldRepaint(_Gauge oldDelegate) => oldDelegate.mohm != mohm;
}
