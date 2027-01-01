import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'elm327.dart';
import 'adapter_link.dart';
import 'battery_run.dart';
import 'ze1.dart';
import 'vehicle.dart';
import 'vehicle_counters.dart';
import 'temperature.dart';
import 'trip_channels.dart';
import 'electrical.dart';
import 'overview_cadence.dart';

part 'session_tools.dart';
part 'adapter_search.dart';
part 'trip_polling.dart';
part 'trend_visibility.dart';

typedef Sample = ({DateTime time, double value});

class VoltageSession {
  VoltageSession({
    required this.start,
    required this.identity,
    required this.samples,
    String? vin,
  }) : vin = VehicleId.normalize(vin);
  final String? vin;
  final DateTime start;
  final String identity;
  final List<Sample> samples;
}

// Append-only log for the adapter check. A partial trailing row after an
// interrupted write is ignored. Every session has its own file.
class LocalLog {
  LocalLog(this.directory);
  final Directory directory;
  Future<void> _tail = Future.value();

  File get _prefs => File('${directory.path}/adapter.json');
  File _file(VoltageSession record) {
    final suffix = record.vin == null ? '' : '.${record.vin}';
    return File(
      '${directory.path}/${record.start.microsecondsSinceEpoch}$suffix.jsonl',
    );
  }

  Future<void> _queue(Future<void> Function() work) {
    final current = _tail.then((_) => work());
    _tail = current.catchError((Object _) {});
    return current;
  }

  Future<void> remember(
    String host,
    int port, {
    bool auto = true,
    bool wifi = false,
    bool hideVin = false,
    IsolationSource isolationSource = IsolationSource.lbc,
    BleDevice? device,
    BleDevice? backup,
  }) => _queue(() async {
    final temp = File('${_prefs.path}.tmp');
    await temp.writeAsString(
      jsonEncode({
        'host': host,
        'port': port,
        if (!auto) 'auto': false,
        if (hideVin) 'hideVin': true,
        if (isolationSource == IsolationSource.vcm)
          'isolationSource': isolationSource.name,
        if (wifi && device == null) 'wifi': true,
        if (device != null) ...{'radioId': device.id, 'radioName': device.name},
        if (wifi && device == null && backup != null)
          'savedBle': {'id': backup.id, 'name': backup.name},
      }),
      flush: true,
    );
    await temp.rename(_prefs.path);
  });

  Future<Map<String, dynamic>> preferences() async {
    if (!await _prefs.exists()) return {};
    return jsonDecode(await _prefs.readAsString()) as Map<String, dynamic>;
  }

  File get _report => File('${directory.path}/last-adapter.txt');
  Future<void> saveReport(String text) => _queue(() async {
    final tmp = File('${_report.path}.tmp');
    await tmp.writeAsString(text, flush: true);
    await tmp.rename(_report.path);
  });
  Future<String> report() async {
    await _tail;
    if (!await _report.exists()) return '';
    return _report.readAsString();
  }

  Future<void> append(VoltageSession record, Sample sample) {
    final file = _file(record);
    final entry = jsonEncode([
      sample.time.millisecondsSinceEpoch,
      sample.value,
    ]);
    final header = record.samples.length == 1
        ? '${jsonEncode({'identity': record.identity, if (record.vin != null) 'vin': record.vin})}\n'
        : '';
    return _queue(() async {
      await file.writeAsString(
        '$header$entry\n',
        mode: FileMode.append,
        flush: true,
      );
    });
  }

  Future<void> remove(VoltageSession record) => _queue(() async {
    final file = _file(record);
    if (await file.exists()) await file.delete();
  });

  Future<List<VoltageSession>> load() async {
    final records = <VoltageSession>[];
    await for (final file in directory.list()) {
      if (file is! File || !file.path.endsWith('.jsonl')) continue;
      final stamp = int.tryParse(file.uri.pathSegments.last.split('.').first);
      if (stamp == null) continue;
      final rows = await file.readAsLines();
      if (rows.isEmpty) continue;
      final values = <Sample>[];
      String name;
      String? vin;
      try {
        final header = jsonDecode(rows.first);
        if (header is String) {
          name = header; // Before 0.7 only the adapter identity was stored.
        } else if (header case {'identity': String adapter}) {
          name = adapter;
          vin = VehicleId.normalize(header['vin']);
        } else {
          continue;
        }
        final expected = vin == null ? '$stamp.jsonl' : '$stamp.$vin.jsonl';
        if (file.uri.pathSegments.last != expected) continue;
      } on FormatException {
        continue;
      }
      for (final row in rows.skip(1)) {
        try {
          if (jsonDecode(row) case [int t, num v]) {
            if (t >= 0 && t <= 8640000000000000 && v >= 0 && v <= 30) {
              values.add((
                time: DateTime.fromMillisecondsSinceEpoch(t),
                value: v.toDouble(),
              ));
            }
          }
        } on FormatException {
          continue;
        }
      }
      if (values.isNotEmpty) {
        records.add(
          VoltageSession(
            start: DateTime.fromMicrosecondsSinceEpoch(stamp),
            identity: name,
            vin: vin,
            samples: values,
          ),
        );
      }
    }
    return records..sort((a, b) => b.start.compareTo(a.start));
  }
}

enum VehicleLayer { energy, cells, temperature }

enum LinkPhase { idle, connecting, connected, closing, failed }

class LeafSession extends ChangeNotifier {
  LeafSession({this.log, this.resolveWifi = wifiAddress});
  final events = ValueNotifier<List<DiagnosticEntry>>(const []);
  final _recent = <String, DiagnosticEntry>{};
  Timer? _eventTimer;
  _ManualRead? _manualRead;
  bool _sendingManual = false;
  bool _consoleOpen = false;
  void setUdsConsoleOpen(bool open) {
    _consoleOpen = open;
    if (!open) cancelEcuOperation();
  }

  /// Invalidate a pending scanner operation even if the ELM is still
  /// switching headers. A PDU already sent must finish at its own prompt.
  void cancelEcuOperation() {
    final pending = _manualRead;
    if (pending != null && pending.scanner) pending.cancelled = true;
  }

  bool _recovering = false;
  int _reconnectAttempts = 0;
  bool get recovering => _recovering;
  bool get tripPaused => reading?.pausedForReconnect == true;
  String? _tripAdapter;
  String _endpoint(BleDevice? via, String address, int number) =>
      via == null ? 'wifi/${address.trim()}/$number' : 'ble/${via.id}';

  // Only an explicitly active trip can be reopened. Older interrupted
  // sessions and arbitrary incomplete files never start a recording.
  Future<void> _markTrip(BatteryRun? trip) {
    _tripAdapter = trip == null ? null : _endpoint(device, host, port);
    final value = trip == null ? '' : jsonEncode([trip.key, _tripAdapter]);
    return _store(log?._writeState('active-trip.json', value));
  }

  Future<void> _restoreTrip() async {
    final marker = File('${log!.directory.path}/active-trip.json');
    if (!await marker.exists()) return;
    final text = await marker.readAsString();
    if (text.isEmpty) return;
    if (jsonDecode(text) case [String key, String endpoint]) {
      if (endpoint != _endpoint(device, host, port)) return;
      final trip = batteryRecords
          .where((r) => r.kind == RunKind.trip && !r.complete && r.key == key)
          .firstOrNull;
      if (trip == null) return;
      batteryRecords.remove(trip);
      reading = trip..pauseForReconnect(DateTime.now());
      _isolationSource = trip.isolationSource;
      _selectedVin = trip.vin;
      _tripAdapter = endpoint;
      _continuous = true;
      _recovering = autoConnect;
      cellsStale = true;
      _event('Поездка', 'Открыта незавершённая поездка');
    }
  }

  bool get canSendUds =>
      !_disposed &&
      phase == LinkPhase.connected &&
      (monitoringReady || (_consoleOpen && reading != null)) &&
      _continuous &&
      !_switching &&
      _manualRead == null &&
      _client != null &&
      !tripPaused;

  /// Use identity only. A reconnect always creates a new physical session.
  Object? get diagnosticLink =>
      !_disposed &&
          phase == LinkPhase.connected &&
          _continuous &&
          !recovering &&
          reading?.kind == RunKind.scan
      ? _client
      : null;

