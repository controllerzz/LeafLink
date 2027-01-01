import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'adapter_link.dart';
import 'battery_run.dart';
import 'diagnostics.dart';
import 'elm327.dart';
import 'glass.dart';
import 'i18n.dart';
import 'session.dart';
import 'theme.dart';

Future<void> openAdapterSettings(
  BuildContext context,
  LeafSession session,
) async {
  session.settingsOpen(true);
  try {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => AdapterSheet(session: session),
    );
  } finally {
    session.settingsOpen(false);
  }
}

class AdapterConnectButton extends StatelessWidget {
  const AdapterConnectButton({
    super.key,
    required this.session,
    this.connect,
    this.searching = false,
  });
  final LeafSession session;
  final VoidCallback? connect;
  final bool searching;

  @override
  Widget build(BuildContext context) {
    final s = session;
    if (s.closing) return action('Отключение', null);
    final trying = s.finding || s.phase == LinkPhase.connecting;
    if (s.phase == LinkPhase.connected) {
      return action('Отключиться', s.disconnectAdapter);
    }
    if (trying || s.recovering || s.waitingForAdapter) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!trying)
            action(
              'Подключить сейчас',
              searching ? null : connect ?? s.connectSaved,
            )
          else
            Text(
              tr(
                s.recovering
                    ? 'Восстанавливаем связь'
                    : s.finding
                    ? 'Поиск адаптера'
                    : 'Подключение',
              ),
              style: smallText,
              textAlign: TextAlign.center,
            ),
          TextButton(
            onPressed: s.disconnectAdapter,
            child: Text(tr('Остановить попытки')),
          ),
        ],
      );
    }
    return action('Подключиться', searching ? null : connect ?? s.connectSaved);
  }
}

class IsolationPicker extends StatelessWidget {
  const IsolationPicker({super.key, required this.session});
  final LeafSession session;

  @override
  Widget build(BuildContext context) {
    final current = session.reading;
    final selected = current?.isolationSource ?? session.isolationSource;
    final locked =
        session.closing ||
        current?.kind.recording == true ||
        (session.active &&
            (session.phase != LinkPhase.connected ||
                current?.kind != RunKind.scan));
    if (locked) {
      return ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.lock_outline),
        title: Text(tr('Изоляция, ${selected.label}')),
        subtitle: current?.kind.recording == true
            ? Text(
                tr('Источник фиксируется на время записи.'),
                style: smallText,
              )
            : null,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('Источник замера изоляции'), style: smallText),
        const SizedBox(height: 6),
        GlassTabs(
          labels: [for (final source in IsolationSource.values) source.label],
          selected: selected.index,
          changed: (index) =>
              session.selectIsolationSource(IsolationSource.values[index]),
        ),
      ],
    );
  }
}

class AdapterSheet extends StatefulWidget {
  const AdapterSheet({super.key, required this.session});
  final LeafSession session;

  @override
  State<AdapterSheet> createState() => _AdapterSheetState();
}

class _AdapterSheetState extends State<AdapterSheet> {
  late bool ble = !widget.session.wifiChosen;
  late BleDevice? selected = widget.session.savedDevice;
  final wifiForm = GlobalKey<FormState>();
  late final host = TextEditingController(text: widget.session.host);
  late final port = TextEditingController(text: widget.session.port.toString());
  List<BleDevice>? nearby;
  bool searching = false;
  bool changing = false;
  String? hint;

  @override
  void dispose() {
    if (searching) unawaited(closeRadio());
    host.dispose();
    port.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    if (searching ||
        widget.session.finding ||
        widget.session.active ||
        widget.session.closing ||
        widget.session.recovering ||
        widget.session.tripPaused) {
      return;
    }
    setState(() {
      searching = true;
      hint = null;
      nearby = [];
    });
    try {
      final devices = await discoverBle();
      if (!mounted) return;
      nearby = devices;
      if (devices.isEmpty) {
        hint = 'Устройства не найдены.';
      } else if (!devices.any((d) => isObdName(d.name))) {
        hint = 'OBD-адаптеры не найдены';
      }
    } on ElmException catch (e) {
      hint = switch (e.code) {
        ElmError.bleOff => 'Включите Bluetooth.',
        ElmError.bleDenied => 'Разрешите Bluetooth в настройках телефона.',
        ElmError.bleUnsupported => 'Bluetooth LE недоступен.',
        _ => 'Поиск прерван.',
      };
    } finally {
      if (mounted) setState(() => searching = false);
    }
  }

