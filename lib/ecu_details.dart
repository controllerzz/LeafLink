part of 'ecu_page.dart';

Widget _dictionaryLink(
  BuildContext context,
  EcuCatalogue cat, {
  EcuFamily? family,
  String? profile,
}) => _card(
  ListTile(
    leading: const Icon(Icons.menu_book_rounded, color: _blue),
    title: Text(tr('Справочник DTC'), style: _bold),
    subtitle: Text(
      tr(
        family == null
            ? 'Все системы ZE1'
            : '${family.short}   Профиль $profile',
      ),
      style: smallText,
    ),
    trailing: const Icon(Icons.chevron_right_rounded),
    onTap: () => Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) =>
            EcuDictionary(catalogue: cat, family: family, profile: profile),
      ),
    ),
  ),
);

Widget _clearAction(
  BuildContext context,
  EcuScanner c, {
  EcuAddress? only,
  VoidCallback? clearOne,
}) {
  final all = only == null;
  return Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: OutlinedButton.icon(
      key: ValueKey(all ? 'clear-all' : 'clear-one'),
      icon: const Icon(Icons.delete_outline_rounded, size: 20),
      onPressed: c.available
          ? clearOne ?? () => _confirmClear(context, c, only)
          : null,
      style: OutlinedButton.styleFrom(
        foregroundColor: _red,
        minimumSize: const Size(0, 46),
        side: BorderSide(color: _red.withValues(alpha: .28)),
      ),
      label: Text(
        tr(all ? 'Сбросить все ошибки' : 'Сбросить ошибки блока'),
        textAlign: TextAlign.center,
      ),
    ),
  );
}

Future<void> _confirmClear(
  BuildContext context,
  EcuScanner c,
  EcuAddress? r,
) async {
  final plan = c.plan(only: r);
  if (plan == null) return;
  final names = [
    for (final a in plan.items.keys)
      '${c.catalogue.owners[a]!.short} (${a.tx})',
  ];
  final confirmed = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      scrollable: true,
      title: Text(tr('Сбросить ошибки?')),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            tr('Блоков  ${names.length}     Кодов  ${plan.count}'),
            style: _bold,
          ),
          const SizedBox(height: 8),
          Text(tr(names.join(', ')), style: smallText),
          const SizedBox(height: 12),
          Text(
            tr(
              'Остановите автомобиль и включите P. Блоки могут удалить все сохранённые коды и стоп-кадры. Причина неисправности останется.',
            ),
          ),
          TextButton.icon(
            onPressed: () => _copy(ctx, c.report()),
            icon: const Icon(Icons.copy_rounded, size: 18),
            label: Text(tr('Скопировать отчёт')),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(tr('Отмена')),
        ),
        FilledButton(
          key: const ValueKey('confirm-ecu-clear'),
          onPressed: () => Navigator.pop(ctx, true),
          style: FilledButton.styleFrom(backgroundColor: _red),
          child: Text(tr('Сбросить')),
        ),
      ],
    ),
  );
  if (!context.mounted || confirmed != true) return;
  if (!identical(c.link, plan.link) || !c.available) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tr('Связь изменилась. Повторите проверку.'))),
    );
    return;
  }
  await c.clear(plan);
}

Widget _fault(EcuScanner c, EcuAddress r, EcuFault fault) {
  final defs = c.catalogue.owners[r]!.lookup(fault, c.profile(r).id);
  return ExpansionTile(
    key: ValueKey((r, fault.code)),
    expandedAlignment: Alignment.centerLeft,
    expandedCrossAxisAlignment: CrossAxisAlignment.start,
    tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
    childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
    title: Wrap(
      spacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(tr(fault.code), style: _bold.copyWith(color: _red)),
        Text(
          tr(fault.label),
          style: smallText.copyWith(
            fontSize: 13,
            color: fault.active ? _red : muted,
          ),
        ),
      ],
    ),
    subtitle: Text(
      tr(c.description(r, fault)),
      style: const TextStyle(color: ink, height: 1.3, fontSize: 15),
    ),
    children: [
      Text(
        tr(
          'Статус  ${ecuByte(fault.rawStatus)}    Маска  ${ecuByte(fault.supported)}    FTB  ${ecuByte(fault.subtype)}',
        ),
        style: smallText,
      ),
      Text(tr(fault.flags.join(', ')), style: smallText),
      for (final d in defs) ...[
        const Divider(height: 18, color: rule),
        Text(
          tr('${d.source}   ${d.code}'),
          style: _bold.copyWith(fontSize: 13, color: _blue),
        ),
        Text(
          tr(d.description),
          style: const TextStyle(fontSize: 15, color: ink),
        ),
        if (d.english.isNotEmpty && d.english != d.description)
          Text(tr(d.english), style: smallText),
        if (d.detail.isNotEmpty)
          SelectableText(tr(d.detail), style: smallText.copyWith(fontSize: 12)),
      ],
    ],
  );
}

