part of 'session.dart';

class DiagnosticEntry {
  const DiagnosticEntry(
    this.time,
    this.source,
    this.message, {
    this.isError = false,
  });
  final DateTime time;
  final String source, message;
  final bool isError;

  List<Object> toJson() => [
    time.millisecondsSinceEpoch,
    source,
    message,
    isError,
  ];
}

typedef _ManualReply = ({List<int>? bytes, String status});

class _ManualRead {
  _ManualRead(UdsRequest request)
    : label = 'Вручную   ${request.tx}→${request.rx}   ${request.request}',
      scanner = false,
      send = ((client, _) => client.readCustom(request));
  _ManualRead.ecu(EcuCommand request)
    : label = request.clearsDtc
          ? 'Проверка перед сбросом   ${request.tx}→${request.rx}'
          : 'Блоки   ${request.tx}→${request.rx}   ${request.request}',
      scanner = true,
      send = ((client, active) =>
          client.exchangeEcu(request, stillActive: active));
  final String label;
  final bool scanner;
  bool cancelled = false;
  final Future<_ManualReply> Function(ElmClient client, bool Function() active)
  send;
  final reply = Completer<_ManualReply>();
}

// Keep diagnostic metadata separate from VIN-indexed measurements. Never
// append raw payloads, native error descriptions or hardware identifiers.
extension _SessionTools on LeafSession {
  static const capacity = 300;

  void _event(String source, String message, {bool error = false}) {
    if (_disposed) return;
    final rows = events.value;
    events.value = List.unmodifiable([
      ...rows.skip(rows.length >= capacity ? 1 : 0),
      DiagnosticEntry(DateTime.now(), source, message, isError: error),
    ]);
    if (log != null) {
      _eventTimer ??= Timer(
        const Duration(seconds: 3),
        () => unawaited(_flushEvents()),
      );
    }
  }

  void _elmEvent(String key, String status, bool failed) {
    if (_disposed) return;
    final uds = key.contains('→');
    final source = uds
        ? 'UDS'
        : switch (key) {
            'BLE' => 'BLE',
            'TCP' => 'Wi-Fi',
            _ => 'ELM327',
          };
    if (key == 'Настройка' && !failed) return;
    // Keep distinct failures and transitions to OK. A healthy poll should
    // not evict the last disconnect from a bounded log within seconds.
    final now = DateTime.now();
    final last = _recent[key];
    final same = last?.message == status && last?.isError == failed;
    if (same &&
        now.difference(last!.time) < Duration(seconds: failed ? 5 : 60) &&
        !_sendingManual) {
      return;
    }
    if (_recent.length >= 100 && !_recent.containsKey(key)) _recent.clear();
    _recent[key] = DiagnosticEntry(now, source, status, isError: failed);
    final label = key == 'BLE' || key == 'TCP' ? '' : '$key   ';
    _event(source, '$label$status', error: failed);
  }

  Future<void> _flushEvents() async {
    _eventTimer?.cancel();
    _eventTimer = null;
    final store = log;
    if (store == null || _disposed) return;
    final body = jsonEncode(events.value);
    await _store(store._writeState('events.json', body));
  }

  Future<void> _loadEvents() async {
    try {
      final file = File('${log!.directory.path}/events.json');
      if (!await file.exists()) return;
      final rows = jsonDecode(await file.readAsString());
      if (rows is! List) return;
      final loaded = <DiagnosticEntry>[];
      for (final row in rows.take(capacity)) {
        if (row case [int t, String source, String message, bool error]) {
          if (t <= 0 || t > 8640000000000000 || message.length > 512) continue;
          loaded.add(
            DiagnosticEntry(
              DateTime.fromMillisecondsSinceEpoch(t),
              source,
              message,
              isError: error,
            ),
          );
        }
      }
      if (!_disposed) events.value = List.unmodifiable(loaded);
    } on Exception {
      // A damaged journal must not block opening a saved trip.
    }
  }

  void _endManual(String status) {
    final pending = _manualRead;
    if (pending == null) return;
    _manualRead = null;
    _sendingManual = false;
    pending.reply.complete((bytes: null, status: status));
  }

  // Run a chain of scanner commands on the one serial polling loop.
  // Yield once so the caller can process a reply and submit the next
  // request before automatic polling resumes. There is no replay queue.
  Future<bool> _serviceScanner(ElmClient client) async {
    while (_manualRead?.scanner == true && !_switching) {
      await _serviceManual(client);
      if (_client != client) return false;
      if (client.leafBlocked) {
        await stop(error: 'Не удалось настроить ELM327.');
        return false;
      }
      await Future<void>.delayed(Duration.zero);
      if (_client != client) return false;
    }
    _publish();
    return _client == client && !_switching;
  }

  // This executes on the serial polling loop at a complete ELM prompt.
  // Never send a queued read to the next adapter or replay it on reconnect.
  Future<void> _serviceManual(ElmClient client) async {
    final pending = _manualRead;
    if (pending == null || client != _client) return;
    _sendingManual = true;
    _event('UDS', pending.label);
    bool active() =>
        !pending.cancelled && pending == _manualRead && client == _client;
    try {
      final result = active()
          ? await pending.send(client, active)
          : (bytes: null, status: 'Запрос отменён');
      if (pending != _manualRead || client != _client) return;
      pending.reply.complete(result);
      _manualRead = null;
      _sendingManual = false;
    } on ElmException catch (e) {
      if (pending == _manualRead) _endManual(_explain(e.code));
      rethrow;
    }
  }
}

extension _LinkStateStorage on LocalLog {
  Future<void> _writeState(String name, String content) => _queue(() async {
    final path = '${directory.path}/$name';
    final tmp = File('$path.tmp');
    await tmp.writeAsString(content, flush: true);
    await tmp.rename(path);
  });
}
