part of 'session.dart';

// One foreground search tries each transport serially. Only a confirmed
// ELM connection is allowed to start polling or replace the saved endpoint.
extension _AdapterSearch on LeafSession {
  Future<void> _findLink({
    required bool automatic,
    bool onlySelected = false,
  }) async {
    final token = _revision;
    final selecting = autoConnect && !onTrip && !onlySelected;
    final remembered = savedDevice;
    bool stale() => token != _revision || _disposed || active || closing;
    if (recovering) {
      _reconnectAttempts++;
      _event('Связь', 'Повторное подключение №$_reconnectAttempts');
    }
    message = null;
    _watch?.cancel();

    Future<T?> lookup<T>(Future<T?> Function() task, {bool ble = false}) async {
      finding = true;
      _scanningBle = ble;
      _publish();
      try {
        if (stale() || !finding) return null;
        return await task();
      } on ElmException catch (error) {
        if (!stale()) {
          final reason = _explain(error.code);
          _event(ble ? 'BLE' : 'Wi-Fi', reason, error: true);
          message ??= reason;
        }
        return null;
      } finally {
        if (token == _revision) {
          finding = false;
          _scanningBle = false;
        }
      }
    }

    Future<void> attempt(BleDevice? via, [String? source]) async {
      if (stale()) return;
      await _connect(
        host,
        port,
        mode: RunKind.scan,
        via: via,
        automatic: automatic,
        source: source,
        continuous: true,
        selecting: selecting,
      );
    }

    Future<void> wifi() async {
      final source = await lookup(() => resolveWifi(host));
      if (stale()) return;
      // Automatic probes never leave the adapter's local Wi-Fi subnet.
      if (source != null || (!automatic && !selecting && _wifiChosen)) {
        await attempt(null, source);
      } else if (_wifiChosen) {
        message ??= 'Ожидание сети адаптера';
      }
    }

    Future<void> scan() async {
      final found = await lookup(discoverBle, ble: true);
      if (stale() || found == null) return;
      _rememberNearby(found);
      final matches = found
          .where(
            (item) =>
                item.id != remembered?.id &&
                (item.name.trim().toLowerCase() == 'viecar' ||
                    needsBlePacing(item.name)),
          )
          .toList();
      if (matches.length > 1) {
        message = 'Найдено несколько адаптеров. Выберите свой.';
        _event('BLE', message!, error: true);
      } else if (matches.length == 1) {
        await attempt(matches.single);
      }
    }

    // A resumed trip must stay on the original endpoint even without a VIN.
    // With auto-connect off the user's manual selection is also exclusive.
    if (_wifiChosen) {
      await wifi();
      if (selecting && !stale() && remembered != null) {
        await attempt(remembered);
      }
      if (selecting && !stale()) await scan();
    } else {
      if (remembered == null) {
        await scan();
      } else {
        await attempt(remembered);
      }
      if (selecting && !stale()) await wifi();
      if (selecting && !stale() && remembered != null) await scan();
    }
    if (stale()) return;
    _tries++;
    message ??= 'Адаптер не найден';
    if (phase == LinkPhase.failed) {
      unawaited(_store(log?.saveReport(_previousCheck)));
    }
    _publish();
  }
}
