part of 'vehicle_view.dart';

String _sessionCount(int count) {
  final digits = count.toString();
  final n = digits.length <= 3
      ? digits
      : '${digits.substring(0, digits.length - 3)} ${digits.substring(digits.length - 3)}';
  return count == 0xffff ? '≥ $n' : n;
}

String _sessionsLabel(int count) {
  if (count % 100 >= 11 && count % 100 <= 14) return 'сеансов';
  return switch (count % 10) {
    1 => 'сеанс',
    2 || 3 || 4 => 'сеанса',
    _ => 'сеансов',
  };
}

class _RelayBadge extends StatelessWidget {
  const _RelayBadge(this.frame);
  final VehicleFrame frame;

  @override
  Widget build(BuildContext context) {
    final (label, color, icon) = switch (frame.relayClosed) {
      true => ('Замкнуты', const Color(0xff00765f), Icons.toggle_on_rounded),
      false => ('Разомкнуты', _blue, Icons.toggle_off_outlined),
      null => ('Нет данных', muted, Icons.help_outline_rounded),
    };
    final total = frame.run?.relaySessions;
    final count = total?.count;
    final text = count == null
        ? 'Счётчик —'
        : '${_sessionCount(count)} ${_sessionsLabel(count)}';
    const radius = BorderRadius.all(Radius.circular(15));
    return Semantics(
      button: true,
      label: tr('Контакторы. $label. $text. Подробнее'),
      excludeSemantics: true,
      onTap: () => _details(context, total),
      child: Material(
        color: Colors.transparent,
        child: Ink(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Colors.white, Color.lerp(Colors.white, color, .09)!],
            ),
            borderRadius: radius,
            border: Border.all(color: color.withValues(alpha: .23)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x0f223344),
                blurRadius: 10,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: InkWell(
            key: const ValueKey('vehicle-contactors'),
            borderRadius: radius,
            onTap: () => _details(context, total),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    height: 18,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        children: [
                          Icon(icon, color: color, size: 16),
                          const SizedBox(width: 3),
                          Text(
                            tr('Контакторы'),
                            style: smallText.copyWith(fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 3),
                  _readout(
                    label,
                    style: TextStyle(
                      color: color,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                    height: 19,
                  ),
                  SizedBox(
                    height: 19,
                    child: Row(
                      children: [
                        Expanded(
                          child: _readout(
                            text,
                            style: const TextStyle(
                              fontSize: 12,
                              color: ink,
                              fontWeight: FontWeight.w500,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                            height: 18,
                          ),
                        ),
                        const Icon(Icons.chevron_right, size: 12, color: muted),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _details(BuildContext context, RelaySessions? total) {
    String two(int v) => v.toString().padLeft(2, '0');
    final at = total?.at.toLocal();
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 26),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('Включения контактора'), style: section),
              const SizedBox(height: 14),
              if (total != null && at != null) ...[
                Text(
                  tr(
                    '${_sessionCount(total.count)} ${_sessionsLabel(total.count)}',
                  ),
                  style: headline,
                ),
                Text(
                  tr(
                    'LBC  21 65    ${two(at.day)}.${two(at.month)}.${at.year}  ${two(at.hour)}:${two(at.minute)}',
                  ),
                  style: smallText,
                ),
              ] else
                Text(tr('Нет показаний счётчика LBC 21 65'), style: smallText),
              const SizedBox(height: 16),
              line,
              const SizedBox(height: 16),
              Text(
                tr(
                  'LBC считает сеансы с активным плюсовым реле. Зарядки тоже учитываются.',
                ),
                style: TextStyle(fontSize: 16, height: 1.4),
              ),
              const SizedBox(height: 10),
              Text(
                tr('Число выключений и процент износа неизвестны.'),
                style: smallText,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
