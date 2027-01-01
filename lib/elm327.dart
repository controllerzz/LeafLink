import 'dart:async';
import 'dart:io';

abstract interface class ElmPort {
  Future<void> open(
    void Function(List<int>) data,
    void Function() disconnected,
  );
  Future<void> write(List<int> data);
  void close();
}

enum ElmError {
  bleDenied,
  bleOff,
  bleNotFound,
  bleUnsupported,
  invalidEndpoint,
  busy,
  localNetworkDenied,
  timedOut,
  disconnected,
  unrecognizedAdapter,
  invalidResponse,
}

class ElmException implements Exception {
  const ElmException(this.code);

  final ElmError code;

  @override
  String toString() => 'ElmException(${code.name})';
}

class AdapterReport {
  const AdapterReport({required this.identity, required this.voltage});

  final String identity;

  /// Voltage at the adapter's supply, independent of traction battery telemetry.
  final double? voltage;
}

// The request, the receive filter and the flow-control address stay together.
enum _Route {
  battery('79B', '7BB'),
  meter('743', '763'),
  vehicle('797', '79A');

  const _Route(this.tx, this.rx);
  final String tx, rx;
}

// Both built-in readings and manually selected identifiers go through the
// same ELM setup, transport interlock, ISO-TP parser and response checks.
abstract interface class _CanRead {
  String get tx;
  String get rx;
  String get request;
  List<int> get _prefix;
  int? get exactLength;
}

String _udsHex(String text) {
  if (text.length > 64 || RegExp(r'[^a-fA-F0-9 \t]').hasMatch(text)) {
    throw const FormatException('Используйте цифры и буквы A–F');
  }
  return _compact(text);
}

String udsPendingTimeout(String request) =>
    'Нет итогового ответа после 7F ${request.substring(0, 2)} 78';

List<int> _readPrefix(String pdu) => switch (pdu.length) {
  4 when pdu.startsWith('21') => [0x61, int.parse(pdu.substring(2), radix: 16)],
  6 when pdu.startsWith('22') => [
    0x62,
    int.parse(pdu.substring(2, 4), radix: 16),
    int.parse(pdu.substring(4), radix: 16),
  ],
  6 when pdu.startsWith('1901') => [0x59, 0x01],
  6 when pdu.startsWith('1902') => [0x59, 0x02],
  _ => throw const FormatException(
    'Допустимы 21 XX, 22 XX XX, 19 01 XX и 19 02 XX',
  ),
};

/// The ZE1 catalogue is a *physical* address list. Do not derive a target
/// from the selected car, an adjacent CAN identifier or a functional address.
/// Multiple CONSULT variants may share a route.
final class EcuCommand implements _CanRead {
  EcuCommand._(this.tx, this.rx, this.request, this._prefix);
  static const routes = {
    '18DA23F2': '18DAF223',
    '18DA24F2': '18DAF224',
    '18DA57F2': '18DAF257',
    '18DAD0F1': '18DAF1D0',
    '18DAD1F1': '18DAF1D1',
    '18DAD4F1': '18DAF1D4',
    '18DAE2F1': '18DAF1E2',
    '704': '724',
    '707': '727',
    '70C': '700',
    '70E': '70F',
    '710': '730',
    '71A': '73A',
    '723': '735',
    '73D': '73E',
    '73F': '761',
    '740': '760',
    '742': '762',
    '743': '763',
    '744': '764',
    '745': '765',
    '746': '783',
    '747': '767',
    '74C': '76C',
    '74D': '76D',
    '74E': '76E',
    '752': '772',
    '755': '775',
    '758': '778',
    '75D': '77D',
    '769': '76B',
    '784': '78C',
    '792': '793',
    '796': '7B6',
    '797': '79A',
    '79B': '7BB',
    '79D': '7BD',
    '7AA': '7AD',
    '7B7': '7BA',
    '7C3': '7C9',
    '7CA': '7DA',
    '7D4': '7D5',
    '7DC': '7DD',
    '7E0': '7E8',
  };

  static (String, String) _route(String tx, String rx) {
    final from = _udsHex(tx), to = _udsHex(rx);
    if (routes[from] != to) {
      throw const FormatException('Неизвестный адрес блока');
    }
    return (from, to);
  }

  factory EcuCommand.read(String tx, String rx, String hex) {
    final (from, to) = _route(tx, rx);
    final pdu = _udsHex(hex);
    return EcuCommand._(from, to, pdu, _readPrefix(pdu));
  }

  // This is the only write. No caller-supplied service, group or payload.
  factory EcuCommand.clearDtc(String tx, String rx) {
    final (from, to) = _route(tx, rx);
    return EcuCommand._(from, to, '14FFFFFF', const [0x54]);
  }

  @override
  final String tx, rx, request;
  @override
  final List<int> _prefix;
  bool get clearsDtc => request == '14FFFFFF';
  @override
  int? get exactLength => clearsDtc
      ? 1
      : request.startsWith('1901')
      ? 6
      : null;
}

/// One physical read. Never pass arbitrary ELM or CAN text to the adapter.
final class UdsRequest implements _CanRead {
  UdsRequest._(this.tx, this.rx, this.request, this._prefix);

  factory UdsRequest.parse(String tx, String rx, String hex) {
    String address(String text) {
      final id = _udsHex(text);
      if (id.length != 3 || !id.startsWith('7') || id == '7DF' || id == '7FF') {
        throw const FormatException('Нужен адрес 700–7FE, кроме 7DF');
      }
      return id;
    }

    final from = address(tx), to = address(rx);
    if (from == to) {
      throw const FormatException('Адреса TX и RX должны отличаться');
    }
    final pdu = _udsHex(hex);
    final prefix = _readPrefix(pdu);
    return UdsRequest._(from, to, pdu, prefix);
  }