  bool get canDiagnose =>
      diagnosticLink != null && !_switching && _manualRead == null;

  Future<({List<int>? bytes, String status})> ecuRead(
    String tx,
    String rx,
    String hex,
  ) => _submitEcu(() => EcuCommand.read(tx, rx, hex));

  Future<({List<int>? bytes, String status})> ecuClear(String tx, String rx) =>
      _submitEcu(() => EcuCommand.clearDtc(tx, rx));

  Future<_ManualReply> _submitEcu(EcuCommand Function() create) async {
    if (!canDiagnose) return (bytes: null, status: 'Канал занят или отключён');
    final EcuCommand command;
    try {
      command = create();
    } on FormatException catch (error) {
      return (bytes: null, status: error.message);
    }
    final pending = _manualRead = _ManualRead.ecu(command);
    _publish();
    return pending.reply.future;
  }

  void clearEvents() {
    _recent.clear();
    events.value = const [];
    unawaited(_flushEvents());
  }

  Future<({List<int>? bytes, String status})> sendUds(
    UdsRequest request,
  ) async {
    if (!canSendUds) return (bytes: null, status: 'Канал занят или отключён');
    final pending = _manualRead = _ManualRead(request);
    _publish();
    return pending.reply.future;
  }

  final Future<String?> Function(String) resolveWifi;
  bool autoConnect = true;
  final vinHidden = ValueNotifier(false);

  void toggleVinPrivacy() {
    vinHidden.value = !vinHidden.value;
    _saveLink();
  }

  bool _wifiChosen = false, finding = false;
  bool _scanningBle = false;
  void _cancelSearch() {
    if (!finding) return;
    finding = false;
    if (_scanningBle) unawaited(closeRadio());
    _scanningBle = false;
  }

  // device identifies the current endpoint. The remembered BLE peripheral
  // must never change a Wi-Fi trip's marker or its reconnect destination.
  BleDevice? device, _backupBle;
  BleDevice? get savedDevice => device ?? _backupBle;
  // Only keep recent scan results in memory. An automatic search that
  // found several adapters must leave them available for manual selection.
  List<BleDevice> _nearbyAdapters = const [];
  final _scanAge = Stopwatch();
  List<BleDevice> get nearbyAdapters =>
      _scanAge.elapsed < const Duration(seconds: 30)
      ? _nearbyAdapters
      : const [];

  void _rememberNearby(List<BleDevice> devices) {
    _nearbyAdapters = List.unmodifiable(
      devices.where((d) => isObdName(d.name)),
    );
    _scanAge
      ..reset()
      ..start();
  }

  bool _visible = false, _editing = false, _checking = false;
  bool _manualPause = false;
  bool _stoppedByUser = false;
  int _revision = 0, _tries = 0;
  Timer? _watch;
  bool get wifiChosen => phase == LinkPhase.connecting && _client != null
      ? _client!.radio == null
      : _wifiChosen;
  bool get waitingForAdapter =>
      autoConnect &&
      _visible &&
      _tries > 0 &&
      !_manualPause &&
      !recovering &&
      !active &&
      !closing &&
      !finding &&
      !tripPaused;
  bool monitoringReady = false;
  bool _continuous = false, _switching = false;
  Future<void>? _pendingPoll;
  bool get canToggleTrip =>
      monitoringReady && !_switching && _continuous && _manualRead == null;
  final _tripPoll = _TripPoll();
  List<TripChannel> get tripChannels => _tripPoll.channels;
  void setTripChannels(List<TripChannel> channels) {
    final selected = {
      for (final c in channels)
        if (c.live) c.id: c,
    };
    if (selected.length > TripChannel.limit) {
      throw ArgumentError('Too many live parameters');
    }
    if (onTrip) {
      for (final c in tripChannels) {
        if (!selected.containsKey(c.id)) reading!.separateChannel(c.id);
      }
    }
    _tripPoll.channels = List.unmodifiable(selected.values);
    _tripPoll.cursor = 0;
    unawaited(
      _store(log?._writeState('trip-channels.json', jsonEncode(tripChannels))),
    );
    _publish();
  }

  bool get onTrip => reading?.kind == RunKind.trip;
  IsolationSource _isolationSource = IsolationSource.lbc;
  IsolationSource get isolationSource => _isolationSource;
  int _sourceRevision = 0;
  bool cellsStale = false;

  // Active only while the driver has the vehicle screen open. Its extra
  // reads share the same serial ELM session as the rest of the app.
  VehicleLayer? _vehicleLayer;
  int _flowIndex = 0;
  void showVehicleLayer(VehicleLayer? layer) {
    if (_vehicleLayer != layer) _flowIndex = 0;
    _vehicleLayer = layer;
  }

  // Keep the two 12 V readings together. Each pair of power signals
  // is refreshed on alternate visits to the car's energy view.
  static const _auxBattery = [
    LeafQuery.battery12Volts,
    LeafQuery.battery12Amps,
  ];

  List<LeafQuery> _nextPowerSignals() {
    const order = [
      [LeafQuery.chargeMode, LeafQuery.acPower],
      [LeafQuery.motorPower, LeafQuery.vcmVolts],
    ];
    return order[_flowIndex++ % order.length];
  }

  // This is a display preference, never a measured capacity. An
  // unidentified run must not borrow a layout from another vehicle.
  final _packLayouts = <String, int>{};
  final _anonymousLayouts = Expando<int>();

  int? manualLayoutKwh(BatteryRun run) =>
      run.vin == null ? _anonymousLayouts[run] : _packLayouts[run.vin];

  int? packLayoutKwh(BatteryRun run) =>
      manualLayoutKwh(run) ?? run.estimatedKwh;

  Future<void> setPackLayout(BatteryRun run, int? kwh) async {
    if (kwh != null && kwh != 40 && kwh != 62) {
      throw ArgumentError.value(kwh, 'kwh');
    }
    final id = run.vin;
    if (id == null) {
      _anonymousLayouts[run] = kwh;
    } else if (kwh == null) {
      _packLayouts.remove(id);
    } else {
      _packLayouts[id] = kwh;
    }
    final save = id == null
        ? null
        : log?._writeState('pack-layouts.json', jsonEncode(_packLayouts));
    _publish();
    await _store(save);
  }

  Future<void> _restorePackLayouts() async {
    _packLayouts.clear();
    try {
      final file = File('${log!.directory.path}/pack-layouts.json');
      if (!await file.exists()) return;
      final data = jsonDecode(await file.readAsString());
      if (data is! Map<String, dynamic>) throw const FormatException();
      for (final entry in data.entries) {
        final kwh = entry.value;
        if (VehicleId.normalize(entry.key) == entry.key &&
            kwh is int &&
            (kwh == 40 || kwh == 62)) {
          _packLayouts[entry.key] = kwh;
        }
      }
    } on Exception {
      storageWarning = 'Не удалось загрузить часть локальных данных.';
    }
  }

  OverviewCadence _cadence = OverviewCadence();

  void selectIsolationSource(IsolationSource source) {
    if (source == _isolationSource ||
        reading?.kind.recording == true ||
        _switching ||
        closing) {
      return;
    }
    _isolationSource = source;
    _sourceRevision++;
    final run = reading;
    if (run != null) {
      run.isolationSource = source;
      run.clearIsolation();
      run.isolationUnavailable = true;
      run.pages.remove(LeafQuery.vcmIsolation.request);
      run.pages.remove(LeafQuery.isolation.request);
    }
    _saveLink();
    _publish();
  }

  void chooseAdapter({BleDevice? via, String? address, int? number}) {
    if (active || closing || recovering || tripPaused) return;
    if (address != null && number != null) {
      host = address.trim();
      port = number;
    }
    _backupBle = address != null ? savedDevice : null;
    device = via;
    _wifiChosen = via == null && address != null;
    message = null;
    _stoppedByUser = false;
    _resetWatch();
    _saveLink();
    _publish();
  }

  void cancelFinding() {
    _watch?.cancel();
    _revision++;
    _stoppedByUser = true;
    _manualPause = true;
    message = null;
    _cancelSearch();
    _publish();
  }

