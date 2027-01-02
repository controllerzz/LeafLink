import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'elm327.dart';

const _ble = MethodChannel('leaflink/ble');
const _wifi = MethodChannel('leaflink/wifi');

/// Only inspect the local network interface. This never joins a network.
Future<String?> wifiAddress(String host) async {
  try {
    final s = await _wifi
        .invokeMethod<String>('localAddress', host)
        .timeout(const Duration(seconds: 2));
    return s != null &&
            InternetAddress.tryParse(s)?.type == InternetAddressType.IPv4
        ? s
        : null;
  } on Exception {
    return null;
  }
}

typedef BleDevice = ({String id, String name, int rssi});

extension BleDeviceDisplay on BleDevice {
  String get shortId {
    final compact = id.replaceAll(':', '').replaceAll('-', '');
    return compact.length > 8 ? compact.substring(compact.length - 8) : compact;
  }

  String get displayName => name.isEmpty ? 'BLE #$shortId' : name;
}

// This BLE UART drops whole notifications on back-to-back ISO-TP frames.
// Match the advertised model only, never infer it from "ELM327 v1.5".
bool needsBlePacing(String name) =>
    RegExp(r'^obd[ _-]?ii$', caseSensitive: false).hasMatch(name.trim());

bool isObdName(String name) => RegExp(
  r'viecar|obd|elm327|v.?link|icar|vgate|veepeak|lelink|konnwei|carista|simple chat_|biscuit_|kiwi',
  caseSensitive: false,
).hasMatch(name);
ElmException _error(PlatformException e) => ElmException(switch (e.code) {
  'denied' => ElmError.bleDenied,
  'off' => ElmError.bleOff,
  'unsupported' => ElmError.bleUnsupported,
  'timeout' => ElmError.timedOut,
  'notFound' => ElmError.bleNotFound,
  _ => ElmError.disconnected,
});

Future<List<BleDevice>> discoverBle({bool manual = false}) async {
  try {
    final items = await _ble.invokeListMethod<Object?>(
      'scan',
      manual ? const {'includeUnnamed': true} : null,
    );
    final found = <String, BleDevice>{};
    for (final item in items ?? const []) {
      if (item case {'id': String id, 'rssi': int rssi} when id.isNotEmpty) {
        final rawName = item['name'];
        final name = rawName is String ? rawName.trim() : '';
        if (!manual && name.isEmpty) continue;
        // Keep the advertised name if another packet only reports signal.
        found[id] = (
          id: id,
          name: name.isEmpty ? found[id]?.name ?? '' : name,
          rssi: rssi,
        );
      }
    }
    return found.values.toList()..sort((a, b) {
      if (manual) {
        final signal = b.rssi.compareTo(a.rssi);
        return signal != 0 ? signal : a.id.compareTo(b.id);
      }
      final left = isObdName(a.name), right = isObdName(b.name);
      return left == right ? b.rssi.compareTo(a.rssi) : (left ? -1 : 1);
    });
  } on PlatformException catch (e) {
    throw _error(e);
  } on MissingPluginException {
    throw const ElmException(ElmError.bleUnsupported);
  }
}

Future<void> closeRadio() async {
  try {
    await _ble.invokeMethod<void>('close');
  } on Exception {
    /* Already detached. */
  }
}

class BlePort implements ElmPort {
  BlePort(this.id, {this.onIssue, this.connectTimeout});
  final Duration? connectTimeout;
  final String id;
  final void Function(String message)? onIssue;
  bool _closed = false;
  static BlePort? _owner;
  @override
  Future<void> open(
    void Function(List<int>) data,
    void Function() disconnected,
  ) async {
    if (_owner != null) throw const ElmException(ElmError.busy);
    _owner = this;
    _ble.setMethodCallHandler((call) async {
      if (_closed || _owner != this) return;
      if (call.method == 'bytes' && call.arguments is Uint8List) {
        data(call.arguments as Uint8List);
      } else if (call.method == 'linkIssue') {
        if (call.arguments case {'kind': String kind, 'code': int code}) {
          final source = switch (kind) {
            'cb' => 'CoreBluetooth',
            'gatt' => 'Android GATT',
            _ => null,
          };
          if (source != null) onIssue?.call('$source, код $code');
        }
      } else if (call.method == 'disconnected') {
        disconnected();
      }
    });
    try {
      await _ble
          .invokeMethod<String>('connect', id)
          .timeout(connectTimeout ?? const Duration(seconds: 40));
      if (_closed) throw const ElmException(ElmError.disconnected);
    } on PlatformException catch (e) {
      throw _error(e);
    } on MissingPluginException {
      throw const ElmException(ElmError.bleUnsupported);
    }
  }

  @override
  Future<void> write(List<int> data) async {
    if (_closed || _owner != this) {
      throw const ElmException(ElmError.disconnected);
    }
    try {
      // Both native write deadlines (4 s on iOS, 5 s on Android) should
      // fire first. Keep an unresponsive channel distinct from a UDS timeout.
      await _ble
          .invokeMethod<void>('write', Uint8List.fromList(data))
          .timeout(const Duration(seconds: 6));
    } on PlatformException catch (e) {
      if (e.code == 'timeout') _writeTimeout();
      throw _error(e);
    } on TimeoutException {
      _writeTimeout();
      throw const ElmException(ElmError.timedOut);
    }
  }

  void _writeTimeout() {
    if (!_closed && _owner == this) {
      onIssue?.call('Истекло время подтверждения отправки по BLE');
    }
  }

  @override
  void close() {
    _closed = true;
    if (_owner != this) return;
    _owner = null;
    _ble.setMethodCallHandler(null);
    unawaited(closeRadio());
  }
}