  @override
  final String tx;
  @override
  final String rx;
  @override
  final String request;
  @override
  final List<int> _prefix;
  @override
  int? get exactLength => request.startsWith('1901') ? 6 : null;
}

/// Predefined Leaf reads for automatic polling.
enum LeafQuery implements _CanRead {
  pack(_Route.battery, '2101', [0x61, 0x01]),
  isolation(_Route.battery, '2105', [0x61, 0x05]),
  contactors(_Route.battery, '2103', [0x61, 0x03]),
  cells(_Route.battery, '2102', [0x61, 0x02]),
  temperatures(_Route.battery, '2104', [0x61, 0x04]),
  energy(_Route.battery, '210B', [0x61, 0x0b]),
  counter(_Route.battery, '210C', [0x61, 0x0C]),
  health(_Route.battery, '2161', [0x61, 0x61]),
  usage(_Route.battery, '2162', [0x61, 0x62]),
  commissioning(_Route.battery, '2163', [0x61, 0x63]),
  totals(_Route.battery, '2165', [0x61, 0x65]),
  milestones(_Route.battery, '2167', [0x61, 0x67]),
  decreases(_Route.battery, '2169', [0x61, 0x69]),
  odometer(_Route.meter, '220E01', [0x62, 0x0e, 0x01]),
  vin(_Route.vehicle, '2181', [0x61, 0x81]),
  speed(_Route.vehicle, '221102', [0x62, 0x11, 0x02]),
  preciseSpeed(_Route.vehicle, '22121A', [0x62, 0x12, 0x1A]),
  battery12Volts(_Route.vehicle, '221103', [0x62, 0x11, 0x03]),
  battery12Amps(_Route.vehicle, '221183', [0x62, 0x11, 0x83]),
  vcmIsolation(_Route.vehicle, '22124F', [0x62, 0x12, 0x4F]),
  vcmVolts(_Route.vehicle, '221247', [0x62, 0x12, 0x47]),
  acPower(_Route.vehicle, '221261', [0x62, 0x12, 0x61]),
  motorPower(_Route.vehicle, '221146', [0x62, 0x11, 0x46]),
  chargeMode(_Route.vehicle, '22114E', [0x62, 0x11, 0x4E]),
  ac(_Route.vehicle, '221205', [0x62, 0x12, 0x05]),
  dc(_Route.vehicle, '221203', [0x62, 0x12, 0x03]);

  const LeafQuery(this._route, this._request, this._prefix);
  final _Route _route;
  final String _request;
  @override
  String get tx => _route.tx;
  @override
  String get rx => _route.rx;
  @override
  String get request => _request;
  @override
  final List<int> _prefix;

  static const electrical = {
    battery12Volts,
    battery12Amps,
    vcmVolts,
    acPower,
    motorPower,
  };

  @override
  int? get exactLength => switch (this) {
    energy => 90,
    contactors => 28,
    isolation => 79,
    vcmIsolation => 5,
    chargeMode || speed => 4,
    preciseSpeed => 5,
    health => 331,
    commissioning => 4,
    totals => 380,
    milestones => 622,
    decreases => 7,
    _ => null,
  };
}

/// One local adapter connection. A transport failure closes its socket before
/// another operation can start. Vehicle diagnostics are explicitly opt-in.
class ElmClient {
  ElmClient({
    this.radio,
    this.pacedBle = false,
    this.sourceAddress,
    this.openTimeout,
    this.onEvent,
    required this.host,
    required this.port,
    this.timeout = const Duration(seconds: 10),
  });

  final ElmPort? radio;
  final bool pacedBle;
  final String? sourceAddress;
  final Duration? openTimeout;
  final String host;
  final int port;
  final Duration timeout;
  final void Function(String key, String status, bool isError)? onEvent;
  _Session? _session;

  /// Sanitized snapshot of the last attempt. Remains available after closing.
  List<String> get diagnostics =>
      List<String>.unmodifiable(_session?._report.values ?? const <String>[]);

  /// A failed identity check or partial setup prevents any further CAN reads.
  bool get leafBlocked => _session?._leafEnabled == false;

  /// The adapter answered and returned its prompt, but the CAN exchange failed.
  bool get canError => _session?._canError ?? false;

  Future<AdapterReport> connect() async {
    if (_session?.closed == false) throw const ElmException(ElmError.busy);
    final address = radio == null ? _localAddress() : null;
    final session = _Session(timeout, onEvent, radio != null && pacedBle);
    _session = session;
    return session.run(() async {
      if (address != null) {
        await session.open(address, port, sourceAddress, openTimeout);
      } else {
        await session.openRadio(radio!);
      }
      final identity = await session.identify();
      final voltage = await session.voltage();
      return AdapterReport(identity: identity, voltage: voltage);
    });
  }

  Future<double?> readVoltage() async {
    final session = _session;
    if (session == null) throw const ElmException(ElmError.disconnected);
    return session.run(session.voltage);
  }

  /// Complete positive reply including service and identifier, without ISO-TP
  /// headers or padding. An unavailable or malformed measurement returns null.
  /// Initial BLE reads can request one retry after a complete prompt.
  Future<List<int>?> readLeaf(
    LeafQuery query, {
    bool retry = false,
    bool fast = false,
  }) async {
    final session = _session;
    if (session == null) throw const ElmException(ElmError.disconnected);
    return session.run(
      () async =>
          (await session.readQuery(query, retry: retry, fast: fast)).bytes,
    );
  }

