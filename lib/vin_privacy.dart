import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'i18n.dart';

/// Shared above the Navigator so sheets, dialogs and pushed routes also
/// follow the current display setting, independently of live measurements.
class VinPrivacy extends InheritedNotifier<ValueNotifier<bool>> {
  const VinPrivacy({
    super.key,
    required ValueNotifier<bool> hidden,
    required this.onToggle,
    required super.child,
  }) : super(notifier: hidden);

  final VoidCallback onToggle;

  static bool hidden(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<VinPrivacy>()
          ?.notifier
          ?.value ??
      false;

  static VoidCallback? toggleOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<VinPrivacy>()?.onToggle;

  static bool isVinRequest(String request) => const {
    '2181',
    '22F190',
    '0902',
  }.contains(request.replaceAll(' ', '').toUpperCase());
}

/// Blur a placeholder. The hidden VIN never enters the text or semantics tree.
class VinMask extends StatelessWidget {
  const VinMask({super.key, this.style});
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Semantics(
    label: tr('VIN скрыт'),
    excludeSemantics: true,
    child: ClipRect(
      child: ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: 2.8, sigmaY: 2.8),
        child: Text(
          '••••••••••••••',
          style: style,
          maxLines: 1,
          softWrap: false,
        ),
      ),
    ),
  );
}
