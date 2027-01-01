import 'package:flutter/material.dart';

import 'battery_run.dart';
import 'theme.dart';
import 'i18n.dart';

/// Returns one observation. The caller chooses the vehicle and persists it.
Future<BatteryRun?> manualReading(BuildContext context, {String? vin}) =>
    Navigator.of(context).push<BatteryRun>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _ReadingForm(vin: vin),
      ),
    );

enum _Metric {
  soh('SOH', '%', 100),
  hx('Hx', '%', 200),
  batteryKm('Пробег батареи', 'км', 999999),
  odo('Одометр автомобиля', 'км', 999999),
  calendar('Календарные потери', 'п. п.', 100),
  cycling('Потери от циклов', 'п. п.', 100),
  resistance('Сопротивление изоляции', 'МОм', null);

  const _Metric(this.label, this.unit, this.limit);
  final String label, unit;
  final int? limit;

  bool get integer => this == batteryKm || this == odo;

  num? parse(String text) {
    final raw = text.trim().replaceAll(',', '.');
    if (!RegExp(r'^(?:\d+|\d{1,3}(?:[ \u00a0\u202f]\d{3})+)(?:\.\d+)?$')
        .hasMatch(raw)) {
      return null;
    }
    final digits = raw.replaceAll(RegExp(r'[ \u00a0\u202f]'), '');
    if (integer) return int.tryParse(digits);
    final value = double.tryParse(digits);
    if (value == null) return null;
    // Keep resistance in kΩ in schema 1. Validate the converted value too,
    // since an otherwise finite input can overflow when scaled.
    return this == resistance ? value * 1000 : value;
  }

  String? validate(String? text) {
    if (text == null || text.trim().isEmpty) return null;
    final value = parse(text);
    if (value == null || !value.isFinite || value < 0) {
      return integer ? 'Укажите целое число от 0' : 'Укажите число от 0';
    }
    if (limit != null && value > limit!) return 'Допустимо до $limit $unit';
    return null;
  }
}

class _ReadingForm extends StatefulWidget {
  const _ReadingForm({this.vin});
  final String? vin;
  @override
  State<_ReadingForm> createState() => _ReadingFormState();
}

class _ReadingFormState extends State<_ReadingForm> {
  final _form = GlobalKey<FormState>();
  final _fields = {for (final m in _Metric.values) m: TextEditingController()};
  final _day = TextEditingController(text: _format(DateTime.now()));
  bool _empty = false;

  static String _format(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}.${date.month.toString().padLeft(2, '0')}.${date.year}';

  // A phone number pad may have no period key. Also accept DDMMYYYY.
  DateTime? _date(DateTime now) {
    final match = RegExp(r'^(\d\d)([./-]?)(\d\d)\2(\d{4})$')
        .firstMatch(_day.text.trim());
    if (match == null) return null;
    final day = int.parse(match[1]!);
    final month = int.parse(match[3]!);
    final year = int.parse(match[4]!);
    final date = DateTime(
      year,
      month,
      day,
      now.hour,
      now.minute,
      now.second,
      now.millisecond,
      now.microsecond,
    );
    if (year < 2019 ||
        date.year != year ||
        date.month != month ||
        date.day != day ||
        date.isAfter(now)) {
      return null;
    }
    return date;
  }

  @override
  void dispose() {
    _day.dispose();
    for (final controller in _fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _save() {
    FocusScope.of(context).unfocus();
    final errors = _form.currentState!.validateGranularly();
    if (errors.isNotEmpty) {
      final first = errors.first;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (first.mounted) {
          Scrollable.ensureVisible(first.context, alignment: .35);
        }
      });
      return;
    }
    final values = <String, num>{
      for (final field in _fields.entries)
        if (field.value.text.trim().isNotEmpty)
          field.key.name: field.key.parse(field.value.text)!,
    };
    if (values.isEmpty) {
      setState(() => _empty = true);
      return;
    }
    Navigator.of(context).pop(
      BatteryRun(
        kind: RunKind.manual,
        vin: widget.vin,
        start: _date(DateTime.now())!,
        values: values,
        complete: true,
      ),
    );
  }

  Widget _metric(_Metric metric) => Padding(
    padding: const EdgeInsets.only(top: 14),
    child: TextFormField(
      key: ValueKey('manual-${metric.name}'),
      controller: _fields[metric],
      keyboardType: TextInputType.numberWithOptions(decimal: !metric.integer),
      textInputAction: metric == _Metric.resistance
          ? TextInputAction.done
          : TextInputAction.next,
      onChanged: (_) {
        if (_empty) setState(() => _empty = false);
      },
      validator: metric.validate,
      decoration: InputDecoration(
        isDense: true,
        labelText: tr(metric.label),
        floatingLabelBehavior: FloatingLabelBehavior.always,
        suffixText: tr(metric.unit),
        border: const OutlineInputBorder(),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(tr('Ручной замер'), style: section),
      ),
      leading: IconButton(
        tooltip: tr('Отменить'),
        icon: const Icon(Icons.close),
        onPressed: () => Navigator.pop(context),
      ),
    ),
    body: SafeArea(
      top: false,
      child: Center(
        child: ConstrainedBox(
          constraints: pageBounds(context),
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 18),
                  child: Form(
                    key: _form,
                    autovalidateMode: AutovalidateMode.onUserInteractionIfError,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr(
                            'Замер останется на телефоне, вне архива батареи.',
                          ),
                          style: smallText,
                        ),
                        const SizedBox(height: 17),
                        TextFormField(
                          key: const ValueKey('manual-date'),
                          controller: _day,
                          keyboardType: TextInputType.number,
                          textInputAction: TextInputAction.next,
                          onTap: () => _day.selection = TextSelection(
                            baseOffset: 0,
                            extentOffset: _day.text.length,
                          ),
                          validator: (_) => _date(DateTime.now()) == null
                              ? 'С 01.01.2019 по сегодня'
                              : null,
                          decoration: InputDecoration(
                            isDense: true,
                            labelText: tr('Дата замера (ДД.ММ.ГГГГ)'),
                            helperText: tr('Можно без точек'),
                            prefixIcon: Icon(
                              Icons.calendar_today_outlined,
                              size: 20,
                            ),
                            border: OutlineInputBorder(),
                          ),
                        ),
                        _metric(_Metric.soh),
                        _metric(_Metric.hx),
                        _metric(_Metric.batteryKm),
                        _metric(_Metric.odo),
                        const SizedBox(height: 8),
                        Text(
                          tr('Для расчёта нужны оба пробега на одну дату.'),
                          style: smallText,
                        ),
                        const SizedBox(height: 16),
                        line,
                        const SizedBox(height: 16),
                        Text(tr('Данные из отчёта'), style: section),
                        const SizedBox(height: 6),
                        Text(
                          tr('Укажите суммарные потери SOH.'),
                          style: smallText,
                        ),
                        _metric(_Metric.calendar),
                        _metric(_Metric.cycling),
                        _metric(_Metric.resistance),
                      ],
                    ),
                  ),
                ),
              ),
              line,
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
                child: Column(
                  children: [
                    if (_empty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          tr('Введите хотя бы один показатель'),
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    action('Сохранить', _save),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
