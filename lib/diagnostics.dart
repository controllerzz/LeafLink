import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'elm327.dart';
import 'glass.dart';
import 'session.dart';
import 'theme.dart';
import 'vin_privacy.dart';
import 'i18n.dart';

Future<void> showDiagnostics(
  BuildContext context,
  LeafSession session, {
  bool uds = false,
}) => Navigator.of(context)
    .push<void>(MaterialPageRoute(builder: (_) => _Diagnostics(session, uds)));

const _error = Color(0xffb52c25);
const _success = Color(0xff007965);
const _uds = Color(0xffb44300);
const _radio = Color(0xff1466c3);
const _mono = TextStyle(
  fontFamily: 'monospace',
  fontSize: 15,
  height: 1.5,
  color: ink,
);

String _time(DateTime stamp, {bool date = false}) {
  final t = stamp.toLocal();
  String pad(int n) => n.toString().padLeft(2, '0');
  final day = date ? '${pad(t.day)}.${pad(t.month)}.${t.year} ' : '';
  return '$day${pad(t.hour)}:${pad(t.minute)}:${pad(t.second)}.'
      '${t.millisecond.toString().padLeft(3, '0')}';
}

String _byteCount(int value) {
  final unit = switch (value % 100) {
    12 || 13 || 14 => 'байт',
    _ when value % 10 >= 2 && value % 10 <= 4 => 'байта',
    _ => 'байт',
  };
  return '$value $unit';
}

Future<void> _copy(BuildContext context, String text) async {
  String message;
  try {
    await Clipboard.setData(ClipboardData(text: text));
    message = 'Скопировано';
  } on PlatformException {
    message = 'Не удалось скопировать';
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(tr(message))));
  }
}

class _Diagnostics extends StatefulWidget {
  const _Diagnostics(this.session, this.uds);
  final LeafSession session;
  final bool uds;

  @override
  State<_Diagnostics> createState() => _DiagnosticsState();
}

class _DiagnosticsState extends State<_Diagnostics> {
  late int tab = widget.uds ? 1 : 0;

  @override
  void initState() {
    super.initState();
    widget.session.setUdsConsoleOpen(tab == 1);
  }

