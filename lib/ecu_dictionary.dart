import 'package:flutter/material.dart';

import 'ecu_catalogue.dart';
import 'theme.dart';
import 'i18n.dart';

const _blue = Color(0xff1466b8);
const _codeText = TextStyle(
  color: _blue,
  fontWeight: FontWeight.w700,
  fontSize: 17,
  fontFeatures: [FontFeature.tabularFigures()],
);
String _fold(String s) => s.toUpperCase().replaceAll('Ё', 'Е');

final _tokenBreaks = RegExp(r'[\s,_./:\u2010-\u2015-]+');
final _dtcToken = RegExp(r'^[PCBUРСВ][0-3][0-9A-FАВСЕ]{1,5}$');
List<String> _tokens(String query) {
  final terms = _fold(query)
      .split(_tokenBreaks)
      .where((s) => s.isNotEmpty)
      .toList();
  // Accept both P0AA6-1A and P0AA61A, including lookalike Cyrillic letters.
  for (int i = 0; i < terms.length; i++) {
    if (!_dtcToken.hasMatch(terms[i])) continue;
    String latin(String s) => s
        .replaceAll('Р', 'P')
        .replaceAll('В', 'B')
        .replaceAll('С', 'C')
        .replaceAll('А', 'A')
        .replaceAll('Е', 'E');
    terms[i] = latin(terms[i]);
    if (terms[i].length == 5 &&
        i + 1 < terms.length &&
        RegExp(r'^[A-F0-9]{2}$').hasMatch(latin(terms[i + 1]))) {
      terms[i] += latin(terms.removeAt(i + 1));
    }
  }
  return terms;
}

// Keep one row per family and exact code. A code without an FTB is a
// separate entry from an explicit -00. Source descriptions stay separate.
class _Entry {
  _Entry(this.family, this.code);
  final EcuFamily family;
  final String code;
  final definitions = <EcuDefinition>[];
  late final compact = code.replaceAll('-', '');
  late final List<String> words = [
    for (final d in definitions)
      _fold(
        '${d.title} ${d.english} ${d.detail} ${d.source} ${d.profiles.join(" ")}',
      ),
  ];

  List<EcuDefinition> variants(String? profile) => profile == null
      ? definitions
      : definitions.where((d) => d.applies(profile)).toList();

  EcuDefinition? match(List<String> terms, String? profile) {
    EcuDefinition? found;
    for (int i = 0; i < definitions.length; i++) {
      final d = definitions[i];
      if (profile != null && !d.applies(profile)) continue;
      bool ok = true;
      for (final s in terms) {
        if (!compact.contains(s) && !words[i].contains(s)) {
          ok = false;
          break;
        }
      }
      if (!ok) continue;
      // Prefer the full service manual title to an abbreviated monitor label.
      if (d.source == 'ESM') return d;
      found ??= d;
    }
    return found;
  }
}

class _Index {
  _Index(EcuFamily f)
    : names = _fold(
        '${f.short} ${f.name} ${tr(f.short)} ${tr(f.name)} ${f.id} ${f.profiles.map((p) => p.label).join(" ")}',
      ) {
    final entries = <String, _Entry>{};
    for (final d in f.dictionary) {
      (entries[d.code] ??= _Entry(f, d.code)).definitions.add(d);
    }
    rows = entries.values.toList()..sort((a, b) => a.code.compareTo(b.code));
  }
  final String names;
  late final List<_Entry> rows;
}

final _indexes = Expando<_Index>();
typedef _Match = ({_Entry entry, EcuDefinition preview});

/// An offline reference. No scanner state, polling or connection is needed.
class EcuDictionary extends StatefulWidget {
  const EcuDictionary({
    super.key,
    required this.catalogue,
    this.family,
    this.profile,
  });
  final EcuCatalogue catalogue;
  final EcuFamily? family;
  final String? profile;

  @override
  State<EcuDictionary> createState() => _EcuDictionaryState();
}

