import 'package:flutter/material.dart';

import 'battery_run.dart';
import 'theme.dart';
import 'i18n.dart';

/// One observation only. The reported Ah already includes ageing.
/// SOH scales the estimated nameplate energy, never the measured Ah again.
class CapacityEstimate {
  CapacityEstimate._(this.soh, this.hx, this.soc, this.ah, this.nominal);
  final double soh, ah;
  final double? hx, soc;
  final int? nominal;
  double get wear => 100 - soh;
  double get originalAh => ah * 100 / soh;
  double get lostAh => originalAh - ah;
  double? get leftAh => soc == null ? null : ah * soc! / 100;
  double? get fullEnergy => nominal == null ? null : nominal! * soh / 100;
  double? get leftEnergy =>
      leftAh == null || fullEnergy == null ? null : fullEnergy! * soc! / 100;

  static CapacityEstimate? from(BatteryRun run) {
    final v = run.values;
    final ah = v['ah'] ?? v['packAh'];
    final soh = v['soh'];
    final soc = v['soc'];
    final hx = v['hx'];
    if (ah == null ||
        !ah.isFinite ||
        ah <= 0 ||
        soh == null ||
        !soh.isFinite ||
        soh <= 0 ||
        soh > 100) {
      return null;
    }
    final pct = soc != null && soc >= 0 && soc <= 100 ? soc.toDouble() : null;
    return CapacityEstimate._(
      soh.toDouble(),
      hx != null && hx > 0 && hx <= 200 ? hx.toDouble() : null,
      pct,
      ah.toDouble(),
      run.estimatedKwh,
    );
  }
}

const _teal = Color(0xff007e74);
const _free = Color(0xffb3c9df);
const _loss = Color(0xffc85713);
String _f(num n, [int digits = 2]) =>
    n.toStringAsFixed(digits).replaceFirst('.', ',');
String _ah(num n) => '${_f(n)} А·ч';
String _kwh(num n) => '≈ ${_f(n, 1)} кВт·ч';

class CapacityStrip extends StatelessWidget {
  const CapacityStrip(
    this.data, {
    super.key,
    required this.onTap,
    this.partial = const {},
    this.partialReceivedAt = const {},
  });
  final CapacityEstimate? data;
  final Map<String, num> partial;
  final Map<String, DateTime> partialReceivedAt;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final data = this.data;
    // 2101 also reports full Ah and SOC when 2161 (SOH) is unavailable.
    // Avoid pairing a new SOC with an older retained capacity or vice versa.
    final ahKey = partial.containsKey('packAh') ? 'packAh' : 'ah';
    final rawAh = partial[ahKey];
    final ah =
        data?.ah ??
        (rawAh != null && rawAh.isFinite && rawAh > 0 && rawAh <= 200
            ? rawAh
            : null);
    final soc = partial['soc'];
    final sameFrame =
        partialReceivedAt.isEmpty ||
        (partialReceivedAt[ahKey] != null &&
            partialReceivedAt[ahKey] == partialReceivedAt['soc']);
    final leftAh = data != null
        ? data.leftAh
        : sameFrame && ah != null && soc != null && soc >= 0 && soc <= 100
        ? ah * soc / 100
        : null;
    final full = data?.fullEnergy;
    final left = data?.leftEnergy;
    final second = left != null
        ? '≈ ${_f(left, 1)} из ${_f(full!, 1)}'
        : full != null
        ? '≈ ${_f(full, 1)}'
        : leftAh != null
        ? '≈ ${_ah(leftAh)}'
        : null;
    return Semantics(
      button: onTap != null,
      label: tr('Ёмкость батареи'),
      child: InkWell(
        borderRadius: BorderRadius.circular(26),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(17, 12, 17, 13),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    flex: 10,
                    child: _stat(
                      'Ёмкость',
                      ah == null ? '—' : _ah(ah),
                      ink,
                      Alignment.centerLeft,
                      21,
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (second != null || data == null)
                    Expanded(
                      flex: 11,
                      child: _stat(
                        full == null
                            ? 'Остаток'
                            : left == null
                            ? 'Полная, кВт·ч'
                            : 'Остаток, кВт·ч',
                        second ?? '—',
                        _teal,
                        Alignment.centerRight,
                        19,
                      ),
                    ),
                  if (onTap != null) ...[
                    const SizedBox(width: 3),
                    const Icon(
                      Icons.chevron_right_rounded,
                      size: 17,
                      color: muted,
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 7),
              if (data == null)
                const SizedBox(
                  height: 20,
                  child: Center(child: Divider(thickness: 8, color: rule)),
                )
              else
                _SohMarker(
                  soh: data.soh,
                  child: const DecoratedBox(
                    key: ValueKey('soh-gradient'),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.all(Radius.circular(8)),
                      gradient: LinearGradient(
                        colors: [
                          Color(0xffec584c),
                          Color(0xffff8c36),
                          Color(0xffedc84c),
                          Color(0xff7ac871),
                          Color(0xff05a585),
                        ],
                      ),
                    ),
                    child: SizedBox(height: 10, width: double.infinity),
                  ),
                ),
              const SizedBox(height: 6),
              _healthStats(data, partial),
            ],
          ),
        ),
      ),
    );
  }
}

