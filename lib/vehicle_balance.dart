part of 'vehicle_view.dart';

const _spreadColors = [
  Color(0xff619bce),
  Color(0xff51c7bc),
  Color(0xffffcc69),
  Color(0xffec6423),
];

/// Relative per frame, never a service limit. Zero has a stable colour
/// even if all the modules are equal or only differ from one another.
Color _imbalanceColor(PackBalance balance, int moduleId) {
  final mv = balance.spread(moduleId);
  if (mv == null) return _gray;
  final peak = balance.peak!;
  if (peak == 0 || mv == 0) return _spreadColors.first;
  final position = mv / peak * (_spreadColors.length - 1);
  final lo = position.floor();
  if (lo == _spreadColors.length - 1) return _spreadColors.last;
  return Color.lerp(_spreadColors[lo], _spreadColors[lo + 1], position - lo)!;
}

class _BalanceSummary extends StatelessWidget {
  const _BalanceSummary(this.values);
  final PackBalance values;

  @override
  Widget build(BuildContext context) {
    final peak = values.peak;
    final left = values.left,
        right = values.right,
        front = values.front,
        rear = values.rear;
    Widget region(String label, int? value, int? opposite) {
      final larger = value != null && opposite != null && value > opposite;
      return Expanded(
        child: Container(
          key: ValueKey('side-$label'),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(13),
            color: larger ? const Color(0xffffead9) : const Color(0xfff0f4f7),
          ),
          padding: const EdgeInsets.fromLTRB(5, 5, 5, 6),
          child: Column(
            children: [
              _readout(
                label,
                style: smallText.copyWith(fontSize: 12),
                alignment: Alignment.center,
                height: 17,
              ),
              _readout(
                value == null ? '—' : '$value мВ',
                style: section.copyWith(
                  fontSize: 16,
                  color: larger ? const Color(0xffb44300) : ink,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
                alignment: Alignment.center,
                height: 21,
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: rule),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        children: [
          Row(
            children: [
              region('Слева', left, right),
              const SizedBox(width: 4),
              region('Справа', right, left),
              const SizedBox(width: 10),
              region('Спереди', front, rear),
              const SizedBox(width: 4),
              region('Сзади', rear, front),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                flex: 5,
                child: _readout(
                  'В модулях',
                  style: smallText.copyWith(fontSize: 13),
                  height: 18,
                ),
              ),
              Expanded(
                flex: 9,
                child: Row(
                  children: [
                    if (peak != null && peak > 0) ...[
                      const Text('0', style: smallText),
                      const SizedBox(width: 7),
                    ],
                    Expanded(
                      child: Container(
                        height: 7,
                        decoration: BoxDecoration(
                          color: peak == null ? rule : _spreadColors.first,
                          borderRadius: BorderRadius.circular(5),
                          gradient: peak != null && peak > 0
                              ? const LinearGradient(colors: _spreadColors)
                              : null,
                        ),
                      ),
                    ),
                    const SizedBox(width: 7),
                    SizedBox(
                      width: 62,
                      child: _readout(
                        peak == null ? 'Нет данных' : '$peak мВ',
                        style: smallText.copyWith(fontWeight: FontWeight.w700),
                        height: 18,
                        alignment: Alignment.centerRight,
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
  }
}