  // The native scan owns the same radio as the ELM. Release the old
  // connection and its outstanding requests before starting another scan.
  Future<void> _changeLink({required bool reconnect}) async {
    final s = widget.session;
    if (changing || searching || s.closing || (!reconnect && s.onTrip)) return;
    setState(() => changing = true);
    try {
      await s.disconnectAdapter();
      if (!mounted || s.closing || s.active || s.finding) return;
      setState(() {
        ble = !reconnect || !s.wifiChosen;
        selected = s.savedDevice;
        nearby = null;
        hint = null;
      });
    } finally {
      if (mounted) setState(() => changing = false);
    }
    if (reconnect) {
      await s.connectSaved(onlySelected: true);
    } else if (!s.onTrip) {
      await _search();
    }
  }

  bool _apply() {
    final s = widget.session;
    if (searching ||
        s.finding ||
        s.active ||
        s.closing ||
        s.recovering ||
        s.tripPaused) {
      return false;
    }
    if (ble) {
      s.chooseAdapter(via: selected);
    } else {
      if (wifiForm.currentState?.validate() != true) return false;
      s.chooseAdapter(
        address: host.text.trim(),
        number: int.parse(port.text.trim()),
      );
    }
    return true;
  }

  void _save() {
    if (_apply()) Navigator.of(context).pop();
  }

  Future<void> _connect() async {
    final s = widget.session;
    if (changing || searching) return;
    if (!s.recovering && !s.tripPaused && !_apply()) return;
    await s.connectSaved(onlySelected: !ble || selected != null || s.onTrip);
    if (mounted &&
        ModalRoute.of(context)?.isCurrent == true &&
        s.phase == LinkPhase.connected) {
      Navigator.of(context).pop();
    }
  }