Widget _stat(
  String name,
  String value,
  Color color,
  Alignment align,
  double size,
) => Column(
  crossAxisAlignment: CrossAxisAlignment.stretch,
  children: [
    SizedBox(
      height: 16,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: align,
        child: Text(
          tr(name),
          style: smallText.copyWith(
            fontSize: 13,
            height: 1.15,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    ),
    const SizedBox(height: 3),
    SizedBox(
      height: (size * 1.1).ceilToDouble(),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: align,
        child: Text(
          tr(value),
          style: TextStyle(
            fontSize: size,
            height: 1.08,
            color: color,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
            letterSpacing: -.35,
          ),
        ),
      ),
    ),
  ],
);

Widget _healthStats(
  CapacityEstimate? d, [
  Map<String, num> partial = const {},
]) {
  final rawSoh = d?.soh ?? partial['soh'];
  final rawHx = d == null ? partial['hx'] : d.hx;
  final soh = rawSoh != null && rawSoh > 0 && rawSoh <= 100 ? rawSoh : null;
  final hx = rawHx != null && rawHx > 0 && rawHx <= 200 ? rawHx : null;
  return Row(
    children: [
      Expanded(
        child: _stat(
          'Износ',
          soh == null ? '—' : '${_f(100 - soh)} %',
          _loss,
          Alignment.centerLeft,
          17,
        ),
      ),
      const SizedBox(width: 6),
      Expanded(
        child: _stat(
          'Hx',
          hx == null ? 'Нет данных' : '${_f(hx)} %',
          const Color(0xff1460b5),
          Alignment.center,
          17,
        ),
      ),
      const SizedBox(width: 6),
      Expanded(
        child: _stat(
          'SOH',
          soh == null ? '—' : '${_f(soh)} %',
          _teal,
          Alignment.centerRight,
          17,
        ),
      ),
    ],
  );
}

/// Keep the *centre* of the marker at SOH × width. At 0 and 100 the
/// marker still has to be a complete circle, even on a narrow phone.
class _SohMarker extends StatelessWidget {
  const _SohMarker({required this.soh, required this.child});
  final double soh;
  final Widget child;
  @override
  Widget build(BuildContext context) => Semantics(
    label: tr('Состояние батареи, SOH'),
    value: tr('${_f(soh)} %'),
    child: LayoutBuilder(
      builder: (context, constraints) {
        const radius = 10.0;
        return Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: radius * 2),
              child: Center(heightFactor: 1, child: child),
            ),
            Positioned(
              left: constraints.maxWidth * soh / 100 - radius,
              child: Container(
                key: const ValueKey('soh-marker'),
                width: radius * 2,
                height: radius * 2,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: ink,
                  border: Border.all(width: 3, color: Colors.white),
                  boxShadow: const [
                    BoxShadow(
                      blurRadius: 4,
                      offset: Offset(0, 1.5),
                      color: Color(0x44000000),
                    ),
                    BoxShadow(spreadRadius: .5, color: Color(0x33000000)),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

class _CapacityBar extends StatelessWidget {
  const _CapacityBar(this.data, {required this.height});
  final CapacityEstimate data;
  final double height;
  @override
  Widget build(BuildContext context) {
    final health = data.soh / 100;
    final charge = health * (data.soc ?? 100) / 100;
    return ClipRRect(
      borderRadius: BorderRadius.circular(height * .36),
      child: SizedBox(
        width: double.infinity,
        height: height,
        child: CustomPaint(painter: _BarPaint(health, charge)),
      ),
    );
  }
}

class _BarPaint extends CustomPainter {
  const _BarPaint(this.health, this.charge);
  final double health, charge;
  @override
  void paint(Canvas canvas, Size size) {
    final left = charge * size.width, edge = health * size.width;
    final rect = Offset.zero & size;
    final p = Paint();
    if (left > 0) {
      p.shader = const LinearGradient(
        colors: [Color(0xff1053c3), Color(0xff148bd9), Color(0xff0eb495)],
      ).createShader(Rect.fromLTWH(0, 0, left, size.height));
      canvas.drawRect(Rect.fromLTWH(0, 0, left, size.height), p);
      p.shader = null;
    }
    if (edge > left) {
      canvas.drawRect(
        Rect.fromLTRB(left, 0, edge, size.height),
        p..color = const Color(0xffcadbea),
      );
    }
    if (health < 1) {
      canvas.save();
      final lost = Rect.fromLTRB(edge, 0, rect.right, size.height);
      canvas.clipRect(lost);
      canvas.drawRect(lost, p..color = const Color(0xffffb072));
      for (double x = edge; x < rect.right + size.height; x += 7) {
        canvas.drawLine(
          Offset(x, 0),
          Offset(x - size.height * .6, size.height),
          p
            ..strokeWidth = 2
            ..color = const Color(0xfff7823b),
        );
      }
      canvas.restore();
    }
    for (final x in {left, edge}) {
      if (x > 1 && x < rect.right - 1) {
        canvas.drawLine(
          Offset(x, 0),
          Offset(x, size.height),
          p
            ..color = Colors.white
            ..strokeWidth = 2,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_BarPaint old) =>
      old.health != health || old.charge != charge;
}

class CapacityCard extends StatelessWidget {
  const CapacityCard(
    this.data, {
    this.note,
    this.showHealth = false,
    super.key,
  });
  final bool showHealth;
  final CapacityEstimate data;
  final String? note;
  @override
  Widget build(BuildContext context) {
    final energy = data.fullEnergy;
    final used = data.leftAh;
    Widget row(Color color, String title, String physical, num? kwh) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(shape: BoxShape.circle, color: color),
          ),
          const SizedBox(width: 7),
          Expanded(
            flex: 10,
            child: Text(
              tr(title),
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            flex: 9,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                tr(physical),
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
            ),
          ),
          if (kwh != null) ...[
            const SizedBox(width: 8),
            Expanded(
              flex: 10,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(
                  tr(_kwh(kwh)),
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(15, 14, 15, 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        color: Colors.white,
        border: Border.all(color: const Color(0xffece9e6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(tr('Ёмкость'), style: section)),
              if (!showHealth)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xffffeee1),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Text(
                    tr('Износ ${_f(data.wear)} %'),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: _loss,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 13),
          Text(tr('При полном заряде'), style: smallText),
          const SizedBox(height: 3),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: FittedBox(
                  alignment: Alignment.centerLeft,
                  fit: BoxFit.scaleDown,
                  child: Text(
                    tr(_ah(data.ah)),
                    style: headline.copyWith(fontSize: 29),
                  ),
                ),
              ),
              if (energy != null) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: FittedBox(
                    alignment: Alignment.centerRight,
                    fit: BoxFit.scaleDown,
                    child: Text(
                      tr(_kwh(energy)),
                      style: section.copyWith(color: _teal, fontSize: 21),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 14),
          _SohMarker(soh: data.soh, child: _CapacityBar(data, height: 22)),
          const SizedBox(height: 10),
          if (showHealth) ...[
            _healthStats(data),
            const SizedBox(height: 10),
            line,
            const SizedBox(height: 6),
          ],
          if (used != null) ...[
            row(_teal, 'Сейчас', '≈ ${_ah(used)}', data.leftEnergy),
            row(
              _free,
              'До полного',
              '≈ ${_ah(data.ah - used)}',
              energy == null ? null : energy - data.leftEnergy!,
            ),
          ] else
            row(_teal, 'Доступно', _ah(data.ah), energy),
          row(
            orange,
            'Потеряно',
            '≈ ${_ah(data.lostAh)}',
            energy == null ? null : data.nominal! - energy,
          ),
          const SizedBox(height: 7),
          line,
          const SizedBox(height: 9),
          Text(
            tr(
              'Новая батарея ≈ ${_ah(data.originalAh)}${energy == null ? '' : ', ${data.nominal} кВт·ч'}',
            ),
            style: smallText,
          ),
          if (energy != null)
            Text(
              tr(
                used == null
                    ? 'Энергия оценена по SOH.'
                    : 'Энергия оценена по SOH и SOC.',
              ),
              style: smallText.copyWith(fontSize: 12),
            ),
          if (note != null)
            Text(tr(note!), style: smallText.copyWith(fontSize: 12)),
        ],
      ),
    );
  }
}