  void _saveLink() => unawaited(
    _store(
      log?.remember(
        host,
        port,
        auto: autoConnect,
        wifi: _wifiChosen,
        hideVin: vinHidden.value,
        isolationSource: isolationSource,
        device: device,
        backup: _backupBle,
      ),
    ),
  );
  void enableAuto(bool value) {
    autoConnect = value;
    if (value) _stoppedByUser = false;
    if (!active && !closing) _recovering = value && tripPaused;
    _saveLink();
    _resetWatch();
    _publish();
  }

  void setVisible(bool visible) {
    if (visible == _visible) return;
    _visible = visible;
    _resetWatch();
  }

  void settingsOpen(bool open) {
    if (_disposed) return;
    _editing = open;
    // Let an active trip recover. For other sessions give manual selection
    // priority over the next scheduled attempt, without cancelling a scan.
    if ((recovering && onTrip) || active || closing || finding || _checking) {
      return;
    }
    if (open) {
      _watch?.cancel();
    } else {
      _schedule();
    }
  }

  void _resetWatch() {
    _watch?.cancel();
    _revision++;
    _cancelSearch();
    _manualPause = _stoppedByUser;
    _tries = 0;
    _schedule();
  }

  void _schedule() {
    _watch?.cancel();
    if (_disposed ||
        active ||
        closing ||
        !_visible ||
        (_editing && !(recovering && onTrip)) ||
        !autoConnect ||
        _manualPause) {
      return;
    }
    if (recovering) {
      final delay = const [1, 2, 4, 8, 15][_reconnectAttempts.clamp(0, 4)];
      _watch = Timer(Duration(seconds: delay), () => unawaited(checkLink()));
      return;
    }
    _watch = Timer(
      Duration(milliseconds: _tries == 0 ? 1800 : (_tries == 1 ? 4000 : 7500)),
      () => unawaited(checkLink()),
    );
  }

  Future<void> checkLink() async {
    // A settings/lifecycle callback cannot bypass the retry delay. The
    // explicit connect button can still trigger one immediate attempt.
    if (recovering && _watch?.isActive == true) return;
    if (_disposed ||
        !_visible ||
        !autoConnect ||
        (_editing && !(recovering && onTrip)) ||
        _checking ||
        _manualPause ||
        active ||
        closing ||
        finding) {
      return;
    }
    _checking = true;
    try {
      await _findLink(automatic: true);
    } finally {
      _checking = false;
      _schedule();
    }
  }

  Future<void> connectSaved({bool onlySelected = false}) async {
    if (_disposed || active || closing || finding) {
      return;
    }
    _stoppedByUser = false;
    _watch?.cancel();
    _manualPause = !autoConnect;
    _revision++;
    message = null;
    try {
      await _findLink(automatic: false, onlySelected: onlySelected);
    } finally {
      _schedule();
    }
  }

  final LocalLog? log;
  late final RunStore? _storeRuns = log == null
      ? null
      : RunStore(log!.directory);
  List<BatteryRun> batteryRecords = [];
  BatteryRun? reading;
  String? scanStatus;
  String _previousCheck = '';
  String _checkHeader = '';
  // Count each data page once per recording. A later 22114E or 2102
  // changes the inventory, even if it wasn't in the first poll.
  final _requestedPages = <LeafQuery>{};
  final _receivedPages = <LeafQuery>{};
  String get adapterReport {
    final client = _client;
    if (client == null) return _previousCheck;
    return [
      _checkHeader,
      ...client.diagnostics,
      ?_cadence.summary,
      ..._cadence.auxSummaries,
      if (reading != null && _requestedPages.isNotEmpty)
        'Получено групп данных ${_receivedPages.length} из ${_requestedPages.length}',
    ].join('\n');
  }

  // The live link is bound to the identity read from this connection.
  // Choosing a different vehicle in history never changes the recording.
  String? _selectedVin;
  String? get selectedVin => _selectedVin;
  String? get overviewVin => reading == null ? selectedVin : reading!.vin;
  List<String?> get vehicles => <String?>{
    if (reading != null) reading!.vin,
    for (final r in batteryRecords) r.vin,
    for (final r in records) r.vin,
  }.toList();

  void selectVehicle(String? vin) {
    if (vin == selectedVin || !vehicles.contains(vin)) return;
    _selectedVin = vin;
    _publish();
  }

  void _selectLatest() {
    final run = batteryRecords.firstOrNull;
    final voltage = records.firstOrNull;
    _selectedVin =
        voltage != null && (run == null || voltage.start.isAfter(run.start))
        ? voltage.vin
        : run?.vin;
  }

  void _ensureSelection() {
    if (!vehicles.contains(selectedVin)) {
      if (reading != null) {
        _selectedVin = reading!.vin;
      } else {
        _selectLatest();
      }
    }
  }

  Iterable<BatteryRun> get visibleRecords =>
      batteryRecords.where((item) => item.vin == selectedVin);
  List<VoltageSession> get visibleVoltage =>
      records.where((item) => item.vin == selectedVin).toList();
  List<Sample> get graphSamples {
    if (active && _current?.vin == selectedVin) return samples;
    return visibleVoltage.firstOrNull?.samples ?? const [];
  }

  List<BatteryRun> get runs => [
    if (reading != null && reading!.vin == selectedVin) reading!,
    ...visibleRecords,
  ];
  List<BatteryRun> get overviewRuns => [
    ?reading,
    ...batteryRecords.where((item) => item.vin == overviewVin),
  ];

  // Only the trends screen uses this filter. A clear must not affect
  // recording, saved trips, measurement history, or another vehicle.
  final _hiddenTrends = <String, Set<String>>{};
  Iterable<BatteryRun> _vehicleRuns(String id) sync* {
    final live = reading;
    if (live != null && live.vin == id) yield live;
    for (final item in batteryRecords) {
      if (item.vin == id && item != live) yield item;
    }
  }

  List<BatteryRun> trendRuns(String vin) {
    final id = VehicleId.normalize(vin);
    if (id == null) return const [];
    final hidden = _hiddenTrends[id];
    return [
      for (final item in _vehicleRuns(id))
        if (hidden == null || !hidden.contains(item.key)) item,
    ];
  }

  bool hasClearedTrends(String vin) {
    final id = VehicleId.normalize(vin);
    final hidden = _hiddenTrends[id];
    return id != null &&
        hidden != null &&
        _vehicleRuns(id).any((item) => hidden.contains(item.key));
  }

  Future<bool> clearTrends(String vin) => _changeTrends(vin, clear: true);
  Future<bool> restoreTrends(String vin) => _changeTrends(vin, clear: false);

  Future<bool> _changeTrends(String vin, {required bool clear}) async {
    final id = VehicleId.normalize(vin);
    if (id == null || _disposed) return false;
    // Take the snapshot at the tap, before any asynchronous storage work.
    // A subsequently added, backdated measurement must remain visible.
    final keys = <String>{
      if (clear)
        for (final item in _vehicleRuns(id)) item.key,
    };
    final store = log;
    Future<void> commit() async {
      if (setEquals(_hiddenTrends[id] ?? const <String>{}, keys)) return;
      if (store != null) await store._saveTrendKeys(id, keys);
      if (keys.isEmpty) {
        _hiddenTrends.remove(id);
      } else {
        _hiddenTrends[id] = keys;
      }
      _publish();
    }

    try {
      // Queue the decision as well as the write, so an immediate undo
      // always observes the committed result of the preceding operation.
      await (store == null ? commit() : store._queue(commit));
      return true;
    } on FileSystemException {
      storageWarning = 'Не удалось сохранить настройки динамики.';
      _publish();
      return false;
    }
  }

  Future<void> addManual(BatteryRun item) async {
    if (item.kind != RunKind.manual || !item.hasData) return;
    batteryRecords.add(item);
    batteryRecords.sort((a, b) => b.start.compareTo(a.start));
    _publish();
    await _store(_storeRuns?.save(item));
  }

  Future<void> removeRun(BatteryRun item) async {
    if (item == reading) return;
    try {
      await _storeRuns?.delete(item);
      batteryRecords.remove(item);
      _ensureSelection();
      if (!active) scanStatus = null;
    } catch (_) {
      storageWarning = 'Не удалось удалить запись.';
    }
    _publish();
  }

