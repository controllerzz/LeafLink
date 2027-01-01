part of 'ecu_parameters.dart';

const _lightBlue = Color(0xffedf5ff);
const _hair = Color(0xffece9e6);
const _lightOrange = Color(0xfffff1e7);

typedef _VinControls = ({bool hidden, VoidCallback? toggle});

extension _TableViews on _EcuParametersState {
  String _time(DateTime at) => [
    at.hour,
    at.minute,
    at.second,
  ].map((n) => n.toString().padLeft(2, '0')).join(':');

  String _categoryLabel(String category) => switch (category) {
    '' => _id ? 'Основные поля' : 'Все параметры',
    'all' => 'Все поля',
    'chosen' => 'Выбранные',
    'read' => 'Запрошенные',
    'supported' => 'С расшифровкой',
    'Параметр CONSULT' => 'Параметры CONSULT',
    'Идентификация / служебные данные' => 'Идентификация',
    _ => category,
  };

  Widget _fitText(
    String s,
    TextStyle style, {
    Alignment align = Alignment.centerLeft,
  }) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: align,
    child: Text(tr(s), maxLines: 1, style: style),
  );

  Widget _search() => Container(
    margin: const EdgeInsets.only(top: 10),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: _hair),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Row(
      children: [
        Expanded(
          child: TextField(
            key: const ValueKey('ecu-param-query'),
            controller: _query,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.search,
            style: const TextStyle(color: ink, fontSize: 15),
            onChanged: (_) => _filterRows(),
            decoration: InputDecoration(
              hintText: tr(
                _filter.isNotEmpty
                    ? _categoryLabel(_filter)
                    : _id
                    ? 'Поиск по полям'
                    : 'Поиск параметров',
              ),
              isDense: true,
              filled: false,
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
              hintStyle: smallText,
              border: InputBorder.none,
              focusedBorder: InputBorder.none,
              enabledBorder: InputBorder.none,
              prefixIcon: const Icon(
                Icons.search_rounded,
                color: muted,
                size: 22,
              ),
              suffixIcon: _query.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: tr('Очистить поиск'),
                      icon: const Icon(
                        Icons.cancel_rounded,
                        color: muted,
                        size: 18,
                      ),
                      onPressed: () => _filterRows(clear: true),
                    ),
            ),
          ),
        ),
        Container(width: 1, height: 23, color: _hair),
        PopupMenuButton<String>(
          tooltip: tr('Отбор полей'),
          icon: Icon(
            Icons.tune_rounded,
            color: _filter.isEmpty ? muted : orange,
          ),
          initialValue: _filter,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          onSelected: (s) => _filterRows(filter: s),
          itemBuilder: (_) => [
            for (final k in [
              '',
              if (_id) 'all',
              if (!_id) 'chosen',
              'supported',
              if (_responses.isNotEmpty ||
                  _filter == 'read' ||
                  widget.identity != null)
                'read',
              if (_categories.length > 1) ..._categories,
            ])
              PopupMenuItem(
                value: k,
                child: Row(
                  children: [
                    SizedBox(
                      width: 25,
                      child: k == _filter
                          ? const Icon(
                              Icons.check_rounded,
                              color: orange,
                              size: 18,
                            )
                          : null,
                    ),
                    Expanded(
                      child: Text(
                        tr(_categoryLabel(k)),
                        style: _tag.copyWith(fontSize: 15),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    ),
  );

  Widget _pickTools() {
    final count = _checks.length;
    Widget tool(String key, String label, VoidCallback? onTap) => TextButton(
      key: ValueKey(key),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        minimumSize: const Size(0, 40),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        foregroundColor: _blue,
        disabledForegroundColor: const Color(0xff99958f),
      ),
      onPressed: onTap,
      child: _fitText(
        label,
        const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
    );
    final canAdd = _visible.any((p) => p.readable && !_selected(p));
    return SizedBox(
      height: 46,
      child: Row(
        children: [
          Expanded(
            flex: 12,
            child: Align(
              alignment: Alignment.centerLeft,
              child: tool(
                'ecu-select-all',
                'Выбрать все',
                canAdd ? _selectMatches : null,
              ),
            ),
          ),
          Expanded(
            flex: 11,
            child: Align(
              alignment: Alignment.centerLeft,
              child: tool(
                'ecu-select-none',
                'Снять все',
                count == 0 ? null : _clearChecks,
              ),
            ),
          ),
          Expanded(
            flex: 11,
            child: Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.only(right: 5),
                child: _fitText(
                  'Выбрано  $count',
                  _tag.copyWith(color: count == 0 ? muted : ink),
                  align: Alignment.centerRight,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _action(
    String key,
    String title,
    IconData icon,
    VoidCallback? tap, {
    bool secondary = false,
  }) {
    final content = FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 21),
          const SizedBox(width: 7),
          Text(
            tr(title),
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
          ),
        ],
      ),
    );
    const edge = EdgeInsets.symmetric(horizontal: 12);
    final mutedAction = secondary || key == 'ecu-stop-poll';
    return SizedBox(
      height: 50,
      child: FilledButton(
        key: ValueKey(key),
        onPressed: tap,
        style: FilledButton.styleFrom(
          padding: edge,
          backgroundColor: secondary
              ? _lightBlue
              : mutedAction
              ? _lightOrange
              : orange,
          foregroundColor: secondary
              ? _blue
              : mutedAction
              ? const Color(0xffbc4600)
              : Colors.white,
          disabledBackgroundColor: const Color(0xffebe9e6),
          disabledForegroundColor: muted,
        ),
        child: content,
      ),
    );
  }

  Widget _actions() {
    final readerReady = widget.read != null;
    final canStart = readerReady && !_busy;
    final unavailable = widget.adapterBusyLabel ?? 'Нет связи с блоком';
    if (_monitor) {
      return Row(
        children: [
          Expanded(
            flex: 10,
            child: _action(
              'ecu-edit-poll',
              'Изменить',
              Icons.tune_rounded,
              _edit,
              secondary: true,
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            flex: 13,
            child: _running
                ? _action(
                    'ecu-stop-poll',
                    'Остановить',
                    Icons.stop_circle_rounded,
                    _pause,
                  )
                : _action(
                    'ecu-resume-poll',
                    readerReady
                        ? 'Продолжить'
                        : widget.adapterBusyLabel ?? 'Нет связи',
                    Icons.play_arrow_rounded,
                    canStart ? () => _start(_Mode.live, _table) : null,
                  ),
          ),
        ],
      );
    }
    if (_id) {
      if (_mode == _Mode.identity) {
        return _action(
          'ecu-stop-identity',
          'Остановить',
          Icons.stop_circle_rounded,
          _pause,
        );
      }
      return _action(
        'ecu-read-id',
        readerReady
            ? _last == null
                  ? 'Прочитать идентификацию'
                  : 'Обновить'
            : unavailable,
        Icons.badge_outlined,
        canStart && _identityRows.isNotEmpty ? _startIdentification : null,
      );
    }
    return _action(
      'ecu-start-poll',
      readerReady ? 'Начать опрос' : unavailable,
      Icons.play_arrow_rounded,
      canStart && _checks.isNotEmpty ? _showTable : null,
    );
  }

  String _identityResult() {
    final count = _mainId.where((p) {
      final data = _sample(p)?.bytes;
      return data != null && p.tableValue(data) != null;
    }).length;
    return 'Прочитано полей   $count из ${_mainId.length}';
  }

  Widget _statusBar() {
    final running = _running || _mode == _Mode.identity;
    final disconnected =
        widget.read == null &&
        widget.adapterBusyLabel == null &&
        !(_id && widget.identity != null && widget.link != null);
    final label = disconnected
        ? 'Нет связи'
        : running
        ? _id
              ? 'Чтение'
              : 'Идёт опрос'
        : _id
        ? (_last != null
              ? _identityResult()
              : widget.identity != null
              ? 'Из ответа блока'
              : 'Данные блока')
        : 'Остановлено';
    final color = running ? const Color(0xff087954) : muted;
    return SizedBox(
      height: 43,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5),
        child: Row(
          children: [
            if (running) ...[
              Icon(Icons.graphic_eq_rounded, color: color, size: 18),
              const SizedBox(width: 6),
            ],
            Expanded(
              child: _fitText(label, _tag.copyWith(color: color, fontSize: 14)),
            ),
            if (_requests.length > 1 && running)
              Flexible(
                child: _fitText(
                  'Запросы   $_done/${_requests.length}',
                  _muted,
                  align: Alignment.centerRight,
                ),
              ),
            if (_last != null) ...[
              const SizedBox(width: 10),
              _fitText(_time(_last!), _tag.copyWith(color: muted)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _panel(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
      final compact = box.maxHeight < 275;
      final actions =
          !keyboard && box.maxHeight > 170 || _monitor && box.maxHeight > 134;
      final search = !_monitor && box.maxHeight > (actions ? 209 : 110);
      final tools = !_monitor && !_id && box.maxHeight > (actions ? 230 : 162);
      final header = (_monitor || _id) && box.maxHeight > 145;
      final status = (_id || _monitor) && !compact;
      final rows = _monitor ? _table : _visible;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (search) _search(),
            if (tools) _pickTools(),
            if (status) _statusBar(),
            if (compact && !tools) const SizedBox(height: 5),
            Expanded(
              child: Material(
                color: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(19),
                  side: const BorderSide(color: _hair),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (header) _header(),
                    Expanded(
                      child: rows.isEmpty
                          ? Center(
                              child: Text(
                                tr(
                                  _filter == 'chosen'
                                      ? 'Нет выбранных параметров'
                                      : 'Ничего не найдено',
                                ),
                                style: smallText,
                                textAlign: TextAlign.center,
                              ),
                            )
                          : ListView.builder(
                              key: ValueKey((
                                widget.familyId,
                                widget.profile,
                                _id,
                                _monitor,
                                _filter,
                                _query.text,
                              )),
                              padding: EdgeInsets.zero,
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              itemCount: rows.length,
                              itemBuilder: (context, index) {
                                final p = rows[index];
                                final sample = _sample(p);
                                // Different profile labels can reference the
                                // same VIN, sometimes as a raw byte array.
                                final vin =
                                    sample?.bytes != null &&
                                        VinPrivacy.isVinRequest(p.command)
                                    ? (
                                        hidden: VinPrivacy.hidden(context),
                                        toggle: VinPrivacy.toggleOf(context),
                                      )
                                    : null;
                                return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (index > 0)
                                      const Divider(
                                        color: _hair,
                                        thickness: 1,
                                        height: 1,
                                        indent: 12,
                                        endIndent: 12,
                                      ),
                                    if (_monitor || _id)
                                      _dataRow(p, sample, vin)
                                    else
                                      _choiceRow(p, sample, vin),
                                    if (_open == p)
                                      _details(
                                        p,
                                        sample,
                                        hideVin: vin?.hidden == true,
                                      ),
                                  ],
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ),
            if (actions)
              Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 9),
                child: _actions(),
              ),
          ],
        ),
      );
    },
  );

  Widget _columns(Widget name, Widget value, Widget? unit) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12),
    child: Row(
      children: [
        Expanded(flex: _id ? 46 : 51, child: name),
        const SizedBox(width: 6),
        Expanded(flex: _id ? 54 : 31, child: value),
        if (unit != null) ...[
          const SizedBox(width: 7),
          Expanded(flex: 18, child: unit),
        ],
      ],
    ),
  );

  Widget _header() {
    final style = _tag.copyWith(color: muted, fontSize: 13);
    return Container(
      height: 38,
      color: const Color(0xfff1efec),
      alignment: Alignment.center,
      child: _columns(
        _fitText(_id ? 'Поле' : 'Параметр', style),
        _fitText('Значение', style, align: Alignment.centerRight),
        _id ? null : _fitText('Ед.', style, align: Alignment.centerRight),
      ),
    );
  }

  String _failure(String status) {
    if (status.startsWith('NO DATA') ||
        status == 'Нет ответа' ||
        status.startsWith('Нет итогового ответа после ')) {
      return 'Нет ответа';
    }
    if (status.startsWith('отрицательный ответ')) return 'Отказ';
    if (status.contains('Канал занят')) return 'Занято';
    if (status.contains('отключ')) return 'Нет связи';
    return 'Ошибка';
  }

  Widget _choiceRow(EcuParameter p, _Sample? sample, _VinControls? vin) {
    final checked = _selected(p);
    final busy = _reading == p.command;
    final data = sample?.bytes;
    final value = data == null || vin?.hidden == true
        ? null
        : p.tableValue(data);
    final unit = value?.unit ?? p.tableUnit;
    final subtitle = sample == null
        ? null
        : value?.value ?? (data == null ? _failure(sample.status) : 'HEX');
    return Ink(
      color: checked ? _lightOrange : Colors.white,
      child: InkWell(
        onTap: p.readable ? () => _toggle(p) : () => _expand(p),
        onDoubleTap: vin?.toggle,
        onLongPress: () => _expand(p),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Row(
            children: [
              SizedBox(
                width: 43,
                child: Checkbox(
                  value: checked,
                  semanticLabel: tr(p.englishTitle),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6),
                  ),
                  side: const BorderSide(width: 1.55, color: Color(0xffb5b4b1)),
                  activeColor: orange,
                  onChanged: p.readable ? (_) => _toggle(p) : null,
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr(p.shortTitle),
                        style: _tag.copyWith(fontSize: 15),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (subtitle != null)
                        InkWell(
                          onTap: () => _expand(p),
                          onDoubleTap: vin?.toggle,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 4, right: 12),
                            child: vin?.hidden == true
                                ? VinMask(style: _tag.copyWith(color: _blue))
                                : Text(
                                    tr(subtitle),
                                    style: _tag.copyWith(
                                      fontSize: 15,
                                      color: data == null ? _warning : _blue,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (p.readable) ...[
                const SizedBox(width: 5),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 55),
                  child: _fitText(
                    !p.hasDecoder ? 'HEX' : unit,
                    _muted,
                    align: Alignment.centerRight,
                  ),
                ),
                IconButton(
                  tooltip: tr(
                    '${busy
                        ? "Чтение"
                        : sample == null
                        ? "Прочитать"
                        : "Обновить"} ${p.request}',
                  ),
                  icon: Icon(
                    busy ? Icons.more_horiz_rounded : Icons.refresh_rounded,
                    size: 19,
                  ),
                  color: _blue,
                  disabledColor: const Color(0xffc7c5c2),
                  onPressed: !_busy && widget.read != null
                      ? () => _start(_Mode.single, [p])
                      : null,
                ),
              ] else
                IconButton(
                  tooltip: tr('Описание'),
                  onPressed: () => _expand(p),
                  icon: const Icon(
                    Icons.info_outline_rounded,
                    color: muted,
                    size: 20,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dataRow(EcuParameter p, _Sample? sample, _VinControls? vin) {
    final data = sample?.bytes;
    final entry = data == null || vin?.hidden == true
        ? null
        : p.tableValue(data);
    final missing = sample != null && data == null;
    final busy = _reading == p.command;
    final status =
        entry?.value ??
        (missing
            ? _failure(sample.status)
            : data != null
            ? 'HEX'
            : busy
            ? 'Чтение'
            : p.readable
            ? '…'
            : 'Описание');
    final unit =
        entry?.unit ?? (p.hasDecoder && data == null ? p.tableUnit : '');
    final color = missing
        ? _warning
        : entry != null
        ? _blue
        : muted;
    final selected = _open == p;
    return Ink(
      color: selected ? _lightBlue : Colors.white,
      child: InkWell(
        onTap: () => _expand(p),
        onDoubleTap: vin?.toggle,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: _id ? 55 : 57),
          child: _columns(
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Text(
                tr(p.shortTitle),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: _tag.copyWith(
                  fontSize: 14.5,
                  height: 1.2,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            vin?.hidden == true
                ? Align(
                    alignment: Alignment.centerRight,
                    child: VinMask(style: _tag.copyWith(color: _blue)),
                  )
                : status.length > (_id ? 19 : 12)
                ? Text(
                    tr(status),
                    style: _tag.copyWith(color: color, fontSize: 13),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                  )
                : _fitText(
                    status,
                    _tag.copyWith(
                      fontSize: entry == null
                          ? 13
                          : _id
                          ? 15
                          : 18,
                      color: color,
                      fontWeight: entry == null
                          ? FontWeight.w500
                          : FontWeight.w700,
                    ),
                    align: Alignment.centerRight,
                  ),
            _id
                ? null
                : _fitText(
                    unit,
                    _muted.copyWith(fontSize: 14),
                    align: Alignment.centerRight,
                  ),
          ),
        ),
      ),
    );
  }

  Widget _details(EcuParameter p, _Sample? sample, {required bool hideVin}) {
    final bytes = sample?.bytes;
    Widget field(String title, String value) => Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr(title), style: _muted),
          SelectableText(
            tr(value),
            style: const TextStyle(fontSize: 14, color: ink, height: 1.35),
          ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(13, 0, 13, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          line,
          const SizedBox(height: 10),
          Text(tr(p.englishTitle), style: _tag.copyWith(fontSize: 16)),
          if (p.title != p.englishTitle) Text(tr(p.title), style: smallText),
          const SizedBox(height: 10),
          if (p.request.isNotEmpty) field('Запрос', p.request),
          if (sample != null) ...[
            if (sample.time != null) field('Время', _time(sample.time!)),
            if (bytes == null)
              field('Ответ', sample.status)
            else if (hideVin)
              field('Ответ', 'VIN скрыт')
            else ...[
              if (p.tableValue(bytes) case final result?)
                field(
                  'Значение',
                  [
                    result.value,
                    result.unit,
                  ].where((s) => s.isNotEmpty).join(' '),
                ),
              field('Ответ HEX', EcuParameter.hex(bytes)),
            ],
          ],
          if (p.readable && !_monitor) ...[
            FilledButton.tonalIcon(
              onPressed: !_busy && widget.read != null
                  ? () => _start(_Mode.single, [p])
                  : null,
              icon: const Icon(Icons.refresh_rounded, size: 19),
              label: Text(tr(sample == null ? 'Прочитать' : 'Обновить')),
            ),
            const SizedBox(height: 10),
          ] else if (!p.readable)
            field('Чтение', 'Доступно только описание'),
          if (p.name != p.title || p.english.isNotEmpty)
            field(
              'CONSULT',
              {p.name, if (p.english.isNotEmpty) p.english}.join(' / '),
            ),
          field('Поле', p.field),
          if (p.formula.isNotEmpty) field('Формула', p.formula),
          if (p.unit.isNotEmpty) field('Единицы', p.unit),
          if (p.unverifiedUnit case final raw?)
            field('Единицы CONSULT требуют проверки', raw),
          if (p.wire.isNotEmpty) field('Расположение в ответе', p.wire),
          if (p.states.isNotEmpty)
            field('Состояния', p.states.replaceAll(' · ', '\n')),
          if (p.references.isNotEmpty)
            field(
              'Ориентиры ESM',
              p.references
                  .map(
                    (r) => [
                      'variant',
                      'condition',
                      'value',
                      'unit',
                      'indication',
                      'description',
                      'display_range',
                    ].map((key) => r[key]).whereType<String>().join('  '),
                  )
                  .toSet()
                  .join('\n'),
            ),
          Text(tr('${p.category}   ${p.key}'), style: _muted),
        ],
      ),
    );
  }
}
