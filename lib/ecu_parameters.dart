import 'dart:async';

import 'package:flutter/material.dart';

import 'ecu_parameter_data.dart';
import 'theme.dart';
import 'vin_privacy.dart';
import 'i18n.dart';

part 'ecu_table.dart';

typedef EcuParameterReader =
    Future<({List<int>? bytes, String status})> Function(String request);
typedef _Sample = ({List<int>? bytes, String status, DateTime? time});

enum _Mode { single, identity, live }

const _blue = Color(0xff1466b8);
const _warning = Color(0xffa65310);
const _muted = TextStyle(fontSize: 13, height: 1.3, color: muted);
const _tag = TextStyle(
  color: ink,
  fontSize: 13,
  fontWeight: FontWeight.w600,
  fontFeatures: [FontFeature.tabularFigures()],
);

const _idCommands = {
  '2183',
  '2184',
  '22F012',
  '22F187',
  '22F188',
  '22F18A',
  '22F18C',
  '22F191',
  '22F194',
  '22F195',
  '22F1A0',
  '22F1A1',
};

class EcuParameters extends StatefulWidget {
  const EcuParameters({
    super.key,
    required this.familyId,
    required this.profile,
    required this.read,
    this.identificationOnly = false,
    this.autoIdentify = false,
    this.link,
    this.adapterBusyLabel,
    this.identity,
    this.selectedRows,
    this.canRead,
    this.cancelPending,
  });
  final String familyId;
  final String profile;
  final EcuParameterReader? read;
  final bool identificationOnly;
  final bool autoIdentify;
  final Object? link;
  final String? adapterBusyLabel;
  final ({String request, List<int> data})? identity;

  // Indices in the immutable profile, never field labels or nonunique keys.
  final Set<int>? selectedRows;
  final bool Function()? canRead;
  final VoidCallback? cancelPending;
  @override
  State<EcuParameters> createState() => _EcuParametersState();
}

