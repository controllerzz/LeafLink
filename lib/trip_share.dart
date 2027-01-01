import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'battery_run.dart';
import 'theme.dart';
import 'trip_export.dart';
import 'i18n.dart';

class TripShareButton extends StatefulWidget {
  const TripShareButton({super.key, required this.run});
  final BatteryRun run;

  @override
  State<TripShareButton> createState() => _TripShareButtonState();
}

class _TripShareButtonState extends State<TripShareButton> {
  bool busy = false;

  Future<void> _open() async {
    final run = widget.run;
    int? capacity = run.estimatedKwh;
    final format = await showModalBottomSheet<TripFormat>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: StatefulBuilder(
            builder: (context, refresh) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(tr('Поделиться поездкой'), style: section),
                const SizedBox(height: 8),
                Text(
                  tr(
                    'В файле будут время и показания. VIN и адрес адаптера исключены.',
                  ),
                  style: smallText,
                ),
                if (run.tripCells.points.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(tr('Схема модулей'), style: smallText),
                  const SizedBox(height: 5),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final n in <int?>[null, 40, 62])
                        ChoiceChip(
                          label: Text(tr(n == null ? 'Без схемы' : '$n кВт·ч')),
                          onSelected: (_) => refresh(() => capacity = n),
                          selected: capacity == n,
                          showCheckmark: false,
                          selectedColor: const Color(0xffffebd8),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                for (final type in TripFormat.values)
                  ListTile(
                    key: ValueKey('export-${type.name}'),
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      type == TripFormat.html
                          ? Icons.insights_rounded
                          : Icons.table_chart_outlined,
                      color: orange,
                    ),
                    title: Text(
                      tr(
                        type == TripFormat.html
                            ? 'Отчёт с графиками'
                            : 'Таблица замеров',
                      ),
                    ),
                    subtitle: Text(
                      tr(
                        type == TripFormat.html
                            ? 'HTML для браузера'
                            : 'CSV для Excel и Numbers',
                      ),
                      style: smallText,
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.pop(context, type),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (format == null || !mounted) return;
    setState(() => busy = true);
    try {
      await shareTrip(run, format, capacity: capacity ?? 0);
    } catch (error) {
      if (!mounted) return;
      final failed = error is PlatformException && error.code == 'unavailable'
          ? 'Не удалось открыть меню отправки'
          : 'Не удалось подготовить или передать файл';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr(failed))));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => IconButton(
    key: const ValueKey('share-trip'),
    tooltip: tr('Поделиться поездкой'),
    onPressed: busy ? null : _open,
    icon: busy
        ? const SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Icon(
            Theme.of(context).platform == TargetPlatform.iOS
                ? Icons.ios_share_rounded
                : Icons.share_outlined,
            color: ink,
          ),
  );
}
