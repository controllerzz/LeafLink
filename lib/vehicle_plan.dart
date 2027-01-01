part of 'vehicle_view.dart';

/// The plan is drawn on the same live frame and coordinates as the vehicle.
/// Every tap resolves to an MD. The larger controls below select a group
/// without requiring a touch target the size of one stripe.
class _PackPlan extends StatelessWidget {
  const _PackPlan({
    required this.frame,
    required this.relative,
    required this.layout,
    required this.layer,
    required this.group,
    required this.choose,
    required this.close,
    this.balance,
  });
  final VehicleFrame frame;
  final bool relative;
  final PackLayout layout;
  final VehicleLayer layer;
  final int? group;
  final ValueChanged<int> choose;
  final VoidCallback close;
  final PackBalance? balance;
  bool get thermal => layer == VehicleLayer.temperature;
  bool get _byModule => layer == VehicleLayer.cells && balance != null;
  bool get _hasCells =>
      frame.cells.isNotEmpty && (!_byModule || balance!.available);
  Map<int, Offset> get _sources => {
    for (final e in layout.sensors.entries)
      if (frame.sensors.containsKey(e.key))
        e.key: layout.module(e.value).box.center,
  };
  String _diff(int value) {
    final d = value - frame.mean;
    return '${d > 0 ? '+' : ''}${_n(d)}';
  }