  /// Complete positive PDU, or a sanitized failure description. A manual
  /// read is never retried, enqueued or replayed after reconnect here.
  Future<({List<int>? bytes, String status})> readCustom(
    UdsRequest request,
  ) async {
    final session = _session;
    if (session == null) throw const ElmException(ElmError.disconnected);
    return session.run(
      () => session.readQuery(request, retry: false, fast: false),
    );
  }

  /// Keep catalogue requests independent from the free-form read console.
  /// Neither a failed read nor an indeterminate clear is retransmitted.
  Future<({List<int>? bytes, String status})> exchangeEcu(
    EcuCommand command, {
    required bool Function() stillActive,
  }) async {
    final session = _session;
    if (session == null) throw const ElmException(ElmError.disconnected);
    return session.run(() => session.exchangeEcu(command, stillActive));
  }

  Future<({List<int>? bytes, String status})> readTripChannel(
    EcuCommand command, {
    required bool Function() stillActive,
    bool reuseTripTiming = false,
  }) async {
    if (!command.request.startsWith('21') &&
        !command.request.startsWith('22')) {
      throw ArgumentError('Expected a data read');
    }
    final session = _session;
    if (session == null) throw const ElmException(ElmError.disconnected);
    // These short VCM measurements already run in the live speed batch.
    // Reuse an acknowledged route without changing the adapter's timing.
    // Scans, DTC operations and other controllers retain their full timeout.
    final fast =
        reuseTripTiming &&
        session._fast &&
        session._activeRoute == (tx: command.tx, rx: command.rx) &&
        command.tx == LeafQuery.speed.tx &&
        command.rx == LeafQuery.speed.rx &&
        _tripVcm.contains(command.request);
    return session.run(
      () => session.readQuery(
        command,
        retry: false,
        fast: fast,
        stillActive: stillActive,
      ),
    );
  }

  static final _tripVcm = {
    '221201', // READY count
    LeafQuery.speed.request,
    LeafQuery.preciseSpeed.request,
    LeafQuery.chargeMode.request,
    LeafQuery.vcmIsolation.request,
    for (final q in LeafQuery.electrical) q.request,
  };

  Future<void> disconnect() async {
    _session?.close();
  }

  InternetAddress _localAddress() {
    final text = host.trim();
    final ip = InternetAddress.tryParse(text);
    if (port < 1 ||
        port > 65535 ||
        ip == null ||
        ip.type != InternetAddressType.IPv4 ||
        ip.rawAddress.join('.') != text) {
      throw const ElmException(ElmError.invalidEndpoint);
    }
    final bytes = ip.rawAddress;
    final a = bytes[0], b = bytes[1];
    if (a == 10 ||
        a == 127 ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && b == 168) ||
        (a == 169 && b == 254)) {
      return ip;
    }
    throw const ElmException(ElmError.invalidEndpoint);
  }
}

// Each connection owns its callbacks. Late packets or cancellations from an
// earlier attempt cannot affect a new session, even on the same host and port.
class _Session {
  _Session(this.timeout, this._onEvent, this._pacedBle);

  final Duration timeout;
  final bool _pacedBle;
  final void Function(String, String, bool)? _onEvent;
  ConnectionTask<Socket>? _connecting;
  Socket? _socket;
  ElmPort? _radio;
  _Reply? _pending;
  bool closed = false;
  bool _busy = false;
  bool _leafEnabled = false;
  bool _canError = false;
  ({String tx, String rx})? _activeRoute;
  final _faultLists = <String, Stopwatch>{};
  bool _fast = false;
  bool _fastRejected = false;
  bool _fixedTimingRejected = false;
  String? _timer;
  bool _restarted = false;
  String _bannerTail = '';
  // Keep the last reading per standard page and one manual result. Never
  // build an unbounded map from custom addresses or identifiers.
  final _report = <String, String>{};
  final _setupDone = <String>{};
  String _step = 'TCP';
  _CanRead? _stepQuery;

  void _log(String key, String result, {bool error = false, _CanRead? query}) {
    final title = query == null ? key : '${query.tx}→${query.rx} $key';
    if (query is EcuCommand) {
      _report['Блоки'] = 'Блоки $title\t$result';
    } else if (query is UdsRequest) {
      _report['Ручной UDS'] = 'Ручной UDS $title\t$result';
    } else {
      _report[key] = '$key\t$result';
    }
    _onEvent?.call(title, result, error);
  }

  Future<T> run<T>(Future<T> Function() operation) async {
    if (closed) throw const ElmException(ElmError.disconnected);
    if (_busy) throw const ElmException(ElmError.busy);
    _busy = true;
    try {
      final result = await operation();
      if (closed) throw const ElmException(ElmError.disconnected);
      return result;
    } catch (error) {
      close();
      final code = switch (error) {
        ElmException() => error.code,
        TimeoutException() => ElmError.timedOut,
        SocketException() => _socketError(error),
        StateError() => ElmError.disconnected,
        _ => null,
      };
      if (code == null) rethrow;
      _log(
        _step,
        switch (code) {
          ElmError.bleDenied => 'нет доступа к Bluetooth',
          ElmError.bleOff => 'Bluetooth выключен',
          ElmError.bleNotFound => 'адаптер вне зоны действия',
          ElmError.bleUnsupported => 'нет совместимого сервиса BLE',
          ElmError.invalidEndpoint => 'неверный адрес или порт',
          ElmError.busy => 'адаптер занят',
          ElmError.localNetworkDenied => 'нет доступа к локальной сети',
          ElmError.timedOut => 'истекло время ожидания',
          ElmError.disconnected => 'соединение закрыто',
          ElmError.unrecognizedAdapter => 'адаптер не распознан',
          ElmError.invalidResponse => 'некорректный ответ адаптера',
        },
        error: true,
        query: _stepQuery,
      );
      if (error is ElmException) rethrow;
      throw ElmException(code);
    } finally {
      _busy = false;
    }
  }

