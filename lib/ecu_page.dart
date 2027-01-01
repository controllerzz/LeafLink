import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'diagnostics.dart';
import 'ecu_catalogue.dart';
import 'ecu_dictionary.dart';
import 'ecu_map.dart';
import 'ecu_parameters.dart';
import 'ecu_scanner.dart';
import 'glass.dart';
import 'session.dart';
import 'settings.dart' show openAdapterSettings;
import 'theme.dart';
import 'vehicle_selector.dart';
import 'i18n.dart';

part 'ecu_details.dart';

const _red = Color(0xffba2729);
const _blue = Color(0xff1466b8);
const _bold = TextStyle(
  color: ink,
  fontWeight: FontWeight.w700,
  fontSize: 16,
  fontFeatures: [FontFeature.tabularFigures()],
);
Widget _fit(String text, TextStyle style) => FittedBox(
  fit: BoxFit.scaleDown,
  alignment: Alignment.centerLeft,
  child: Text(tr(text), style: style, maxLines: 1),
);
String _time(DateTime at) =>
    at.toLocal().toString().split(' ')[1].split('.')[0];
String _bus(EcuAddress r) => '${r.tx} → ${r.rx}';
Widget _card(Widget content) => Material(
  color: Colors.white,
  clipBehavior: Clip.antiAlias,
  borderRadius: BorderRadius.circular(20),
  child: content,
);

class EcuPage extends StatefulWidget {
  const EcuPage({super.key, required this.session, required this.active});
  final LeafSession session;
  final bool active;
  @override
  State<EcuPage> createState() => _EcuPageState();
}

class _EcuPageState extends State<EcuPage> {
  EcuScanner? _scanner;
  // Only selection indices. Measurements are always scoped to a live link.
  final _selectedRows = <(EcuAddress, String), Set<int>>{};
  LeafSession get s => widget.session;
  int _tab = 0;
  bool _failed = false, _loading = false;
  bool _found = false;
  bool _healthy = false;
  String _filter = '';
  final _query = TextEditingController();

  @override
  void initState() {
    super.initState();
    if (widget.active) _activate();
  }

