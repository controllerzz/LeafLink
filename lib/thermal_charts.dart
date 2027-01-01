part of 'lbc_histograms.dart';

/// Temperature is encoded by hue. Time is encoded by length in the
/// distribution and by intensity in the SOC matrix.
class _ThermalCharts extends StatefulWidget {
  const _ThermalCharts({super.key, required this.d});
  final ThermalDistribution d;

  @override
  State<_ThermalCharts> createState() => _ThermalChartsState();
}

class _ThermalChartsState extends State<_ThermalCharts> {
  int? _selected;
  int? _range;
  bool _percentGrid = false;

  static const _colors = [
    Color(0xff3d69bb),
    Color(0xff3b98d6),
    Color(0xff16a8a6),
    Color(0xff31b682),
    Color(0xff8cbb50),
    Color(0xffedb230),
    Color(0xfff98924),
    Color(0xffee642e),
    Color(0xffe4453c),
    Color(0xffbd2b46),
  ];

  ThermalDistribution get d => widget.d;

  Color _hue(int i) => _colors[i + (d.withSoc || i < 4 ? 0 : 1)];
  String _description(int index) {
    final t = d.table.range(index ~/ d.columns);
    if (!d.withSoc) return '$t °C';
    return '$t °C, SOC ${const ['<45 %', '45–84 %', '≥85 %'][index % 3]}';
  }