  String host = '192.168.0.10';
  int port = 35000;
  LinkPhase phase = LinkPhase.idle;
  String? message;
  String? storageWarning;
  String? identity;
  bool get active =>
      phase == LinkPhase.connecting || phase == LinkPhase.connected;
  bool get closing => phase == LinkPhase.closing;
  List<VoltageSession> records = [];
  List<Sample> get samples => _current?.samples ?? const [];
  VoltageSession? _current;
  ElmClient? _client;
  Timer? _timer;
  bool _disposed = false;

  Future<void> restore() async {
    if (log == null) return;
    await _loadEvents();
    try {
      batteryRecords = await _storeRuns!.load();
      _hiddenTrends.clear();
      for (final id
          in batteryRecords.map((item) => item.vin).nonNulls.toSet()) {
        try {
          final keys = await log!._loadTrendKeys(id);
          if (keys.isNotEmpty) _hiddenTrends[id] = keys;
        } on Exception {
          storageWarning = 'Не удалось загрузить настройки динамики.';
        }
      }
      records = await log!.load();
      _selectLatest();
      _previousCheck = await log!.report();
      final prefs = await log!.preferences();
      if (prefs case {'host': String h, 'port': int p}) {
        host = h;
        port = p;
        autoConnect = prefs['auto'] != false;
        vinHidden.value = prefs['hideVin'] == true;
        _wifiChosen = prefs['wifi'] == true;
        _isolationSource = prefs['isolationSource'] == IsolationSource.vcm.name
            ? IsolationSource.vcm
            : IsolationSource.lbc;
        if (prefs case {'radioId': String id, 'radioName': String name}) {
          if (id.isNotEmpty && name.isNotEmpty) {
            device = (id: id, name: name, rssi: 0);
            _wifiChosen = false;
          }
        }
        if ((_wifiChosen, prefs['savedBle']) case (
          true,
          {'id': String id, 'name': String name},
        )) {
          if (id.isNotEmpty && name.isNotEmpty) {
            _backupBle = (id: id, name: name, rssi: 0);
          }
        }
        if (prefs.keys.any(
          (k) => !const {
            'host',
            'port',
            'auto',
            'hideVin',
            'wifi',
            'isolationSource',
            'radioId',
            'radioName',
            'savedBle',
          }.contains(k),
        )) {
          await log!.remember(
            h,
            p,
            auto: autoConnect,
            wifi: _wifiChosen,
            hideVin: vinHidden.value,
            isolationSource: isolationSource,
            device: device,
            backup: _backupBle,
          );
        }
      }
      await _restorePackLayouts();
      await _restoreTrip();
      await _restoreChannels();
    } catch (_) {
      storageWarning = 'Не удалось загрузить часть локальных данных.';
    }
  }

  void _publish() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _store(Future<void>? write) async {
    try {
      await write;
    } catch (_) {
      storageWarning = 'Не удалось сохранить данные на устройстве.';
      _publish();
    }
  }

  void saveAddress(String address, int number) {
    host = address.trim();
    port = number;
    _publish();
    _saveLink();
  }

  Future<void> connect(
    String address,
    int number, {
    RunKind? mode,
    BleDevice? via,
    bool automatic = false,
    bool continuous = false,
    String? source,
  }) => _connect(
    address,
    number,
    mode: mode,
    via: via,
    automatic: automatic,
    continuous: continuous,
    source: source,
    selecting: false,
  );

  Future<void> _connect(
    String address,
    int number, {
    required RunKind? mode,
    required BleDevice? via,
    required bool automatic,
    required bool continuous,
    required String? source,
    required bool selecting,
  }) async {
    if (mode == RunKind.manual) return;
    if (active || closing || _disposed) return;
    if (tripPaused &&
        (!continuous ||
            mode == null ||
            _endpoint(via, address, number) != _tripAdapter)) {
      message = 'Для продолжения нужен тот же адаптер.';
      _event('Поездка', message!, error: true);
      _publish();
      return;
    }
    _stoppedByUser = false;
    _continuous = continuous;
    monitoringReady = false;
    _switching = false;
    if (!automatic && !selecting) {
      _cancelSearch();
      _manualPause = true;
      _revision++;
      _tries = 3;
      _watch?.cancel();
    }
    identity = null;
    scanStatus = null;
    _current = null;
    cellsStale = tripPaused;
    _cadence = OverviewCadence();
    message = null;
    phase = LinkPhase.connecting;
    _recent.clear();
    final link = via == null ? 'Wi-Fi' : 'BLE';
    _event(link, 'Подключение');
    late final ElmClient client;
    client = ElmClient(
      host: address.trim(),
      port: number,
      pacedBle: via != null && needsBlePacing(via.name),
      sourceAddress: source,
      openTimeout: selecting ? const Duration(seconds: 3) : null,
      radio: via == null
          ? null
          : BlePort(
              via.id,
              connectTimeout: selecting && via.id == savedDevice?.id
                  ? const Duration(seconds: 6)
                  : null,
              onIssue: (message) {
                if (_client == client) _event('BLE', message, error: true);
              },
            ),
      onEvent: (key, status, failed) {
        if (_client == client) _elmEvent(key, status, failed);
      },
    );
    _checkHeader =
        'LeafLink 0.8.23\nELM327 ${via == null ? "Wi-Fi" : "BLE"}${automatic ? " (авто)" : ""}\n${DateTime.now().toIso8601String().split(".").first.replaceFirst("T", " ")}';
    _client = client;
    if (via == null && !automatic && !selecting) {
      _backupBle = savedDevice;
      device = null;
      saveAddress(address, number);
    } else {
      _publish();
    }
    // A failed probe owns no trip or monitoring stream. Close it before
    // trying the alternate transport without starting a second retry timer.
    Future<void> reject(String reason, {bool retry = true}) async {
      if (!selecting) {
        await stop(error: reason, retryLink: retry);
        return;
      }
      _event(link, reason, error: true);
      _previousCheck = '$adapterReport\n$reason';
      _client = null;
      identity = null;
      phase = LinkPhase.failed;
      message = reason;
      await client.disconnect();
    }

    try {
      final report = await client.connect();
      if (_client != client) return;
      identity = report.identity;
      if (client.pacedBle) {
        _event('ELM327', 'Режим OBDII, интервал ISO-TP 50 мс');
      }
      // The voltage-only adapter check never sends CAN requests.
      String? vin;
      if (mode != null && !client.leafBlocked) {
        final bytes = await client.readLeaf(
          LeafQuery.vin,
          retry: tripPaused || client.pacedBle,
        );
        if (_client != client) return;
        vin = bytes == null ? null : VehicleId.decode(bytes);
        _selectedVin = vin;
      }
      if (mode != null && client.leafBlocked) {
        await reject('Нет доступа к CAN. См. отчёт подключения.');
        return;
      }
      if (!client.leafBlocked) {
        _backupBle = via == null ? savedDevice : null;
        _wifiChosen = via == null;
        device = via;
        _saveLink();
      }
      _tries = 0;
      final previous = tripPaused ? reading : null;
      BatteryRun? continued;
      if (previous != null) {
        if (previous.vin != null && vin == null) {
          _selectedVin = previous.vin;
          await stop(error: 'Нет ответа с VIN. Поездка на паузе.');
          return;
        }
        if (previous.vin != vin) {
          previous.finish(byUser: true, at: DateTime.now());
          if (previous.hasRecord) {
            batteryRecords.insert(0, previous);
            unawaited(_store(_storeRuns?.save(previous)));
          }
          unawaited(_markTrip(null));
          _event(
            'Поездка',
            'Другой автомобиль. Предыдущая поездка сохранена.',
            error: true,
          );
          message = 'Другой автомобиль. Поездка сохранена.';
        } else {
          continued = previous..resumeAfterReconnect(DateTime.now());
          _event(
            'Поездка',
            vin == null
                ? 'Продолжение на том же адаптере без VIN'
                : 'VIN совпал. Запись продолжена',
          );
        }
      }
      _event(link, recovering ? 'Связь восстановлена' : 'Адаптер подключён');
      _recovering = false;
      phase = LinkPhase.connected;
      if (mode == null) {
        _accept(client, report.voltage);
      } else {
        final run =
            continued ??
            BatteryRun(
              kind: mode,
              start: DateTime.now(),
              vin: vin,
              isolationSource: isolationSource,
            );
        reading = run;
        if (run.kind == RunKind.trip && continued == null) {
          unawaited(_markTrip(run));
        }
        if (report.voltage != null) _voltage(report.voltage!);
        _pendingPoll = _poll(
          client,
          run,
          0,
          0,
          canUnavailable:
              continuous && run.kind == RunKind.scan && client.canError,
        );
      }
    } on ElmException catch (error) {
      if (_client == client) {
        final msg =
            via != null &&
                error.code == ElmError.timedOut &&
                client.diagnostics.lastOrNull?.startsWith('BLE\t') == true
            ? 'Время подключения BLE истекло.'
            : _explain(error.code);
        await reject(
          msg,
          retry: !const {
            ElmError.unrecognizedAdapter,
            ElmError.bleUnsupported,
            ElmError.bleDenied,
            ElmError.invalidEndpoint,
            ElmError.localNetworkDenied,
          }.contains(error.code),
        );
      }
    }
  }

