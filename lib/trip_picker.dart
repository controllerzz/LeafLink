part of 'trip_plots.dart';

typedef _Choice = ({Set<String> hidden, List<TripChannel> active});

class _Picker extends StatefulWidget {
  const _Picker({
    required this.hidden,
    required this.active,
    required this.history,
    required this.live,
  });
  final Set<String> hidden;
  final List<TripChannel> active;
  final Map<String, TripChannel> history;
  final bool live;
  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  late final hidden = widget.hidden;
  late final chosen = {for (final c in widget.active) c.id: c};
  int tab = 0;
  late final catalog = EcuCatalogue.load();
  EcuAddress? route;
  EcuProfile? profile;
  Future<List<EcuParameter>>? lookup;
  final search = TextEditingController();
  String query = '';

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: paper,
    appBar: AppBar(title: Text(tr('Выбрать параметры'), style: section)),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: pageBounds(context, compact: 730),
          child: Column(
            children: [
              if (widget.live)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
                  child: GlassTabs(
                    labels: const ['Графики', 'Блоки'],
                    selected: tab,
                    changed: (v) => setState(() => tab = v),
                  ),
                ),
              Expanded(child: tab == 0 ? _visible() : _blocks()),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
                child: action('Применить', () {
                  Navigator.pop<_Choice>(context, (
                    hidden: hidden,
                    active: chosen.values.toList(),
                  ));
                }),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  Widget _row(String id, String title, String unit, {String? subtitle}) =>
      CheckboxListTile(
        key: ValueKey('show-$id'),
        value: !hidden.contains(id),
        onChanged: (v) => setState(() {
          if (v == true) {
            hidden.remove(id);
          } else {
            hidden.add(id);
          }
        }),
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(tr(title), style: _digits.copyWith(fontSize: 15)),
        secondary: unit.isEmpty ? null : Text(tr(unit), style: smallText),
        subtitle: subtitle == null
            ? null
            : Text(tr(subtitle), style: smallText),
      );

  Widget _visible() {
    final all = {...widget.history, ...chosen};
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      children: [
        if (widget.live)
          TextButton.icon(
            onPressed: () => setState(() => tab = 1),
            icon: const Icon(Icons.memory_rounded),
            label: Text(tr('Добавить из блока')),
          ),
        if (all.isNotEmpty) ...[
          for (final c in all.values)
            _row(
              c.id,
              c.title,
              c.unit,
              subtitle: '${c.block}   ${c.tx}    ${c.command}',
            ),
          line,
        ],
        for (final m in _Metric.values) _row(m.name, m.label, m.unit),
      ],
    );
  }

  void toggle(TripChannel c, bool on) {
    setState(() {
      if (on) {
        if (chosen.length >= TripChannel.limit) return;
        chosen[c.id] = c;
        hidden.remove(c.id);
      } else {
        chosen.remove(c.id);
        hidden.add(c.id);
      }
    });
  }

  Widget _blocks() => FutureBuilder<EcuCatalogue>(
    future: catalog,
    builder: (_, snapshot) {
      if (snapshot.hasError) {
        return Center(child: Text(tr('Не удалось загрузить список блоков')));
      }
      final db = snapshot.data;
      if (db == null) return const Center(child: CircularProgressIndicator());
      final r = route ?? db.routes.first;
      final f = db.owners[r]!;
      final profiles = f.variants(r);
      final p = profile ?? profiles.first;
      lookup ??= loadEcuParameters(f.id, p.id);
      final limit = chosen.length >= TripChannel.limit;
      void pick(EcuAddress address, EcuProfile? variant) => setState(() {
        route = address;
        profile = variant;
        lookup = null;
        search.clear();
        query = '';
        FocusScope.of(context).unfocus();
      });
      return FutureBuilder<List<EcuParameter>>(
        future: lookup,
        builder: (context, reply) {
          final seen = <String>{};
          final loaded = reply.connectionState == ConnectionState.done;
          final matches = loaded
              ? (reply.data ?? const <EcuParameter>[])
                    .where(
                      (item) =>
                          item.chartable &&
                          item.matches(query) &&
                          seen.add(item.tableIdentity),
                    )
                    .toList()
              : <EcuParameter>[];
          return ListView.builder(
            key: ValueKey((r, p.id)),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            itemCount: 1 + math.max(1, matches.length),
            itemBuilder: (_, index) {
              if (index == 0) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            tr(
                              'В опросе   ${chosen.length} / ${TripChannel.limit}',
                            ),
                            style: _digits.copyWith(fontSize: 15),
                          ),
                        ),
                        TextButton(
                          onPressed: chosen.isEmpty
                              ? null
                              : () => setState(() {
                                  hidden.addAll(chosen.keys);
                                  chosen.clear();
                                }),
                          child: Text(tr('Снять все')),
                        ),
                      ],
                    ),
                    if (chosen.isNotEmpty)
                      SizedBox(
                        height: 44,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          children: [
                            for (final c in chosen.values)
                              Padding(
                                padding: const EdgeInsets.only(right: 5),
                                child: InputChip(
                                  label: Text(tr('${c.block}   ${c.title}')),
                                  onDeleted: () => toggle(c, false),
                                ),
                              ),
                          ],
                        ),
                      ),
                    Text(
                      tr('Дополнительные запросы замедляют опрос.'),
                      style: smallText,
                    ),
                    DropdownButton<EcuAddress>(
                      key: const ValueKey('trip-ecu-block'),
                      isExpanded: true,
                      value: r,
                      items: [
                        for (final a in db.routes)
                          DropdownMenuItem(
                            value: a,
                            child: Text(
                              tr('${a.tx}   ${db.owners[a]!.name}'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (a) {
                        if (a != null) pick(a, null);
                      },
                    ),
                    if (profiles.length > 1)
                      DropdownButton<EcuProfile>(
                        isExpanded: true,
                        value: p,
                        items: [
                          for (final v in profiles)
                            DropdownMenuItem(
                              value: v,
                              child: Text(
                                tr('Профиль ${v.id}   ${v.label}'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (v) {
                          if (v != null) pick(r, v);
                        },
                      ),
                    TextField(
                      controller: search,
                      key: const ValueKey('trip-ecu-search'),
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search_rounded),
                        hintText: tr('Параметр или команда'),
                        suffixIcon: query.isEmpty
                            ? null
                            : IconButton(
                                onPressed: () => setState(() {
                                  search.clear();
                                  query = '';
                                }),
                                icon: const Icon(Icons.close_rounded),
                              ),
                      ),
                      onChanged: (value) =>
                          setState(() => query = value.trim()),
                    ),
                    const SizedBox(height: 8),
                  ],
                );
              }
              if (!loaded) {
                return const Center(child: LinearProgressIndicator());
              }
              if (matches.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    tr(
                      reply.hasError
                          ? 'Не удалось загрузить параметры'
                          : 'Нет числовых параметров',
                    ),
                    style: smallText,
                    textAlign: TextAlign.center,
                  ),
                );
              }
              final item = matches[index - 1],
                  c = TripChannel.from(f, r, p, item);
              final checked = chosen.containsKey(c.id);
              return CheckboxListTile(
                key: ValueKey('poll-${c.id}'),
                value: checked,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                onChanged: !checked && limit
                    ? null
                    : (v) => toggle(c, v == true),
                title: Text(tr(c.title), style: _digits.copyWith(fontSize: 15)),
                subtitle: Text(
                  tr('${item.request}    ${item.key}'),
                  style: smallText,
                ),
                secondary: c.unit.isEmpty
                    ? null
                    : Text(tr(c.unit), style: smallText),
              );
            },
          );
        },
      );
    },
  );
}
