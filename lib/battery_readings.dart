part of 'battery_page.dart';

/// Both rows reserve the same space while the controller is responding.
/// Only a live, non-recording scan can change the insulation source.
class _BatteryReadings extends StatelessWidget {
  const _BatteryReadings({
    required this.session,
    required this.isolation,
    required this.sensors,
    required this.charts,
  });

  final LeafSession session;
  final BatteryRun? isolation, sensors;
  final VoidCallback? charts;

  String _resistance(BatteryRun run) => run.isolationMohm == null
      ? 'Нет замера'
      : _number(run.isolationMohm, 3, ' МОм');

  void _show(BuildContext context, BatteryRun run, {required bool insulation}) {
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ListenableBuilder(
          listenable: session,
          builder: (_, _) {
            final manual = run.kind == RunKind.manual;
            final source = run.isolationSource.label;
            final current =
                session.reading == run && session.phase == LinkPhase.connected;
            final history = insulation
                ? run.isolationTrace.isNotEmpty
                : run.tempTrace.isNotEmpty;
            final value = insulation
                ? _resistance(run)
                : _number(run.values['temp'], 2, ' °C');
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(22, 6, 22, 22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    tr(
                      insulation
                          ? 'Сопротивление изоляции'
                          : 'Температура батареи',
                    ),
                    style: section,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    tr(value),
                    style: headline.copyWith(
                      color: insulation ? isolationInk(run.isolationMohm) : ink,
                    ),
                  ),
                  if (insulation && !manual) ...[
                    if (run.isolationVpp case final volts?)
                      Text(
                        tr(
                          "Код $source ${run.values['isolation']}, Vpp ${_number(volts, 5, ' В')}",
                        ),
                        style: smallText,
                      )
                    else if (!current || run.kind != RunKind.scan)
                      Text(tr('Источник $source'), style: smallText),
                    if (run.isolationMohm != null)
                      Text(tr(run.circuit), style: smallText),
                    if (current && run.kind == RunKind.scan) ...[
                      const SizedBox(height: 12),
                      IsolationPicker(session: session),
                    ],
                  ],
                  if (manual) Text(tr('Введено вручную'), style: smallText),
                  if (!current)
                    Text(
                      tr('${_day(run.end)}  ${_clock(run.end)}'),
                      style: smallText,
                    ),
                  const SizedBox(height: 14),
                  Text(
                    tr(
                      insulation
                          ? 'Для подтверждения ошибки P0AA6 проверьте VCM.'
                          : 'Среднее по доступным датчикам батареи.',
                    ),
                    style: smallText,
                  ),
                  if (charts != null && history) ...[
                    const SizedBox(height: 18),
                    action('Открыть графики', () {
                      Navigator.pop(context);
                      charts!();
                    }),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _item(
    BuildContext context,
    BatteryRun run, {
    required bool insulation,
  }) {
    final live = run == session.reading;
    final waiting = live && !run.hasData;
    final title = insulation ? 'Сопротивление изоляции' : 'Температура батареи';
    final value = insulation
        ? _resistance(run)
        : _number(run.values['temp'], 2, ' °C');
    return InkWell(
      key: ValueKey(insulation ? 'battery-isolation' : 'battery-temperature'),
      onTap: () => _show(context, run, insulation: insulation),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 38,
              child: Row(
                children: [
                  Expanded(
                    flex: 6,
                    child: FittedBox(
                      alignment: Alignment.centerLeft,
                      fit: BoxFit.scaleDown,
                      child: Text(
                        tr(title),
                        style: section.copyWith(fontSize: 16),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    flex: 4,
                    child: FittedBox(
                      alignment: Alignment.centerRight,
                      fit: BoxFit.scaleDown,
                      child: Text(
                        tr(value),
                        style: section.copyWith(
                          fontSize: 18,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: insulation
                              ? isolationInk(run.isolationMohm)
                              : ink,
                        ),
                      ),
                    ),
                  ),
                  const Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: muted,
                  ),
                ],
              ),
            ),
            if (insulation)
              SizedBox(
                height: 38,
                child: waiting && !run.hasIsolationSource
                    ? null
                    : IsolationScale.forRun(run),
              )
            else if (live || hasSensorReadings(run.values))
              SizedBox(
                height: 34,
                child: waiting
                    ? null
                    : TemperatureSensors(
                        values: run.values,
                        layoutKwh: session.packLayoutKwh(run),
                        reserveSpace: live,
                      ),
              ),
            if (!live)
              Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Text(
                  tr(
                    "${_day(run.end)}  ${_clock(run.end)}${run.kind == RunKind.manual ? ', вручную' : ''}",
                  ),
                  style: smallText.copyWith(fontSize: 12),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(22),
      side: const BorderSide(color: rule, width: .75),
    ),
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        if (isolation case final run?) _item(context, run, insulation: true),
        if (isolation != null && sensors != null) line,
        if (sensors case final run?) _item(context, run, insulation: false),
      ],
    ),
  );
}
