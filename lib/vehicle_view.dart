import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui show Gradient, PathMetric;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'adapter_link.dart' show BleDeviceDisplay;
import 'battery_run.dart';
import 'vehicle_statistics.dart';
import 'charge_forecast_card.dart';
import 'glass.dart';
import 'pack_layout.dart';
import 'pack_balance.dart';
import 'session.dart';
import 'run_details.dart' show showRun;
import 'trip_panel.dart'
    show
        TripPanel,
        electricalReadings,
        hasElectricalReadings,
        hasSensorReadings;
import 'vehicle_selector.dart' show VehicleLabel;
import 'settings.dart' show showAdapterReport;
import 'temperature_sensors.dart';
import 'theme.dart';
import 'i18n.dart';

part 'vehicle_trip.dart';
part 'vehicle_scene.dart';
part 'vehicle_flow.dart';
part 'vehicle_relay.dart';
part 'vehicle_balance.dart';
part 'vehicle_plan.dart';
part 'vehicle_relative.dart';

enum _CellMode { voltage, relative, modules }

const _blue = Color(0xff1466c3);
const _green = Color(0xff008b74);
const _warm = Color(0xffd95310);
const _gray = Color(0xffa3b0bc);
String _n(num x, [int digits = 1]) =>
    x.toStringAsFixed(digits).replaceFirst('.', ',');
String _power(num? watts) =>
    watts == null ? 'Нет данных' : '${_n(watts / 1000, 2)} кВт';

// Keep a consistent line box across refreshes even when a value changes
// from a single placeholder to a longer reading on a narrow phone.
Widget _readout(
  String value, {
  TextStyle style = smallText,
  double height = 22,
  Alignment alignment = Alignment.centerLeft,
}) => SizedBox(
  height: height,
  child: FittedBox(
    fit: BoxFit.scaleDown,
    alignment: alignment,
    child: Text(tr(value), style: style),
  ),
);

/// Capture one coherent frame. No interpolation across sessions and no
/// inference about a connected plug from the direction of pack current.
class VehicleFrame {
  VehicleFrame(
    this.run, {
    required this.live,
    required this.stale,
    required this.now,
  }) {
    final v = run?.values;
    if (v == null) return;
    num? get(String key, int maxAge) {
      final t = run!.receivedAt[key];
      // Older files do not carry individual timestamps. For newer files
      // don't place a long-expired load next to the last saved pack frame.
      if (!live && t == null) return v[key];
      final reference = live ? now : run!.end;
      return t != null && reference.difference(t).inMilliseconds.abs() <= maxAge
          ? v[key]
          : null;
    }

    final u = get('volts', 4500), a = get('amps', 4500);
    if (u != null &&
        a != null &&
        run?.receivedAt['volts'] == run?.receivedAt['amps']) {
      intoBattery = (u * a).toDouble();
      voltage = u;
      current = a;
    }
    soc = get('soc', 5000);
    if (!run!.pausedForReconnect) {
      _auxVcm = get('battery12Volts', 8500);
      _auxLbc = get('auxVolts', 4500);
      battery12Amps = get('battery12Amps', 8500);
    }
    // 2103 is independent of insulation. Never reuse the relay flag paired
    // with an earlier insulation measurement as the present switch state.
    final relay = get('relayState', 3000);
    if (!run!.pausedForReconnect && (relay == 0 || relay == 1)) {
      relayClosed = relay == 1;
    }
    mode = get('chargeMode', 8500)?.toInt();
    motor = get('motorWatts', 8500);
    ac = get('acWatts', 8500);
    // VCM 1146 is unsigned and can read zero during regeneration. Show
    // only the net power recovered at the pack, not a generator estimate.
    // The energy view outside a trip does not normally request speed.
    final speed = get('speed', 5000);
    regenerating =
        mode == 0 &&
        (intoBattery ?? 0) >= PowerFlow._minimum &&
        relayClosed != false &&
        !run!.pausedForReconnect &&
        !run!.kind.charging &&
        (speed == null ? run!.kind == RunKind.scan : speed > 0);
    for (var i = 1; i <= 4; i++) {
      final t = get('t$i', 8500);
      if (t != null) sensors[i] = t.toDouble();
    }
    if (!stale && get('delta', 5000) != null) {
      final c = [
        for (var i = 0; i < 96; i++)
          if (v['cell$i'] case final num x when x >= 1000 && x <= 5000)
            x.toInt(),
      ];
      if (c.length == 96 &&
          c.reduce(math.max) - c.reduce(math.min) == v['delta']) {
        _acceptCells(c);
      }
    }
  }
  // Also used for the same grid at a selected instant in a trip.
  VehicleFrame.fromGroups(List<int> groups, this.now)
    : run = null,
      live = false,
      stale = groups.isEmpty {
    if (groups.length == 96) _acceptCells(groups);
  }

