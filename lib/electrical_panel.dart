import 'package:flutter/material.dart';

import 'theme.dart';
import 'i18n.dart';

/// All values belong to the supplied observation. Estimates are computed
/// while polling, never reconstructed from possibly stale saved fields.
class ElectricalPanel extends StatelessWidget {
  const ElectricalPanel({super.key, required this.values});
  final Map<String, num> values;

  static String _number(
    num? n,
    String unit, {
    int digits = 2,
    bool estimate = false,
  }) {
    if (n == null || !n.isFinite) return '—';
    final value = n.toStringAsFixed(digits).replaceFirst('.', ',');
    return '${estimate ? '≈ ' : ''}$value $unit';
  }

  // The number may alternate between a dash and a long estimate. Its
  // width must not change the wrapping or height of the sensor label.
  Widget _row(
    String label,
    String reading, {
    String? detail,
    bool source = false,
  }) {
    const title = TextStyle(
      fontSize: 15,
      fontWeight: FontWeight.w500,
      color: ink,
    );
    Widget slot(String text, TextStyle style, {bool right = false}) => Builder(
      builder: (context) => SizedBox(
        height:
            MediaQuery.textScalerOf(context).scale(style.fontSize!) *
            (style.height ?? 1.25),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: right ? Alignment.centerRight : Alignment.centerLeft,
          child: Text(tr(text), style: style),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                flex: 57,
                child: source
                    ? slot(label, title)
                    : Text(tr(label), style: title),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 43,
                child: slot(
                  reading,
                  TextStyle(
                    fontSize: 17,
                    color: reading == '—' ? muted : ink,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                  right: true,
                ),
              ),
            ],
          ),
          if (detail != null) slot(detail, smallText),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final vcm = values['battery12Volts'];
    final fallback =
        (vcm == null || !vcm.isFinite) && values['auxVolts'] != null;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xdfffffff),
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: const Color(0xeaffffff)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x081f160e),
            blurRadius: 16,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.electric_bolt_outlined, color: orange, size: 22),
              SizedBox(width: 6),
              Expanded(child: Text(tr('Электрика'), style: section)),
            ],
          ),
          const SizedBox(height: 6),
          _row(
            fallback ? 'Питание 12 В по LBC' : 'АКБ 12 В по VCM',
            _number(fallback ? values['auxVolts'] : vcm, 'В'),
            source: true,
          ),
          _row('Ток АКБ 12 В', _number(values['battery12Amps'], 'А')),
          _row('Ток батареи по LBC', _number(values['amps'], 'А')),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 5),
            child: line,
          ),
          _row(
            'Кондиционер',
            _number(values['acAmpsEstimate'], 'А', estimate: true),
            detail:
                'Оценка мощности A/C  ${_number(values['acWatts'], 'Вт', digits: 0)}',
          ),
          _row(
            'Инвертор, оценка по тяге',
            _number(values['inverterAmpsEstimate'], 'А', estimate: true),
            detail:
                'Мощность двигателя  ${_number(values['motorWatts'], 'Вт', digits: 0)}',
          ),
          const SizedBox(height: 4),
          Text(tr('≈ Расчёт по мощности без учёта потерь'), style: smallText),
        ],
      ),
    );
  }
}
