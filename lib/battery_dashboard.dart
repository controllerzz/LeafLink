import 'package:flutter/material.dart';

import 'battery_run.dart';
import 'capacity.dart';
import 'cell_chart.dart';
import 'pack_balance.dart';
import 'pack_layout.dart';
import 'theme.dart';
import 'vehicle_view.dart' show VehicleFrame;
import 'i18n.dart';

class BatteryHero extends StatelessWidget {
  const BatteryHero(
    this.frame, {
    super.key,
    this.health,
    required this.source,
    required this.listenable,
  });
  final VehicleFrame frame;
  final BatteryRun? health;
  final String source;
  final Listenable listenable;

  static Widget _stat(
    String name,
    num? value,
    String unit,
    Color color,
  ) => Expanded(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 19,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(tr(name), style: smallText),
          ),
        ),
        SizedBox(
          height: 32,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              tr(
                value == null
                    ? '—'
                    : "${value.toStringAsFixed(1).replaceFirst('.', ',')} $unit",
              ),
              style: headline.copyWith(
                fontSize: 24,
                color: color,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ],
    ),
  );

  void _showHealth(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (_) => SafeArea(
      child: ListenableBuilder(
        listenable: listenable,
        builder: (_, _) {
          final reading = health!;
          final estimate = CapacityEstimate.from(reading);
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (estimate != null)
                  CapacityCard(estimate, showHealth: true, note: source)
                else ...[
                  Text(tr('Состояние батареи'), style: section),
                  CapacityStrip(
                    null,
                    partial: reading.values,
                    partialReceivedAt: reading.receivedAt,
                    onTap: null,
                  ),
                  if (source.isNotEmpty) Text(tr(source), style: smallText),
                ],
                const SizedBox(height: 12),
                Text(
                  tr(
                    'SOH отражает состояние батареи. SOC показывает текущий заряд.',
                  ),
                  style: smallText,
                ),
                const SizedBox(height: 10),
                Text(tr('Индекс Hx'), style: section),
                Text(
                  tr('Индекс LBC. Сравнивайте его с прошлыми замерами.'),
                  style: smallText,
                ),
              ],
            ),
          );
        },
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final estimate = health == null ? null : CapacityEstimate.from(health!);
    // A standalone voltage is usable without an accompanying current.
    // VehicleFrame requires both to calculate the power flow.
    final values = frame.run?.values;
    final soc = values?['soc'];
    final nominal = frame.run?.estimatedKwh;
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: rule, width: .75),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xffe6f4f4), Color(0xfff6fbff)],
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 60,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: BatteryDrawing(soc: soc)),
                        if (nominal != null)
                          SizedBox(
                            height: 18,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                tr('≈ $nominal кВт·ч'),
                                style: smallText.copyWith(fontSize: 12),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                _stat('Заряд', soc, '%', const Color(0xff056d66)),
                const SizedBox(width: 7),
                _stat('Напряжение', values?['volts'], 'В', ink),
              ],
            ),
          ),
          CapacityStrip(
            estimate,
            partial: health?.values ?? const {},
            partialReceivedAt: health?.receivedAt ?? const {},
            onTap: health == null ? null : () => _showHealth(context),
          ),
          if (source.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(tr(source), style: smallText.copyWith(fontSize: 12)),
            ),
        ],
      ),
    );
  }
}

class BatteryDrawing extends StatelessWidget {
  const BatteryDrawing({super.key, this.soc});
  final num? soc;
  @override
  Widget build(BuildContext context) =>
      SizedBox(height: 60, child: CustomPaint(painter: _BatteryPainter(soc)));
}

class _BatteryPainter extends CustomPainter {
  _BatteryPainter(this.soc);
  final num? soc;
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final rect = Rect.fromLTWH(1, 2, w - 9, h - 4);
    final shell = RRect.fromRectAndRadius(rect, const Radius.circular(12));
    final paint = Paint()..color = const Color(0xff6a9699);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w - 10, h * .32, 10, h * .36),
        const Radius.circular(4),
      ),
      paint,
    );
    canvas.drawRRect(shell, paint);
    canvas.drawRRect(shell.deflate(2), paint..color = Colors.white);
    final inner = rect.deflate(5);
    final path = Path();
    for (int i = 0; i < 10; i++) {
      path.addRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            inner.left + i * inner.width / 10,
            inner.top,
            inner.width / 10 - 1.6,
            inner.height,
          ),
          const Radius.circular(3),
        ),
      );
    }
    canvas.drawPath(path, paint..color = const Color(0xffdfebef));
    if (soc == null) return;
    canvas.save();
    canvas.clipRect(
      Rect.fromLTWH(
        inner.left,
        inner.top,
        inner.width * (soc! / 100).clamp(0, 1),
        inner.height,
      ),
    );
    paint.shader = const LinearGradient(
      begin: Alignment.bottomLeft,
      end: Alignment.topRight,
      colors: [Color(0xff1477af), Color(0xff09a195), Color(0xff51d293)],
    ).createShader(inner);
    canvas.drawPath(path, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BatteryPainter oldDelegate) => oldDelegate.soc != soc;
}

