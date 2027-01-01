import 'package:flutter/material.dart';

import 'battery_run.dart';
import 'glass.dart';
import 'graphs.dart';
import 'run_details.dart';
import 'session.dart';
import 'trends_page.dart';
import 'i18n.dart';

const _paper = Color(0xfffcfaf7);
const _ink = Color(0xff191817);
const _orange = Color(0xfff76108);
const _line = Color(0xffd9d5cf);
const _divider = Divider(height: 1, thickness: 0.65, color: _line);
const _heading = TextStyle(
  fontSize: 22,
  height: 1.18,
  fontWeight: FontWeight.w800,
  letterSpacing: -0.5,
  color: _ink,
);
const _label = TextStyle(
  fontSize: 18,
  height: 1.22,
  fontWeight: FontWeight.w700,
  color: _ink,
);
const _body = TextStyle(
  fontSize: 16,
  height: 1.24,
  fontWeight: FontWeight.w400,
  color: _ink,
);

class HistoryPage extends StatefulWidget {
  const HistoryPage({
    super.key,
    required this.records,
    required this.onDelete,
    required this.sessions,
    this.session,
  });

  final LeafSession? session;
  final VoidCallback sessions;
  final List<VoltageSession> records;
  final ValueChanged<VoltageSession> onDelete;

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  static const _previewCount = 3;
  bool _voltageExpanded = false;

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    if (session == null || !TickerMode.valuesOf(context).enabled) {
      return _history(session);
    }
    return ListenableBuilder(
      listenable: session,
      builder: (_, _) => _history(session),
    );
  }

  Widget _history(LeafSession? session) {
    final records = widget.records;
    final now = DateTime.now();
    final trips = session == null
        ? const <BatteryRun>[]
        : _trips(session).take(_previewCount + 1).toList();
    final showVoltage = trips.isEmpty || _voltageExpanded;
    final empty = records.isEmpty && (session?.runs.isEmpty ?? true);
    return ListView.builder(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 18 + glassInset(context)),
      itemCount:
          1 +
          (empty
              ? 1
              : showVoltage
              ? records.length
              : 0),
      itemBuilder: (context, index) {
        if (index == 0) return _header(session, trips);
        final i = index - 1;
        if (records.isEmpty) return _empty();
        final record = records[i];
        final date = record.start.toLocal();
        final first =
            i == 0 ||
            !DateUtils.isSameDay(date, records[i - 1].start.toLocal());
        return _entry(first ? _dateLabel(date, now) : null, _recordRow(record));
      },
    );
  }

  Widget _header(LeafSession? session, List<BatteryRun> trips) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        tr('История'),
        style: TextStyle(
          fontSize: 32,
          height: 1.2,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.8,
          color: _ink,
        ),
      ),
      if (session != null &&
          session.selectedVin != null &&
          session.runs.isNotEmpty) ...[
        const SizedBox(height: 12),
        Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          child: ListTile(
            key: const ValueKey('history-trends'),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            leading: const Icon(Icons.insights_rounded, color: _orange),
            title: Text(tr('Динамика батареи'), style: _label),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => openTrends(context, session),
          ),
        ),
      ],
      if (session != null && trips.isNotEmpty) ...[
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(child: Text(tr('Поездки'), style: _heading)),
            if (trips.length > _previewCount)
              TextButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(builder: (_) => _TripHistory(session)),
                ),
                child: Text(tr('Все поездки')),
              ),
          ],
        ),
        for (final trip in trips.take(_previewCount)) ...[
          _SavedTrip(session, trip),
          _divider,
        ],
      ],
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(
          Icons.battery_charging_full_rounded,
          color: _orange,
        ),
        title: Text(tr('Сеансы батареи'), style: _label),
        trailing: const Icon(Icons.chevron_right),
        onTap: widget.sessions,
      ),
      if (widget.records.isNotEmpty) ...[
        _divider,
        if (trips.isNotEmpty)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.sensors_rounded, color: _orange),
            title: Text(tr('Питание адаптера'), style: _label),
            trailing: Icon(
              _voltageExpanded ? Icons.expand_less : Icons.expand_more,
            ),
            onTap: () => setState(() => _voltageExpanded = !_voltageExpanded),
          )
        else
          Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: Text(tr('Питание адаптера'), style: _heading),
          ),
      ],
    ],
  );

  Widget _entry(String? heading, Widget child) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _divider,
      if (heading != null)
        Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 4),
          child: Text(tr(heading), style: _heading),
        ),
      child,
    ],
  );

  Widget _empty() => Column(
    children: [
      _divider,
      SizedBox(height: 76),
      Icon(Icons.history_rounded, color: _orange, size: 52),
      SizedBox(height: 14),
      Text(
        tr('История пока пуста'),
        style: _heading,
        textAlign: TextAlign.center,
      ),
    ],
  );

  Widget _recordRow(VoltageSession record) {
    final start = record.start.toLocal();
    final last = record.samples.lastOrNull;
    final end = last?.time.toLocal();
    final times = end == null || _time(start) == _time(end)
        ? _time(start)
        : '${_time(start)}–${_time(end)}';
    final title = '${_date(start)}, $times';
    return InkWell(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            backgroundColor: _paper,
            body: SafeArea(
              child: GraphsPage(voltage: record.samples, sessionTitle: title),
            ),
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 13),
        child: Row(
          children: [
            const _Badge(Icons.sensors_rounded),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr(record.identity),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _label,
                  ),
                  const SizedBox(height: 3),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(tr(times), style: _body),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              tr(last == null ? '—' : '${_number(last.value)} В'),
              style: _label,
            ),
            IconButton(
              tooltip: tr('Удалить сеанс'),
              icon: const Icon(Icons.delete_outline_rounded, color: _ink),
              onPressed: () => _confirmDelete(record, title),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDelete(VoltageSession record, String title) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: _paper,
        title: Text(tr('Удалить сеанс?'), style: _heading),
        content: Text(tr('$title\nУдаление нельзя отменить.'), style: _body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Отмена'), style: TextStyle(color: _ink)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              tr('Удалить'),
              style: TextStyle(color: Color(0xffbb3100)),
            ),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) widget.onDelete(record);
  }
}

