import 'package:flutter/foundation.dart';

import 'ecu_catalogue.dart';
import 'ecu_map.dart';
import 'elm327.dart' show udsPendingTimeout;
import 'session.dart';

typedef EcuReply = ({List<int>? bytes, String status});

class EcuResult {
  EcuResult(this.responded, this.codes, this.message) : time = DateTime.now();
  final bool responded;
  final EcuCodes? codes;
  final String message;
  final DateTime time;
  List<EcuFault> get faults => codes?.faults ?? const [];
  EcuMark get mark => !responded
      ? EcuMark.missing
      : codes == null
      ? EcuMark.present
      : faults.isNotEmpty
      ? EcuMark.fault
      : EcuMark.healthy;
}

/// An immutable selection captured *before* opening the confirmation dialog.
/// Only these addresses on this connection can be cleared.
class EcuClearPlan {
  EcuClearPlan._(this.link, this.items);
  final Object link;
  final Map<EcuAddress, EcuResult> items;
  int get count => items.values.fold(0, (n, r) => n + r.faults.length);
}

class EcuScanner extends ChangeNotifier {
  EcuScanner(this.session, this.catalogue)
    : _link = session.diagnosticLink,
      _ready = session.canDiagnose {
    session.addListener(_sync);
  }
  final LeafSession session;
  final EcuCatalogue catalogue;
  Object? _link;
  bool _ready;
  bool _disposed = false;
  int _epoch = 0;
  bool busy = false;
  bool clearing = false;
  int done = 0, total = 0;
  String? notice;
  EcuAddress? current;
  final results = <EcuAddress, EcuResult>{};
  final identities = <EcuAddress, ({String request, List<int> data})>{};
  final outcomes = <EcuAddress, String>{};
  final _variants = <EcuAddress, String>{};
  String? beforeClear;
  bool get available => !busy && session.canDiagnose;
  Object? get link => _link;
  bool get hasFaults => results.values.any((r) => r.faults.isNotEmpty);
  int get faultCount => results.values.fold(0, (n, r) => n + r.faults.length);

  void _sync() {
    final next = session.diagnosticLink;
    final ready = session.canDiagnose;
    final becameReady = !_ready && ready;
    _ready = ready;
    if (identical(_link, next)) {
      // A manual UDS query may have owned the channel when a block opened.
      if (becameReady && !busy) _changed();
      return;
    }
    final wasBusy = busy;
    _link = next;
    _epoch++;
    _forget();
    busy = false;
    clearing = false;
    current = null;
    _variants.clear();
    if (wasBusy) notice = 'Связь изменилась. Операция остановлена.';
    if (!wasBusy && next == null) notice = null;
    _changed();
  }

