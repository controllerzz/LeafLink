import 'package:flutter/material.dart';

import 'battery_run.dart';
import 'battery_trends.dart';
import 'glass.dart';
import 'isolation_history.dart';
import 'pack_layout.dart';
import 'run_details.dart';
import 'run_spread.dart';
import 'session.dart';
import 'theme.dart';
import 'trend_chart.dart';
import 'vehicle_selector.dart';
import 'i18n.dart';

const _blue = Color(0xff196dbe);
const _digits = TextStyle(
  color: ink,
  fontWeight: FontWeight.w700,
  fontFeatures: [FontFeature.tabularFigures()],
);
String _two(int n) => n.toString().padLeft(2, '0');
String _date(DateTime d) => '${_two(d.day)}.${_two(d.month)}.${d.year}';
String _clock(DateTime d) =>
    '${_two(d.hour)}:${_two(d.minute)}:${_two(d.second)}';
Widget _fit(String text, TextStyle style, {bool right = false}) => FittedBox(
  fit: BoxFit.scaleDown,
  alignment: right ? Alignment.centerRight : Alignment.centerLeft,
  child: Text(tr(text), style: style, maxLines: 1),
);

void openTrends(
  BuildContext context,
  LeafSession session, {
  TrendMetric initial = TrendMetric.soh,
}) {
  final vin = session.selectedVin;
  if (vin == null) return;
  Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => TrendsPage(session: session, vin: vin, initial: initial),
    ),
  );
}

/// Bind the route to a single car even if another vehicle connects in the
/// background. A new measurement only moves the cursor when following live.
class TrendsPage extends StatefulWidget {
  const TrendsPage({
    super.key,
    required this.session,
    required this.vin,
    this.initial = TrendMetric.soh,
  });
  final TrendMetric initial;
  final LeafSession session;
  final String vin;
  @override
  State<TrendsPage> createState() => _TrendsPageState();
}

enum _Aggregation { last, extreme, average }

class _TrendsPageState extends State<TrendsPage> {
  late final _history = BatteryTrends(widget.vin);
  late TrendMetric _metric = widget.initial;
  IsolationCircuit? _circuit;
  ModuleKey? _module;
  _Aggregation _spreadMode = _Aggregation.last;
  _Aggregation _isolationMode = _Aggregation.last;
  bool _byKm = false, _saving = false;
  _Aggregation get _mode => _spread
      ? _spreadMode
      : _isolation
      ? _isolationMode
      : _Aggregation.last;
  bool get _peak => _spread && _mode == _Aggregation.extreme;
  bool get _average => _mode == _Aggregation.average;
  int? get _digitsAfterComma => _spread && _average ? 1 : null;
  String _number(num value) => _metric.number(value, digits: _digitsAfterComma);
  String? _cursor;
  int _period = 0;
  static const _periods = ['Всё время', '30 дней', '90 дней', '365 дней'];
  static const _days = [null, 30, 90, 365];
  bool get _spread => _metric == TrendMetric.spread;
  bool get _isolation => _metric == TrendMetric.resistance;
  bool get _odo => _metric == TrendMetric.odo;

  void _change(VoidCallback update) => setState(() {
    update();
    _cursor = null;
  });