// LeafSession keeps saved records newest first, separately from the active run.
Iterable<BatteryRun> _trips(LeafSession session) =>
    session.visibleRecords.where((run) => run.kind == RunKind.trip);

class _TripHistory extends StatelessWidget {
  const _TripHistory(this.session);
  final LeafSession session;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _paper,
    appBar: AppBar(backgroundColor: _paper, title: Text(tr('Поездки'))),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: session,
        builder: (_, _) {
          final trips = _trips(session).toList();
          if (trips.isEmpty) return Center(child: Text(tr('Нет поездок')));
          return ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            itemCount: trips.length,
            separatorBuilder: (_, _) => _divider,
            itemBuilder: (_, i) => _SavedTrip(session, trips[i]),
          );
        },
      ),
    ),
  );
}

class _SavedTrip extends StatelessWidget {
  const _SavedTrip(this.session, this.trip);
  final LeafSession session;
  final BatteryRun trip;

  @override
  Widget build(BuildContext context) {
    final start = trip.start.toLocal();
    final duration = trip.end.difference(trip.start);
    final sag = trip.values['maxSagVolts'];
    final maxTemp = trip.values['tripMaxTemp'];
    final temp = trip.values['temp'];
    final spread = trip.values['tripMaxSpread'];
    final details = [
      if (duration.inHours > 0)
        '${duration.inHours} ч ${duration.inMinutes % 60} мин'
      else if (duration.inMinutes > 0)
        '${duration.inMinutes} мин'
      else if (!duration.isNegative)
        '${duration.inSeconds} с',
      if (sag != null)
        'просадка до ${sag.toStringAsFixed(2).replaceFirst('.', ',')} В'
      else if (maxTemp != null)
        'до ${_number(maxTemp.toDouble())} °C'
      else if (temp != null)
        '${_number(temp.toDouble())} °C',
      if (spread != null) 'разбаланс до ${spread.toInt()} мВ',
      if (!trip.complete) 'прервана',
    ];
    return ListTile(
      contentPadding: EdgeInsets.zero,
      minLeadingWidth: 24,
      horizontalTitleGap: 10,
      leading: const Icon(Icons.directions_car_rounded, color: _orange),
      title: Text(tr('${_date(start)}, ${_time(start)}'), style: _label),
      subtitle: Text(
        tr(details.join(', ')),
        style: _body.copyWith(fontSize: 14),
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => showRun(context, session, trip),
    );
  }
}

String _two(int value) => value.toString().padLeft(2, '0');
String _time(DateTime value) => '${_two(value.hour)}:${_two(value.minute)}';
String _date(DateTime value) =>
    '${_two(value.day)}.${_two(value.month)}.${value.year}';
String _number(double value) => value.toStringAsFixed(1).replaceFirst('.', ',');

String _dateLabel(DateTime date, DateTime now) {
  if (DateUtils.isSameDay(date, now)) return 'Сегодня';
  if (DateUtils.isSameDay(date, DateTime(now.year, now.month, now.day - 1))) {
    return 'Вчера';
  }
  return _date(date);
}

class _Badge extends StatelessWidget {
  const _Badge(this.icon);
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
    width: 49,
    height: 49,
    decoration: BoxDecoration(
      color: const Color(0xffffdfc4),
      borderRadius: BorderRadius.circular(11),
    ),
    child: Icon(icon, size: 34, color: _orange),
  );
}