  void _accept(ElmClient client, double? value) {
    if (value == null) {
      unawaited(
        stop(error: 'Адаптер ответил, но измерение напряжения недоступно.'),
      );
      return;
    }
    _voltage(value);
    _timer = Timer(const Duration(seconds: 2), () async {
      try {
        final next = await client.readVoltage();
        if (_client == client) _accept(client, next);
      } on ElmException catch (error) {
        if (_client == client) await stop(error: _explain(error.code));
      }
    });
    _publish();
  }

  void _voltage(double value) {
    final sample = (time: DateTime.now(), value: value);
    final current = _current ??= VoltageSession(
      start: sample.time,
      identity: identity!,
      vin: reading?.vin,
      samples: [],
    );
    current.samples.add(sample);
    unawaited(_store(log?.append(current, sample)));
  }

  // The trip and the monitor use one serial link. Drain a pending response
  // before changing records so the new trip never inherits a late sample.
  Future<void> toggleTrip() async {
    if (tripPaused) {
      await stop();
      return;
    }
    final client = _client;
    final old = reading;
    if (!canToggleTrip || client == null || old == null) return;
    _switching = true;
    _timer?.cancel();
    _publish();
    await _pendingPoll;
    if (_disposed || _client != client || reading != old) return;
    final now = DateTime.now();
    old.finish(byUser: true, at: now);
    Future<void>? committed;
    if (old.hasRecord) {
      batteryRecords.insert(0, old);
      committed = _store(_storeRuns?.save(old));
    }
    final run = BatteryRun(
      kind: onTrip ? RunKind.scan : RunKind.trip,
      vin: old.vin,
      relaySessionsAtStart: onTrip ? null : old.relaySessions,
      tripLayoutKwh: onTrip ? null : old.estimatedKwh,
      isolationSource: isolationSource,
      start: now,
    );
    reading = run;
    final marker = _markTrip(run.kind == RunKind.trip ? run : null);
    _event(
      'Поездка',
      run.kind == RunKind.trip ? 'Начата запись' : 'Поездка сохранена',
    );
    cellsStale = false;
    _cadence = OverviewCadence();
    _switching = false;
    monitoringReady = false;
    _pendingPoll = _poll(client, run, 0, 0);
    // Keep polling while the previous file finishes its atomic save. The
    // trip detail / share screen only opens after both writes settle.
    await committed;
    await marker;
  }

  // A positive current can be regeneration. It only requests confirmation
  // from the VCM, never classifies the connection as a charger.
  bool _checkChargeMode(Map<String, num>? frame, {bool trip = false}) =>
      _continuous &&
      (trip || _vehicleLayer == null) &&
      frame?['soc'] != null &&
      (frame?['amps'] ?? 0) > 0;

  static void _clearChargeMode(BatteryRun run) {
    run.chargingSince = null;
    run.values.remove('chargeMode');
    run.receivedAt.remove('chargeMode');
    run.pages.remove(LeafQuery.chargeMode.request);
  }

  // The iterator resumes only after 2101 has been processed. Both pages
  // read the same LBC word, so a complete 2101 needs no second request.
  Iterable<LeafQuery> _firstRead(BatteryRun run) sync* {
    // Older trips do not carry the count from the initial scan. Request
    // it once on reconnect, never in the fast measurement loop.
    final missingCount =
        _continuous && run.hasRecord && run.relaySessions == null;
    if (_continuous) yield LeafQuery.contactors;
    yield LeafQuery.pack;
    if (run.kind == RunKind.trip) yield LeafQuery.cells;
    if (run.kind == RunKind.scan &&
        run.isolationSource == IsolationSource.lbc &&
        run.pages[LeafQuery.pack.request]?.length != 2 * Ze1.packLength) {
      yield LeafQuery.isolation;
    }
    yield LeafQuery.temperatures;
    if (run.kind == RunKind.trip) {
      if (missingCount) yield LeafQuery.totals;
      yield LeafQuery.odometer;
      if (_continuous) yield _tripPoll.speed;
      if (_checkChargeMode(run.values, trip: true)) yield LeafQuery.chargeMode;
      yield* LeafQuery.electrical;
      return;
    }
    yield LeafQuery.health;
    if (_continuous && run.kind == RunKind.scan && run.estimatedKwh == 62) {
      yield LeafQuery.energy;
    }
    yield LeafQuery.usage;
    if (run.kind == RunKind.scan) yield LeafQuery.commissioning;
    yield LeafQuery.counter;
    if (run.kind == RunKind.scan) {
      yield LeafQuery.decreases;
      yield LeafQuery.totals;
      yield LeafQuery.milestones;
    }
    final liveScan = _continuous && run.kind == RunKind.scan;
    if (!liveScan) yield LeafQuery.cells;
    yield LeafQuery.odometer;
    yield LeafQuery.ac;
    yield LeafQuery.dc;
    if (run.isolationSource == IsolationSource.vcm) {
      yield LeafQuery.vcmIsolation;
    }
    yield* LeafQuery.electrical;
    if (liveScan && _checkChargeMode(run.values)) yield LeafQuery.chargeMode;
    // Finish the initial inventory on the LBC so the first two consecutive
    // cell reads aren't separated by the slow archive or route setup.
    if (liveScan) yield LeafQuery.cells;
  }

  Future<bool> _serviceQueuedRead(ElmClient client) async {
    if (_manualRead?.scanner == true && !await _serviceScanner(client)) {
      return false;
    }
    if (_manualRead != null && !_switching) {
      await _serviceManual(client);
      if (_client != client) return false;
      if (client.leafBlocked) {
        await stop(error: 'Не удалось настроить ELM327.');
        return false;
      }
    }
    return _client == client;
  }

  // CAN ERROR followed by the ELM prompt is a live adapter with no working
  // bus. Probe just the VIN until the adapter can transmit again.
  void _waitForCan(ElmClient client, BatteryRun run) {
    const status = 'Нет связи по CAN';
    if (scanStatus != status) {
      scanStatus = status;
      _event('UDS', 'Адаптер подключён. $status', error: true);
      unawaited(_store(log?.saveReport(adapterReport)));
    }
    _publish();
    if (_client != client || reading != run) return;
    _timer = Timer(const Duration(seconds: 2), () {
      _pendingPoll = _probeCan(client, run);
    });
  }

  Future<void> _probeCan(ElmClient client, BatteryRun run) async {
    if (_client != client || reading != run) return;
    try {
      if (_manualRead != null && !await _serviceQueuedRead(client)) return;
      final bytes = await client.readLeaf(
        LeafQuery.vin,
        retry: client.pacedBle,
      );
      if (_client != client || reading != run) return;
      if (client.leafBlocked) {
        await stop(error: 'Нет доступа к CAN. См. отчёт подключения.');
        return;
      }
      if (client.canError) {
        _waitForCan(client, run);
        return;
      }
      final vin = bytes == null ? null : VehicleId.decode(bytes);
      // The initial ATRV sample predates identification. Keep it under its
      // original key, never relabel it as belonging to the recovered VIN.
      final voltage = _current;
      if (voltage != null && voltage.vin != vin) {
        records.insert(0, voltage);
        _current = null;
      }
      final fresh = BatteryRun(
        kind: RunKind.scan,
        start: DateTime.now(),
        vin: vin,
        isolationSource: isolationSource,
      );
      reading = fresh;
      _selectedVin ??= vin;
      _cadence = OverviewCadence();
      await _poll(client, fresh, 0, 0);
    } on ElmException catch (error) {
      if (_client == client) await stop(error: _explain(error.code));
    }
  }