  Future<void> _updateHistory({required bool clear}) async {
    if (_saving) return;
    if (clear) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(tr('Очистить динамику?')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FittedBox(fit: BoxFit.scaleDown, child: VehicleLabel(widget.vin)),
              const SizedBox(height: 16),
              Text(
                tr(
                  'Все сеансы этой машины исчезнут с графиков динамики. '
                  'Поездки и журналы сохранятся. Историю можно вернуть.',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('Отмена')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              style: TextButton.styleFrom(foregroundColor: Colors.red.shade700),
              child: Text(tr('Очистить')),
            ),
          ],
        ),
      );
      if (!mounted || confirm != true || _saving) return;
    }
    setState(() => _saving = true);
    final saved = clear
        ? await widget.session.clearTrends(widget.vin)
        : await widget.session.restoreTrends(widget.vin);
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (!saved) return;
      _cursor = null;
      _module = null;
      _circuit = null;
    });
    if (!saved) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Не удалось сохранить изменения'))),
      );
    }
  }

  Widget _restore() => TextButton.icon(
    onPressed: _saving ? null : () => _updateHistory(clear: false),
    icon: const Icon(Icons.restore_rounded, size: 20),
    label: Text(tr('Вернуть историю')),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (_, _) {
      final runs = widget.session.trendRuns(widget.vin);
      final cleared = widget.session.hasClearedTrends(widget.vin);
      return Scaffold(
        backgroundColor: paper,
        appBar: AppBar(
          backgroundColor: paper,
          scrolledUnderElevation: 0,
          centerTitle: true,
          titleSpacing: 0,
          actions: [
            if (runs.isNotEmpty)
              IconButton(
                tooltip: tr('Очистить динамику'),
                onPressed: _saving ? null : () => _updateHistory(clear: true),
                icon: const Icon(Icons.delete_outline_rounded),
              ),
          ],
          title: Column(
            children: [
              _fit('Динамика батареи', _digits.copyWith(fontSize: 19)),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: VehicleLabel(
                  widget.vin,
                  style: smallText.copyWith(fontSize: 12),
                ),
              ),
            ],
          ),
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: pageBounds(context),
              child: _content(runs, cleared),
            ),
          ),
        ),
      );
    },
  );

  Widget _content(List<BatteryRun> runs, bool cleared) {
    final live = widget.session.reading;
    _history.update(runs, live: live);
    if (runs.isEmpty && cleared) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.show_chart_rounded, color: muted, size: 40),
              const SizedBox(height: 12),
              Text(
                tr('Динамика очищена'),
                style: section,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                tr('Графики начнутся с нового сеанса.'),
                style: smallText,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              _restore(),
            ],
          ),
        ),
      );
    }
    final circuits = _isolation
        ? _history.circuits
        : const <IsolationCircuit>[];
    final circuit = circuits.contains(_circuit)
        ? _circuit
        : circuits.firstOrNull;
    final series = _history.series(
      _metric,
      module: _module,
      circuit: circuit,
      byKm: _byKm,
      extreme: _mode == _Aggregation.extreme,
      average: _average,
      days: _days[_period],
    );
    final points = series.points;
    final index = _cursor == null
        ? -1
        : points.indexWhere((p) => p.run.key == _cursor);
    final i = index < 0 ? points.length - 1 : index;
    final point = i < 0 ? null : points[i];
    final accent = _spread && _module != null
        ? _blue
        : _isolation && circuit?.state == 0
        ? const Color(0xff7850be)
        : _isolation && circuit?.state == 1
        ? _blue
        : orange;
    void select(int n) => setState(() {
      _cursor = n == points.length - 1 ? null : points[n].run.key;
      if (_isolation) _circuit = circuit;
    });

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 26),
      children: [
        GlassTabs(
          labels: const ['SOH', 'Hx', 'Пробег', 'Разбаланс', 'Изоляция', 'LBC'],
          weights: const [14, 10, 19, 28, 25, 13],
          selected: _metric.counter ? 5 : _metric.index,
          changed: (n) => _change(() => _metric = TrendMetric.values[n]),
        ),
        if (_metric.counter) ...[
          const SizedBox(height: 10),
          GlassTabs(
            labels: const ['Календарная', 'Эксплуатация', 'Контактор'],
            weights: const [35, 37, 29],
            selected: _metric.index - TrendMetric.calendar.index,
            changed: (n) => _change(
              () =>
                  _metric = TrendMetric.values[TrendMetric.calendar.index + n],
            ),
          ),
        ],
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: _odo
                  ? _fit('По дате', _digits.copyWith(fontSize: 16))
                  : GlassTabs(
                      key: const ValueKey('trend-axis'),
                      labels: const ['По дате', 'По км'],
                      selected: _byKm ? 1 : 0,
                      changed: (n) => _change(() => _byKm = n == 1),
                    ),
            ),
            const SizedBox(width: 12),
            _menu<int>(
              'Период',
              _period,
              List.generate(_periods.length, (i) => i),
              (n) => _periods[n],
              (n) => _change(() => _period = n),
              maximum: 130,
            ),
          ],
        ),
        const SizedBox(height: 12),
        _card([
          if (_spread) ...[
            InkWell(
              key: const ValueKey('trend-modules'),
              onTap: () => _pickModule(point?.run),
              child: _selector(
                _module == null
                    ? 'Вся батарея'
                    : 'MD${_two(_module!.id)}   ${_module!.kwh} кВт·ч',
                Icons.grid_view_rounded,
              ),
            ),
            _modePicker('Пик за поездку'),
          ],
          if (_isolation && circuit != null) ...[
            _menu<IsolationCircuit>(
              'Источник и контакторы',
              circuit,
              circuits,
              circuitLabel,
              (c) => _change(() => _circuit = c),
              expand: true,
            ),
            _modePicker('Минимум'),
          ],
          if (point == null)
            SizedBox(
              height: 314,
              child: Center(
                child: Text(
                  tr(
                    series.skipped > 0
                        ? 'Нет замеров с пробегом'
                        : _spread && _peak
                        ? 'Нет пиков за поездки'
                        : 'Нет замеров за период',
                  ),
                  style: smallText,
                  textAlign: TextAlign.center,
                ),
              ),
            )
          else ...[
            _reading(point, points.first, i, accent),
            if (point.raw != null) _counterNote(point),
            const SizedBox(height: 14),
            TrendChart(
              key: const ValueKey('trend-chart'),
              points: series.plot,
              selected: series.order.indexOf(i),
              onSelect: (n) => select(series.order[n]),
              formatY: _number,
              formatX: (x) {
                if (series.byKm) return '$x км';
                final time = DateTime.fromMicrosecondsSinceEpoch(x);
                final sameDay = DateUtils.isSameDay(
                  points.first.time.toLocal(),
                  points.last.time.toLocal(),
                );
                return sameDay &&
                        points.length > 1 &&
                        points.first.run.kind != RunKind.manual &&
                        points.last.run.kind != RunKind.manual
                    ? _clock(time)
                    : _date(time);
              },
              accent: accent,
              connect: series.continuous,
            ),
            Row(
              children: [
                IconButton(
                  tooltip: tr('Раньше'),
                  onPressed: i > 0 ? () => select(i - 1) : null,
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                Expanded(
                  child: Center(
                    child: _fit(
                      [
                        '${i + 1} из ${points.length}',
                        if (_average) 'Замеров  ${point.count}',
                      ].join('   '),
                      smallText,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: tr('Позже'),
                  onPressed: i + 1 < points.length ? () => select(i + 1) : null,
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
                IconButton(
                  tooltip: tr('К последнему сеансу'),
                  onPressed: i + 1 < points.length
                      ? () => select(points.length - 1)
                      : null,
                  icon: const Icon(Icons.last_page_rounded),
                ),
              ],
            ),
            if (!series.continuous)
              Text(
                tr('Пробег уменьшался. Показаны отдельные точки.'),
                style: smallText,
              ),
          ],
          if (series.skipped > 0)
            Text(
              tr('Без пробега пропущено ${series.skipped}'),
              style: smallText,
            ),
        ]),
        if (cleared) _restore(),
        if (point != null) ...[
          const SizedBox(height: 12),
          if (_metric.counter) ...[
            _counterYears(points, select),
            const SizedBox(height: 12),
          ],
          _session(point, live),
        ],
      ],
    );
  }

  Widget _card(List<Widget> children) => Material(
    borderRadius: BorderRadius.circular(24),
    color: Colors.white,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );

  Widget _selector(String text, IconData icon) => SizedBox(
    height: 44,
    child: Row(
      children: [
        Icon(icon, size: 20, color: orange),
        const SizedBox(width: 8),
        Expanded(child: _fit(text, _digits.copyWith(fontSize: 16))),
        const Icon(Icons.expand_more_rounded, color: muted),
      ],
    ),
  );

  Widget _modePicker(String extreme) => Padding(
    padding: const EdgeInsets.only(top: 2, bottom: 12),
    child: GlassTabs(
      labels: ['Последний', extreme, 'Среднее'],
      weights: _spread ? const [32, 42, 26] : const [35, 34, 31],
      selected: _mode.index,
      changed: (i) => _change(() {
        if (_spread) {
          _spreadMode = _Aggregation.values[i];
        } else {
          _isolationMode = _Aggregation.values[i];
        }
      }),
    ),
  );

  Widget _menu<T>(
    String title,
    T selected,
    List<T> options,
    String Function(T) label,
    ValueChanged<T> choose, {
    double? maximum,
    bool expand = false,
  }) {
    final row = ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: 46,
        maxWidth: maximum ?? double.infinity,
      ),
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        children: [
          if (expand) ...[
            const Icon(Icons.bolt_rounded, size: 20, color: orange),
            const SizedBox(width: 6),
          ],
          Flexible(
            fit: expand ? FlexFit.tight : FlexFit.loose,
            child: _fit(label(selected), _digits.copyWith(fontSize: 15)),
          ),
          if (options.length > 1)
            const Icon(Icons.expand_more_rounded, color: muted),
        ],
      ),
    );
    if (options.length < 2) return row;
    return PopupMenuButton<T>(
      tooltip: tr(title),
      initialValue: selected,
      onSelected: choose,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      itemBuilder: (_) => [
        for (final v in options)
          PopupMenuItem(
            value: v,
            child: Text(
              tr(label(v)),
              style: TextStyle(color: selected == v ? orange : ink),
            ),
          ),
      ],
      child: row,
    );
  }

  Widget _reading(TrendPoint p, TrendPoint first, int index, Color accent) {
    final t = p.time.toLocal();
    final display = _metric.format(p.value, digits: _digitsAfterComma);
    final saturated =
        _metric == TrendMetric.relay && (first.raw == 65535 || p.raw == 65535);
    final change = saturated
        ? 'Предел'
        : _metric.change(p.value - first.value, digits: _digitsAfterComma);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(
              flex: 6,
              child: _fit(
                display,
                headline.copyWith(fontFeatures: _digits.fontFeatures),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 4,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _fit(
                    index > 0 ? change : 'Первый замер',
                    _digits.copyWith(
                      fontSize: 16,
                      color: accent == orange
                          ? const Color(0xffb94400)
                          : accent,
                    ),
                    right: true,
                  ),
                  if (index > 0 && !saturated)
                    _fit(
                      'с начала периода',
                      smallText.copyWith(fontSize: 12),
                      right: true,
                    ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        _fit(
          [
            _date(t),
            if (p.run.kind != RunKind.manual) _clock(t),
            if (!_odo && p.km != null) '${p.km} км',
          ].join('   '),
          smallText.copyWith(
            fontSize: 15,
            color: ink,
            fontFeatures: _digits.fontFeatures,
          ),
        ),
      ],
    );
  }

  Widget _counterNote(TrendPoint p) {
    final raw = p.raw!;
    final hex = raw.toRadixString(16).padLeft(4, '0').toUpperCase();
    final field = switch (_metric) {
      TrendMetric.calendar => '21 61  +197',
      TrendMetric.cycling => '21 61  +195',
      _ => '21 65  +378',
    };
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: _fit(
        'LBC  $field    ${hex.substring(0, 2)} ${hex.substring(2)} = $raw',
        smallText,
      ),
    );
  }

  Widget _counterYears(List<TrendPoint> points, ValueChanged<int> select) {
    final years = <int, int>{
      for (final (i, p) in points.indexed) p.time.toLocal().year: i,
    };
    return _card([
      Text(tr('По замерам телефона'), style: section),
      const SizedBox(height: 4),
      Text(tr('Последний замер каждого года в выборке'), style: smallText),
      const SizedBox(height: 6),
      for (final i in years.values.toList().reversed)
        InkWell(
          onTap: () => select(i),
          child: SizedBox(
            height: 46,
            child: Row(
              children: [
                Expanded(
                  flex: 4,
                  child: _fit(
                    _date(points[i].time.toLocal()),
                    _digits.copyWith(fontSize: 15),
                  ),
                ),
                Expanded(flex: 2, child: _fit('${points[i].raw}', smallText)),
                Expanded(
                  flex: 4,
                  child: _fit(
                    _metric.format(points[i].value),
                    _digits.copyWith(fontSize: 16),
                    right: true,
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, size: 18, color: muted),
              ],
            ),
          ),
        ),
      line,
      const SizedBox(height: 8),
      Text(
        tr(switch (_metric) {
          TrendMetric.calendar => 'Календарные потери по модели LBC. Влияют время и условия хранения.',
          TrendMetric.cycling => 'Потери от эксплуатации по модели LBC.',
          _ => 'Сеансы с активным плюсовым реле, включая зарядку. Повторные включения за сеанс не учитываются.',
        }),
        style: smallText,
      ),
    ]);
  }

  Widget _session(TrendPoint p, BatteryRun? live) {
    final r = p.run;
    final current = identical(r, live);
    final details = [
      if (current) 'Сейчас',
      r.kind.label,
      if (!r.complete && !current && r.kind != RunKind.manual) 'прервана',
      if (p.approximateTime) 'время конца сеанса',
    ];
    return _card([
      InkWell(
        onTap: current ? null : () => showRun(context, widget.session, r),
        child: SizedBox(
          height: 42,
          child: Row(
            children: [
              const Icon(Icons.history_rounded, color: muted, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: _fit(details.join(', '), _digits.copyWith(fontSize: 16)),
              ),
              if (!current)
                const Icon(Icons.chevron_right_rounded, color: muted),
            ],
          ),
        ),
      ),
      line,
      const SizedBox(height: 10),
      Row(
        children: [
          for (final m in [TrendMetric.odo, TrendMetric.soh, TrendMetric.hx])
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _fit(
                      m == TrendMetric.odo ? 'Пробег сеанса' : m.title,
                      smallText,
                    ),
                    _fit(switch (m == TrendMetric.odo
                        ? p.km
                        : r.values[m.name]) {
                      final num value when value.isFinite => m.format(value),
                      _ => '—',
                    }, _digits.copyWith(fontSize: 17)),
                  ],
                ),
              ),
            ),
        ],
      ),
      const SizedBox(height: 4),
    ]);
  }

  Future<void> _pickModule(BatteryRun? run) async {
    final layouts = _history.layouts;
    final result = await showModalBottomSheet<({ModuleKey? module})>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: paper,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .78,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('Вся батарея'), style: section),
                trailing: _module == null
                    ? const Icon(Icons.check_rounded, color: orange)
                    : null,
                onTap: () => Navigator.pop(context, (module: null)),
              ),
              if (layouts.isEmpty)
                Text(
                  tr('Для модулей нужны 96 напряжений и схема батареи.'),
                  style: smallText,
                ),
              for (final kwh in layouts) _moduleGrid(context, kwh, run),
            ],
          ),
        ),
      ),
    );
    if (!mounted || result == null) return;
    _change(() => _module = result.module);
  }

  Widget _moduleGrid(BuildContext context, int kwh, BatteryRun? run) {
    final layout = PackLayout.forCapacity(kwh)!;
    final summary = run != null && run.estimatedKwh == kwh
        ? RunSpread.from(run)
        : null;
    final values = <int, num>{};
    if (summary != null) {
      if (_average) {
        values.addAll(summary.moduleAverages);
      } else {
        final measured = _peak ? summary.modulePeaks : summary.moduleLatest;
        for (final m in measured.entries) {
          values[m.key] = m.value.mv;
        }
      }
    }
    final maxMv = values.values.fold<num>(0, (n, p) => p > n ? p : n);
    final label = switch (_mode) {
      _Aggregation.average => 'среднее за сеанс',
      _Aggregation.extreme => 'пики за поездку',
      _Aggregation.last => 'последний замер',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 10),
        Text(tr('Модули  $kwh кВт·ч'), style: _digits.copyWith(fontSize: 17)),
        if (values.isNotEmpty)
          Text(
            tr('${_date(run!.start.toLocal())}, $label в мВ'),
            style: smallText,
          ),
        const SizedBox(height: 10),
        GridView.count(
          crossAxisCount: 4,
          mainAxisSpacing: 7,
          crossAxisSpacing: 7,
          shrinkWrap: true,
          childAspectRatio: 1.15,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            for (int id = 1; id <= layout.modules.length; id++)
              Builder(
                builder: (context) {
                  final key = (kwh: kwh, id: id);
                  final v = values[id];
                  final fill = v == null || maxMv == 0 ? 0.0 : v / maxMv;
                  return Material(
                    color: _module == key
                        ? _blue
                        : Color.lerp(
                            const Color(0xffedf5fc),
                            const Color(0xffffd4ab),
                            fill,
                          ),
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => Navigator.pop(context, (module: key)),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                tr('MD${_two(id)}'),
                                style: _digits.copyWith(
                                  fontSize: 13,
                                  color: _module == key ? Colors.white : ink,
                                ),
                              ),
                              if (v != null)
                                Text(
                                  tr(_number(v)),
                                  style: _digits.copyWith(
                                    fontSize: 18,
                                    color: _module == key ? Colors.white : ink,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ],
    );
  }
}