  @override
  void didUpdateWidget(EcuPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active == oldWidget.active) return;
    if (widget.active) {
      _activate();
    } else {
      _scanner?.cancel(silent: true);
      s.setUdsConsoleOpen(false);
      FocusManager.instance.primaryFocus?.unfocus();
    }
  }

  void _activate() {
    s.setUdsConsoleOpen(true);
    if (_scanner == null && !_loading) unawaited(_load());
  }

  Future<void> _load() async {
    _loading = true;
    try {
      final cat = await EcuCatalogue.load();
      if (mounted) setState(() => _scanner = EcuScanner(s, cat));
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      _loading = false;
    }
  }

  @override
  void dispose() {
    if (widget.active) s.setUdsConsoleOpen(false);
    _scanner?.dispose();
    _query.dispose();
    super.dispose();
  }

  void _open(EcuFamily f, {EcuAddress? route}) {
    final scanner = _scanner!;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _Block(
          scanner: scanner,
          family: f,
          initial: route ?? scanner.firstAddress(f),
          selections: _selectedRows,
          showFaults: _tab == 2,
        ),
      ),
    );
  }

  Future<void> _menu(int i) async {
    final c = _scanner!;
    switch (i) {
      case 0:
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => EcuDictionary(catalogue: c.catalogue),
          ),
        );
      case 1:
        await showDiagnostics(context, s);
        if (mounted && widget.active) s.setUdsConsoleOpen(true);
      case 2:
        await _copy(context, c.report());
      case 3:
        if (c.beforeClear != null) await _copy(context, c.beforeClear!);
      case 4:
        await openAdapterSettings(context, s);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _scanner;
    if (!widget.active) return const SizedBox.shrink();
    if (c == null) {
      return Center(
        child: _failed
            ? TextButton(
                onPressed: () {
                  setState(() => _failed = false);
                  _activate();
                },
                child: Text(tr('Загрузить справочник заново')),
              )
            : const CircularProgressIndicator(),
      );
    }
    return ListenableBuilder(listenable: c, builder: (_, _) => _body(c));
  }

  Widget _body(EcuScanner c) {
    final all = c.catalogue.families;
    final marks = {for (final f in all) f.id: c.marker(f)};
    final count = all
        .where((f) => f.routes.any((a) => c.results[a]?.responded == true))
        .length;
    final waiting =
        s.finding ||
        s.phase == LinkPhase.connecting ||
        s.closing ||
        s.recovering;
    final vin = s.reading?.vin;
    final connected = c.link != null;
    final hintStyle = smallText.copyWith(fontSize: 13);
    final hint = s.onTrip
        ? 'Завершите поездку для сканирования'
        : waiting
        ? 'Подключение'
        : s.scanStatus == 'Нет связи по CAN'
        ? 'Нет связи по CAN'
        : !connected
        ? 'Нет связи с автомобилем'
        : vin == null
        ? 'Адаптер подключён'
        : null;
    final active = c.current;
    final bottom = glassInset(context) + 22;
    final rows = [
      for (final f in all)
        if ((!_healthy || marks[f.id]!.state == EcuMark.healthy) &&
            (!_found || f.routes.any((a) => c.results[a]?.responded == true)) &&
            '${f.short} ${f.name} ${tr(f.short)} ${tr(f.name)} ${f.id} ${f.profiles.map((p) => "${p.id} ${p.label}").join(" ")} ${f.routes.map(_bus).join(" ")}'
                .toLowerCase()
                .contains(_filter))
          f,
    ];
    final selected = _tab;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _fit('Блоки', section.copyWith(fontSize: 24)),
                    if (hint != null)
                      _fit(hint, hintStyle)
                    else
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: VehicleLabel(vin, style: hintStyle),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const ValueKey('ecu-action'),
                style: FilledButton.styleFrom(
                  backgroundColor: c.busy ? ink : orange,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  minimumSize: const Size(0, 43),
                ),
                onPressed: c.busy
                    ? () => c.cancel()
                    : c.available
                    ? () => c.scan()
                    : s.onTrip || (s.active && !waiting)
                    ? null
                    : () => openAdapterSettings(context, s),
                child: Text(
                  tr(
                    c.busy
                        ? 'Стоп'
                        : connected
                        ? 'Сканировать'
                        : waiting
                        ? 'Связь'
                        : s.onTrip
                        ? 'Поездка'
                        : 'Настройки',
                  ),
                  textScaler: MediaQuery.textScalerOf(context)
                      .clamp(maxScaleFactor: 1.15),
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
              ),
              PopupMenuButton<int>(
                tooltip: tr('Инструменты диагностики'),
                onSelected: _menu,
                icon: const Icon(Icons.more_horiz_rounded),
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 4,
                    enabled: !c.busy,
                    child: Text(tr('Адаптер ELM327')),
                  ),
                  PopupMenuItem(value: 0, child: Text(tr('Справочник DTC'))),
                  PopupMenuItem(
                    value: 1,
                    enabled: !c.busy,
                    child: Text(tr('Журнал и UDS')),
                  ),
                  if (c.results.isNotEmpty)
                    PopupMenuItem(
                      value: 2,
                      child: Text(tr('Копировать отчёт')),
                    ),
                  if (c.beforeClear != null)
                    PopupMenuItem(value: 3, child: Text(tr('Отчёт до сброса'))),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          GlassTabs(
            labels: const ['Схема', 'Список', 'Ошибки'],
            selected: selected,
            changed: (v) {
              FocusScope.of(context).unfocus();
              setState(() => _tab = v);
            },
          ),
          if (c.busy && c.total != 0) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(
              minHeight: 4,
              value: c.done / c.total,
              color: orange,
              backgroundColor: rule,
              borderRadius: BorderRadius.circular(8),
            ),
            _fit(
              '${c.clearing ? "Сброс" : "Опрос"}   ${c.done} из ${c.total}    ${active == null ? "" : c.catalogue.owners[active]!.short}',
              smallText,
            ),
          ],
          Expanded(
            child: ListView(
              key: ValueKey('ecu-tab-$selected'),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.only(top: 10, bottom: bottom),
              children: [
                if (selected != 1) ...[
                  Row(
                    children: [
                      _stat(
                        'Найдено',
                        c.results.isEmpty ? '—' : '$count',
                        _blue,
                        () => setState(() {
                          _found = count > 0;
                          _healthy = false;
                          _tab = 1;
                          _filter = '';
                          _query.clear();
                        }),
                      ),
                      const SizedBox(width: 7),
                      _stat(
                        'Без ошибок',
                        c.results.isEmpty
                            ? '—'
                            : '${marks.values.where((m) => m.state == EcuMark.healthy).length}',
                        EcuMark.healthy.color,
                        () => setState(() {
                          _healthy = c.results.isNotEmpty;
                          _found = false;
                          _filter = '';
                          _query.clear();
                          _tab = 1;
                        }),
                      ),
                      const SizedBox(width: 7),
                      _stat(
                        'Кодов DTC',
                        c.results.values.any((r) => r.codes != null)
                            ? '${c.faultCount}'
                            : '—',
                        c.hasFaults ? _red : ink,
                        () => setState(() => _tab = 2),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                ],
                if (c.notice != null && !c.busy)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      tr(c.notice!),
                      style: smallText,
                      textAlign: TextAlign.center,
                    ),
                  ),
                if (!connected && !waiting && !s.onTrip && s.message != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(tr(s.message!), style: smallText),
                  ),
                if (selected == 0) ...[
                  EcuMap(
                    items: marks.values.toList(),
                    onOpen: (id) => _open(all.firstWhere((f) => f.id == id)),
                  ),
                  const SizedBox(height: 10),
                  _dictionaryLink(context, c.catalogue),
                ],
                if (selected == 1) ...[
                  TextField(
                    controller: _query,
                    onChanged: (v) =>
                        setState(() => _filter = v.toLowerCase().trim()),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search_rounded),
                      hintText: tr('Блок, профиль или CAN'),
                      filled: true,
                      fillColor: Colors.white,
                      isDense: true,
                      suffixIcon: _filter.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.close),
                              onPressed: () => setState(() {
                                _filter = '';
                                _query.clear();
                              }),
                            ),
                    ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: _fit('В списке  ${rows.length}', smallText),
                      ),
                      FilterChip(
                        label: Text(
                          tr(_healthy ? 'Без ошибок' : 'Найдены  $count'),
                        ),
                        selected: _found || _healthy,
                        onSelected: (v) => setState(() {
                          _healthy = false;
                          _found = v;
                        }),
                      ),
                    ],
                  ),
                  if (rows.isEmpty)
                    Padding(
                      padding: EdgeInsets.all(20),
                      child: Text(
                        tr('Нет совпадений'),
                        textAlign: TextAlign.center,
                        style: smallText,
                      ),
                    ),
                  for (final f in rows) ...[
                    _blockRow(f, marks[f.id]!),
                    const SizedBox(height: 7),
                  ],
                ],
                if (selected == 2) ...[
                  if (c.hasFaults) _clearAction(context, c),
                  for (final r in c.results.keys)
                    if (c.results[r]!.faults.isNotEmpty ||
                        c.outcomes.containsKey(r))
                      _summary(c, r),
                  if (!c.hasFaults && !c.busy) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 18),
                      child: Text(
                        tr(
                          c.results.isEmpty
                              ? 'Сначала просканируйте блоки'
                              : c.results.values.every((r) => r.codes == null)
                              ? 'Списки ошибок не получены'
                              : 'В прочитанных списках ошибок нет',
                        ),
                        textAlign: TextAlign.center,
                        style: smallText,
                      ),
                    ),
                  ],
                  for (final r in c.results.keys)
                    if (c.results[r]!.mark == EcuMark.present &&
                        !c.outcomes.containsKey(r))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 7),
                        child: _blockRow(
                          c.catalogue.owners[r]!,
                          marks[c.catalogue.owners[r]!.id]!,
                          r: r,
                        ),
                      ),
                  if (c.beforeClear != null)
                    TextButton.icon(
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      onPressed: () => _menu(3),
                      label: Text(tr('Отчёт до сброса')),
                    ),
                  _dictionaryLink(context, c.catalogue),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _stat(String label, String value, Color color, VoidCallback tap) =>
      Expanded(
        child: _card(
          InkWell(
            onTap: tap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _fit(label, smallText.copyWith(fontSize: 13)),
                  _fit(value, _bold.copyWith(fontSize: 23, color: color)),
                ],
              ),
            ),
          ),
        ),
      );

  Widget _blockRow(EcuFamily f, EcuMarker m, {EcuAddress? r}) {
    final state = r == null ? m.state : EcuMark.present;
    return _card(
      ListTile(
        key: ValueKey('ecu-row-${f.id}-${r?.tx ?? "all"}'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        leading: Icon(state.icon, color: state.color),
        horizontalTitleGap: 9,
        minLeadingWidth: 20,
        title: Text(tr(f.name), style: _bold.copyWith(fontSize: 15)),
        subtitle: Text(
          tr(
            '${state.caption}${state == EcuMark.fault ? " (${m.faults})" : ""}   ${r == null ? f.routes.map((a) => a.tx).join(" / ") : r.tx}',
          ),
          style: smallText.copyWith(color: state.color, fontSize: 13),
        ),
        trailing: const Icon(Icons.chevron_right_rounded, size: 20),
        onTap: () => _open(f, route: r),
      ),
    );
  }

  Widget _summary(EcuScanner c, EcuAddress r) {
    final f = c.catalogue.owners[r]!;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: _card(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              title: Text(tr(f.name), style: _bold),
              subtitle: Text(tr(_bus(r)), style: smallText),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => _open(f, route: r),
            ),
            if (c.outcomes[r] case final outcome?)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                child: Text(tr(outcome), style: smallText),
              ),
            for (final fault in c.results[r]!.faults) ...[
              line,
              _fault(c, r, fault),
            ],
          ],
        ),
      ),
    );
  }
}

Future<void> _copy(BuildContext context, String report) async {
  try {
    await Clipboard.setData(ClipboardData(text: report));
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr('Отчёт скопирован'))));
    }
  } on PlatformException {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Не удалось скопировать отчёт'))),
      );
    }
  }
}
