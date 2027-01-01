import 'battery_run.dart';

typedef IsolationCircuit = ({String block, int? state});
typedef IsolationSample = ({
  DateTime time,
  num mohm,
  IsolationCircuit circuit,
  bool approximateTime,
});

String circuitLabel(IsolationCircuit circuit) => circuit.block == 'Вручную'
    ? circuit.block
    : '${circuit.block}, ${switch (circuit.state) {
        1 => 'контакторы замкнуты',
        0 => 'контакторы разомкнуты',
        _ => 'состояние неизвестно',
      }}';

/// Use the same source, relay state and unit for raw and per-session views.
Iterable<IsolationSample> isolationSamples(BatteryRun run) sync* {
  if (run.isolationReadings.isNotEmpty) {
    for (final p in run.isolationReadings) {
      yield (
        time: p.time,
        mohm: p.mohm,
        circuit: (block: p.source.label, state: p.contactors),
        approximateTime: false,
      );
    }
    return;
  }
  if (run.isolationTrace.isNotEmpty) {
    // Older series didn't store the relay alongside each sample.
    for (final p in run.isolationTrace) {
      if (p.mohm case final v?) {
        yield (
          time: p.time,
          mohm: v,
          circuit: (block: run.isolationSource.label, state: null),
          approximateTime: false,
        );
      }
    }
    return;
  }
  if (run.isolationMohm case final value?) {
    final at = run.receivedAt['resistance'];
    final manual = run.kind == RunKind.manual;
    yield (
      time: at ?? run.end,
      mohm: value,
      circuit: manual
          ? (block: 'Вручную', state: null)
          : (
              block: run.isolationSource.label,
              state: switch (run.values['contactors']) {
                0 => 0,
                1 => 1,
                _ => null,
              },
            ),
      approximateTime: at == null && !manual && run.start != run.end,
    );
  }
}