  Future<void> openRadio(ElmPort radio) async {
    _step = 'BLE';
    _radio = radio;
    await radio.open(_onData, _transportLost);
    if (closed) throw const ElmException(ElmError.disconnected);
    _log('BLE', 'канал открыт');
  }

  Future<void> open(
    InternetAddress address,
    int port,
    String? local,
    Duration? openTimeout,
  ) async {
    final task = await Socket.startConnect(address, port, sourceAddress: local);
    _connecting = task;
    if (closed) task.cancel();
    final socket = await task.socket.timeout(openTimeout ?? timeout);
    _connecting = null;
    if (closed) {
      socket.destroy();
      throw const ElmException(ElmError.disconnected);
    }
    _socket = socket;
    // The write side can fail independently of the read subscription.
    unawaited(socket.done.then<void>((_) {}, onError: _onError));
    socket.listen(_onData, onError: _onError, onDone: _transportLost);
    _onEvent?.call('TCP', 'канал открыт', false);
  }

  Future<String> identify() async {
    final lines = (await _request('ATI')).lines;
    for (final line in lines) {
      final name = _compact(line);
      if (line.length <= 80 &&
          (name == 'ELM327' || name.startsWith('ELM327V'))) {
        _leafEnabled =
            !_restarted &&
            lines.length == 1 &&
            RegExp(r'^ELM327(?:V[0-9]+(?:\.[0-9]+)*[A-Z]?)?$').hasMatch(name);
        _log(
          'ATI',
          _leafEnabled
              ? name.replaceFirst('ELM327V', 'ELM327 v')
              : 'нестандартный ответ ELM327, чтение ZE1 заблокировано',
          error: !_leafEnabled,
        );
        return line;
      }
    }
    throw const ElmException(ElmError.unrecognizedAdapter);
  }

  Future<double?> voltage() async {
    final lines = (await _request('ATRV')).lines;
    for (final line in lines) {
      final value = _supplyVoltage(line);
      if (value != null) {
        _log('ATRV', '${value.toStringAsFixed(2).replaceFirst('.', ',')} В');
        return value;
      }
    }
    _log('ATRV', _adapterError(lines) ?? 'напряжение недоступно', error: true);
    return null; // Some adapters reply with '?' instead of a voltage.
  }

  // A positive list with at least one reported DTC is required on this
  // exact physical pair and connection. A new list request supersedes it.
  // Consume the prerequisite even if the clear gets no reply.
  Future<({List<int>? bytes, String status})> exchangeEcu(
    EcuCommand command,
    bool Function() stillActive,
  ) async {
    final list = command.request.startsWith('1902');
    if (list) _faultLists.remove(command.tx);
    Stopwatch? park;
    if (command.clearsDtc) {
      final last = _faultLists.remove(command.tx);
      if (last == null || last.elapsed >= const Duration(minutes: 5)) {
        return (bytes: null, status: 'Сброс отменён. Перечитайте ошибки блока');
      }
      // VCM profile 1036: one byte D0 for each of 112A (3 = P) and
      // 1102 (0 = stationary). Check immediately on the same connection.
      // No previous telemetry, display rounding or unspecified extra bytes.
      park = Stopwatch()..start();
      for (final (did, expected, reason) in const [
        ('22112A', 3, 'Не подтверждено положение P'),
        ('221102', 0, 'Не подтверждена остановка'),
      ]) {
        final response = await readQuery(
          EcuCommand.read('797', '79A', did),
          retry: false,
          fast: false,
          stillActive: stillActive,
        );
        final bytes = response.bytes;
        if (bytes == null || bytes.length != 4 || bytes.last != expected) {
          return (bytes: null, status: 'Сброс отменён. $reason');
        }
      }
    }
    final result = await readQuery(
      command,
      retry: false,
      fast: false,
      stillActive: () =>
          stillActive() &&
          (park == null || park.elapsed < const Duration(seconds: 4)),
    );
    if (command.clearsDtc && result.status == 'Запрос отменён') {
      return (bytes: null, status: 'Сброс отменён. Повторите проверку');
    }
    // Drain an in-flight reply after cancellation, but never let a late
    // fault list authorize a clear.
    if (!command.clearsDtc && !stillActive()) {
      return (bytes: null, status: 'Запрос отменён');
    }
    final data = result.bytes;
    if (command.request == '1902FF' && data != null && data.length >= 7) {
      // Ignore testNotCompletedSinceLastClear and testNotCompletedThisCycle.
      final mask = data[2] & 0xAF;
      for (int i = 6; i < data.length; i += 4) {
        if ((data[i] & mask) != 0 &&
            (data[i - 3] | data[i - 2] | data[i - 1]) != 0) {
          _faultLists[command.tx] = Stopwatch()..start();
          break;
        }
      }
    }
    return result;
  }