  void _forget() {
    results.clear();
    outcomes.clear();
    identities.clear();
    done = 0;
    total = 0;
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void cancel({bool silent = false}) {
    if (!busy) return;
    _epoch++;
    session.cancelEcuOperation();
    if (clearing && current != null) {
      // The command might already have left the adapter.
      outcomes[current!] = 'Прервано. Проверьте блок заново.';
      results[current!] = EcuResult(true, null, 'Нужна повторная проверка');
    }
    busy = false;
    clearing = false;
    current = null;
    notice = 'Операция остановлена';
    if (!silent) _changed();
  }

  @override
  void dispose() {
    session.removeListener(_sync);
    cancel(silent: true);
    _disposed = true;
    super.dispose();
  }

  EcuProfile profile(EcuAddress r) {
    final list = catalogue.owners[r]!.variants(r);
    return list.where((p) => p.id == _variants[r]).firstOrNull ?? list.first;
  }

  void useProfile(EcuAddress r, String id) {
    if (busy || !catalogue.owners[r]!.variants(r).any((p) => p.id == id)) {
      return;
    }
    _variants[r] = id;
    identities.remove(r);
    _changed();
  }

  EcuMarker marker(EcuFamily f) {
    final states = <EcuMark>{
      for (final r in f.routes) results[r]?.mark ?? EcuMark.unknown,
    };
    final count = f.routes.fold<int>(
      0,
      (n, r) => n + (results[r]?.faults.length ?? 0),
    );
    final state = f.routes.contains(current) && total > 0
        ? EcuMark.scanning
        : [
            EcuMark.fault,
            EcuMark.present,
            EcuMark.healthy,
            EcuMark.unknown,
            EcuMark.missing,
          ].firstWhere(states.contains);
    return EcuMarker(id: f.id, label: f.short, state: state, faults: count);
  }

  EcuAddress firstAddress(EcuFamily f) =>
      f.routes
          .where((r) => results[r]?.faults.isNotEmpty == true)
          .firstOrNull ??
      f.routes.where((r) => results[r]?.responded == true).firstOrNull ??
      f.routes.first;

  int _start(int n, {bool clear = false}) {
    busy = true;
    clearing = clear;
    done = 0;
    total = n;
    notice = null;
    final epoch = ++_epoch;
    _changed();
    return epoch;
  }

  bool _alive(int epoch) =>
      !_disposed &&
      _epoch == epoch &&
      _link != null &&
      identical(_link, session.diagnosticLink);
  void _finish(int epoch) {
    if (!_alive(epoch)) return;
    busy = false;
    clearing = false;
    current = null;
    _changed();
  }

  static const EcuReply _stopped = (
    bytes: null,
    status: 'Операция остановлена',
  );

  // An ECU that sent 78 is present even when its final message was lost.
  // Neither that timeout nor a final NRC warrants a second list or ID probe.
  static bool _answeredWithoutData(EcuReply result, String request) =>
      result.status == udsPendingTimeout(request) ||
      result.status.startsWith(
        'отрицательный ответ 7F ${request.substring(0, 2)} ',
      );

  Future<EcuReply> _read(EcuAddress r, String request, int epoch) async {
    if (!_alive(epoch)) return _stopped;
    final reply = await session.ecuRead(r.tx, r.rx, request);
    return _alive(epoch) ? reply : _stopped;
  }

  Future<EcuResult> _check(
    EcuAddress r,
    int epoch, {
    bool probe = false,
  }) async {
    const cmd = '1902FF';
    final answer = await _read(r, cmd, epoch);
    final codes = EcuCodes.parse(answer.bytes);
    if (codes != null) return EcuResult(true, codes, answer.status);
    if (answer.bytes != null) {
      return EcuResult(true, null, 'Неизвестный формат списка DTC');
    }
    if (_answeredWithoutData(answer, cmd)) {
      return EcuResult(true, null, answer.status);
    }
    // Silence is ambiguous. Try a read-only identification request from
    // this address's CONSULT profile, never a functional broadcast.
    if (probe && _alive(epoch)) {
      // A filtered list is complete only if the ECU reports no status
      // bits outside the requested mask. Never use it to authorize clears.
      if (answer.status == 'NO DATA' && const {'742', '755'}.contains(r.tx)) {
        const filtered = '190209';
        final reply = await _read(r, filtered, epoch);
        if (!_alive(epoch)) return EcuResult(false, null, _stopped.status);
        if (reply.bytes != null) {
          final subset = EcuCodes.parse(reply.bytes);
          if (subset != null && subset.supported & ~0x09 == 0) {
            return EcuResult(true, subset, reply.status);
          }
          return EcuResult(true, null, 'Неполный список DTC');
        }
        if (_answeredWithoutData(reply, filtered)) {
          return EcuResult(true, null, reply.status);
        }
      }
      for (final id in profile(r).probes) {
        if (!_alive(epoch)) break;
        final reply = await _read(r, id, epoch);
        if (!_alive(epoch)) break;
        if (reply.bytes != null) {
          identities[r] = (request: id, data: reply.bytes!);
          return EcuResult(
            true,
            null,
            'Есть идентификация. Коды не прочитаны.',
          );
        }
        if (_answeredWithoutData(reply, id)) {
          return EcuResult(true, null, reply.status);
        }
        if (reply.status != 'NO DATA') break;
      }
    }
    return EcuResult(false, null, answer.status);
  }

  Future<void> scan({EcuAddress? only}) async {
    if (!available) return;
    final list = only == null ? catalogue.routes : [only];
    if (only == null) {
      _forget();
    } else {
      outcomes.remove(only);
      identities.remove(only);
    }
    final epoch = _start(list.length);
    try {
      for (final r in list) {
        if (!_alive(epoch)) return;
        current = r;
        _changed();
        final result = await _check(r, epoch, probe: true);
        if (!_alive(epoch)) return;
        results[r] = result;
        done++;
      }
      notice = only == null ? 'Проверено адресов  $done' : null;
    } on Exception {
      if (_alive(epoch)) notice = 'Не удалось завершить опрос';
    } finally {
      _finish(epoch);
    }
  }

  Future<EcuReply> read(EcuAddress r, String raw) async {
    final cmd = raw.replaceAll(' ', '').toUpperCase();
    if (!available ||
        !RegExp(r'^(21[0-9A-F]{2}|22[0-9A-F]{4})$').hasMatch(cmd)) {
      return (bytes: null, status: 'Чтение недоступно');
    }
    if (cmd == identities[r]?.request) identities.remove(r);
    final epoch = _start(0);
    try {
      final reply = await _read(r, cmd, epoch);
      if (!_alive(epoch)) return _stopped;
      if (reply.bytes != null && profile(r).probes.contains(cmd)) {
        identities[r] = (request: cmd, data: reply.bytes!);
      }
      if (results[r]?.responded != true &&
          (reply.bytes != null || _answeredWithoutData(reply, cmd))) {
        results[r] = EcuResult(true, null, 'Коды не проверены');
      }
      return reply;
    } on Exception {
      return (bytes: null, status: 'Не удалось получить ответ');
    } finally {
      _finish(epoch);
    }
  }

  EcuClearPlan? plan({EcuAddress? only}) {
    if (!available || _link == null) return null;
    final items = <EcuAddress, EcuResult>{
      for (final e in results.entries)
        if ((only == null || e.key == only) && e.value.faults.isNotEmpty)
          e.key: e.value,
    };
    return items.isEmpty
        ? null
        : EcuClearPlan._(_link!, Map.unmodifiable(items));
  }

  String description(EcuAddress r, EcuFault fault) {
    final defs = catalogue.owners[r]!.lookup(fault, profile(r).id);
    if (defs.isEmpty) return 'Нет расшифровки в профиле';
    final d = defs.first;
    final prefix = d.code == fault.base ? 'По базовому коду. ' : '';
    final qualifier = d.source.startsWith('ESM ') ? ' (${d.source})' : '';
    return '$prefix${d.description}$qualifier';
  }

  String report() => [
    for (final e in results.entries) ...[
      '${catalogue.owners[e.key]!.name}   ${e.key.tx} → ${e.key.rx}   ${e.value.time.toLocal().toString().split(".").first}',
      e.value.codes == null
          ? '${e.value.mark.caption}. ${e.value.message}'
          : e.value.mark.caption,
      for (final d in e.value.faults)
        '${d.code}   ${d.label}   0x${ecuByte(d.rawStatus)}   ${description(e.key, d)}',
      ?outcomes[e.key],
      '',
    ],
  ].join('\n');

  /// Compare fresh DTC identities before *each* clear. No two addresses
  /// share an authorization. The transport also checks Park and zero speed.
  Future<void> clear(EcuClearPlan plan) async {
    if (!available ||
        !identical(plan.link, _link) ||
        plan.items.entries.any((e) => results[e.key] != e.value)) {
      return;
    }
    beforeClear = report();
    outcomes.clear();
    final epoch = _start(plan.items.length, clear: true);
    var verified = 0;
    try {
      for (final e in plan.items.entries) {
        if (!_alive(epoch)) return;
        final r = current = e.key;
        _changed();
        final now = await _check(r, epoch);
        if (!_alive(epoch)) return;
        results[r] = now;
        if (!setEquals(
          now.faults.map((d) => (d.code, d.status)).toSet(),
          e.value.faults.map((d) => (d.code, d.status)).toSet(),
        )) {
          outcomes[r] = 'Список изменился или недоступен. Сброс отменён.';
          notice = outcomes[r];
          return;
        }
        final ack = await session.ecuClear(r.tx, r.rx);
        if (!_alive(epoch)) return;
        if (ack.status.startsWith('Сброс отменён')) {
          outcomes[r] = ack.status;
          notice = ack.status;
          return;
        }
        final after = await _check(r, epoch);
        if (!_alive(epoch)) return;
        results[r] = after;
        final accepted = listEquals(ack.bytes, const [0x54]);
        if (!accepted) {
          outcomes[r] = 'Сброс не подтверждён. ${ack.status}';
        } else if (after.codes == null) {
          outcomes[r] = 'Команда принята. Повторное чтение недоступно.';
        } else if (after.faults.isNotEmpty) {
          outcomes[r] =
              'После сброса остались коды. Всего ${after.faults.length}.';
        } else {
          verified++;
          outcomes[r] = 'Сброс подтверждён. Кодов нет.';
        }
        done++;
      }
      notice = 'Сброс подтверждён без ошибок в $verified из $total блоков';
    } on Exception {
      if (_alive(epoch)) notice = 'Сброс прерван. Перепроверьте ошибки.';
    } finally {
      _finish(epoch);
    }
  }
}