  // Serial requests are essential on an ELM. Schedule each poll only after
  // the previous reply, including the last frame of long LBC pages.
  Future<void> _poll(
    ElmClient client,
    BatteryRun run,
    int tick,
    int misses, {
    bool canUnavailable = false,
  }) async {
    if (client != _client) return;
    final elapsed = Stopwatch()..start();
    if (tick == 0) {
      _requestedPages.clear();
      _receivedPages.clear();
    }
    final trip = run.kind == RunKind.trip;
    if (trip && tick == 0) _tripPoll.reset();
    final selected = tripChannels;
    final served = <(String, String)>{};
    final overview = run.kind == RunKind.scan;
    final streaming = tick > 0 && overview;
    final fast =
        misses < 2 &&
        ((streaming && _cadence.fast) || (trip && _continuous && tick > 0));
    final source = run.isolationSource;
    final vcm = source == IsolationSource.vcm;
    final revision = _sourceRevision;
    final freshElectrical = <String, num>{};
    Map<String, num>? pack;
    DateTime? packAt;
    var damaged = false;
    bool electricalStarted = false;
    int? relay;
    Duration? relayAt;
    final checkRelay = _continuous && _cadence.checkRelay(tick);
    Iterable<LeafQuery> refresh() sync* {
      if (overview) {
        final energy = _vehicleLayer == VehicleLayer.energy;
        yield LeafQuery.cells;
        yield LeafQuery.temperatures;
        // On slower links sample the cells between LBC pages too,
        // keeping the relay and pack close to the isolation read.
        if (energy &&
            !client.pacedBle &&
            !damaged &&
            _cadence.refreshAfterTemperature) {
          yield LeafQuery.cells;
        }
        if (checkRelay) yield LeafQuery.contactors;
        yield LeafQuery.pack;
        final secondary = _cadence.deferAuxiliary(damaged)
            ? const <LeafQuery>[]
            : energy
            ? _nextPowerSignals()
            : _cadence.electrical(
                vcm: vcm,
                tick: tick,
                checkCharge: _checkChargeMode(pack),
              );
        // A paced 96-cell reply alone takes ~1.55 s. Do not schedule
        // duplicate cell reads at the expense of current and temperature.
        if (!client.pacedBle &&
            !damaged &&
            (vcm || secondary.isNotEmpty) &&
            _cadence.refreshBeforeSwitch) {
          yield LeafQuery.cells;
        }
        if (vcm) {
          yield LeafQuery.vcmIsolation;
          // With a slow bridge, even one extra DID after 124F would
          // push the cell interval past a second. Reset the frame before
          // returning for that other measurement.
          if (!energy &&
              !client.pacedBle &&
              !damaged &&
              secondary.isNotEmpty &&
              _cadence.refreshBeforeSwitch) {
            yield LeafQuery.cells;
          }
        }
        yield* secondary;
        if (energy && secondary.isNotEmpty) {
          // A single burst of five VCM requests delays the next full
          // 2102. Split the burst only when the link actually needs it.
          if (!client.pacedBle && !damaged && _cadence.refreshBeforeSwitch) {
            yield LeafQuery.cells;
            // Keep the live relay indicator fresh without moving the
            // relay observation already paired with this isolation reading.
            if (relay != null && !damaged) yield LeafQuery.contactors;
          }
          if (!_cadence.deferAuxiliary(damaged)) yield* _auxBattery;
        }
        return;
      }
      if (checkRelay) yield LeafQuery.contactors;
      yield LeafQuery.pack;
      final speedDue = trip && _continuous && _tripPoll.speedDue(tick);
      // The inline isolation read just selected VCM. Take speed before
      // returning to the LBC for cells, saving two route changes. Keep
      // the cell/load pairing ahead of optional 12 V measurements.
      final reuseVcm = speedDue && vcm && _vehicleLayer == null && pack != null;
      if (reuseVcm) yield _tripPoll.speed;
      // Capture the complete pack throughout the trip, including when
      // another tab is open. Give the load stream priority between frames.
      if (trip && (tick.isEven || _vehicleLayer == VehicleLayer.cells)) {
        yield LeafQuery.cells;
      }
      if (_vehicleLayer == VehicleLayer.temperature ||
          tick % (trip ? 6 : 4) == 0) {
        yield LeafQuery.temperatures;
      }
      if (speedDue && !reuseVcm) {
        yield _tripPoll.speed;
      }
      if (trip) {
        final power = _vehicleLayer == VehicleLayer.energy && tick % 15 != 0
            ? _nextPowerSignals()
            : const <LeafQuery>[];
        if (!power.contains(LeafQuery.chargeMode) &&
            _checkChargeMode(pack, trip: true) &&
            _tripPoll.chargeModeDue) {
          yield LeafQuery.chargeMode;
        }
        yield* power;
        if (power.isNotEmpty) {
          yield* _auxBattery;
        } else if (_continuous &&
            _vehicleLayer == null &&
            !client.pacedBle &&
            speedDue &&
            tick.isOdd &&
            tick % 15 != 0) {
          // The trip panel has an electrical section too. Use the existing
          // speed visit on intervening ticks without adding a route switch.
          for (final q in _auxBattery) {
            if (run.pages.containsKey(q.request) || tick % 10 == 1) yield q;
          }
        }
      }
      if (tick % 15 == 0 && trip) yield LeafQuery.odometer;
      if (tick % (trip ? 15 : 4) == 0) {
        for (final q in LeafQuery.electrical) {
          if (tick % (trip ? 120 : 40) == 0 ||
              run.pages.containsKey(q.request)) {
            yield q;
          }
        }
      }
    }

    final batch = tick == 0 ? _firstRead(run) : refresh();
    void savePage(LeafQuery q, List<int> bytes) {
      _receivedPages.add(q);
      final hex = bytes
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join()
          .toUpperCase();
      if (tick == 0 &&
          run.kind.recording &&
          (q == LeafQuery.pack ||
              q == LeafQuery.temperatures ||
              q == LeafQuery.odometer ||
              q == LeafQuery.vcmIsolation)) {
        run.pages.putIfAbsent('start_${q.request}', () => hex);
      }
      run.pages[q.request] = hex;
    }

    var awaitingPack = false, awaitingMode = false, announced = false;
    try {
      for (final query in batch) {
        if (client != _client) return;
        if (_switching && tick != 0) return;
        if (_manualRead?.scanner == true && !await _serviceScanner(client)) {
          return;
        }
        if (query == LeafQuery.vcmIsolation && revision != _sourceRevision) {
          continue;
        }
        if (tick == 0 && (!trip || !announced)) {
          announced = true;
          scanStatus = 'Чтение данных';
          _publish();
        }
        // Read counters once before the first full pack snapshot. Keep the
        // steering selector's 2102 separate from the identical LBC request.
        if (tick == 0 &&
            overview &&
            _continuous &&
            query == LeafQuery.cells &&
            run.hasRecord &&
            !client.leafBlocked) {
          await readVehicleCounters(
            client,
            run,
            () =>
                _client == client &&
                reading == run &&
                !_switching &&
                _manualRead == null &&
                !client.leafBlocked,
          );
          if (client != _client || reading != run) return;
          if (client.leafBlocked) {
            await stop(error: 'Не удалось настроить ELM327.');
            return;
          }
        }
        awaitingPack = query == LeafQuery.pack;
        awaitingMode = query == LeafQuery.chargeMode;
        final electrical =
            LeafQuery.electrical.contains(query) ||
            query == LeafQuery.chargeMode;
        _requestedPages.add(query);
        final bytes = await client.readLeaf(
          query,
          retry:
              !electrical &&
              query != LeafQuery.contactors &&
              query != LeafQuery.energy &&
              query != LeafQuery.commissioning &&
              query != LeafQuery.vcmIsolation &&
              tick == 0 &&
              overview,
          fast:
              fast ||
              (overview &&
                  _continuous &&
                  query == LeafQuery.cells &&
                  _cadence.fast),
        );
        if (client != _client) return;
        if (client.leafBlocked) {
          if (awaitingMode) _clearChargeMode(run);
          if (awaitingPack) _missingPack(run, DateTime.now());
          await stop(error: 'Нет доступа к CAN. См. отчёт подключения.');
          return;
        }
        // Stand by only if VIN, contactors and pack all failed at startup.
        // Trips and established streams keep their original identity.
        canUnavailable = canUnavailable && client.canError;
        if (canUnavailable && query == LeafQuery.pack && !run.hasRecord) {
          _waitForCan(client, run);
          return;
        }
        final receivedAt = DateTime.now();
        final data = bytes == null ? <String, num>{} : Ze1.decode(query, bytes);
        if (trip &&
            (query == LeafQuery.speed || query == LeafQuery.preciseSpeed)) {
          _tripPoll.speedResult(run, tick, data.containsKey('speed'));
          run.pages.remove(query.request);
        }
        if (trip && selected.isNotEmpty && identical(selected, tripChannels)) {
          served.add((query.tx, query.request));
          _tripPoll.record(run, query.tx, query.request, receivedAt, bytes);
        }
        List<int>? inlineVcm;
        DateTime? inlineVcmAt;
        if (bytes != null && data.isEmpty) {
          _elmEvent(
            '${query.tx}→${query.rx} ${query.request} (данные)',
            'Нет допустимых значений в ответе',
            true,
          );
        }
        final measuring =
            query == LeafQuery.vcmIsolation || query == LeafQuery.isolation;
        if (measuring && revision != _sourceRevision) continue;

        if (query == LeafQuery.pack) {
          if (run.isolationSource == IsolationSource.vcm ||
              revision != _sourceRevision) {
            data.remove('isolation');
            data.remove('resistance');
          } else {
            run.clearIsolation();
            run.isolationUnavailable = bytes == null;
          }
          if (vcm && trip && data.isNotEmpty) {
            // A trip has one source throughout. Pair the VCM reading with
            // this pack's power only, once, without re-integrating energy.
            _requestedPages.add(LeafQuery.vcmIsolation);
            final response = await client.readLeaf(
              LeafQuery.vcmIsolation,
              fast: fast,
            );
            if (client != _client) return;
            if (client.leafBlocked) {
              _missingPack(run, receivedAt);
              await stop(error: 'Нет доступа к CAN. См. отчёт подключения.');
              return;
            }
            run.clearIsolation();
            run.isolationUnavailable = response == null;
            if (selected.isNotEmpty) {
              inlineVcm = response;
              inlineVcmAt = DateTime.now();
            }
            if (response != null) {
              savePage(LeafQuery.vcmIsolation, response);
              data.addAll(Ze1.decode(LeafQuery.vcmIsolation, response));
            } else {
              run.pages.remove(LeafQuery.vcmIsolation.request);
            }
          } else if (trip && vcm) {
            run.clearIsolation();
            run.isolationUnavailable = true;
          }
        }
        awaitingPack = false;
        awaitingMode = false;
        if (measuring) {
          run.clearIsolation();
          run.isolationUnavailable = bytes == null;
          if (bytes == null) run.pages.remove(query.request);
        }
        if (query == LeafQuery.contactors) {
          _cadence.relayReply(tick, received: bytes != null);
          relayAt = elapsed.elapsed;
          relay = data['relayState']?.toInt();
          run.values.remove('relayState');
          run.receivedAt.remove('relayState');
          run.pages.remove(query.request);
        }
        if (data.containsKey('resistance') &&
            relay != null &&
            relayAt != null &&
            elapsed.elapsed - relayAt <= const Duration(milliseconds: 1500)) {
          data['contactors'] = relay;
        }
        if (query == LeafQuery.cells) {
          // A frame containing only 95 valid groups must never be merged
          // into the 96th value from the previous refresh.
          cellsStale = !data.containsKey('delta');
          if (cellsStale) {
            if (trip) run.tripCells.gap();
            damaged = true;
            _publish();
            continue;
          }
          _cadence.cellsReceived();
        }
        if (query == LeafQuery.temperatures) {
          run.values.removeWhere((k, _) => Temperature.keys.contains(k));
          run.pages.remove(query.request);
        }
        if (electrical) {
          if (data.isNotEmpty && tick > 0) _cadence.electricalReceived(query);
          electricalStarted = true;
          // Only expire PIDs that were actually attempted in this cycle.
          final keys = switch (query) {
            LeafQuery.battery12Volts => ['battery12Volts'],
            LeafQuery.battery12Amps => ['battery12Amps'],
            LeafQuery.vcmVolts => ['vcmVolts'],
            LeafQuery.acPower => ['acWatts', 'acAmpsEstimate'],
            LeafQuery.motorPower => ['motorWatts', 'inverterAmpsEstimate'],
            _ => const <String>[],
          };
          for (final key in keys) {
            run.values.remove(key);
          }
          if (query == LeafQuery.chargeMode) {
            _cadence.chargeModeAttempt(tick);
            if (trip) _tripPoll.modeAt = receivedAt;
            // BatteryRun.add compares a valid reply to its previous mode
            // and timestamp before updating the averaging interval.
            if (data['chargeMode'] == null) _clearChargeMode(run);
          }
          run.pages.remove(query.request);
          freshElectrical.addAll(data);
        }
        if (bytes != null &&
            (query != LeafQuery.chargeMode || data.containsKey('chargeMode'))) {
          savePage(query, bytes);
        }
        if (data.isNotEmpty) {
          final load = trip && query == LeafQuery.cells
              ? run.loadTrace.points.lastOrNull
              : null;
          run.add(
            receivedAt,
            data,
            packSample: query == LeafQuery.pack,
            cellLoad: load?.time == packAt ? load : null,
          );
          // A short trip batch already publishes at completion. Preserve
          // the immediate cell update on launch and on slower links.
          if (trip &&
              query == LeafQuery.cells &&
              (tick == 0 ||
                  _vehicleLayer == VehicleLayer.cells ||
                  elapsed.elapsed >= OverviewCadence.target)) {
            _publish();
          }
        }
        if (inlineVcmAt != null && identical(selected, tripChannels)) {
          const q = LeafQuery.vcmIsolation;
          served.add((q.tx, q.request));
          _tripPoll.record(run, q.tx, q.request, inlineVcmAt, inlineVcm);
        }
        if (query == LeafQuery.pack) {
          pack = data;
          packAt = receivedAt;
          if (trip && !_checkChargeMode(data, trip: true)) {
            _tripPoll.modeAt = null;
          }
          if (streaming && _vehicleLayer == null && !_checkChargeMode(data)) {
            // Require a new confirmation after a gap or change of direction.
            _cadence.resetChargeMode();
            _clearChargeMode(run);
          }
          if ((data['amps'] ?? 0) >= 0) {
            run.values.remove('inverterAmpsEstimate');
          }
          if (!data.containsKey('volts') || !data.containsKey('amps')) {
            run.values.remove('volts');
            run.values.remove('amps');
            run.values.remove('inverterAmpsEstimate');
            run.gap(missingPackAt: data.isEmpty ? receivedAt : null);
            damaged = true;
            misses++;
          } else {
            if (misses > 0) _event('UDS', '2101   Данные снова поступают');
            misses = 0;
            _reconnectAttempts = 0;
          }
        }
        if (streaming && (!electrical || query == LeafQuery.chargeMode)) {
          _publish();
        }
        if (streaming &&
            tick % 6 == 0 &&
            query == LeafQuery.pack &&
            !_cadence.deferAuxiliary(damaged)) {
          // Read the adapter supply while still on the LBC. The cadence
          // can account for this delay before the next controller switch.
          final voltage = await client.readVoltage();
          if (client != _client) return;
          if (voltage != null) _voltage(voltage);
        }
      }
      if (trip &&
          _continuous &&
          !_switching &&
          _manualRead == null &&
          selected.isNotEmpty &&
          identical(selected, tripChannels)) {
        final source = _tripPoll.next(served);
        if (source != null) {
          bool active() =>
              _client == client &&
              reading == run &&
              !_switching &&
              identical(selected, tripChannels);
          final extra = await client.readTripChannel(
            EcuCommand.read(source.tx, source.rx, source.command),
            stillActive: active,
            reuseTripTiming: fast && _tripPoll.canReuseTiming(source),
          );
          if (client != _client) return;
          if (client.leafBlocked) {
            await stop(error: 'Не удалось настроить ELM327.');
            return;
          }
          if (active()) {
            if (extra.bytes == null) _tripPoll.slowDown(source);
            _tripPoll.record(
              run,
              source.tx,
              source.command,
              DateTime.now(),
              extra.bytes,
            );
          }
        }
      }
      if (electricalStarted) {
        final recent =
            packAt != null &&
            DateTime.now().difference(packAt) <= const Duration(seconds: 5);
        final estimates = Electrical.calculate({
          if (recent) ...?pack,
          ...freshElectrical,
        });
        run.values.addAll(estimates);
        for (final key in estimates.keys) {
          final source = key == 'acAmpsEstimate' ? 'acWatts' : 'motorWatts';
          if (run.receivedAt[source] case final at?) run.receivedAt[key] = at;
        }
      }
      if (tick == 0 && run.kind == RunKind.scan) {
        final n = run.pages.length;
        if (!_continuous) {
          scanStatus = null;
          await stop(error: n == 0 ? 'Нет данных от автомобиля.' : null);
          return;
        }
        unawaited(_store(log?.saveReport(adapterReport)));
      }
      // NO DATA, a negative response and a truncated ISO-TP reply all
      // end at a valid ELM prompt. Never discard an established stream.
      if (misses >= 3 &&
          overview &&
          !_consoleOpen &&
          _manualRead == null &&
          !_receivedPages.contains(LeafQuery.pack) &&
          !_receivedPages.contains(LeafQuery.cells) &&
          !_receivedPages.contains(LeafQuery.temperatures)) {
        await stop(error: 'Нет данных LBC. Проверяем подключение.');
        return;
      }
      if (_manualRead != null && !await _serviceQueuedRead(client)) return;
      if (!overview && tick % (trip ? 15 : 6) == 0 && tick != 0) {
        final voltage = await client.readVoltage();
        if (client != _client) return;
        if (voltage != null) _voltage(voltage);
      }
      if (tick % (trip ? 4 : 8) == 0 && run.hasRecord) {
        unawaited(_store(_storeRuns?.save(run)));
        if (streaming) {
          unawaited(_store(log?.saveReport(adapterReport)));
        }
      }
      monitoringReady =
          !overview ||
          misses == 0 ||
          _receivedPages.contains(LeafQuery.pack) ||
          _receivedPages.contains(LeafQuery.cells);
      scanStatus = misses > 0 ? 'Нет свежих данных' : null;
      _publish();
      if (_client == client && !_switching) {
        if (streaming) {
          _cadence.finish(
            elapsed.elapsed,
            damaged: damaged,
            electrical: electricalStarted,
          );
        }
        final period = misses >= 3
            ? const Duration(milliseconds: 1500)
            : overview
            ? OverviewCadence.target
            : Duration(milliseconds: trip ? 450 : 1500);
        _timer = Timer(
          OverviewCadence.pause(
            tick == 0 && !overview ? Duration.zero : elapsed.elapsed,
            period,
          ),
          () {
            _pendingPoll = _poll(client, run, tick + 1, misses);
          },
        );
      }
    } on ElmException catch (error) {
      if (_client != client) return;
      if (awaitingPack) _missingPack(run, DateTime.now());
      if (awaitingMode) _clearChargeMode(run);
      if (vcm && revision == _sourceRevision) {
        run.clearIsolation();
        run.isolationUnavailable = true;
      }
      await stop(error: _explain(error.code));
    }
  }