  Future<({List<int>? bytes, String status})> readQuery(
    _CanRead query, {
    required bool retry,
    required bool fast,
    bool Function()? stillActive,
  }) async {
    _canError = false;
    const blocked = (bytes: null, status: 'Чтение CAN заблокировано');
    const restarted = (bytes: null, status: 'Перезапуск ELM327');
    if (!_leafEnabled) return blocked;
    final route = (tx: query.tx, rx: query.rx);
    final quick = fast && !_fastRejected && !_pacedBle;
    // A clone can learn a timeout shorter than the gap it has just
    // requested, ending a long reply after only FF + CF1 (13 bytes).
    // Keep 160 ms for telemetry and the full 600 ms for arbitrary ECUs.
    final fixed = _pacedBle && !_fixedTimingRejected;
    final timer = quick
        ? 'ATST10'
        : fixed && query is LeafQuery
        ? 'ATST28'
        : 'ATST96';
    final extended = route.tx.length == 8;
    final first = _activeRoute?.tx.length != route.tx.length;
    final changeRoute = route != _activeRoute;
    if (changeRoute || timer != _timer) {
      // Controller address, receive filter and flow-control address move
      // together. The timeout and flow-control payload are session settings.
      final setup = [
        if (first) ...const ['ATL0', 'ATS0'],
        if (first) extended ? 'ATSP7' : 'ATSP6',
        if (first && fixed) 'ATAT0',
        if (first || timer != _timer) timer,
        if (first) ...const ['ATCAF1', 'ATCFC1', 'ATH1'],
        if (changeRoute) ...[
          'ATSH${route.tx}',
          'ATCRA${route.rx}',
          'ATFCSH${route.tx}',
        ],
        if (first || quick != _fast || !quick) ...[
          if (_pacedBle)
            // STmin 0x32 = 50 ms between consecutive CAN frames.
            'ATFCSD300032'
          else if (quick && _radio != null)
            'ATFCSD300003'
          else
            // The serial bridge in WIFI_OBDII overflows on the 198-byte
            // cell page at STmin 0. Keep 10 ms even in a fast TCP poll.
            'ATFCSD30000A',
          'ATFCSM1',
        ],
      ];
      // Never send a PDU after a partially applied address change.
      _leafEnabled = false;
      for (final command in setup) {
        var response = (await _request(command)).lines;
        if (_restarted) return restarted;
        if (extended &&
            command.startsWith('ATSH') &&
            response.length == 1 &&
            response.first == '?') {
          // Older ELM versions set the priority byte separately.
          response = (await _request('ATCP${route.tx.substring(0, 2)}')).lines;
          if (_restarted) return restarted;
          if (response.length == 1 && response.single.toUpperCase() == 'OK') {
            response = (await _request('ATSH${route.tx.substring(2)}')).lines;
            if (_restarted) return restarted;
          }
        }
        if (response.length != 1 || response.single.toUpperCase() != 'OK') {
          // Line endings and spaces only affect the presentation.
          if ((command == 'ATL0' || command == 'ATS0') &&
              response.length == 1 &&
              response.first == '?') {
            continue;
          }
          if (quick && (command == 'ATST10' || command == 'ATFCSD300003')) {
            // Avoid leaving a clone partially configured. Before another
            // diagnostic request, reapply the entire known-good setup.
            _log('Таймер', 'Обычный режим адаптера');
            _fastRejected = true;
            _activeRoute = null;
            _fast = false;
            _leafEnabled = true;
            return readQuery(query, retry: retry, fast: false);
          }
          if (fixed &&
              (command == 'ATAT0' || command == 'ATST28') &&
              response.length == 1 &&
              response.single == '?') {
            _log('Таймер', 'Стандартный таймер OBDII');
            _fixedTimingRejected = true;
            _activeRoute = null;
            _leafEnabled = true;
            return readQuery(
              query,
              retry: retry,
              fast: false,
              stillActive: stillActive,
            );
          }
          if (query is EcuCommand) {
            // Some 11-bit clones reject ATSP7 or four-byte filters.
            // Invalidate every route and force full setup next time.
            _activeRoute = null;
            _fast = false;
            _leafEnabled = true;
            _log('Настройка $command', 'Блок недоступен', error: true);
            return (bytes: null, status: 'Нет подтверждения $command');
          }
          _log(
            'Настройка $command',
            '${_adapterError(response) ?? 'нет подтверждения OK'}, чтение ZE1 заблокировано',
            error: true,
          );
          return (bytes: null, status: 'Нет подтверждения $command');
        }
        if (query is LeafQuery && _setupDone.add(command)) {
          _log('Настройка', 'OK ${_setupDone.join(' ')}');
        }
      }
      _activeRoute = route;
      _fast = quick;
      _timer = timer;
      _leafEnabled = true;
    }
    if (stillActive != null && !stillActive()) {
      return (bytes: null, status: 'Запрос отменён');
    }
    String? initialFailure;
    while (true) {
      // Never replay a command after an uncertain transport outcome.
      final response = await _request(query.request, query: query);
      if (response.missingPrompt && !closed && !_restarted) {
        // A bare CR would repeat the previous CAN request. Use the local
        // voltage reply as a distinct boundary, even if a delayed 2102
        // fragment and its prompt arrive during the probe. Do not publish
        // either reading. A failed probe follows the normal reconnect path.
        _log('ELM327', 'Нет приглашения > после ${query.request}', error: true);
        await _request('ATRV', probe: true);
        if (!closed && !_restarted) _log('ELM327', 'ATRV > OK');
      }
      if (_restarted) {
        _log(query.request, restarted.status, error: true, query: query);
        return restarted;
      }
      final _LeafReply result = response.pendingExpired
          ? (
              bytes: null,
              status: udsPendingTimeout(query.request),
              retryable: false,
            )
          : response.corrupt || response.missingPrompt
          ? (
              bytes: null,
              status: 'Повреждён ответ, замер пропущен',
              retryable: false,
            )
          : _decodeLeaf(query, response.lines);
      _canError = result.status == 'CAN ERROR';
      if (initialFailure != null) {
        final summary = result.status == initialFailure
            ? '$initialFailure (2 попытки)'
            : '${result.status} (повтор после «$initialFailure»)';
        _log(query.request, summary, error: result.bytes == null, query: query);
        return (bytes: result.bytes, status: summary);
      }
      _log(
        query.request,
        result.status,
        error: result.bytes == null,
        query: query,
      );
      if (!retry ||
          _radio == null ||
          !result.retryable ||
          response.sawPending) {
        return (bytes: result.bytes, status: result.status);
      }

      // Allow the serial bridge to drain. Never reuse the first response.
      initialFailure = result.status;
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (closed || !_leafEnabled || _restarted) return blocked;
    }
  }

