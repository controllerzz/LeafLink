part of 'vehicle_view.dart';

void _scrollCells(BuildContext context, {required bool toGrid}) {
  final scroll = Scrollable.of(context).position;
  final target = toGrid ? scroll.maxScrollExtent : scroll.minScrollExtent;
  if (MediaQuery.disableAnimationsOf(context)) {
    scroll.jumpTo(target);
    return;
  }
  scroll.animateTo(
    target,
    duration: const Duration(milliseconds: 320),
    curve: Curves.easeOutCubic,
  );
}

/// One 2102 frame, one average for all 96 groups. Round only the label.
extension _GroupOffsets on VehicleFrame {
  String offsetText(int mv) {
    final tenths = ((mv - mean) * 10).round();
    if (tenths == 0) return '0,0';
    return '${tenths > 0 ? '+' : '−'}${_n(tenths.abs() / 10)}';
  }

  // Repeated taps walk ties in LBC order. Also keep the pointer on the
  // selected extremum instead of jumping to the first group with that value.
  int extreme(int value, int? selected, {bool next = false}) {
    if (selected != null && cells[selected - 1] == value) {
      if (!next) return selected;
      final index = cells.indexOf(value, selected);
      if (index >= 0) return index + 1;
    }
    return cells.indexOf(value) + 1;
  }
}

class _RelativeSummary extends StatelessWidget {
  const _RelativeSummary(this.frame, this.selected);
  final VehicleFrame frame;
  final int selected;