  @override
  Widget build(BuildContext context) {
    final f = frame;
    final sources = _sources;
    final hottest = sources.isEmpty
        ? null
        : sources.keys.reduce((a, b) => f.sensors[a]! >= f.sensors[b]! ? a : b);
    final selected =
        group ??
        (thermal
            ? layout
                  .module(layout.sensors[hottest ?? layout.sensors.keys.first]!)
                  .start
            : 1);
    final md = layout.moduleFor(selected);
    final missing = thermal ? sources.isEmpty : !_hasCells;
    return Column(
      key: const ValueKey('vehicle-pack-plan'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(11, 2, 11, 11),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xff244057), Color(0xff122637)],
            ),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.arrow_upward_rounded,
                    color: Colors.white70,
                    size: 16,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        tr('Перед автомобиля'),
                        style: TextStyle(
                          color: Colors.white70,
                          fontWeight: FontWeight.w500,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                  TextButton.icon(
                    key: const ValueKey('close-pack-plan'),
                    onPressed: close,
                    icon: const Icon(Icons.close_fullscreen_rounded, size: 15),
                    label: Text(tr('Свернуть')),
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: const Size(0, 40),
                    ),
                  ),
                ],
              ),
              AspectRatio(
                aspectRatio: layout.kwh == 62 ? 1.08 : .95,
                child: LayoutBuilder(
                  builder: (context, c) {
                    final sx = c.maxWidth / 528, sy = c.maxHeight / 696;
                    return Stack(
                      children: [
                        for (final m in layout.modules)
                          Positioned(
                            left: (m.box.left - 251) * sx,
                            top: (m.box.top - 524) * sy,
                            width: m.box.width * sx,
                            height: m.box.height * sy,
                            child: _byModule
                                ? _balanceTile(m, m == md)
                                : _tile(
                                    m,
                                    m == md,
                                    selected,
                                    sources,
                                    m.box.height * sy,
                                  ),
                          ),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 23,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    if (missing)
                      Text(
                        tr(
                          thermal
                              ? 'Нет замеров температуры'
                              : f.stale
                              ? 'Нет обновления ячеек'
                              : 'Нет данных по ячейкам',
                        ),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                        ),
                      )
                    else if (_byModule)
                      _moduleOffset(md)
                    else if (relative)
                      _readout(
                        '№$selected   MD${md.id}     ${f.cells[selected - 1]} мВ     ${f.offsetText(f.cells[selected - 1])} мВ от среднего',
                        style: const TextStyle(
                          fontSize: 13,
                          color: Colors.white,
                        ),
                        alignment: Alignment.center,
                      )
                    else if (thermal)
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(
                              Icons.radio_button_checked_rounded,
                              color: Colors.white,
                              size: 16,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              tr('Датчик'),
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                              ),
                            ),
                            if (sources.length >= 2) ...[
                              SizedBox(width: 22),
                              Icon(
                                Icons.blur_on_rounded,
                                color: Colors.white70,
                                size: 17,
                              ),
                              SizedBox(width: 5),
                              Text(
                                tr('Расчёт'),
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ],
                        ),
                      )
                    else
                      Row(
                        children: [
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                tr('${f.min}'),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            flex: 2,
                            child: Container(
                              height: 7,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(5),
                                gradient: LinearGradient(
                                  stops: f.min == f.max
                                      ? null
                                      : [
                                          0,
                                          (f.mean - f.min) / (f.max - f.min),
                                          1,
                                        ],
                                  colors: f.min == f.max
                                      ? const [_gray, _gray]
                                      : const [_blue, _gray, _warm],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                tr('${f.max} мВ'),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 9),
        if (thermal)
          _thermalControls(md, sources)
        else if (!relative)
          _voltageControls(md, selected),
      ],
    );
  }

  Widget _moduleOffset(PackModule m) {
    final delta = balance!.deviation(m.id);
    final rounded = delta == null ? null : (delta * 10).round() / 10;
    final sign = (rounded ?? 0) > 0 ? '+' : '';
    return _readout(
      rounded == null
          ? 'Нет среднего по MD${m.id}'
          : 'Среднее MD${m.id}   $sign${_n(rounded)} мВ к среднему батареи',
      style: const TextStyle(fontSize: 13, color: Colors.white),
      alignment: Alignment.center,
    );
  }

  // There are no individual stripes in this mode. Open the lowest group
  // in the tapped MD. Tapping the same MD keeps the user's group selection.
  void _pickModule(PackModule m) {
    if (group != null && m.contains(group!)) return;
    choose(_hasCells ? frame.lowestGroup(m) : m.start);
  }

  Widget _balanceTile(PackModule m, bool active) {
    final samples = balance!;
    final spread = _hasCells ? samples.spread(m.id) : null;
    final worst = spread != null && spread > 0 && samples.worst.contains(m.id);
    final color = spread == null ? _gray : _imbalanceColor(samples, m.id);
    final foreground = color.computeLuminance() > .2 ? ink : Colors.white;
    // The rear stack of a 40 kWh battery is narrow. Its front modules are
    // short and wide. The 62 kWh layout uses a more square grid.
    final slim = m.box.width < 60;
    final wide = m.box.width > m.box.height * 2;
    final number = Container(
      padding: EdgeInsets.symmetric(horizontal: slim ? 1 : 4, vertical: 1),
      decoration: BoxDecoration(
        color: active ? Colors.white : const Color(0xc0182d40),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        tr(slim ? '${m.id}' : 'MD${m.id}'),
        style: TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 13,
          color: active ? ink : Colors.white,
        ),
      ),
    );
    final value = Text(
      tr(spread == null ? '—' : '$spread мВ'),
      key: ValueKey('module-spread-${m.id}'),
      style: TextStyle(
        fontWeight: FontWeight.w800,
        fontSize: slim ? 13 : 15,
        color: foreground,
      ),
    );
    final radius = BorderRadius.circular(slim ? 4 : 8);
    return Semantics(
      label: tr(
        [
          'Модуль MD${m.id}',
          'группы ${m.start}–${m.end}',
          if (spread == null) 'нет данных' else 'разброс $spread мВ',
          if (worst) 'максимальный разброс',
        ].join(', '),
      ),
      button: true,
      selected: active,
      excludeSemantics: true,
      onTap: () => _pickModule(m),
      child: GestureDetector(
        key: ValueKey('plan-md-${m.id}'),
        behavior: HitTestBehavior.opaque,
        onTap: () => _pickModule(m),
        child: Container(
          key: ValueKey('module-fill-${m.id}'),
          margin: const EdgeInsets.all(.65),
          decoration: BoxDecoration(color: color, borderRadius: radius),
          // Draw over the fill so selection and ties never resize labels.
          foregroundDecoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(
              color: worst
                  ? const Color(0xffffdf8f)
                  : active
                  ? Colors.white
                  : Colors.white24,
              width: worst
                  ? 2.5
                  : active
                  ? 2
                  : 1,
            ),
          ),
          padding: const EdgeInsets.all(3),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: wide
                ? Row(children: [number, const SizedBox(width: 8), value])
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      number,
                      const SizedBox(height: 3),
                      if (slim)
                        RotatedBox(quarterTurns: 3, child: value)
                      else
                        value,
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Widget _tile(
    PackModule m,
    bool active,
    int? selected,
    Map<int, Offset> sources,
    double height,
  ) {
    final slim = m.box.width < 60;
    final sensor = layout.sensors.keys
        .where((id) => layout.sensors[id] == m.id)
        .firstOrNull;
    final t = frame.sensors[sensor];
    final measured = thermal && t != null;
    // Uninstrumented areas get no colour unless there are at least two
    // healthy sensors. Estimate colour only, never a fabricated temperature.
    final estimate = thermal && sources.length >= 2
        ? _interpolate(sources, frame.sensors, m.box.center)
        : null;
    final color = measured
        ? _heat(layout, frame.sensors, t)
        : estimate != null
        ? _heat(layout, frame.sensors, estimate).withValues(alpha: .58)
        : const Color(0xff445c6f);
    final cells = !thermal && frame.cells.isNotEmpty;
    return Semantics(
      label: tr(
        'Модуль MD${m.id}, группы ${m.start}–${m.end}${measured ? ', T$sensor, ${_n(t, 0)} °C' : ''}',
      ),
      button: true,
      selected: active,
      excludeSemantics: true,
      onTap: () => choose(m.start),
      child: GestureDetector(
        key: ValueKey('plan-md-${m.id}'),
        behavior: HitTestBehavior.opaque,
        onTapUp: (details) {
          final inset = active ? 3.65 : 3.15;
          final index = cells
              ? (((details.localPosition.dy - inset) / (height - inset * 2)) *
                        m.count)
                    .floor()
                    .clamp(0, m.count - 1)
              : 0;
          choose(m.start + index);
        },
        child: Container(
          margin: const EdgeInsets.all(.65),
          padding: EdgeInsets.all(active ? 1 : 1.5),
          decoration: BoxDecoration(
            color: thermal ? color : const Color(0xff385066),
            borderRadius: BorderRadius.circular(slim ? 4 : 8),
            border: Border.all(
              width: active ? 2 : 1,
              color: active ? Colors.white : Colors.white24,
            ),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (cells)
                Positioned.fill(
                  child: Column(
                    children: [
                      for (int i = m.start; i <= m.end; i++)
                        Expanded(
                          child: Container(
                            margin: const EdgeInsets.symmetric(vertical: .5),
                            decoration: BoxDecoration(
                              color: frame.voltageColor(
                                frame.cells[i - 1],
                                relative: relative,
                              ),
                              borderRadius: BorderRadius.circular(2),
                              border: i == selected
                                  ? Border.all(color: Colors.white, width: 1.3)
                                  : null,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: slim ? 0 : 3),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          color: active
                              ? Colors.white
                              : const Color(0xb5102638),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        padding: EdgeInsets.symmetric(
                          vertical: 2,
                          horizontal: slim ? 1 : 4,
                        ),
                        child: Text(
                          tr(slim ? '${m.id}' : 'MD${m.id}'),
                          style: TextStyle(
                            color: active ? ink : Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (measured && !slim) ...[
                        const SizedBox(height: 3),
                        Text(
                          tr('T$sensor  ${_n(t, 0)}°'),
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (!measured && estimate != null && !slim)
                const Positioned(
                  top: 2,
                  right: 2,
                  child: Icon(
                    Icons.blur_on_rounded,
                    size: 12,
                    color: Colors.white70,
                  ),
                ),
              if (measured)
                const Positioned(
                  top: 2,
                  right: 2,
                  child: Icon(
                    Icons.radio_button_checked_rounded,
                    size: 11,
                    color: Colors.white,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _choice(
    String key,
    String label,
    String value,
    Color color,
    VoidCallback? onTap, {
    bool active = false,
  }) => Expanded(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Material(
        color: color.withValues(alpha: .09),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(13),
          side: BorderSide(
            color: active ? color : Colors.transparent,
            width: 1.6,
          ),
        ),
        child: InkWell(
          key: ValueKey(key),
          borderRadius: BorderRadius.circular(13),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _readout(
                  label,
                  style: smallText.copyWith(fontSize: 13),
                  height: 18,
                  alignment: Alignment.center,
                ),
                _readout(
                  value,
                  style: TextStyle(
                    color: color,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                  height: 22,
                  alignment: Alignment.center,
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _thermalControls(PackModule m, Map<int, Offset> sources) {
    final sensor = layout.sensors.keys
        .where((id) => layout.sensors[id] == m.id)
        .firstOrNull;
    final value = frame.sensors[sensor];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            for (final e in layout.sensors.entries)
              _choice(
                'plan-t${e.key}',
                'T${e.key}',
                !sources.containsKey(e.key)
                    ? '—'
                    : '${_n(frame.sensors[e.key]!, 0)} °C',
                sources.containsKey(e.key)
                    ? _heat(layout, frame.sensors, frame.sensors[e.key]!)
                    : muted,
                () => choose(layout.module(e.value).start),
                active: e.value == m.id,
              ),
          ],
        ),
        const SizedBox(height: 12),
        _readout(
          'MD${m.id}   Группы ${m.start}–${m.end}',
          style: section.copyWith(fontSize: 18),
          height: 26,
        ),
        const SizedBox(height: 4),
        _readout(
          sensor == null
              ? sources.length >= 2
                    ? 'Цвет по соседним датчикам.'
                    : 'В модуле нет датчика.'
              : value == null
              ? 'Нет замера T$sensor'
              : 'Датчик T$sensor показывает ${_n(value, 0)} °C',
        ),
        // A T3 outside the chosen layout has no verified module. Keep its
        // numeric reading separate from the tappable physical positions.
        if (layout.kwh == 62)
          _readout('Позиции T2 и T4 ориентировочные.')
        else if (frame.sensors[3] case final extra?)
          _readout('T3  ${_n(extra, 0)} °C, положение неизвестно.')
        else
          _readout(sources.length > 1 ? 'Цвет между датчиками расчётный.' : ''),
      ],
    );
  }

  Widget _voltageControls(PackModule m, int selected) {
    final f = frame;
    final ok = _hasCells;
    final lo = ok ? f.cells.indexOf(f.min) + 1 : null,
        hi = ok ? f.cells.indexOf(f.max) + 1 : null;
    final values = ok ? f.cells.sublist(m.start - 1, m.end) : null;
    final gap = values == null
        ? null
        : values.reduce(math.max) - values.reduce(math.min);
    final reading = ok ? f.cells[selected - 1] : null;
    final columns = m.count == 4 ? 2 : 3;
    final rows = (m.count / columns).ceil();
    final tileHeight = layout.kwh == 62 ? 174.0 / rows : 58.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            _choice(
              ok ? 'plan-min' : 'plan-min-empty',
              ok ? 'Мин №$lo' : 'Минимум',
              ok ? '${f.min} мВ' : '—',
              _blue,
              lo == null ? null : () => choose(lo),
            ),
            _choice(
              'plan-mean',
              'Среднее',
              ok ? '${_n(f.mean)} мВ' : '—',
              ink,
              null,
            ),
            _choice(
              ok ? 'plan-max' : 'plan-max-empty',
              ok ? 'Макс №$hi' : 'Максимум',
              ok ? '${f.max} мВ' : '—',
              _warm,
              hi == null ? null : () => choose(hi),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              Expanded(
                child: _readout(
                  'MD${m.id}${m.deck == null ? '' : ' (${m.deck})'}   №$selected',
                  style: section,
                  height: 28,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _readout(
                  reading == null ? '—' : '$reading мВ',
                  style: section,
                  height: 28,
                  alignment: Alignment.centerRight,
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              Expanded(
                child: _readout(
                  gap == null ? 'Разброс MD' : 'Разброс MD $gap мВ',
                ),
              ),
              Expanded(
                child: _readout(
                  reading == null ? '—' : '${_diff(reading)} мВ от среднего',
                  alignment: Alignment.centerRight,
                  style: smallText.copyWith(
                    color: reading == null || reading == f.mean
                        ? muted
                        : reading < f.mean
                        ? _blue
                        : _warm,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 7),
        for (int start = m.start; start <= m.end; start += columns)
          SizedBox(
            height: tileHeight,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (int n = start; n < start + columns; n++)
                    if (n <= m.end)
                      _choice(
                        'plan-group-$n',
                        ok ? '№$n   ${_diff(f.cells[n - 1])}' : '№$n',
                        ok ? '${f.cells[n - 1]} мВ' : '—',
                        !ok
                            ? muted
                            : f.cells[n - 1] == f.mean
                            ? ink
                            : f.cells[n - 1] < f.mean
                            ? _blue
                            : _warm,
                        () => choose(n),
                        active: selected == n,
                      )
                    else
                      const Spacer(),
                ],
              ),
            ),
          ),
        const SizedBox(height: 4),
        _readout('Отклонения от среднего по 96 группам, мВ.'),
        _readout(
          !_byModule
              ? 'Полосы внутри модуля условные.'
              : !ok
              ? 'Для сравнения нужен полный замер.'
              : balance!.peak == 0
              ? 'Внутри модулей разброса нет.'
              : 'Золотая рамка у модулей с максимальным разбросом.',
        ),
      ],
    );
  }
}
