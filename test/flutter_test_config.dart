import 'dart:async';
import 'package:leaf_link/i18n.dart';

// The original UI regression suite exercises the Russian interface. Tests
// for fresh installs explicitly restore the language from an empty directory.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  LeafLanguage.current.value = LeafLanguage.locales.last;
  await testMain();
}