  static const _cellSilence = Duration(milliseconds: 1200);

  Future<_Reply> _request(
    String command, {
    _CanRead? query,
    bool probe = false,
  }) async {
    final socket = _socket;
    final radio = _radio;
    if (closed || (socket == null && radio == null)) {
      throw const ElmException(ElmError.disconnected);
    }
    final budget = probe && timeout > _cellSilence ? _cellSilence : timeout;
    final reply = _Reply(
      command,
      rx: query?.rx,
      timeout: budget,
      onPending: () => _log(
        command,
        '7F ${command.substring(0, 2)} 78, блок ещё обрабатывает запрос',
        query: query,
      ),
      probe: probe,
      // A 4095-byte ISO-TP PDU spans up to 586 text frames. Keep the
      // original smaller limit for automatic polls and the manual console.
      limit: query is EcuCommand ? 24576 : 4096,
    );
    _step = command;
    _stepQuery = query;
    _pending = reply;
    Timer? silence;
    try {
      final data = [...command.codeUnits, 13];
      if (radio != null) {
        // A notification may beat the native write acknowledgement.
        // Set the pending reply before writing and wait for both.
        await Future.wait<void>([
          reply.result.future,
          radio.write(data).timeout(budget).then((_) {
            if (query == LeafQuery.cells &&
                _fast &&
                !_pacedBle &&
                _pending == reply &&
                !reply.result.isCompleted) {
              silence = reply.watchSilence(_cellSilence);
            }
          }),
        ], eagerError: true);
      } else {
        socket!.add(data);
        await reply.result.future;
      }
      return reply;
    } on TimeoutException {
      if (!reply.result.isCompleted || reply.missingPrompt) {
        _log('ELM327', 'Нет приглашения > после $command', error: true);
      }
      rethrow;
    } finally {
      silence?.cancel();
      reply.cancelTimers();
      _pending = null;
    }
  }

  void _onData(List<int> data) {
    final reply = _pending;
    try {
      final used = reply == null || reply.result.isCompleted
          ? 0
          : reply.add(data);
      // ATI legitimately contains the name. After its prompt, even between
      // polls or during ATRV, a startup banner invalidates all CAN settings.
      if (_step != 'TCP' && !_restarted) {
        _watchBanner(data, _step == 'ATI' ? used : 0);
      }
    } on ElmException catch (error) {
      if (reply != null && reply.overLimit) {
        _log('ELM327', 'Ответ длиннее ${reply.limit} байт', error: true);
      }
      close(error.code);
    }
  }

  void _watchBanner(List<int> data, int start) {
    if (start >= data.length) return;
    const banner = 'ELM327';
    final text =
        _bannerTail +
        _compact(String.fromCharCodes(data, start).replaceAll('\x00', ''));
    if (text.contains(banner)) {
      _restarted = true;
      _leafEnabled = false;
      _activeRoute = null;
      _bannerTail = '';
      _log('ELM327', 'перезапуск адаптера', error: true);
    } else {
      // The next TCP chunk may complete the banner.
      _bannerTail = text.length < banner.length
          ? text
          : text.substring(text.length - banner.length + 1);
    }
  }

  void _onError(Object error) => _transportLost(_socketError(error));

  void _transportLost([ElmError reason = ElmError.disconnected]) {
    if (closed) return;
    final channel = _radio == null ? 'TCP' : 'BLE';
    close(reason);
    _log(channel, 'соединение потеряно', error: true);
  }

  void close([ElmError reason = ElmError.disconnected]) {
    if (closed) return;
    closed = true;
    _radio?.close();
    _radio = null;
    _connecting?.cancel();
    _socket?.destroy();
    _socket = null;
    final reply = _pending;
    if (reply != null && !reply.result.isCompleted) {
      reply.result.completeError(ElmException(reason));
    }
  }
}

// Only known status codes are safe to include in a shareable diagnostic log.
String? _adapterError(List<String> lines) {
  if (lines.isEmpty) return 'пустой ответ';
  for (final line in lines) {
    final message = switch (_compact(line)) {
      '?' => 'команда не принята (?)',
      'NODATA' => 'NO DATA',
      'BUFFERFULL' => 'BUFFER FULL',
      'STOPPED' => 'STOPPED',
      'CANERROR' => 'CAN ERROR',
      'BUSERROR' => 'BUS ERROR',
      'BUSINIT:ERROR' || 'BUSINIT...ERROR' => 'BUS INIT ERROR',
      'DATAERROR' || '<DATAERROR' => 'DATA ERROR',
      'UNABLETOCONNECT' => 'UNABLE TO CONNECT',
      'ERROR' => 'ERROR',
      _ => null,
    };
    if (message != null) return message;
  }
  return null;
}

typedef _LeafReply = ({List<int>? bytes, String status, bool retryable});