class _Block extends StatefulWidget {
  const _Block({
    required this.scanner,
    required this.family,
    required this.initial,
    required this.selections,
    required this.showFaults,
  });
  final EcuScanner scanner;
  final EcuFamily family;
  final EcuAddress initial;
  final bool showFaults;
  final Map<(EcuAddress, String), Set<int>> selections;
  @override
  State<_Block> createState() => _BlockState();
}

class _BlockState extends State<_Block> {
  EcuScanner get c => widget.scanner;
  EcuFamily get f => widget.family;
  late EcuAddress r = widget.initial;
  late int _tab = widget.showFaults ? 2 : 0;
  bool _requested = false;
  Future<void> _single(Future<void> Function() work) async {
    if (c.busy) return;
    _requested = true;
    try {
      await work();
    } finally {
      _requested = false;
    }
  }

  @override
  void dispose() {
    if (_requested) c.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (_, _) {
      final variants = f.variants(r);
      final profile = c.profile(r);
      final result = c.results[r];
      final state = result?.mark ?? EcuMark.unknown;
      final allow = c.link != null && (!c.busy || c.total == 0);
      final compact =
          MediaQuery.sizeOf(context).height -
              MediaQuery.viewInsetsOf(context).bottom <
          410;
      final route = r;
      final link = c.link;
      Widget panel({required bool identification}) {
        final tab = identification ? 0 : 1;
        return EcuParameters(
          key: ValueKey((route, tab, profile.id)),
          familyId: f.id,
          profile: profile.id,
          identificationOnly: identification,
          autoIdentify: identification,
          identity: identification ? c.identities[route] : null,
          link: link,
          adapterBusyLabel: link != null && !allow
              ? c.clearing
                    ? 'Идёт сброс ошибок'
                    : 'Идёт опрос блоков'
              : null,
          selectedRows: identification
              ? null
              : widget.selections.putIfAbsent((
                  route,
                  profile.id,
                ), () => <int>{}),
          canRead: () =>
              mounted &&
              _tab == tab &&
              route == r &&
              identical(link, c.link) &&
              identical(link, c.session.diagnosticLink) &&
              c.profile(route).id == profile.id &&
              c.available,
          cancelPending: () {
            if (identical(link, c.link) && c.busy && c.total == 0) {
              c.session.cancelEcuOperation();
            }
          },
          read: allow && _tab == tab ? (cmd) => c.read(route, cmd) : null,
        );
      }

      return Scaffold(
        backgroundColor: paper,
        appBar: AppBar(
          titleSpacing: 0,
          title: _fit(f.short, section),
          centerTitle: true,
          actions: [
            IconButton(
              tooltip: tr('Справочник DTC'),
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => EcuDictionary(
                    catalogue: c.catalogue,
                    family: f,
                    profile: profile.id,
                  ),
                ),
              ),
              icon: const Icon(Icons.menu_book_outlined),
            ),
          ],
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: pageBounds(context),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!compact)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 7),
                      child: _card(
                        Padding(
                          padding: const EdgeInsets.fromLTRB(13, 10, 13, 1),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    state.icon,
                                    color: state.color,
                                    size: 19,
                                  ),
                                  const SizedBox(width: 7),
                                  Expanded(
                                    child: Text(
                                      tr(f.name),
                                      style: _bold.copyWith(fontSize: 15),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                              Row(
                                children: [
                                  Expanded(
                                    flex: 5,
                                    child: _choice<EcuAddress>(
                                      'Адрес блока',
                                      r,
                                      f.routes,
                                      _bus,
                                      (v) => setState(() => r = v),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    flex: 5,
                                    child: _choice<EcuProfile>(
                                      'Профиль CONSULT',
                                      profile,
                                      variants,
                                      (v) => 'Профиль ${v.id}',
                                      (v) => c.useProfile(r, v.id),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: GlassTabs(
                      labels: const ['Идентификация', 'Параметры', 'Ошибки'],
                      weights: const [44, 32, 24],
                      selected: _tab,
                      changed: (i) {
                        FocusScope.of(context).unfocus();
                        setState(() => _tab = i);
                      },
                    ),
                  ),
                  if (c.busy && c.total != 0)
                    const LinearProgressIndicator(minHeight: 3, color: orange),
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // Keep the identification results for this open block.
                        // Only the visible panel gets access to the reader.
                        Visibility(
                          visible: _tab == 0,
                          maintainState: true,
                          child: panel(identification: true),
                        ),
                        if (_tab == 1) panel(identification: false),
                        if (_tab == 2) _faults(result, profile),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _choice<T>(
    String tooltip,
    T value,
    List<T> options,
    String Function(T) label,
    ValueChanged<T> select,
  ) {
    final canPick = options.length > 1;
    final content = SizedBox(
      height: 43,
      child: Row(
        children: [
          Expanded(
            child: _fit(
              label(value),
              _bold.copyWith(fontSize: 13, color: canPick ? _blue : muted),
            ),
          ),
          if (canPick)
            const Icon(Icons.expand_more_rounded, color: _blue, size: 16),
        ],
      ),
    );
    if (!canPick) return content;
    return PopupMenuButton<T>(
      tooltip: tr(tooltip),
      enabled: !c.busy,
      initialValue: value,
      onSelected: select,
      itemBuilder: (_) => [
        for (final v in options)
          PopupMenuItem(value: v, child: Text(tr(label(v)))),
      ],
      child: content,
    );
  }

  Widget _faults(EcuResult? result, EcuProfile p) {
    final mark = result?.mark ?? EcuMark.unknown;
    final codes = result?.codes;
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 30),
      children: [
        _card(
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  tr(
                    codes == null
                        ? mark.caption
                        : codes.faults.isEmpty
                        ? 'Кодов ошибок нет'
                        : 'Кодов ошибок  ${codes.faults.length}',
                  ),
                  style: _bold.copyWith(color: mark.color, fontSize: 18),
                ),
                if (result != null)
                  Text(
                    tr('${_time(result.time)}   ${_bus(r)}'),
                    style: smallText,
                  ),
                if (codes == null && result != null)
                  Text(tr(result.message), style: smallText),
                if (codes != null && codes.incomplete > 0)
                  Text(
                    tr('Проверок без результата  ${codes.incomplete}'),
                    style: smallText,
                  ),
                if (c.outcomes[r] case final outcome?)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      tr(outcome),
                      style: _bold.copyWith(fontSize: 14),
                    ),
                  ),
                const SizedBox(height: 12),
                if (c.busy)
                  OutlinedButton(
                    onPressed: c.cancel,
                    child: Text(tr('Остановить')),
                  )
                else if (c.link != null)
                  action(
                    'Прочитать ошибки',
                    c.available ? () => _single(() => c.scan(only: r)) : null,
                  )
                else if (c.session.onTrip)
                  Text(tr('Проверка доступна после поездки'), style: smallText)
                else
                  action(
                    'Настройки',
                    c.session.active || c.session.finding
                        ? null
                        : () => openAdapterSettings(context, c.session),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        if (codes != null && codes.faults.isNotEmpty) ...[
          _card(
            Column(
              children: [
                for (final (i, code) in codes.faults.indexed) ...[
                  if (i != 0) line,
                  _fault(c, r, code),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          _clearAction(
            context,
            c,
            only: r,
            clearOne: () => _single(() => _confirmClear(context, c, r)),
          ),
        ],
        _dictionaryLink(context, c.catalogue, family: f, profile: p.id),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Text(
            tr(
              [
                ecuZoneLabel(f.id),
                if (p.label.isNotEmpty) p.label,
                if (f.profiles.length > 1) 'Профиль выбран по справочнику. Сверьте с идентификацией блока.',
              ].join('\n'),
            ),
            style: smallText,
          ),
        ),
      ],
    );
  }
}