  static void _missingPack(BatteryRun run, DateTime time) {
    run.clearIsolation();
    run.isolationUnavailable = true;
    run.gap(missingPackAt: time);
  }

  /// Disconnecting from the gear is independent of ending a recording.
  Future<void> disconnectAdapter() {
    if (waitingForAdapter || (finding && !recovering && !tripPaused)) {
      cancelFinding();
      return Future.value();
    }
    return onTrip ? _stop(pauseTrip: true) : stop();
  }

  Future<void> stop({
    String? error,
    bool byUser = true,
    bool retryLink = true,
  }) => _stop(error: error, byUser: byUser, retryLink: retryLink);

  Future<void> _stop({
    String? error,
    bool byUser = true,
    bool retryLink = true,
    bool pauseTrip = false,
  }) async {
    if (!byUser && _stoppedByUser && tripPaused && !active) return;
    if (closing || (!active && !recovering && !tripPaused)) return;
    final manual = byUser && error == null;
    final preserveTrip = onTrip && (!manual || pauseTrip) && _continuous;
    final retry =
        !manual &&
        _continuous &&
        retryLink &&
        (error != null || preserveTrip) &&
        autoConnect;
    _watch?.cancel();
    _revision++;
    _cancelSearch();
    if (manual) _stoppedByUser = true;
    _manualPause = manual || (error != null && !retry);
    _recovering =
        retry || (preserveTrip && !manual && autoConnect && retryLink);
    if (!recovering) _reconnectAttempts = 0;
    _endManual(error ?? 'Чтение отменено');
    final ready = monitoringReady;
    _switching = false;
    monitoringReady = false;
    _tries = 3;
    _timer?.cancel();
    final previous = _client;
    if (error != null) {
      _event('Связь', error, error: true);
    } else {
      _event('Связь', manual ? 'Отключено вручную' : 'Приложение в фоне');
    }
    _previousCheck = [
      adapterReport,
      if (error != null)
        error
      else if (!byUser)
        'Опрос прерван'
      else
        'Опрос завершён',
    ].join('\n');
    _client = null;
    phase = LinkPhase.closing;
    final run = reading;
    if (preserveTrip) {
      if (!tripPaused) {
        _event('Поездка', 'Связь приостановлена. Данные сохранены');
      }
      run!.pauseForReconnect(DateTime.now());
      cellsStale = true;
    } else if (run != null) {
      reading = null;
      run.finish(
        byUser:
            error == null && (byUser || (ready && run.kind == RunKind.scan)),
        at: DateTime.now(),
      );
      if (run.hasRecord) batteryRecords.insert(0, run);
      if (run.kind == RunKind.trip) _event('Поездка', 'Запись завершена');
    }
    scanStatus = preserveTrip ? 'Поездка на паузе' : null;
    if (samples.isNotEmpty && !records.contains(_current)) {
      records.insert(0, _current!);
    }
    _ensureSelection();
    _publish();
    await Future.wait([
      if (previous != null) previous.disconnect(),
      _store(log?.saveReport(_previousCheck)),
      if (run != null && run.hasRecord) _store(_storeRuns?.save(run)),
      _flushEvents(),
    ]);
    if (!preserveTrip && run?.kind == RunKind.trip) await _markTrip(null);
    phase = error == null ? LinkPhase.idle : LinkPhase.failed;
    message = error;
    _publish();
    _schedule();
  }