class _EcuParametersState extends State<EcuParameters>
    with WidgetsBindingObserver {
  final _query = TextEditingController();
  final _responses = <String, _Sample>{};
  final _localChecks = <int>{};
  final _indices = <EcuParameter, int>{};
  Set<int> get _checks => widget.selectedRows ?? _localChecks;
  bool get _id => widget.identificationOnly;
  List<EcuParameter>? _all;
  List<EcuParameter> _visible = [];
  List<EcuParameter> _table = [];
  List<EcuParameter> _requests = [];
  List<EcuParameter> _mainId = [];
  Iterable<EcuParameter> get _identityRows => _mainId.isNotEmpty
      ? _mainId
      : _all!.where((p) => p.readable && _idCommands.contains(p.command));
  bool _identityStarted = false;
  List<String> _categories = const [];
  String? _reading;
  String _filter = '';
  EcuParameter? _open;
  bool _failed = false;
  int _catalogueId = 0, _generation = 0;
  _Mode? _mode;
  bool get _busy => _mode != null || _reading != null;
  bool get _monitor => _table.isNotEmpty;
  bool get _running => _mode == _Mode.live;
  bool _front = true, _foreground = true;
  int _done = 0;
  Timer? _timer;
  DateTime? _last;

  @override
  void initState() {
    super.initState();
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _front = ModalRoute.isCurrentOf(context) ?? true;
    if (!_front && _busy) _stop();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground && _busy) setState(_stop);
    if (_foreground && _canAutoIdentify) _startIdentification();
  }

  @override
  void didUpdateWidget(EcuParameters oldWidget) {
    super.didUpdateWidget(oldWidget);
    final switched =
        widget.familyId != oldWidget.familyId ||
        widget.profile != oldWidget.profile ||
        widget.identificationOnly != oldWidget.identificationOnly;
    if (switched || !identical(widget.link, oldWidget.link)) {
      _stop();
      _identityStarted = false;
      _responses.clear();
      _reading = null;
      _last = null;
      _done = 0;
      if (_filter == 'read') _filter = '';
      _update();
    } else {
      if (widget.read == null && _mode != null) {
        // A tab switch may interrupt the initial read. Complete it on return,
        // but never restart after an explicit Stop.
        if (_mode == _Mode.identity) _identityStarted = false;
        _stop();
      }
      if (widget.identity != oldWidget.identity) {
        // The scanner keeps only its last probe. A full identification can
        // have several successful probes, each with its own fields.
        if (!_identityStarted) {
          final old = oldWidget.identity?.request;
          if (_responses[old]?.bytes != null) _responses.remove(old);
          _responses.remove(widget.identity?.request);
        }
        if (_filter == 'read') _update();
      }
    }
    if (switched) {
      _query.clear();
      _localChecks.clear();
      _indices.clear();
      _all = null;
      _visible = [];
      _mainId = [];
      _table = [];
      _categories = const [];
      _open = null;
      _filter = '';
      _failed = false;
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _stop();
    WidgetsBinding.instance.removeObserver(this);
    _query.dispose();
    super.dispose();
  }

  // Familiar driving and battery values precede the service records and
  // repeated network flags. Keep the order of the source within each group.
  int _priority(EcuParameter p) {
    if (_id) return p.priority;
    if (!p.readable) return 100;
    if (!p.hasDecoder) return 90;
    if (p.category != 'Параметр CONSULT') return 80;
    final common = switch (widget.familyId) {
      'HCM' => const [
        'PR2540',
        'PR2580',
        'PR2581',
        'PR2541',
        'PR2565',
        'ET01527',
        'PR2591',
        'ET01562',
        'ET01564',
        'ET01566',
      ],
      'Lithium_Battery_Control' => const [
        'PR4136',
        'PR4137',
        'PR4238',
        'PR4239',
        'PR4240',
        'PR4241',
        'PR4720',
        'PR4242',
        'ET00506',
      ],
      _ => const <String>[],
    };
    final n = common.indexOf(p.key);
    if (n >= 0) return n;
    if (p.command == '2182') return 60;
    return p.unit.isEmpty ? 40 : 30;
  }

  Future<void> _load() async {
    final id = ++_catalogueId;
    try {
      final rows = await loadEcuParameters(widget.familyId, widget.profile);
      if (!mounted || id != _catalogueId) return;
      final seen = <String>{};
      final list = <EcuParameter>[];
      for (final (index, p) in rows.indexed) {
        if (p.identification != _id) continue;
        if (_id && !seen.add(p.tableIdentity)) continue;
        _indices[p] = index;
        list.add(p);
      }
      list.sort((a, b) {
        final rank = _priority(a).compareTo(_priority(b));
        return rank == 0 ? _indices[a]!.compareTo(_indices[b]!) : rank;
      });
      setState(() {
        _all = list;
        if (_id) {
          _mainId = list
              .where(
                (p) =>
                    p.readable &&
                    p.hasDecoder &&
                    (_idCommands.contains(p.command) ||
                        p.englishTitle == 'VIN'),
              )
              .toList();
        }
        _categories = list.map((p) => p.category).toSet().toList();
        _update();
      });
    } catch (_) {
      if (mounted && id == _catalogueId) setState(() => _failed = true);
    }
  }

  _Sample? _sample(EcuParameter p) {
    final manual = _responses[p.command];
    if (manual != null) return manual;
    final id = widget.identity;
    if (!_id ||
        widget.link == null ||
        id == null ||
        id.request != p.command ||
        !p.positive(id.data)) {
      return null;
    }
    return (bytes: id.data, status: 'Из ответа блока', time: null);
  }

  bool _selected(EcuParameter p) => _checks.contains(_indices[p]);

  void _update() {
    final text = _query.text.trim();
    final list = _id && _filter.isEmpty && text.isEmpty && _mainId.isNotEmpty
        ? _mainId
        : _all ?? const <EcuParameter>[];
    _visible = [
      for (final p in list)
        if (switch (_filter) {
          '' || 'all' => true,
          'chosen' => _selected(p),
          'read' => _sample(p) != null,
          'supported' => p.hasDecoder,
          _ => p.category == _filter,
        })
          if (text.isEmpty || p.matches(text)) p,
    ];
  }

  void _expand(EcuParameter p) {
    FocusScope.of(context).unfocus();
    setState(() => _open = _open == p ? null : p);
  }

  void _filterRows({bool clear = false, String? filter}) {
    setState(() {
      _open = null;
      if (clear) _query.clear();
      if (filter != null) _filter = filter;
      _update();
    });
  }

  void _pause() => setState(_stop);

  void _toggle(EcuParameter p) {
    if (!p.readable) return;
    FocusScope.of(context).unfocus();
    setState(() {
      if (!_checks.add(_indices[p]!)) _checks.remove(_indices[p]);
      if (_filter == 'chosen') _update();
    });
  }

  void _selectMatches() {
    FocusScope.of(context).unfocus();
    setState(() {
      _checks.addAll(
        _visible.where((p) => p.readable).map((p) => _indices[p]!),
      );
    });
  }

  void _clearChecks() {
    FocusScope.of(context).unfocus();
    setState(() {
      _checks.clear();
      if (_filter == 'chosen') _filter = '';
      _update();
    });
  }

  void _stop() {
    ++_generation;
    _timer?.cancel();
    _timer = null;
    if (_mode != null && _reading != null) widget.cancelPending?.call();
    _mode = null;
  }

  void _edit() {
    setState(() {
      _stop();
      _table = [];
      _open = null;
      _update();
    });
  }

  void _showTable() {
    FocusScope.of(context).unfocus();
    _table = _all!.where((p) => p.readable && _selected(p)).toList();
    _start(_Mode.live, _table);
  }

  bool get _canAutoIdentify =>
      _id &&
      widget.autoIdentify &&
      !_identityStarted &&
      _all != null &&
      !_busy &&
      _front &&
      _foreground &&
      widget.link != null &&
      widget.read != null &&
      (widget.canRead?.call() ?? true);

  void _startIdentification() => _start(_Mode.identity, _identityRows);

  // The list of rows never changes under the user. Commands shared between
  // fields (such as all 96 cells) are sent just once per cycle.
  void _start(_Mode mode, Iterable<EcuParameter> rows) {
    if (_busy || widget.read == null || !_front || !_foreground) return;
    final seen = <String>{};
    final commands = [
      for (final p in rows)
        if (p.readable && seen.add(p.command)) p,
    ];
    if (commands.isEmpty) return;
    FocusScope.of(context).unfocus();
    final generation = ++_generation;
    setState(() {
      _requests = commands;
      _mode = mode;
      _done = 0;
      if (mode == _Mode.identity) {
        _identityStarted = true;
        _last = null;
      }
      if (mode == _Mode.live) {
        _open = null;
        _last = null;
        _responses.removeWhere((k, v) => seen.contains(k));
      }
    });
    unawaited(_cycle(generation));
  }

  Future<void> _cycle(int generation, [int start = 0]) async {
    if (!mounted || generation != _generation) return;
    if (start == 0) _done = 0;
    for (int i = start; i < _requests.length; i++) {
      if (!mounted || generation != _generation) return;
      if (!_front ||
          !_foreground ||
          widget.read == null ||
          !(widget.canRead?.call() ?? true)) {
        setState(_stop);
        return;
      }
      final p = _requests[i];
      final key = p.command;
      setState(() => _reading = key);
      String status;
      List<int>? bytes;
      try {
        final answer = await widget.read!(key);
        status = answer.status;
        if (answer.bytes case final data?) {
          if (p.positive(data)) {
            bytes = List<int>.unmodifiable(data);
          } else {
            status = 'Ответ не соответствует запросу';
          }
        } else if (status.trim().isEmpty) {
          status = 'Нет ответа';
        }
      } catch (_) {
        status = 'Ошибка чтения';
      }
      if (!mounted) return;
      if (generation != _generation) {
        // A cancelled serial transaction must reach its ELM prompt before
        // another read can start. Late data must not replace the frozen row.
        if (_mode == null && _reading == key) setState(() => _reading = null);
        return;
      }
      setState(() {
        _reading = null;
        _done = i + 1;
        _last = DateTime.now();
        _responses[key] = (bytes: bytes, status: status, time: _last);
        if (_filter == 'read' && !_monitor) _update();
      });
      if (_done % 6 == 0 && _done < _requests.length) {
        // Give the normal monitor a turn between batches, even on large ECUs.
        _timer = Timer(
          const Duration(milliseconds: 90),
          () => unawaited(_cycle(generation, i + 1)),
        );
        return;
      }
    }
    if (_running) {
      _timer = Timer(
        const Duration(milliseconds: 400),
        () => unawaited(_cycle(generation)),
      );
    } else {
      setState(() => _mode = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return Center(
        child: TextButton.icon(
          icon: const Icon(Icons.refresh_rounded),
          label: Text(tr('Загрузить справочник заново')),
          onPressed: () {
            setState(() => _failed = false);
            unawaited(_load());
          },
        ),
      );
    }
    if (_all == null) return const Center(child: CircularProgressIndicator());
    // Reading notifies the scanner synchronously. Wait until the route has
    // been built and recheck the link and selected tab before sending.
    if (_canAutoIdentify) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _canAutoIdentify) _startIdentification();
      });
    }
    return _panel(context);
  }
}