// ISO 15765-2 on Classical CAN. Require headers even if the ELM claims that
// its filter is applied. Never merge messages from different ECUs.
_LeafReply _decodeLeaf(_CanRead query, List<String> lines) {
  _LeafReply failure(String status, {bool retryable = false}) =>
      (bytes: null, status: status, retryable: retryable);
  final error = _adapterError(lines);
  if (error != null) {
    // NO DATA is an ELM timeout with a prompt, not a transport timeout.
    // Reject a mixed reply even if the first line happens to be NO DATA.
    final noData = lines.map(_compact).skipWhile((s) => s == 'SEARCHING...');
    return failure(
      error,
      retryable: noData.length == 1 && noData.single == 'NODATA',
    );
  }
  final data = <int>[];
  int? expected;
  int sequence = 1;
  final hex = RegExp(r'^[0-9A-F]+$');
  final idWidth = query.rx.length;
  // A damaged ISO-TP exchange may be retried only when all lines look like
  // frames from this ECU. Never retry another ECU, an NRC or unsolicited text.
  _LeafReply damaged(String status) {
    final rx = query.rx;
    final frames = lines.map(_compact).skipWhile((s) => s == 'SEARCHING...');
    final known = frames.every((s) {
      if (!s.startsWith(rx) || s.length < idWidth + 2 || !hex.hasMatch(s)) {
        return false;
      }
      // Guard even partial or mixed replies. A first or single frame can
      // already identify a negative service or the wrong page.
      if (s[idWidth] != '0' && s[idWidth] != '1') return true;
      final start = idWidth + (s[idWidth] == '1' ? 4 : 2);
      for (var i = 0; i < query._prefix.length; i++) {
        final offset = start + i * 2;
        if (offset + 2 > s.length) break;
        if (int.parse(s.substring(offset, offset + 2), radix: 16) !=
            query._prefix[i]) {
          return false;
        }
      }
      return true;
    });
    return failure(status, retryable: known);
  }

  for (final line in lines) {
    final text = _compact(line);
    if (expected == null && text == 'SEARCHING...') continue;
    final frameLength = text.length - idWidth;
    if (frameLength < 4 ||
        frameLength > 16 ||
        frameLength.isOdd ||
        !hex.hasMatch(text)) {
      return damaged('неверный формат CAN-кадра');
    }
    if (!text.startsWith(query.rx)) {
      return failure('неожиданный адрес ответа');
    }
    final frame = [
      for (var i = idWidth; i < text.length; i += 2)
        int.parse(text.substring(i, i + 2), radix: 16),
    ];
    final pci = frame.first;
    if (expected == null) {
      if (pci >= 1 && pci <= 7) {
        if (frame.length < pci + 1) return damaged('неполный кадр');
        expected = pci;
        data.addAll(frame.sublist(1, pci + 1));
      } else if (pci >> 4 == 1 && frame.length == 8) {
        // The high four bits of the 12-bit length matter for the 331-byte
        // ZE1 health record. FF 11 4B is not a 75-byte message.
        expected = ((pci & 0x0f) << 8) | frame[1];
        if (expected <= 7) return damaged('неверная длина ISO-TP');
        data.addAll(frame.skip(2));
      } else {
        return damaged('неверный первый кадр ISO-TP');
      }
    } else {
      final left = expected - data.length;
      if (left <= 0 || pci != (0x20 | sequence)) {
        return damaged('нарушен порядок кадров ISO-TP');
      }
      final count = left < 7 ? left : 7;
      if (frame.length < count + 1) return damaged('неполный кадр');
      data.addAll(frame.sublist(1, count + 1));
      sequence = (sequence + 1) & 0x0f;
    }
  }
  if (expected == null) return failure('нет кадров');
  if (data.length != expected) {
    return damaged('неполный ответ, ${data.length} из $expected байт');
  }
  if (data.length == 3 && data.first == 0x7f) {
    final code = data
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join(' ')
        .toUpperCase();
    if (data[1] + 0x40 != query._prefix.first) {
      return failure('отрицательный ответ другой службы');
    }
    final reason = switch (data[2]) {
      0x10 => 'общий отказ',
      0x11 => 'служба не поддерживается',
      0x12 => 'подфункция не поддерживается',
      0x13 => 'неверная длина или формат',
      0x14 => 'ответ слишком длинный',
      0x21 => 'блок занят',
      0x22 => 'не выполнены условия',
      0x31 => 'параметр вне диапазона',
      0x33 => 'доступ запрещён',
      0x7E => 'подфункция недоступна в этой сессии',
      0x7F => 'служба недоступна в этой сессии',
      _ => null,
    };
    return failure(
      'отрицательный ответ $code${reason == null ? '' : ', $reason'}',
    );
  }
  for (var i = 0; i < query._prefix.length; i++) {
    if (i >= data.length || data[i] != query._prefix[i]) {
      return failure('неверный код ответа');
    }
  }
  if (data.length == query._prefix.length &&
      !(query is EcuCommand && query.clearsDtc)) {
    return damaged('нет данных после заголовка');
  }
  if (query.request.startsWith('1902') && (data.length - 3) % 4 != 0) {
    return damaged('неполный список кодов неисправностей');
  }
  final required = query.exactLength;
  if (required != null && data.length != required) {
    return damaged('неверная длина, ${data.length} вместо $required байт');
  }
  return (
    bytes: List<int>.unmodifiable(data),
    status: 'OK, ${data.length} байт',
    retryable: false,
  );
}

ElmError _socketError(Object error) {
  final errno = error is SocketException ? error.osError?.errorCode : null;
  return switch (errno) {
    1 || 13 => ElmError.localNetworkDenied, // EPERM / EACCES
    60 || 110 => ElmError.timedOut, // ETIMEDOUT on Darwin / Android
    _ => ElmError.disconnected,
  };
}