class BatteryBalance extends StatelessWidget {
  const BatteryBalance(
    this.frame, {
    super.key,
    this.manualLayoutKwh,
    this.onLayoutChanged,
  });
  final VehicleFrame frame;
  final int? manualLayoutKwh;
  final ValueChanged<int?>? onLayoutChanged;

  @override
  Widget build(BuildContext context) {
    final cells = frame.cells;
    final layout = PackLayout.forCapacity(
      manualLayoutKwh ?? frame.run?.estimatedKwh,
    );
    final balance = layout == null ? null : PackBalance(layout, cells);
    final peak = balance?.peak;
    final stale =
        frame.stale ||
        (frame.live && cells.isEmpty && frame.run?.values['delta'] != null);
    final status = stale
        ? 'Нет обновления'
        : cells.isEmpty
        ? 'Нет данных'
        : '96';
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        color: Colors.white,
        border: Border.all(color: rule, width: .75),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 24,
              child: Row(
                children: [
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        tr('Напряжение ячеек'),
                        style: section.copyWith(fontSize: 18),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (cells.isNotEmpty)
                    const Icon(Icons.view_week_rounded, size: 16, color: muted),
                  const SizedBox(width: 4),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 96),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        tr(status),
                        style: smallText.copyWith(
                          fontSize: 13,
                          color: stale ? const Color(0xffa43e02) : muted,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            CellChart(
              key: ValueKey(frame.run?.key),
              height: (MediaQuery.sizeOf(context).height * .17).clamp(
                112.0,
                164.0,
              ),
              millivolts: cells,
            ),
            const SizedBox(height: 12),
            line,
            if (onLayoutChanged != null)
              _layoutPicker()
            else
              const SizedBox(height: 12),
            if (layout != null && balance != null) ...[
              Row(
                children: [
                  Expanded(child: Text(tr('Пик в модуле'), style: smallText)),
                  Text(
                    tr(peak == null ? '—' : '$peak мВ'),
                    style: section.copyWith(fontSize: 17),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(tr('Разброс в модулях, мВ'), style: smallText),
              const SizedBox(height: 5),
              for (int row = 0; row < layout.modules.length; row += 4)
                Row(
                  children: [
                    for (int i = row + 1; i <= row + 4; i++)
                      Expanded(child: _module(i, balance)),
                  ],
                ),
            ] else if (onLayoutChanged == null)
              Text(tr('Для модулей нужна ёмкость батареи.'), style: smallText),
          ],
        ),
      ),
    );
  }

  Widget _layoutPicker() {
    final detected = frame.run?.estimatedKwh;
    final selected = manualLayoutKwh ?? 0;
    String label(int n) {
      if (n != 0) return tr('$n кВт·ч');
      if (detected != null) return tr('Авто ≈ $detected кВт·ч');
      return LeafLanguage.isEnglish ? 'Auto' : 'Авто';
    }

    return PopupMenuButton<int>(
      key: const ValueKey('battery-layout'),
      tooltip: tr('Схема модулей'),
      initialValue: selected,
      onSelected: (n) => onLayoutChanged!(n == 0 ? null : n),
      itemBuilder: (_) => [
        for (final n in [0, 40, 62])
          CheckedPopupMenuItem(
            value: n,
            checked: selected == n,
            child: Text(label(n)),
          ),
      ],
      child: SizedBox(
        height: 44,
        child: Row(
          children: [
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(tr('Схема модулей'), style: smallText),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(
                  label(selected),
                  style: section.copyWith(fontSize: 15),
                ),
              ),
            ),
            const Icon(Icons.expand_more_rounded, size: 20, color: muted),
          ],
        ),
      ),
    );
  }

  Widget _module(int id, PackBalance balance) {
    final spread = balance.spread(id);
    final intensity = spread == null || balance.peak == 0
        ? 0.0
        : spread / balance.peak!;
    return Container(
      height: 38,
      margin: const EdgeInsets.all(2),
      padding: const EdgeInsets.symmetric(horizontal: 5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(9),
        color: spread == null
            ? rule
            : Color.lerp(
                const Color(0xffdef2ee),
                const Color(0xffffd09c),
                intensity,
              ),
        border: Border.all(
          color: balance.worst.contains(id) ? orange : Colors.transparent,
        ),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text.rich(
          TextSpan(
            text: tr('M$id  '),
            style: smallText.copyWith(fontSize: 12, color: ink),
            children: [
              TextSpan(
                text: tr(spread?.toString() ?? '—'),
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