class _EcuDictionaryState extends State<EcuDictionary> {
  final _query = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode();
  EcuFamily? _family;
  String? _profile;
  List<_Match> _visible = [];

  @override
  void initState() {
    super.initState();
    _initial();
  }

  @override
  void didUpdateWidget(EcuDictionary oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.family != oldWidget.family ||
        widget.catalogue != oldWidget.catalogue ||
        widget.profile != oldWidget.profile) {
      _initial();
    }
  }

  void _initial() {
    _family = widget.family;
    _profile = widget.profile;
    if (_profile != null && _family == null) {
      _family = widget.catalogue.families
          .where((f) => f.profiles.any((p) => p.id == _profile))
          .firstOrNull;
    }
    _search();
  }

  @override
  void dispose() {
    _query.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _search() {
    final terms = _tokens(_query.text);
    final codes = terms.where(_dtcToken.hasMatch).toList();
    final matches = <_Match>[];
    for (final family in widget.catalogue.families) {
      if (_family != null && family.id != _family!.id) continue;
      if (_profile != null && !family.profiles.any((p) => p.id == _profile)) {
        continue;
      }
      final index = _indexes[family] ??= _Index(family);
      final words = terms.where((s) => !index.names.contains(s)).toList();
      for (final entry in index.rows) {
        if (codes.isNotEmpty && !codes.every(entry.compact.startsWith)) {
          continue;
        }
        final preview = entry.match(words, _profile);
        if (preview != null) matches.add((entry: entry, preview: preview));
      }
    }
    _visible = matches;
  }

  void _change() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(_search);
  }

  Future<void> _select(bool profile) async {
    FocusScope.of(context).unfocus();
    final selected = profile ? _profile : _family?.id;
    final options = <(String, String)>[
      ('', profile ? 'Все профили' : 'Все блоки'),
      if (profile)
        for (final p in _family!.profiles)
          (p.id, p.label.isEmpty ? 'Профиль ${p.id}' : '${p.id}   ${p.label}')
      else
        for (final f in widget.catalogue.families) (f.id, f.name),
    ];
    final choice = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      builder: (context) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .72,
          ),
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: options.length,
            itemBuilder: (context, i) {
              final (id, title) = options[i];
              return ListTile(
                title: Text(tr(title)),
                trailing: id == (selected ?? '')
                    ? const Icon(Icons.check_rounded, color: orange)
                    : null,
                onTap: () => Navigator.pop(context, id),
              );
            },
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (profile) {
      _profile = choice.isEmpty ? null : choice;
    } else {
      _family = widget.catalogue.families
          .where((f) => f.id == choice)
          .firstOrNull;
      if (choice.isEmpty || _family?.id != selected) _profile = null;
    }
    _change();
  }

  Widget _filter(String title, bool profile) => Expanded(
    child: TextButton(
      onPressed: () => _select(profile),
      style: TextButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: ink,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        minimumSize: const Size(0, 44),
      ),
      child: Row(
        children: [
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                tr(title),
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 15,
                ),
              ),
            ),
          ),
          const Icon(Icons.expand_more_rounded, size: 19),
        ],
      ),
    ),
  );

  void _details(_Entry entry) {
    FocusScope.of(context).unfocus();
    final code = entry.code;
    final ftb = code.contains('-') ? '0x${code.split("-").last}' : 'не указан';
    final rows = entry.variants(_profile);
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: paper,
      builder: (context) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .8,
          ),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 22),
            shrinkWrap: true,
            children: [
              SelectableText(tr(code), style: headline.copyWith(color: _blue)),
              Text(
                tr(entry.family.name),
                style: section.copyWith(fontSize: 18),
              ),
              const SizedBox(height: 6),
              Text(tr('Тип неисправности FTB   $ftb'), style: smallText),
              if (_profile != null)
                Text(tr('Выбран профиль $_profile'), style: smallText),
              for (final row in rows) _variant(row),
              if (rows.any((d) => d.description.contains('†')))
                Padding(
                  padding: EdgeInsets.only(top: 10),
                  child: Text(tr('† Дополнительный перевод'), style: smallText),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _variant(EcuDefinition d) => Container(
    margin: const EdgeInsets.only(top: 12),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr(d.source),
          style: const TextStyle(
            color: _blue,
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 5),
        SelectableText(
          tr(d.description),
          style: const TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: ink,
          ),
        ),
        if (d.english.isNotEmpty && d.english != d.description)
          SelectableText(
            tr('EN   ${d.english}'),
            style: smallText.copyWith(color: ink),
          ),
        if (d.detail.isNotEmpty)
          SelectableText(
            tr(d.detail),
            style: smallText.copyWith(fontFamily: 'monospace', fontSize: 13),
          ),
        const SizedBox(height: 8),
        Text(
          tr(
            d.profiles.isEmpty
                ? 'Профиль не указан'
                : '${d.profiles.length == 1 ? "Профиль" : "Профили"} ${d.profiles.join(", ")}',
          ),
          style: smallText,
        ),
        if (d.conditional)
          Text(
            tr('Условие CONSULT   Бит 0 или 3 статуса DTC установлен'),
            style: TextStyle(color: Color(0xff975200)),
          ),
      ],
    ),
  );

  Widget _result(_Match hit) {
    final e = hit.entry;
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(17),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('dtc-${e.family.id}-${e.code}'),
          onTap: () => _details(e),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(tr(e.code), style: _codeText),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        tr(e.family.short),
                        style: smallText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: muted,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                if (hit.preview.source.startsWith('ESM ') ||
                    hit.preview.source.contains('расходятся'))
                  Text(
                    tr(hit.preview.source),
                    style: smallText.copyWith(color: const Color(0xff975200)),
                  ),
                Text(
                  tr(hit.preview.description),
                  style: const TextStyle(
                    fontSize: 15,
                    color: ink,
                    height: 1.28,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: paper,
    appBar: AppBar(
      backgroundColor: paper,
      scrolledUnderElevation: 0,
      title: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(tr('Справочник DTC'), style: section),
      ),
      actions: [
        IconButton(
          tooltip: tr('К поиску'),
          onPressed: () async {
            _scroll.jumpTo(0);
            await WidgetsBinding.instance.endOfFrame;
            if (mounted) _focus.requestFocus();
          },
          icon: const Icon(Icons.search_rounded),
        ),
      ],
    ),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: pageBounds(context, compact: 650),
          child: CustomScrollView(
            controller: _scroll,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: _query,
                        focusNode: _focus,
                        onChanged: (_) => _change(),
                        autocorrect: false,
                        enableSuggestions: false,
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          hintText: tr('Код, блок или текст'),
                          hintStyle: smallText,
                          prefixIcon: const Icon(Icons.search_rounded),
                          suffixIcon: _query.text.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: tr('Очистить поиск'),
                                  icon: const Icon(Icons.close_rounded),
                                  onPressed: () {
                                    _query.clear();
                                    _change();
                                  },
                                ),
                          isDense: true,
                          filled: true,
                          fillColor: Colors.white,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(18),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          _filter(_family?.short ?? 'Все блоки', false),
                          if (_family != null) ...[
                            const SizedBox(width: 8),
                            _filter(
                              _profile == null
                                  ? 'Все профили'
                                  : 'Профиль $_profile',
                              true,
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        tr('Кодов по блокам   ${_visible.length}'),
                        style: smallText,
                      ),
                    ],
                  ),
                ),
              ),
              if (_visible.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(28),
                    child: Text(
                      tr('В справочнике нет совпадений'),
                      textAlign: TextAlign.center,
                      style: smallText,
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 24),
                  sliver: SliverList.builder(
                    itemCount: _visible.length,
                    itemBuilder: (_, i) => _result(_visible[i]),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
