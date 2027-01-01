import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Locale;

import 'i18n_en.dart';

/// The language is a phone preference. Changing it never reopens the ELM
/// channel or changes the vehicle, stored samples or ongoing trip.
abstract final class LeafLanguage {
  static const locales = [Locale('en'), Locale('ru')];
  static final current = ValueNotifier<Locale>(locales.first);
  static bool get isEnglish => current.value.languageCode == 'en';
  static Future<void> _writes = Future.value();

  static File _file(Directory directory) =>
      File('${directory.path}/language.txt');

  static Future<void> restore(Directory? directory) async {
    await _writes;
    var selected = locales.first;
    if (directory != null) {
      try {
        final code = (await _file(directory).readAsString()).trim();
        if (code == 'ru') selected = locales.last;
      } on FileSystemException {
        // A missing preference on a new install selects English.
      }
    }
    current.value = selected;
  }

  static Future<bool> choose(Locale locale, Directory? directory) {
    if (!locales.contains(locale)) return Future.value(false);
    current.value = locale;
    if (directory == null) return Future.value(true);
    final saved = _writes.then((_) async {
      try {
        final target = _file(directory);
        await target.parent.create(recursive: true);
        final temp = File('${target.path}.tmp');
        await temp.writeAsString(locale.languageCode, flush: true);
        await temp.rename(target.path);
        return true;
      } on FileSystemException {
        return false;
      }
    });
    _writes = saved.then((_) {});
    return saved;
  }
}

// Resolve complete messages first. A number of older reports, saved log
// lines and chart legends combine labels with values, units and ECU IDs.
// Match the longest complete label so e.g. a unit cannot split a word.
final _cyrillic = RegExp('[А-Яа-яЁё]');
// A single alternation of the full catalogue is expensive on Android's
// debug VM. Use just the entries starting with the current character.
final _prefixes = () {
  final groups = <int, List<String>>{};
  for (final word in englishMessages.keys) {
    if (word.isEmpty) continue;
    (groups[word.codeUnitAt(0)] ??= []).add(word);
  }
  for (final choices in groups.values) {
    choices.sort((a, b) => b.length.compareTo(a.length));
  }
  return groups;
}();

bool _russian(int code) =>
    (code >= 0x410 && code <= 0x44f) || code == 0x401 || code == 0x451;

String _translateFragments(String source) {
  final result = StringBuffer();
  int copied = 0;
  for (int i = 0; i < source.length; i++) {
    if (i > 0 && _russian(source.codeUnitAt(i - 1))) continue;
    final options = _prefixes[source.codeUnitAt(i)];
    if (options == null) continue;
    for (final key in options) {
      final end = i + key.length;
      if (end > source.length ||
          end < source.length && _russian(source.codeUnitAt(end)) ||
          !source.startsWith(key, i)) {
        continue;
      }
      result
        ..write(source.substring(copied, i))
        ..write(englishMessages[key]);
      copied = end;
      i = end - 1;
      break;
    }
  }
  if (copied == 0) return source;
  result.write(source.substring(copied));
  return result.toString();
}

final _comma = RegExp(r'(?<=\d),(?=\d)');
final _numbers = RegExp(r'^\s*[≈≥≤+−-]?[\d\s .,%°]+$');

/// Presentation only. Never translate values before decoding or persistence.
String tr(String source) {
  if (!LeafLanguage.isEnglish || source.isEmpty) return source;
  final direct = englishMessages[source];
  if (direct != null) return direct;
  if (!_cyrillic.hasMatch(source)) {
    if (source.contains(',') &&
        (_numbers.hasMatch(source) ||
            source.startsWith('SOC ') ||
            source.contains('°C'))) {
      return source.replaceAll(_comma, '.');
    }
    return source;
  }
  return _translateFragments(source)
      .replaceAll(_comma, '.')
      .replaceAll('№', '#');
}

String? trOptional(String? source) => source == null ? null : tr(source);