  Widget _choice(BleDevice? device, {bool detected = false}) {
    final checked = device?.id == selected?.id;
    final id = device?.id ?? '';
    final suffix = id.length > 4 ? id.substring(id.length - 4) : id;
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      selected: checked,
      title: Text(
        tr(device?.name ?? 'Автовыбор Bluetooth'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
      subtitle: device == null
          ? null
          : Text(
              detected
                  ? tr('#$suffix, ${device.rssi} дБм')
                  : "${tr('Сохранённый')}  #$suffix",
              style: smallText,
            ),
      trailing: Icon(
        checked ? Icons.check_circle : Icons.circle_outlined,
        color: checked ? orange : muted,
      ),
      onTap: () => setState(() => selected = device),
    );
  }

  List<Widget> _devices() {
    final saved = widget.session.savedDevice;
    final found = nearby ?? widget.session.nearbyAdapters;
    final pinned = <String, BleDevice>{
      for (final d in [?saved, ?selected]) d.id: d,
    };
    final detected = {for (final d in found) d.id: d};
    final others = found.where(
      (d) => !pinned.containsKey(d.id) && !isObdName(d.name),
    );
    return [
      _choice(null),
      for (final d in pinned.values)
        _choice(detected[d.id] ?? d, detected: detected.containsKey(d.id)),
      TextButton.icon(
        onPressed: searching ? null : _search,
        icon: searching
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.bluetooth_searching),
        label: Text(tr(searching ? 'Поиск…' : 'Найти по Bluetooth')),
      ),
      if (hint != null) Text(tr(hint!), style: smallText),
      for (final d in found)
        if (isObdName(d.name) && !pinned.containsKey(d.id))
          _choice(d, detected: true),
      if (others.isNotEmpty)
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text(tr('Другие устройства')),
          children: [for (final d in others) _choice(d, detected: true)],
        ),
    ];
  }

  Widget _linkActions(LeafSession s) {
    final connected = s.phase == LinkPhase.connected;
    final canChange =
        !s.onTrip && !s.closing && (s.active || s.finding || s.recovering);
    Widget option(String label, IconData icon, bool reconnect) => Expanded(
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          foregroundColor: ink,
          side: const BorderSide(color: rule),
          minimumSize: const Size(0, 46),
          padding: const EdgeInsets.symmetric(horizontal: 8),
        ),
        onPressed: changing || searching
            ? null
            : () => _changeLink(reconnect: reconnect),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            children: [
              Icon(icon, size: 18),
              const SizedBox(width: 5),
              Text(tr(label)),
            ],
          ),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (connected || canChange) ...[
          Row(
            children: [
              if (canChange)
                option('Сменить адаптер', Icons.swap_horiz_rounded, false),
              if (connected && canChange) const SizedBox(width: 8),
              if (connected)
                option('Переподключиться', Icons.refresh_rounded, true),
            ],
          ),
          const SizedBox(height: 8),
        ],
        AdapterConnectButton(
          session: s,
          searching: searching || changing,
          connect: _connect,
        ),
      ],
    );
  }

  // Match ElmClient's local IPv4 ranges without opening a socket.
  String? _validateAddress(String? input) {
    final value = input?.trim() ?? '';
    final ip = InternetAddress.tryParse(value);
    if (ip == null ||
        ip.type != InternetAddressType.IPv4 ||
        ip.rawAddress.join('.') != value) {
      return tr('Нужен IPv4-адрес');
    }
    final a = ip.rawAddress[0], b = ip.rawAddress[1];
    if (a == 10 ||
        a == 127 ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && b == 168) ||
        (a == 169 && b == 254)) {
      return null;
    }
    return tr('Нужен локальный IP');
  }

  String? _validatePort(String? input) {
    final value = input?.trim() ?? '';
    if (RegExp(r'^[0-9]{1,5}$').hasMatch(value)) {
      final number = int.parse(value);
      if (number >= 1 && number <= 65535) return null;
    }
    return '1…65535';
  }

  Widget _wifi() => Form(
    key: wifiForm,
    autovalidateMode: AutovalidateMode.onUserInteraction,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 2,
            child: TextFormField(
              controller: host,
              keyboardType: TextInputType.url,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.next,
              validator: _validateAddress,
              decoration: InputDecoration(
                labelText: tr('IP-адрес'),
                border: OutlineInputBorder(),
                errorMaxLines: 2,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextFormField(
              controller: port,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.done,
              validator: _validatePort,
              decoration: InputDecoration(
                labelText: tr('Порт'),
                border: OutlineInputBorder(),
                errorMaxLines: 2,
              ),
            ),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    return AnimatedBuilder(
      animation: Listenable.merge([s, LeafLanguage.current]),
      builder: (context, _) {
        final locked =
            s.finding || s.active || s.closing || s.recovering || s.tripPaused;
        final canMissing =
            s.phase == LinkPhase.connected &&
            s.scanStatus == 'Нет связи по CAN';
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              20,
              0,
              20,
              16 + MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(tr('Адаптер ELM327'), style: section)),
                    IconButton(
                      tooltip: tr('Закрыть'),
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (locked)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      s.wifiChosen
                          ? Icons.wifi_rounded
                          : Icons.bluetooth_rounded,
                      color: canMissing ? orange : muted,
                    ),
                    title: Text(
                      tr(
                        s.finding
                            ? 'Поиск адаптера'
                            : s.wifiChosen
                            ? '${s.host}:${s.port}'
                            : s.device?.name ?? 'Bluetooth LE',
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      tr(
                        s.tripPaused
                            ? 'Для продолжения нужен тот же адаптер.'
                            : canMissing
                            ? 'Нет связи по CAN'
                            : s.phase == LinkPhase.connected
                            ? 'Подключено'
                            : s.closing
                            ? 'Отключение'
                            : 'Подключение',
                      ),
                      style: canMissing
                          ? smallText.copyWith(color: const Color(0xffad4500))
                          : smallText,
                    ),
                  ),
                if (!s.active && s.message != null && !s.finding)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(tr(s.message!), style: smallText),
                  ),
                _linkActions(s),
                if (s.onTrip && !s.closing)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      tr(
                        s.tripPaused
                            ? 'Поездка на паузе'
                            : 'Отключение приостановит поездку',
                      ),
                      style: smallText,
                    ),
                  ),
                if (!locked) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(value: true, label: Text('Bluetooth LE')),
                        ButtonSegment(value: false, label: Text('Wi-Fi')),
                      ],
                      selected: {ble},
                      showSelectedIcon: false,
                      onSelectionChanged: searching
                          ? null
                          : (v) {
                              FocusScope.of(context).unfocus();
                              setState(() => ble = v.first);
                            },
                    ),
                  ),
                  if (ble) ..._devices() else _wifi(),
                ],
                const SizedBox(height: 10),
                line,
                Row(
                  children: [
                    const Icon(Icons.language_rounded, color: muted, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: GlassTabs(
                        labels: const ['English', 'Русский'],
                        selected: LeafLanguage.isEnglish ? 0 : 1,
                        changed: (index) async {
                          final saved = await LeafLanguage.choose(
                            LeafLanguage.locales[index],
                            s.log?.directory,
                          );
                          if (context.mounted && !saved) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(tr('Не удалось сохранить язык')),
                              ),
                            );
                          }
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Автоподключение')),
                  subtitle: s.autoConnect
                      ? Text(tr('Wi-Fi и Bluetooth LE'), style: smallText)
                      : null,
                  activeTrackColor: orange,
                  value: s.autoConnect,
                  onChanged:
                      s.finding || s.closing || s.phase == LinkPhase.connecting
                      ? null
                      : s.enableAuto,
                ),
                IsolationPicker(session: s),
                const SizedBox(height: 12),
                Row(
                  children: [
                    for (final uds in [false, true]) ...[
                      if (uds) const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 46),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            side: const BorderSide(color: rule),
                            backgroundColor: Colors.white,
                            foregroundColor: ink,
                          ),
                          onPressed: searching
                              ? null
                              : () => showDiagnostics(context, s, uds: uds),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              children: [
                                Icon(
                                  uds
                                      ? Icons.terminal_rounded
                                      : Icons.receipt_long_rounded,
                                  color: orange,
                                  size: 19,
                                ),
                                const SizedBox(width: 6),
                                Text(tr(uds ? 'Запрос UDS' : 'Журнал')),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                if (s.adapterReport.isNotEmpty)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(
                      Icons.fact_check_outlined,
                      color: orange,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    title: Text(tr('Отчёт подключения')),
                    onTap: searching
                        ? null
                        : () => showAdapterReport(context, s),
                  ),
                if (!locked) ...[
                  const SizedBox(height: 10),
                  Center(
                    child: TextButton(
                      onPressed: searching ? null : _save,
                      child: Text(tr('Сохранить')),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

Future<void> showAdapterReport(BuildContext context, LeafSession session) =>
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AppBar(title: Text(tr('Отчёт подключения'), style: section)),
          body: SafeArea(
            child: AnimatedBuilder(
              animation: session,
              builder: (context, _) {
                final report = session.adapterReport;
                return ListView(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 30),
                  children: [
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(
                        Icons.receipt_long_rounded,
                        color: orange,
                      ),
                      title: Text(tr('Журнал')),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => showDiagnostics(context, session),
                    ),
                    action(
                      'Скопировать отчёт',
                      report.isEmpty
                          ? null
                          : () async {
                              String text;
                              try {
                                await Clipboard.setData(
                                  ClipboardData(text: report),
                                );
                                text = 'Отчёт скопирован';
                              } on PlatformException {
                                text = 'Не удалось скопировать отчёт';
                              }
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(tr(text))),
                                );
                              }
                            },
                    ),
                    const SizedBox(height: 20),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: rule),
                      ),
                      child: SelectableText(
                        tr(report),
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 14,
                          height: 1.55,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