  @override
  Widget build(BuildContext context) {
    final f = frame;
    final value = f.cells.isEmpty ? null : f.cells[selected - 1];
    final limit = f.deviationLimit;
    final d = value == null ? 0.0 : value - f.mean;
    final accent = d.abs() < .05
        ? ink
        : d < 0
        ? _blue
        : _warm;
    Widget metric(String title, String reading, [Color color = ink]) =>
        Expanded(
          child: Column(
            children: [
              _readout(
                title,
                style: smallText.copyWith(fontSize: 13),
                height: 19,
                alignment: Alignment.center,
              ),
              _readout(
                reading,
                style: section.copyWith(
                  fontSize: 17,
                  color: color,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
                height: 24,
                alignment: Alignment.center,
              ),
            ],
          ),
        );
    return Container(
      key: const ValueKey('relative-summary'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: rule),
        color: Colors.white,
      ),
      child: Column(
        children: [
          Row(
            children: [
              metric('Среднее по 96', value == null ? '—' : '${_n(f.mean)} мВ'),
              metric(
                '№$selected',
                value == null ? '—' : '${f.offsetText(value)} мВ',
                accent,
              ),
              metric('Разброс', value == null ? '—' : '${f.max - f.min} мВ'),
            ],
          ),
          const SizedBox(height: 5),
          SizedBox(
            height: 20,
            child: value == null
                ? _readout(
                    f.stale ? 'Нет обновления ячеек' : 'Нет данных по ячейкам',
                    alignment: Alignment.center,
                  )
                : limit == 0
                ? _readout('Все напряжения равны', alignment: Alignment.center)
                : Row(
                    children: [
                      Text(
                        tr('−${_n(limit)}'),
                        style: smallText.copyWith(fontSize: 12, color: _blue),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _CellScale(
                          position: (d / limit + 1) / 2,
                          accent: accent,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        tr('+${_n(limit)} мВ'),
                        style: smallText.copyWith(fontSize: 12, color: _warm),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

/// Positions are fractions of the range. In relative mode zero is centred.
/// In mV mode the neutral colour follows the mean, just like the pack map.
class _CellScale extends StatelessWidget {
  const _CellScale({
    required this.position,
    required this.accent,
    this.mean = .5,
  });

  final double position;
  final double mean;
  final Color accent;

  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.center,
    children: [
      Container(
        height: 7,
        margin: const EdgeInsets.symmetric(horizontal: 7),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(5),
          gradient: LinearGradient(
            colors: const [_blue, _gray, _warm],
            stops: [0, mean, 1],
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6.25),
        child: Align(
          alignment: Alignment(2 * mean - 1, 0),
          child: Container(width: 1.5, height: 13, color: muted),
        ),
      ),
      Align(
        alignment: Alignment(2 * position - 1, 0),
        child: Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: accent,
            border: Border.all(color: Colors.white, width: 2),
            boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 4)],
          ),
        ),
      ),
    ],
  );
}

/// Number order is deliberately independent of the physical module layout.
/// The same group stays selected on the car, enlarged plan and numeric grid.
class GroupVoltageGrid extends StatelessWidget {
  const GroupVoltageGrid(
    this.frame,
    this.selected,
    this.choose,
    this.layout, {
    super.key,
    required this.relative,
  });
  final bool relative;
  String get _mode => relative ? 'relative' : 'voltage';
  String _reading(int mv) => relative ? frame.offsetText(mv) : '$mv';

  final VehicleFrame frame;
  final int selected;
  final ValueChanged<int> choose;
  final PackLayout? layout;

  @override
  Widget build(BuildContext context) {
    final f = frame;
    final hasData = f.cells.isNotEmpty;
    final md = layout?.moduleFor(selected);
    Widget extreme(bool low) {
      final mv = low ? f.min : f.max;
      final enabled = hasData && f.min != f.max;
      final group = enabled ? f.extreme(mv, selected) : null;
      final color = enabled ? (low ? _blue : _warm) : muted;
      final title = low ? 'Мин' : 'Макс';
      return Expanded(
        child: Material(
          color: color.withValues(alpha: .09),
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            key: ValueKey(low ? '$_mode-min' : '$_mode-max'),
            borderRadius: BorderRadius.circular(14),
            onTap: !enabled
                ? null
                : () => choose(f.extreme(mv, selected, next: true)),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 5),
              child: Column(
                children: [
                  _readout(
                    group == null ? title : '$title №$group',
                    height: 19,
                    alignment: Alignment.center,
                    style: smallText.copyWith(fontSize: 13),
                  ),
                  _readout(
                    hasData ? '${_reading(mv)} мВ' : '—',
                    height: 22,
                    alignment: Alignment.center,
                    style: section.copyWith(color: color, fontSize: 16),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      key: ValueKey('$_mode-grid'),
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 9),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: rule),
      ),
      child: Column(
        children: [
          Row(
            children: [
              extreme(true),
              Expanded(
                child: TextButton(
                  key: const ValueKey('back-to-map'),
                  onPressed: () => _scrollCells(context, toGrid: false),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    foregroundColor: ink,
                  ),
                  child: Column(
                    children: [
                      _readout(
                        '↑  №$selected${md == null ? '' : '  MD${md.id}'}',
                        alignment: Alignment.center,
                        height: 19,
                        style: smallText.copyWith(fontSize: 13),
                      ),
                      _readout(
                        hasData
                            ? '${_n(f.cells[selected - 1] / 1000, 3)} В'
                            : '—',
                        alignment: Alignment.center,
                        height: 22,
                        style: section.copyWith(fontSize: 16),
                      ),
                    ],
                  ),
                ),
              ),
              extreme(false),
            ],
          ),
          const SizedBox(height: 8),
          if (relative)
            _readout('Отклонение от среднего, мВ', alignment: Alignment.center)
          else ...[
            SizedBox(
              height: 18,
              child: !hasData
                  ? _readout(
                      f.stale ? 'Замер устарел' : 'Нет полного замера',
                      alignment: Alignment.center,
                    )
                  : f.min == f.max
                  ? _readout(
                      'Все напряжения равны',
                      alignment: Alignment.center,
                    )
                  : _CellScale(
                      position:
                          (f.cells[selected - 1] - f.min) / (f.max - f.min),
                      mean: (f.mean - f.min) / (f.max - f.min),
                      accent: f.voltageColor(f.cells[selected - 1]),
                    ),
            ),
            _readout(
              hasData
                  ? 'Напряжение, мВ     Среднее ${_n(f.mean)}'
                  : 'Напряжение, мВ',
              alignment: Alignment.center,
            ),
          ],
          const SizedBox(height: 4),
          for (int first = 1; first <= 96; first += 8)
            Row(
              children: [
                for (int i = first; i < first + 8; i++)
                  Expanded(child: _cell(i)),
              ],
            ),
        ],
      ),
    );
  }

  Widget _cell(int n) {
    final f = frame;
    final mv = f.cells.isEmpty ? null : f.cells[n - 1];
    final text = mv == null ? '—' : _reading(mv);
    final hue = mv == null ? rule : f.voltageColor(mv, relative: relative);
    final active = selected == n;
    final fill = Color.lerp(Colors.white, hue, active ? 1 : .29)!;
    final foreground = fill.computeLuminance() < .24 ? Colors.white : ink;
    void pick() => choose(n);
    return Semantics(
      button: true,
      selected: active,
      excludeSemantics: true,
      label: tr(
        mv == null
            ? 'Группа $n, нет данных'
            : 'Группа $n, $mv мВ, ${f.offsetText(mv)} мВ от среднего',
      ),
      onTap: pick,
      child: GestureDetector(
        key: ValueKey('$_mode-cell-$n'),
        behavior: HitTestBehavior.opaque,
        onTap: pick,
        child: Container(
          margin: const EdgeInsets.all(1.5),
          padding: const EdgeInsets.symmetric(horizontal: 2),
          height: 36,
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(8),
          ),
          foregroundDecoration: active
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: ink, width: 1.6),
                )
              : null,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _readout(
                '$n',
                alignment: Alignment.center,
                height: 15,
                style: TextStyle(
                  fontSize: 11,
                  color: foreground.withValues(alpha: .77),
                ),
              ),
              _readout(
                text,
                alignment: Alignment.center,
                height: 19,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: foreground,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