String _compact(String line) =>
    line.toUpperCase().replaceAll(RegExp(r'[ \t]'), '');

double? _supplyVoltage(String line) {
  final match = RegExp(r'^(\d+(?:[.,]\d+)?)\s*[vV]$').firstMatch(line);
  if (match == null) return null;
  final volts = double.tryParse(match[1]!.replaceAll(',', '.'));
  return volts != null && volts >= 0 && volts <= 30 ? volts : null;
}

/// TCP chunks need not coincide with ELM response boundaries. Count the entire
/// exchange, including leading prompts, ignored NULs, and echoed commands.
class _Reply {
  _Reply(
    this.command, {
    required this.rx,
    required this.timeout,
    required this.onPending,
    required this.limit,
    required this.probe,
  }) {
    _deadline = Timer(timeout, _expire);
  }
  final int limit;
  final bool probe;

  final String command;
  final String? rx;
  final Duration timeout;
  final void Function() onPending;
  bool corrupt = false;
  bool missingPrompt = false;
  bool pendingExpired = false;
  bool _atPrompt = false;
  late Timer _deadline;
  Timer? _pendingLimit;
  bool get sawPending => _pendingLimit != null;
  final result = Completer<void>();
  final lines = <String>[];
  final _text = StringBuffer();
  int _received = 0;
  bool get overLimit => _received > limit;

  void cancelTimers() {
    _deadline.cancel();
    _pendingLimit?.cancel();
  }

  void _expire() {
    if (result.isCompleted) return;
    if (!sawPending) {
      missingPrompt = true;
      result.completeError(TimeoutException('ELM327', timeout));
      return;
    }
    // At a clean prompt the link is usable. Otherwise the caller must
    // re-establish a boundary before sending anything else on CAN.
    missingPrompt = !_atPrompt;
    pendingExpired = true;
    result.complete();
  }

  // Recognise only an entire, correctly addressed ISO-TP single frame,
  // before the final PDU starts. A DTC, a continuation frame or padding
  // containing 78 must never prolong an unrelated request.
  static final _hex = RegExp(r'^[0-9A-F]+$');
  static const _pendingWindow = Duration(milliseconds: 5500);
  static const _maxPending = Duration(seconds: 30);

  void _finishLine() {
    if (_text.isEmpty) return;
    final line = _text.toString().trim();
    _text.clear();
    if (line.isEmpty) return;
    final text = _compact(line);
    if (text == command) return;
    final address = rx;
    if (address != null && lines.isEmpty) {
      if (text == 'SEARCHING...' || (sawPending && text == 'NODATA')) return;
      final length = text.length - address.length;
      if (length >= 8 &&
          length <= 16 &&
          length.isEven &&
          text.startsWith('${address}037F${command.substring(0, 2)}78') &&
          _hex.hasMatch(text)) {
        // Five seconds per pending response plus room for the serial
        // bridge. Keep a separate cap even if the ECU never finishes.
        _pendingLimit ??= Timer(_maxPending, _expire);
        _deadline.cancel();
        _deadline = Timer(
          timeout < _pendingWindow ? timeout : _pendingWindow,
          _expire,
        );
        onPending();
        return;
      }
      if (sawPending) {
        // The final message has started. Allow the usual transfer time
        // for its remaining ISO-TP frames and the closing prompt.
        _deadline.cancel();
        _deadline = Timer(timeout, _expire);
      }
    }
    lines.add(line);
  }

  // Only for acknowledged, fast BLE cell reads. Wait for one full quiet
  // interval without resetting a timer on every notification. The hard
  // exchange deadline still applies even if data keeps arriving.
  Timer watchSilence(Duration interval) {
    var received = _received;
    return Timer.periodic(interval, (_) {
      if (result.isCompleted || sawPending) return;
      if (received != _received) {
        received = _received;
        return;
      }
      missingPrompt = true;
      result.complete();
    });
  }

  int add(List<int> data) {
    for (var i = 0; i < data.length; i++) {
      final byte = data[i];
      _received++;
      if (overLimit) {
        throw const ElmException(ElmError.invalidResponse);
      }
      if (byte == 13 || byte == 10 || byte == 62) {
        _finishLine();
        if (byte != 62) continue;
        // Some serial bridges emit a separate '>' after each 7F xx 78.
        // Continue through the SAME notification as well as future ones.
        _atPrompt = true;
        if (corrupt) {
          result.complete();
          return i + 1;
        }
        if (probe &&
            (lines.length != 1 || _supplyVoltage(lines.single) == null)) {
          // A stray '>' is not proof of resynchronisation. Keep draining
          // until a separate, valid ATRV reply or the absolute deadline.
          lines.clear();
          continue;
        }
        if (lines.isEmpty &&
            (sawPending || command == 'ATI' || command == 'ATRV')) {
          continue;
        }
        result.complete();
        return i + 1;
      }
      if (corrupt || byte == 0) continue;
      if (byte != 9 && byte != 32) _atPrompt = false;
      if (byte == 9 || (byte >= 32 && byte <= 126)) {
        _text.writeCharCode(byte);
      } else if (rx != null) {
        // Discard the whole read, even a seemingly valid frame after the
        // corrupt byte. Reuse the link only after the actual ELM prompt
        // and BLE acknowledgement. Keep setup, time and size limits strict.
        corrupt = true;
        _text.clear();
        lines.clear();
      } else {
        throw const ElmException(ElmError.invalidResponse);
      }
    }
    return data.length;
  }
}