  Future<void> delete(VoltageSession record) async {
    try {
      await log?.remove(record);
      records.remove(record);
      _ensureSelection();
      if (_current == record) _current = null;
    } catch (_) {
      storageWarning = 'Не удалось удалить запись.';
    }
    _publish();
  }

  @override
  void dispose() {
    _eventTimer?.cancel();
    _endManual('Чтение отменено');
    events.dispose();
    vinHidden.dispose();
    _disposed = true;
    _cancelSearch();
    _watch?.cancel();
    _revision++;
    _timer?.cancel();
    unawaited(_client?.disconnect());
    _client = null;
    super.dispose();
  }

  String _explain(ElmError error) => switch (error) {
    ElmError.bleDenied => 'Разрешите Bluetooth в настройках телефона.',
    ElmError.bleOff => 'Включите Bluetooth.',
    ElmError.bleNotFound => 'Адаптер не найден. Закройте LeafSpy.',
    ElmError.bleUnsupported => 'Нет совместимого канала BLE.',
    ElmError.invalidEndpoint =>
      'Проверьте локальный IP-адрес и порт от 1 до 65535.',
    ElmError.busy => 'Адаптер занят. Завершите другое подключение.',
    ElmError.localNetworkDenied =>
      'Разрешите доступ к локальной сети в настройках телефона.',
    ElmError.timedOut => 'Нет ответа от адаптера.',
    ElmError.disconnected => 'Связь с ELM327 потеряна.',
    ElmError.unrecognizedAdapter =>
      'Устройство ответило, но версия ELM327 не распознана.',
    ElmError.invalidResponse =>
      'Некорректный ответ ELM327. Проверьте совместимость адаптера.',
  };
}