  @override
  void dispose() {
    widget.session.setUdsConsoleOpen(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    return Scaffold(
      appBar: AppBar(
        title: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(tr('Диагностика'), style: section),
        ),
        actions: [
          ListenableBuilder(
            listenable: s,
            builder: (_, _) {
              final online = s.phase == LinkPhase.connected && !s.recovering;
              final label = s.recovering
                  ? 'Переподключение'
                  : s.finding || s.phase == LinkPhase.connecting
                  ? 'Подключение'
                  : !online
                  ? 'Нет связи'
                  : s.wifiChosen
                  ? 'Wi-Fi'
                  : 'BLE';
              final color = online ? _success : muted;
              return Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Row(
                  children: [
                    Icon(
                      online
                          ? (s.wifiChosen
                                ? Icons.wifi
                                : Icons.bluetooth_connected)
                          : s.recovering
                          ? Icons.sync
                          : Icons.link_off,
                      size: 18,
                      color: color,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      tr(label),
                      style: smallText.copyWith(fontSize: 13, color: color),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: pageBounds(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GlassTabs(
                    labels: const ['Журнал', 'Запрос UDS'],
                    selected: tab,
                    changed: (index) {
                      FocusScope.of(context).unfocus();
                      s.setUdsConsoleOpen(index == 1);
                      setState(() => tab = index);
                    },
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: IndexedStack(
                      index: tab,
                      sizing: StackFit.expand,
                      children: [_Journal(s), _UdsPanel(s)],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Journal extends StatefulWidget {
  const _Journal(this.session);
  final LeafSession session;
  @override
  State<_Journal> createState() => _JournalState();
}

class _JournalState extends State<_Journal> {
  String source = 'Все';
  bool errorsOnly = false;
  // Freeze only the displayed rows. The session keeps recording new events.
  List<DiagnosticEntry>? paused;

  Future<void> _clear() async {
    final clear = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Очистить весь журнал?')),
        content: Text(tr('Поездки и замеры сохранятся.')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Отмена')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Очистить'), style: TextStyle(color: _error)),
          ),
        ],
      ),
    );
    if (!mounted || clear != true) return;
    setState(() => paused = null);
    widget.session.clearEvents();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.session.events,
    builder: (context, events, _) {
      final rows = (paused ?? events)
          .where(
            (e) =>
                (source == 'Все' || source == e.source) &&
                (!errorsOnly || e.isError),
          )
          .toList();
      final canCopy = rows.isNotEmpty;
      return Column(
        children: [
          Row(
            children: [
              Expanded(
                child: PopupMenuButton<String>(
                  tooltip: tr('Источник событий'),
                  initialValue: source,
                  onSelected: (s) => setState(() => source = s),
                  itemBuilder: (_) => [
                    for (final s in const [
                      'Все',
                      'BLE',
                      'Wi-Fi',
                      'UDS',
                      'ELM327',
                      'Связь',
                      'Поездка',
                    ])
                      PopupMenuItem(value: s, child: Text(tr(s))),
                  ],
                  child: SizedBox(
                    height: 48,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Row(
                        children: [
                          Text(
                            tr(source),
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          const Icon(Icons.expand_more_rounded, size: 20),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              TextButton(
                onPressed: () => setState(() => errorsOnly = !errorsOnly),
                style: TextButton.styleFrom(
                  foregroundColor: errorsOnly ? _error : muted,
                  backgroundColor: errorsOnly
                      ? _error.withValues(alpha: .09)
                      : null,
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                ),
                child: Semantics(
                  selected: errorsOnly,
                  child: Text(tr('Ошибки')),
                ),
              ),
              IconButton(
                tooltip: tr(
                  paused == null ? 'Приостановить показ' : 'Продолжить показ',
                ),
                icon: Icon(
                  paused == null
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                  color: paused == null ? ink : orange,
                ),
                onPressed: () => setState(() {
                  paused = paused == null ? List.of(events) : null;
                }),
              ),
              IconButton(
                tooltip: tr('Скопировать журнал'),
                icon: const Icon(Icons.copy_rounded, size: 20),
                onPressed: !canCopy
                    ? null
                    : () => _copy(
                        context,
                        [
                          for (final e in rows)
                            '${_time(e.time, date: true)}  ${e.source}  ${e.isError ? 'Ошибка  ' : ''}${e.message}',
                        ].join('\n'),
                      ),
              ),
              IconButton(
                tooltip: tr('Очистить журнал'),
                icon: const Icon(Icons.delete_outline_rounded, size: 22),
                onPressed: events.isEmpty && paused == null ? null : _clear,
              ),
            ],
          ),
          if (paused != null)
            Text(tr('Показ приостановлен. Запись идёт.'), style: smallText),
          const SizedBox(height: 6),
          Expanded(
            child: rows.isEmpty
                ? Center(
                    child: Text(
                      tr(errorsOnly ? 'Нет ошибок' : 'Нет событий'),
                      style: smallText,
                    ),
                  )
                : ListView.separated(
                    key: ValueKey((source, errorsOnly)),
                    padding: const EdgeInsets.only(bottom: 16),
                    itemCount: rows.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (_, i) => _EventRow(rows[rows.length - 1 - i]),
                  ),
          ),
        ],
      );
    },
  );
}

class _EventRow extends StatelessWidget {
  const _EventRow(this.event);
  final DiagnosticEntry event;

  @override
  Widget build(BuildContext context) {
    final e = event;
    final color = e.isError
        ? _error
        : switch (e.source) {
            'BLE' || 'Wi-Fi' => _radio,
            'UDS' => _uds,
            'Поездка' => _success,
            _ => muted,
          };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: e.isError ? const Color(0xfffff1ef) : Colors.white,
        border: Border.all(
          color: e.isError ? const Color(0xffffd6d1) : const Color(0xffede9e4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (e.isError) ...[
                Icon(
                  Icons.error_outline,
                  color: _error,
                  size: 17,
                  semanticLabel: tr('Ошибка'),
                ),
                const SizedBox(width: 4),
              ],
              Expanded(
                flex: 2,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    tr(e.source),
                    style: TextStyle(fontWeight: FontWeight.w700, color: color),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 5,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    tr(
                      _time(
                        e.time,
                        date: !DateUtils.isSameDay(
                          e.time.toLocal(),
                          DateTime.now(),
                        ),
                      ),
                    ),
                    style: smallText.copyWith(
                      fontSize: 12,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(tr(e.message), style: const TextStyle(fontSize: 14, color: ink)),
        ],
      ),
    );
  }
}

class _UdsPanel extends StatefulWidget {
  const _UdsPanel(this.session);
  final LeafSession session;
  @override
  State<_UdsPanel> createState() => _UdsPanelState();
}

class _UdsPanelState extends State<_UdsPanel> {
  static const presets = [
    ('79B', '7BB', '21 01'),
    ('797', '79A', '22 12 4F'),
    ('743', '763', '22 0E 01'),
  ];

  int preset = 0;
  var custom = ('', '', '');
  final tx = TextEditingController(text: presets.first.$1);
  final rx = TextEditingController(text: presets.first.$2);
  final request = TextEditingController(text: presets.first.$3);
  bool busy = false;
  bool _vinReply = false;
  String? failure, reply;
  int? length;
  DateTime? received;

  @override
  void dispose() {
    tx.dispose();
    rx.dispose();
    request.dispose();
    super.dispose();
  }

  void _reset() {
    failure = null;
    reply = null;
    _vinReply = false;
    length = null;
    received = null;
  }

  void _choose(int index) {
    if (busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      preset = index;
      final data = index < presets.length ? presets[index] : custom;
      tx.text = data.$1;
      rx.text = data.$2;
      request.text = data.$3;
      _reset();
    });
  }

  Future<void> _send() async {
    if (busy || !widget.session.canSendUds) return;
    FocusScope.of(context).unfocus();
    final UdsRequest query;
    try {
      query = UdsRequest.parse(tx.text, rx.text, request.text);
    } on FormatException catch (error) {
      setState(() {
        _reset();
        failure = error.message;
      });
      return;
    }
    setState(() {
      _reset();
      busy = true;
    });
    final result = await widget.session.sendUds(query);
    if (!mounted) return;
    setState(() {
      busy = false;
      received = DateTime.now();
      final bytes = result.bytes;
      if (bytes == null) {
        failure = result.status;
      } else {
        _vinReply = VinPrivacy.isVinRequest(query.request);
        length = bytes.length;
        reply = bytes
            .map((b) => b.toRadixString(16).padLeft(2, '0'))
            .join(' ')
            .toUpperCase();
      }
    });
  }

  Widget _field(
    String label,
    TextEditingController controller, {
    bool last = false,
  }) => TextField(
    key: ValueKey(label),
    controller: controller,
    enabled: !busy,
    autocorrect: false,
    enableSuggestions: false,
    textCapitalization: TextCapitalization.characters,
    textInputAction: last ? TextInputAction.done : TextInputAction.next,
    style: _mono,
    decoration: InputDecoration(
      labelText: tr(label),
      border: const OutlineInputBorder(),
    ),
    onChanged: (_) => setState(() {
      preset = presets.length;
      custom = (tx.text, rx.text, request.text);
      _reset();
    }),
  );

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final hideReply = _vinReply && VinPrivacy.hidden(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(2, 8, 2, 24),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        Text(tr('Блок управления'), style: section),
        const SizedBox(height: 10),
        GlassTabs(
          labels: const ['LBC', 'VCM', 'Панель', 'Свой'],
          selected: preset,
          changed: _choose,
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(child: _field('TX', tx)),
            const SizedBox(width: 12),
            Expanded(child: _field('RX', rx)),
          ],
        ),
        const SizedBox(height: 14),
        _field('Запрос HEX', request, last: true),
        const SizedBox(height: 10),
        Text(tr('Только чтение'), style: smallText),
        const Text('21 xx, 22 xx xx, 19 01 xx, 19 02 xx', style: _mono),
        const SizedBox(height: 14),
        ListenableBuilder(
          listenable: s,
          builder: (_, _) => Column(
            children: [
              action(
                busy ? 'Ожидание ответа' : 'Отправить',
                busy || !s.canSendUds ? null : _send,
              ),
              if (!busy && !s.canSendUds)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    tr(
                      s.recovering
                          ? 'Восстанавливаем связь'
                          : s.finding || s.phase == LinkPhase.connecting
                          ? 'Подключение'
                          : s.phase == LinkPhase.connected
                          ? 'Идёт опрос'
                          : 'Подключите адаптер',
                    ),
                    style: smallText,
                  ),
                ),
            ],
          ),
        ),
        if (reply != null || failure != null) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.fromLTRB(14, 8, 8, 14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: rule),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr(
                          length == null
                              ? 'Ошибка'
                              : 'Ответ, ${_byteCount(length!)}',
                        ),
                        style: section.copyWith(
                          fontSize: 17,
                          color: failure == null ? _success : _error,
                        ),
                      ),
                    ),
                    if (reply != null && !hideReply)
                      IconButton(
                        tooltip: tr('Скопировать ответ'),
                        icon: const Icon(Icons.copy_rounded, size: 20),
                        onPressed: () => _copy(context, reply!),
                      ),
                  ],
                ),
                if (received != null)
                  Text(tr(_time(received!)), style: smallText),
                const SizedBox(height: 5),
                if (_vinReply)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onDoubleTap: VinPrivacy.toggleOf(context),
                    child: hideReply
                        ? const VinMask(style: _mono)
                        : Text(tr(reply!), style: _mono),
                  )
                else
                  SelectableText(
                    tr(reply ?? failure!),
                    style: reply == null
                        ? const TextStyle(color: _error)
                        : _mono,
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
