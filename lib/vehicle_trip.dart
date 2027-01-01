part of 'vehicle_view.dart';

/// The control remains reachable when the user scrolls a plot or changes
/// layers. The VIN here belongs to the recorder, independent of History.
class _VehicleTripBar extends StatelessWidget {
  const _VehicleTripBar(this.session, this.toggle);
  final LeafSession session;
  final VoidCallback toggle;

  String _elapsed(DateTime start) {
    final t = DateTime.now().difference(start);
    String two(int n) => n.toString().padLeft(2, '0');
    return [
      if (t.inHours > 0) two(t.inHours),
      two(t.inMinutes % 60),
      two(t.inSeconds % 60),
    ].join(':');
  }

  @override
  Widget build(BuildContext context) {
    final trip = session.onTrip;
    final vin = session.overviewVin;
    final connected = session.phase == LinkPhase.connected;
    final paused = session.tripPaused;
    final enabled = paused ? !session.closing : session.canToggleTrip;
    return Padding(
      padding: const EdgeInsets.fromLTRB(19, 0, 14, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (trip)
                  Row(
                    children: [
                      Icon(
                        paused
                            ? Icons.pause_circle_filled_rounded
                            : Icons.fiber_manual_record,
                        size: 14,
                        color: paused ? muted : _warm,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: _readout(
                          _elapsed(session.reading!.start),
                          height: 24,
                          style: section.copyWith(
                            fontSize: 20,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  )
                else
                  _readout(
                    'Nissan Leaf',
                    height: 22,
                    style: section.copyWith(fontSize: 17),
                  ),
                if (vin != null || connected || trip)
                  SizedBox(
                    height: 20,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: VehicleLabel(
                        vin,
                        style: smallText.copyWith(
                          fontSize: 13,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (connected || trip) ...[
            const SizedBox(width: 8),
            Expanded(
              child: SizedBox(
                height: 44,
                child: FilledButton(
                  key: const ValueKey('vehicle-trip-toggle'),
                  style: FilledButton.styleFrom(
                    backgroundColor: trip ? ink : orange,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed: enabled ? toggle : null,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          trip ? Icons.stop_rounded : Icons.play_arrow_rounded,
                          size: 20,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          tr(trip ? 'Завершить поездку' : 'Начать поездку'),
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _VehicleTrip extends StatelessWidget {
  const _VehicleTrip(this.session);
  final LeafSession session;
  @override
  Widget build(BuildContext context) {
    final run = session.reading!;
    final paused = session.tripPaused;
    return SingleChildScrollView(
      key: ValueKey(run.key),
      padding: EdgeInsets.fromLTRB(14, 8, 14, glassInset(context) + 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _readout(
            paused
                ? session.recovering || session.finding || session.active
                      ? 'Пауза. Восстанавливаем связь'
                      : 'Поездка на паузе'
                : session.scanStatus ?? 'Запись поездки',
            height: 26,
          ),
          if (paused && session.message != null)
            Text(tr(session.message!), style: smallText),
          TripPanel(run: run, session: session),
        ],
      ),
    );
  }
}