  void _acceptCells(List<int> values) {
    cells = values;
    min = values.reduce(math.min);
    max = values.reduce(math.max);
    mean = values.reduce((a, b) => a + b) / 96;
  }

  final BatteryRun? run;
  final bool live, stale;
  final DateTime now;
  num? soc, voltage, current, motor, ac;
  num? _auxVcm, _auxLbc, battery12Amps;
  num? get battery12Volts => _auxVcm ?? _auxLbc;

  // The detailed panel should use the same source and freshness as the
  // motor compartment. Do not edit the recorded values in the session.
  Map<String, num> get electricalValues => {
    for (final key in const [
      'amps',
      'motorWatts',
      'acWatts',
      'inverterAmpsEstimate',
      'acAmpsEstimate',
    ])
      key: ?run?.values[key],
    'auxVolts': ?_auxLbc,
    'battery12Volts': ?_auxVcm,
    'battery12Amps': ?battery12Amps,
  };
  bool? relayClosed;
  int? mode;
  double? intoBattery;
  List<int> cells = const [];
  int min = 0, max = 0;
  double mean = 0;
  final sensors = <int, double>{};
  bool get charging => mode == 1 || mode == 2 || mode == 3;
  String get charger => switch (mode) {
    1 || 2 => 'Зарядка AC',
    3 => 'Зарядка DC',
    0 => 'Заряда нет',
    _ => 'Нет данных',
  };
  String get direction => switch (intoBattery) {
    null => 'Батарея',
    > 0 => 'В батарею',
    < 0 => 'Из батареи',
    _ => 'Нет тока',
  };
  bool regenerating = false;
  late final _flows = <FlowBranch, PowerFlow>{
    FlowBranch.battery: PowerFlow._(
      intoBattery?.abs(),
      (intoBattery ?? 0) < 0 ? _FlowHue.traction : _FlowHue.input,
      toBus: (intoBattery ?? 0) < 0,
    ),
    FlowBranch.port: PowerFlow._source(charging ? intoBattery : null, ac),
    FlowBranch.motor: regenerating
        ? PowerFlow._source(intoBattery, ac)
        : PowerFlow._(
            !charging &&
                    relayClosed != false &&
                    (intoBattery ?? 0) <= -PowerFlow._minimum
                ? motor
                : null,
            _FlowHue.traction,
          ),
    FlowBranch.climate: PowerFlow._(ac, _FlowHue.cooling),
  };
  PowerFlow flow(FlowBranch branch) => _flows[branch]!;
  bool get hasFlow => _flows.values.any((flow) => flow.active);

  int lowestGroup(PackModule module) {
    if (cells.isEmpty) return module.start;
    final values = cells.getRange(module.start - 1, module.end);
    return cells.indexOf(values.reduce(math.min), module.start - 1) + 1;
  }

  Color voltageColor(int value, {bool relative = false}) {
    if (value == mean) return _gray;
    final below = value < mean;
    final span = relative ? deviationLimit : (below ? mean - min : max - mean);
    final ratio = (value - mean).abs() / span;
    return Color.lerp(_gray, below ? _blue : _warm, ratio)!;
  }

  double get deviationLimit => math.max(mean - min, max - mean);
}