  Widget _details(int index) {
    final n = d.bin(index);
    final native =
        '${n.limited ? '≥' : ''}${_integer(n.units)} ${d.period.unit}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _fit(_description(index), _digits.copyWith(color: muted, fontSize: 14)),
        const SizedBox(height: 3),
        Row(
          children: [
            Expanded(child: _fit(_clock(d, n), _digits.copyWith(fontSize: 20))),
            const SizedBox(width: 8),
            if (d.reliableShares)
              Text(
                tr(_percent(d.fraction(n))),
                style: _digits.copyWith(color: _navy),
              ),
          ],
        ),
        Text(tr(native), style: _small),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = [for (int i = 0; i < d.rows; i++) d.row(i)];
    final peak = rows.map((n) => n.units).reduce(math.max);
    final cellPeak = d.values.reduce(math.max);
    final chosen = _selected ?? d.values.indexOf(cellPeak);
    final showPercent = _percentGrid && d.reliableShares;

    Widget panel(List<Widget> children) => Container(
      padding: const EdgeInsets.fromLTRB(13, 15, 13, 14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        color: Colors.white,
        border: Border.all(color: const Color(0xffeeebe6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
    Widget gridCell(int i) {
      final n = d.bin(i);
      final strong = i == chosen;
      final fill = math.sqrt(n.units / cellPeak);
      final hue = i % 3 == 2 ? const Color(0xffe55a1c) : _hue(i ~/ 3);
      final label = showPercent
          ? _percent(d.fraction(n))
          : _clock(d, n, compact: true);
      return Semantics(
        label: tr(
          '${_description(i)}, ${_clock(d, n)}, ${_percent(d.fraction(n))}',
        ),
        selected: strong,
        button: true,
        child: GestureDetector(
          key: ValueKey('time-bin-$i'),
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _selected = i),
          child: ExcludeSemantics(
            child: Container(
              height: 40,
              margin: const EdgeInsets.all(1.5),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 3),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(9),
                color: Color.lerp(const Color(0xfff5f4f2), hue, .64 * fill),
                border: Border.all(
                  color: strong ? ink : Colors.transparent,
                  width: 1.6,
                ),
              ),
              child: _fit(
                label,
                _digits.copyWith(
                  fontSize: 13,
                  color: n.units == 0 ? muted : ink,
                ),
                align: Alignment.center,
              ),
            ),
          ),
        ),
      );
    }

    Widget grandTotal(String title) => Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        children: [
          Expanded(child: _fit(title, _digits)),
          Expanded(
            child: _fit(
              _clock(d, d.total),
              _digits.copyWith(color: _navy),
              align: Alignment.centerRight,
            ),
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        panel([
          _fit('Время по температуре', section.copyWith(fontSize: 19)),
          const SizedBox(height: 11),
          if (d.reliableShares) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                height: 12,
                child: Row(
                  children: [
                    for (final (i, n) in rows.indexed)
                      if (n.units > 0)
                        Expanded(
                          flex: n.units,
                          child: ColoredBox(
                            color: _hue(i),
                            child: const SizedBox.expand(),
                          ),
                        ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
          for (final (i, n) in rows.indexed)
            Semantics(
              label: tr(
                '${d.table.range(i)} °C, ${_clock(d, n)}, ${_percent(d.fraction(n))}',
              ),
              button: true,
              selected: i == _range,
              child: GestureDetector(
                key: ValueKey(d.withSoc ? 'time-row-$i' : 'time-bin-$i'),
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _range = _range == i ? null : i),
                child: ExcludeSemantics(
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 43),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      color: i == _range
                          ? _hue(i).withValues(alpha: .11)
                          : null,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 3,
                      vertical: 5,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Row(
                          children: [
                            SizedBox(
                              width: 68,
                              child: _fit(
                                '${d.table.range(i)} °C',
                                _digits.copyWith(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Expanded(
                              child: _fit(
                                _clock(d, n),
                                _digits.copyWith(fontSize: 14),
                                align: Alignment.centerRight,
                              ),
                            ),
                            if (d.reliableShares) ...[
                              const SizedBox(width: 6),
                              SizedBox(
                                width: 66,
                                child: _fit(
                                  _percent(d.fraction(n)),
                                  _digits.copyWith(fontSize: 13, color: muted),
                                  align: Alignment.centerRight,
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: Container(
                            color: const Color(0xfff2f1ef),
                            height: 5,
                            alignment: Alignment.centerLeft,
                            child: FractionallySizedBox(
                              widthFactor: n.units / peak,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: _hue(i),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: const SizedBox.expand(),
                              ),
                            ),
                          ),
                        ),
                        if (i == _range) ...[
                          const SizedBox(height: 6),
                          Text(
                            tr(
                              '${n.limited ? '≥' : ''}${_integer(n.units)} ${d.period.unit}',
                            ),
                            style: _small,
                          ),
                          if (d.withSoc)
                            for (int c = 0; c < 3; c++)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: _fit(
                                        'SOC ${LbcTimeTable.socLabels[c]} %',
                                        _small,
                                      ),
                                    ),
                                    Expanded(
                                      child: _fit(
                                        _clock(d, d.bin(3 * i + c)),
                                        _digits.copyWith(fontSize: 13),
                                        align: Alignment.centerRight,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          line,
          grandTotal('Всё время'),
        ]),
        if (d.withSoc) ...[
          const SizedBox(height: 14),
          panel([
            Row(
              children: [
                Expanded(
                  child: _fit(
                    'Температура и SOC',
                    section.copyWith(fontSize: 18),
                  ),
                ),
                if (d.reliableShares)
                  TextButton(
                    key: const ValueKey('toggle-grid-unit'),
                    onPressed: () =>
                        setState(() => _percentGrid = !showPercent),
                    child: Text(
                      tr(showPercent ? 'В часах' : 'В процентах'),
                      style: const TextStyle(color: _warm, fontSize: 13),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 7),
            _details(chosen),
            const SizedBox(height: 12),
            Row(
              children: [
                SizedBox(
                  width: 50,
                  child: _fit(showPercent ? '°C / %' : 'ч:мин', _small),
                ),
                for (final label in LbcTimeTable.socLabels)
                  Expanded(
                    child: _fit(
                      '$label %',
                      _digits.copyWith(
                        fontSize: 13,
                        color: label == '85+' ? _warm : muted,
                      ),
                      align: Alignment.center,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 5),
            for (int r = 0; r < d.rows; r++)
              Row(
                children: [
                  SizedBox(
                    width: 50,
                    child: _fit(
                      '${d.table.range(r)}°',
                      _small.copyWith(color: ink),
                    ),
                  ),
                  for (int c = 0; c < 3; c++)
                    Expanded(child: gridCell(3 * r + c)),
                ],
              ),
            const SizedBox(height: 8),
            line,
            const SizedBox(height: 8),
            Row(
              key: const ValueKey('soc-totals'),
              children: [
                SizedBox(width: 50, child: _fit('Итого', _digits)),
                for (int c = 0; c < d.columns; c++)
                  Expanded(
                    child: _fit(
                      showPercent
                          ? _percent(d.fraction(d.column(c)))
                          : _clock(d, d.column(c), compact: true),
                      _digits.copyWith(
                        fontSize: 14,
                        color: c == 2 ? _warm : ink,
                      ),
                      align: Alignment.center,
                    ),
                  ),
              ],
            ),
            grandTotal('Все диапазоны'),
          ]),
        ],
      ],
    );
  }
}
