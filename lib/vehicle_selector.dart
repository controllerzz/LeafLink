import 'package:flutter/material.dart';

import 'session.dart';
import 'theme.dart';
import 'vin_privacy.dart';
import 'i18n.dart';

String vehicleLabel(String? id) => id == null
    ? 'Без VIN'
    : id.contains('-')
    ? 'Кузов $id'
    : 'VIN $id';

class VehicleLabel extends StatelessWidget {
  const VehicleLabel(this.id, {super.key, this.style, this.suffix = ''});
  final String? id;
  final TextStyle? style;
  final String suffix;

  @override
  Widget build(BuildContext context) {
    final number = id;
    if (number == null) {
      return Text(tr('${vehicleLabel(null)}$suffix'), style: style);
    }
    final hidden = VinPrivacy.hidden(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onDoubleTap: VinPrivacy.toggleOf(context),
      child: hidden
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  tr(number.contains('-') ? 'Кузов ' : 'VIN '),
                  style: style,
                ),
                VinMask(style: style),
                if (suffix.isNotEmpty) Text(tr(suffix), style: style),
              ],
            )
          : Text(tr('${vehicleLabel(number)}$suffix'), style: style),
    );
  }
}

/// The picker scopes browsing only. The recorder always uses its own VIN.
class VehiclePage extends StatelessWidget {
  const VehiclePage({super.key, required this.session, required this.child});
  final LeafSession session;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ids = session.vehicles;
    final id = session.selectedVin;
    final enabled = ids.length > 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (enabled || id != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
            child: Material(
              color: Colors.white,
              borderRadius: BorderRadius.circular(24),
              child: InkWell(
                key: const ValueKey('vehicle-picker'),
                borderRadius: BorderRadius.circular(24),
                onTap: enabled ? () => _choose(context, ids) : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 15,
                    vertical: 12,
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.directions_car_outlined,
                        color: orange,
                        size: 22,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FittedBox(
                          alignment: Alignment.centerLeft,
                          fit: BoxFit.scaleDown,
                          child: VehicleLabel(
                            id,
                            style: const TextStyle(
                              color: ink,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                      if (enabled)
                        const Icon(Icons.expand_more_rounded, color: muted),
                    ],
                  ),
                ),
              ),
            ),
          ),
        Expanded(child: child),
      ],
    );
  }

  Future<void> _choose(BuildContext context, List<String?> ids) async {
    // Use the row index so "Без VIN" is distinct from dismissing the sheet.
    final row = await showModalBottomSheet<int>(
      context: context,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Text(tr('Автомобиль'), style: section),
            ),
            for (var i = 0; i < ids.length; i++)
              ListTile(
                key: ValueKey('vehicle-${ids[i] ?? "unknown"}'),
                title: FittedBox(
                  alignment: Alignment.centerLeft,
                  fit: BoxFit.scaleDown,
                  child: VehicleLabel(ids[i]),
                ),
                subtitle:
                    session.reading != null && session.reading!.vin == ids[i]
                    ? Text(tr('Подключён'))
                    : null,
                trailing: ids[i] == session.selectedVin
                    ? const Icon(Icons.check_rounded, color: orange)
                    : null,
                onTap: () => Navigator.pop(context, i),
              ),
          ],
        ),
      ),
    );
    if (row != null && context.mounted) session.selectVehicle(ids[row]);
  }
}