class VehicleView extends StatefulWidget {
  const VehicleView({
    super.key,
    required this.session,
    this.snapshot,
    this.initialCapacity,
    this.active = true,
    this.settings,
  });
  final LeafSession session;
  final BatteryRun? snapshot;
  final int? initialCapacity;
  final bool active;
  final VoidCallback? settings;

  // Keep the entire display tied to one observation. Missing measurements
  // during a scan must not be filled with values from an older drive.
  static BatteryRun? snapshotFor(LeafSession session) {
    bool usable(BatteryRun r) =>
        r.hasIsolationSource ||
        hasSensorReadings(r.values) ||
        hasElectricalReadings(r.values) ||
        const [
          'soc',
          'volts',
          'soh',
          'hx',
          'temp',
          'delta',
        ].any(r.values.containsKey);
    // Nothing from an earlier connection should look like a live reading,
    // especially for cars whose VIN the adapter could not identify.
    final current = session.reading;
    if (current != null) return usable(current) ? current : null;
    if (session.phase == LinkPhase.connected) return null;
    return session.overviewRuns.where(usable).firstOrNull;
  }

  @override
  State<VehicleView> createState() => _VehicleViewState();
}

class _VehicleViewState extends State<VehicleView>
    with SingleTickerProviderStateMixin {
  VehicleLayer layer = VehicleLayer.energy;
  int? group, _previewCapacity;
  bool _tripVisible = true;
  int _lastMinimum = 1;
  bool expanded = false;
  _CellMode cellMode = _CellMode.voltage;
  late final AnimationController pulse;
  Timer? refresh;
  final _sceneScroll = ScrollController(keepScrollOffset: false);
  BatteryRun? _lastRun;
  String? _runKey;
  int? _detected;

  @override
  void initState() {
    super.initState();
    _lastRun = widget.snapshot;
    _runKey = _lastRun?.key;
    _detected = widget.initialCapacity ?? _lastRun?.estimatedKwh;
    pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1350),
    );
    _syncLayer();
  }

  @override
  void didUpdateWidget(VehicleView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      oldWidget.session.showVehicleLayer(null);
    }
    if (oldWidget.active != widget.active ||
        oldWidget.session != widget.session) {
      _syncLayer();
    }
  }

  void _syncLayer() {
    // The stack keeps the plan and selection mounted. Only the visible
    // tab should reserve ELM requests and animate the energy arrows.
    refresh?.cancel();
    if (!widget.active) {
      widget.session.showVehicleLayer(null);
      pulse.stop();
      return;
    }
    refresh = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && widget.session.active) setState(() {});
    });
  }

  @override
  void dispose() {
    widget.session.showVehicleLayer(null);
    refresh?.cancel();
    _sceneScroll.dispose();
    pulse.dispose();
    super.dispose();
  }

  Future<void> _toggleTrip(BuildContext context) async {
    final session = widget.session;
    final previous = session.reading;
    await session.toggleTrip();
    if (context.mounted &&
        previous != null &&
        previous.kind == RunKind.trip &&
        session.batteryRecords.contains(previous) &&
        ModalRoute.of(context)?.isCurrent == true) {
      await showRun(context, session, previous);
    }
  }

  void _selectLayout(BatteryRun? run, int? kwh) {
    if (layer != VehicleLayer.energy && _sceneScroll.hasClients) {
      _sceneScroll.animateTo(
        0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    }
    if (run != null) {
      unawaited(widget.session.setPackLayout(run, kwh));
    }
    setState(() {
      _previewCapacity = run == null ? kwh : null;
      if (kwh == null && _detected == null) expanded = false;
      group = null;
      _lastMinimum = 1;
    });
  }

  void _pick(int n) {
    if (group != n) HapticFeedback.selectionClick();
    setState(() => group = n);
  }

  void _togglePlan() => setState(() => expanded = !expanded);

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !widget.active || !expanded,
    onPopInvokedWithResult: (popped, _) {
      if (!popped && widget.active && expanded) _togglePlan();
    },
    child: Scaffold(
      body: SafeArea(
        bottom: widget.settings == null,
        child: Center(
          child: ConstrainedBox(
            constraints: pageBounds(context, compact: 580),
            child: ListenableBuilder(
              listenable: widget.active && TickerMode.valuesOf(context).enabled
                  ? widget.session
                  : const AlwaysStoppedAnimation(0),
              builder: (context, _) {
                final s = widget.session;
                final inTabs = widget.settings != null;
                final offline = inTabs && s.phase != LinkPhase.connected;
                final live =
                    s.reading != null && s.phase == LinkPhase.connected;
                final saved = inTabs ? widget.snapshot : _lastRun;
                final r = s.reading ?? (s.active ? null : saved);
                if (r != null && _runKey != r.key) {
                  group = null;
                  _previewCapacity = null;
                  _tripVisible = true;
                  _runKey = r.key;
                  _lastMinimum = 1;
                  _detected = widget.initialCapacity;
                  expanded = false;
                }
                if (r != null) {
                  _lastRun = r;
                  _detected ??= r.estimatedKwh;
                }
                final capacity = r == null
                    ? _previewCapacity
                    : s.manualLayoutKwh(r);
                final layout = PackLayout.forCapacity(capacity ?? _detected);
                final trip = inTabs && s.onTrip;
                final showTrip = trip && _tripVisible;
                // A recording can start or end independently of a tab tap.
                // Only request the extra DIDs of a visible vehicle layer.
                if (widget.active) s.showVehicleLayer(showTrip ? null : layer);
                final data = VehicleFrame(
                  r,
                  live: live,
                  stale: live && s.cellsStale,
                  now: DateTime.now(),
                );
                final moving =
                    widget.active &&
                    !showTrip &&
                    live &&
                    layer == VehicleLayer.energy &&
                    !MediaQuery.disableAnimationsOf(context) &&
                    data.hasFlow;
                if (moving != pulse.isAnimating) {
                  if (moving) {
                    pulse.repeat();
                  } else {
                    pulse.stop();
                  }
                }
                final stamp = r?.end.toLocal();
                String two(int i) => i.toString().padLeft(2, '0');
                final adapter = s.wifiChosen
                    ? 'ELM327 Wi-Fi'
                    : s.device?.displayName;
                final status = s.tripPaused
                    ? 'Поездка на паузе'
                    : s.recovering
                    ? 'Восстановление связи'
                    : s.finding
                    ? 'Поиск адаптера'
                    : s.phase == LinkPhase.connecting
                    ? 'Подключение'
                    : live
                    ? s.scanStatus ?? adapter ?? 'Сейчас'
                    : s.phase == LinkPhase.connected
                    ? 'Чтение данных'
                    : stamp == null
                    ? adapter ?? 'Нет подключения'
                    : '${two(stamp.day)}.${two(stamp.month)}.${stamp.year}  ${two(stamp.hour)}:${two(stamp.minute)}';
                final cells = layer == VehicleLayer.cells;
                final relative = cells && cellMode == _CellMode.relative;
                final balance =
                    cellMode == _CellMode.modules && cells && layout != null
                    ? PackBalance(layout, data.cells)
                    : null;
                // Keep the focus through a missing frame, never its measurements.
                if (data.cells.isNotEmpty) {
                  _lastMinimum = balance != null && balance.worst.isNotEmpty
                      ? data.lowestGroup(layout!.module(balance.worst.first))
                      : data.cells.indexOf(data.min) + 1;
                }
                final selected = group ?? _lastMinimum;
                final wide = tabletLandscape(context);
                final tripBar = inTabs && !expanded
                    ? _VehicleTripBar(s, () => _toggleTrip(context))
                    : null;
                final layerTabs = Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: GlassTabs(
                    key: ValueKey(('vehicle-layers', trip)),
                    labels: [
                      'Энергия',
                      'Ячейки',
                      'Температура',
                      if (trip) 'Поездка',
                    ],
                    weights: [10, 10, 14, if (trip) 10],
                    selected: showTrip
                        ? VehicleLayer.values.length
                        : layer.index,
                    changed: (i) => setState(() {
                      _tripVisible = i == VehicleLayer.values.length;
                      if (_tripVisible) {
                        expanded = false;
                        return;
                      }
                      layer = VehicleLayer.values[i];
                      if (layer == VehicleLayer.energy) expanded = false;
                    }),
                  ),
                );
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(6, 4, 10, 8),
                      child: Row(
                        children: [
                          if (!inTabs || expanded)
                            BackButton(onPressed: expanded ? _togglePlan : null)
                          else
                            const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _readout(
                                  expanded ? 'План батареи' : 'Автомобиль',
                                  style: section,
                                  height: 28,
                                ),
                                Row(
                                  children: [
                                    if (live && adapter != null) ...[
                                      Icon(
                                        s.wifiChosen
                                            ? Icons.wifi_rounded
                                            : Icons.bluetooth_connected_rounded,
                                        color: _green,
                                        size: 15,
                                      ),
                                      const SizedBox(width: 4),
                                    ],
                                    Expanded(
                                      child: _readout(
                                        status,
                                        style: smallText.copyWith(
                                          color: live ? _green : muted,
                                          fontSize: 13,
                                        ),
                                        height: 20,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          PopupMenuButton<int>(
                            tooltip: tr('Схема батареи'),
                            initialValue: capacity ?? 0,
                            onSelected: (n) =>
                                _selectLayout(r, n == 0 ? null : n),
                            itemBuilder: (_) => [
                              PopupMenuItem(
                                value: 0,
                                child: Text(
                                  tr(
                                    _detected == null
                                        ? (LeafLanguage.isEnglish
                                              ? 'Auto'
                                              : 'Авто')
                                        : 'Авто ≈ $_detected кВт·ч',
                                  ),
                                ),
                              ),
                              for (final n in [40, 62])
                                PopupMenuItem(
                                  value: n,
                                  child: Text(tr('$n кВт·ч')),
                                ),
                            ],
                            child: Container(
                              padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(20),
                                color: Colors.white,
                                border: Border.all(color: rule),
                              ),
                              child: Row(
                                children: [
                                  Text(
                                    tr(
                                      layout == null
                                          ? 'Схема'
                                          : '${capacity == null ? '≈ ' : ''}${layout.kwh} кВт·ч',
                                    ),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 14,
                                    ),
                                  ),
                                  const Icon(Icons.expand_more, size: 17),
                                ],
                              ),
                            ),
                          ),
                          if (inTabs)
                            IconButton(
                              tooltip: tr('Настройки'),
                              onPressed: widget.settings,
                              icon: const Icon(
                                Icons.settings_outlined,
                                color: ink,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (wide && tripBar != null)
                      Row(
                        children: [
                          Expanded(child: layerTabs),
                          Expanded(child: tripBar),
                        ],
                      )
                    else ...[
                      ?tripBar,
                      layerTabs,
                    ],
                    if (s.storageWarning != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Text(tr(s.storageWarning!), style: smallText),
                      ),
                    Expanded(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (trip)
                            Offstage(
                              offstage: !showTrip,
                              child: TickerMode(
                                enabled: showTrip,
                                child: _VehicleTrip(s),
                              ),
                            ),
                          if (!showTrip)
                            _vehiclePanels(
                              context,
                              inTabs: inTabs,
                              wide: wide,
                              controls: [
                                if (offline &&
                                    s.message != null &&
                                    !s.active &&
                                    !s.finding) ...[
                                  const SizedBox(height: 8),
                                  Text(
                                    tr(s.message!),
                                    style: smallText,
                                    textAlign: TextAlign.center,
                                  ),
                                  if (s.adapterReport.isNotEmpty)
                                    Center(
                                      child: TextButton(
                                        onPressed: () =>
                                            showAdapterReport(context, s),
                                        child: Text(tr('Отчёт подключения')),
                                      ),
                                    ),
                                  const SizedBox(height: 10),
                                ],
                                if (cells) ...[
                                  GlassTabs(
                                    labels: const [
                                      'Напряжение',
                                      '± от среднего',
                                      'Разбаланс',
                                    ],
                                    weights: const [34, 37, 29],
                                    selected: cellMode.index,
                                    changed: (n) => setState(
                                      () => cellMode = _CellMode.values[n],
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  if (relative) ...[
                                    _RelativeSummary(data, selected),
                                    const SizedBox(height: 8),
                                  ],
                                  if (balance != null) ...[
                                    _BalanceSummary(balance),
                                    const SizedBox(height: 8),
                                  ],
                                ],
                              ],
                              plan: expanded && layout != null
                                  ? _PackPlan(
                                      relative: relative,
                                      balance: balance,
                                      frame: data,
                                      layout: layout,
                                      layer: layer,
                                      group: layer == VehicleLayer.cells
                                          ? selected
                                          : group,
                                      choose: _pick,
                                      close: _togglePlan,
                                    )
                                  : null,
                              showScene: !relative || layout != null || wide,
                              scene: (h) => _VehicleScene(
                                relative: relative,
                                balance: balance,
                                data: data,
                                layout: layout,
                                layer: layer,
                                group: selected,
                                height: h,
                                pulse: pulse,
                                choose: _pick,
                                expand: _togglePlan,
                              ),
                              details: [
                                if ((!expanded || wide || layout == null) &&
                                    (!relative || layout != null)) ...[
                                  if (layer == VehicleLayer.energy) ...[
                                    if (live && r != null)
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: 10,
                                        ),
                                        child: ChargeForecastCard(
                                          key: ValueKey(
                                            'vehicle-charge-${r.key}',
                                          ),
                                          run: r,
                                          reserveSpace: true,
                                          modeActive: data.charging,
                                        ),
                                      ),
                                    _energy(data),
                                    if (r != null) ...[
                                      ?electricalReadings(
                                        data.electricalValues,
                                        reserveSpace: live,
                                      ),
                                      VehicleStatistics(
                                        run: r,
                                        records: s.batteryRecords,
                                      ),
                                    ],
                                  ] else if (layout == null) ...[
                                    if (layer == VehicleLayer.temperature) ...[
                                      _thermal(null, data),
                                      const SizedBox(height: 10),
                                    ],
                                    Text(
                                      tr('Выберите схему батареи'),
                                      style: section,
                                      textAlign: TextAlign.center,
                                    ),
                                    const SizedBox(height: 10),
                                    Row(
                                      children: [
                                        for (final n in [40, 62])
                                          Expanded(
                                            child: Padding(
                                              padding: const EdgeInsets.all(4),
                                              child: OutlinedButton(
                                                onPressed: () =>
                                                    _selectLayout(r, n),
                                                child: Text(tr('$n кВт·ч')),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ] else if (cells && !relative)
                                    _cellInfo(layout, data, selected)
                                  else if (!cells)
                                    _thermal(layout, data),
                                ],
                                if (cells && cellMode != _CellMode.modules) ...[
                                  if (!relative) const SizedBox(height: 8),
                                  GroupVoltageGrid(
                                    data,
                                    selected,
                                    _pick,
                                    layout,
                                    relative: relative,
                                  ),
                                ],
                              ],
                            ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    ),
  );

  Widget _vehiclePanels(
    BuildContext context, {
    required bool inTabs,
    required bool wide,
    required List<Widget> controls,
    required Widget? plan,
    required bool showScene,
    required Widget Function(double) scene,
    required List<Widget> details,
  }) {
    final bottom = inTabs ? glassInset(context) + 18 : 24.0;
    final pageKey = ValueKey((layer, expanded));
    if (!wide) {
      return ListView(
        key: pageKey,
        controller: _sceneScroll,
        padding: EdgeInsets.fromLTRB(14, 10, 14, bottom),
        children: [
          ...controls,
          if (plan != null)
            plan
          else if (showScene) ...[
            LayoutBuilder(
              builder: (context, c) => scene(
                math
                    .min(
                      c.maxWidth * 1.23,
                      MediaQuery.sizeOf(context).height * .51,
                    )
                    .clamp(335.0, 515.0),
              ),
            ),
            const SizedBox(height: 8),
          ],
          ...details,
        ],
      );
    }

    // Keep the car stationary while scrolling the measurements or grid.
    // The full-size pack can scroll separately on a short landscape screen.
    return Row(
      key: pageKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          key: const ValueKey('vehicle-tablet-scene'),
          child: Padding(
            padding: EdgeInsets.fromLTRB(14, 8, 14, bottom),
            child: LayoutBuilder(
              builder: (context, c) {
                if (plan != null) {
                  return SingleChildScrollView(primary: false, child: plan);
                }
                final height = math.min(c.maxHeight, c.maxWidth * 1.24);
                if (height < 335) {
                  return SingleChildScrollView(
                    primary: false,
                    child: scene(335),
                  );
                }
                return Center(child: scene(height));
              },
            ),
          ),
        ),
        Expanded(
          key: const ValueKey('vehicle-tablet-readings'),
          child: ListView(
            controller: _sceneScroll,
            padding: EdgeInsets.fromLTRB(14, 8, 14, bottom),
            children: [...controls, ...details],
          ),
        ),
      ],
    );
  }

  Widget _card(List<Widget> children) => Container(
    key: ValueKey('vehicle-info-${layer.name}'),
    padding: const EdgeInsets.all(15),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(22),
      border: Border.all(color: const Color(0xffede9e4)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );

  Widget _energy(VehicleFrame f) {
    final direction = f.flow(FlowBranch.battery).ink;
    return _card([
      Row(
        children: [
          Expanded(child: _readout(f.direction, style: section, height: 28)),
          Expanded(
            child: _readout(
              _power(f.intoBattery?.abs()),
              style: section.copyWith(color: direction),
              height: 28,
              alignment: Alignment.centerRight,
            ),
          ),
        ],
      ),
      if (!f.live) ...[
        const SizedBox(height: 12),
        line,
        const SizedBox(height: 12),
        Row(
          children: [
            for (final (label, value) in [
              ('Заряд', f.soc == null ? '—' : '${_n(f.soc!)} %'),
              ('Напряжение', f.voltage == null ? '—' : '${_n(f.voltage!)} В'),
              ('Ток LBC', f.current == null ? '—' : '${_n(f.current!)} А'),
            ])
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _readout(label),
                    _readout(
                      value,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 18,
                      ),
                      height: 25,
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
      const SizedBox(height: 8),
      _readout(
        f.regenerating
            ? 'Рекуперация'
            : (f.intoBattery ?? 0) > 0 && !f.charging
            ? 'Источник притока неизвестен.'
            : f.charging
            ? 'Идёт зарядка батареи'
            : f.mode == 0
            ? 'Зарядка не идёт'
            : 'Нет данных о зарядке',
      ),
      _readout(switch (f.relayClosed) {
        true => 'Батарея подключена к внешней цепи',
        false => 'Внешняя цепь отключена',
        null => 'Состояние контакторов неизвестно',
      }),
    ]);
  }

  Widget _cellInfo(PackLayout layout, VehicleFrame f, int selected) {
    final available = f.cells.isNotEmpty;
    final mv = available ? f.cells[selected - 1] : null;
    final diff = mv == null ? null : mv - f.mean;
    final md = layout.moduleFor(selected);
    return _card([
      Row(
        children: [
          Expanded(
            child: _readout(
              '№$selected   MD${md.id}${md.deck == null ? '' : ' (${md.deck})'}',
              style: section,
              height: 28,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _readout(
              mv == null ? '—' : '${_n(mv / 1000, 3)} В',
              style: section,
              height: 28,
              alignment: Alignment.centerRight,
            ),
          ),
        ],
      ),
      const SizedBox(height: 4),
      _readout(
        diff == null
            ? f.stale
                  ? 'Нет обновления ячеек'
                  : 'Нет данных по ячейкам'
            : '${diff > 0 ? '+' : ''}${_n(diff)} мВ от среднего',
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          IconButton(
            tooltip: tr('Предыдущая группа'),
            onPressed: () => _pick(selected == 1 ? 96 : selected - 1),
            icon: const Icon(Icons.chevron_left),
          ),
          for (var g = md.start; g <= md.end; g++)
            Expanded(
              child: Semantics(
                button: true,
                selected: selected == g,
                label: tr('Группа $g'),
                child: GestureDetector(
                  onTap: () => _pick(g),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    height: 41,
                    alignment: Alignment.center,
                    margin: const EdgeInsets.symmetric(horizontal: 1),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(7),
                      border: selected == g
                          ? Border.all(color: ink, width: 1.75)
                          : null,
                      color: !available
                          ? rule.withValues(alpha: .5)
                          : f
                                .voltageColor(f.cells[g - 1])
                                .withValues(alpha: .28),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        tr('$g'),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          IconButton(
            tooltip: tr('Следующая группа'),
            onPressed: () => _pick(selected % 96 + 1),
            icon: const Icon(Icons.chevron_right),
          ),
        ],
      ),
      if (cellMode == _CellMode.modules) ...[
        const SizedBox(height: 10),
        Row(
          children: [
            for (final (name, val, color) in [
              ('Мин', f.min, _blue),
              ('Макс', f.max, _warm),
            ])
              Expanded(
                child: TextButton(
                  onPressed: !available
                      ? null
                      : () => _pick(f.cells.indexOf(val) + 1),
                  style: TextButton.styleFrom(
                    backgroundColor: color.withValues(alpha: .08),
                    foregroundColor: color,
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      tr(
                        !available
                            ? '$name   —'
                            : '$name №${f.cells.indexOf(val) + 1}  $val мВ',
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
      const SizedBox(height: 8),
      _readout(
        available ? 'Разброс ${f.max - f.min} мВ' : 'Разброс недоступен',
      ),
      _readout('Полосы внутри модуля условные.'),
    ]);
  }

  Widget _thermal(PackLayout? layout, VehicleFrame data) {
    final hasT3 = data.sensors.containsKey(3);
    final ids = TemperatureSensors.visibleIds(layout?.kwh, hasT3: hasT3);
    final values = data.sensors.values;
    final gap = values.length >= 2
        ? values.reduce(math.max) - values.reduce(math.min)
        : null;
    return _card([
      Row(
        children: [
          Expanded(child: _readout('Датчики', style: section, height: 28)),
          Expanded(
            child: _readout(
              gap == null ? 'Δ —' : 'Δ ${_n(gap, 0)} °C',
              style: section,
              height: 28,
              alignment: Alignment.centerRight,
            ),
          ),
        ],
      ),
      const SizedBox(height: 10),
      Row(
        children: [
          for (final id in ids)
            Expanded(
              child: Column(
                children: [
                  Text(tr('T$id'), style: smallText),
                  _readout(
                    data.sensors[id] == null
                        ? '—'
                        : '${_n(data.sensors[id]!, 0)} °C',
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                    ),
                    height: 26,
                  ),
                ],
              ),
            ),
        ],
      ),
      const SizedBox(height: 10),
      Container(
        height: 6,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(4),
          color: gap == null
              ? rule
              : gap == 0
              ? _green
              : null,
          gradient: gap != null && gap > 0
              ? const LinearGradient(colors: [_blue, _green, orange])
              : null,
        ),
      ),
      const SizedBox(height: 8),
      _readout(switch (layout?.kwh) {
        _ when values.isEmpty => 'Нет замеров температуры',
        null => 'Положение датчиков неизвестно.',
        40 when hasT3 => 'Положение T3 неизвестно.',
        _ when values.length == 1 => 'Доступен один датчик',
        _ => 'Цвет между датчиками расчётный.',
      }),
      if (layout?.kwh == 62) _readout('Позиции T2 и T4 ориентировочные.'),
    ]);
  }
}
