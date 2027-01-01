import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaf_link/battery_run.dart';
import 'package:leaf_link/i18n.dart';
import 'package:leaf_link/trip_export.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Trip HTML and CSV use the selected language across the export isolate',
    () async {
      final original = LeafLanguage.current.value;
      final folder = await Directory.systemTemp.createTemp('trip-locale-');
      addTearDown(() async {
        LeafLanguage.current.value = original;
        await folder.delete(recursive: true);
      });
      final start = DateTime(2026, 12, 31, 12);
      final run = BatteryRun(
        kind: RunKind.trip,
        start: start,
        tripLayoutKwh: 62,
      )..add(start, {'volts': 372.4, 'amps': 0, 'speed': 5.2, 'soc': 62.5});
      final export = TripExport(run);
      final template = await rootBundle.loadString('assets/trip.html');
      await LeafLanguage.restore(folder);
      expect(LeafLanguage.isEnglish, isTrue);
      for (final locale in LeafLanguage.locales) {
        await LeafLanguage.choose(locale, folder);
        final english = locale.languageCode == 'en';
        final html = await (await prepareTripFile(
          run,
          TripFormat.html,
          folder,
        )).readAsString();
        final csvBytes = await (await prepareTripFile(
          run,
          TripFormat.csv,
          folder,
        )).readAsBytes();
        final csv = utf8.decode(csvBytes);
        expect(html, export.html(template));
        expect(csvBytes, utf8.encode(export.csv()));
        expect(html, contains('<html lang="${locale.languageCode}">'));
        expect(html, isNot(contains('{{')));
        expect(html, isNot(contains('__TRIP_JSON__')));
        expect(
          html,
          contains(
            english ? 'Internal resistance' : 'Внутреннее сопротивление',
          ),
        );
        expect(html, contains(english ? 'Sample time' : 'Время замера'));
        expect(
          html,
          contains(english ? "'Speed','km/h'" : "'Скорость','км/ч'"),
        );
        expect(html, contains(english ? "'MΩ'" : "'МОм'"));
        expect(html, contains(english ? "'mΩ'" : "'мОм'"));
        expect(html, contains(jsonEncode(export.data())));
        expect(csv, contains(english ? 'Speed km/h' : 'Скорость км/ч'));
        expect(csv, contains(english ? ';372.4;' : ';372,4;'));
        if (english) {
          expect(RegExp('[а-яА-ЯёЁ]').hasMatch(html), isFalse);
          expect(RegExp('[а-яА-ЯёЁ]').hasMatch(csv), isFalse);
        }
      }
    },
  );
}
