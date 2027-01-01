import 'package:flutter/material.dart';

import 'i18n.dart';

const paper = Color(0xfffcfaf7);
const orange = Color(0xfff76108);
const ink = Color(0xff191817);
const rule = Color(0xffdedbd5);
const muted = Color(0xff68645f);
const headline = TextStyle(
  fontSize: 32,
  height: 1.2,
  fontWeight: FontWeight.w800,
  letterSpacing: -0.8,
  color: ink,
);
const smallText = TextStyle(fontSize: 14, color: muted, height: 1.4);
const line = Divider(thickness: .8, height: 1, color: rule);
const section = TextStyle(
  fontSize: 21,
  fontWeight: FontWeight.w700,
  letterSpacing: -.55,
);

bool tabletLandscape(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return size.shortestSide >= 600 &&
      size.width >= 900 &&
      size.width > size.height;
}

BoxConstraints pageBounds(BuildContext context, {double compact = 620}) =>
    BoxConstraints(
      maxWidth: tabletLandscape(context)
          ? (MediaQuery.sizeOf(context).width - 32).clamp(0, 1520).toDouble()
          : compact,
    );

Widget action(String label, VoidCallback? onTap) => SizedBox(
  width: double.infinity,
  child: FilledButton(
    onPressed: onTap,
    style: FilledButton.styleFrom(
      minimumSize: const Size(0, 51),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
      textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
    ),
    child: Text(tr(label)),
  ),
);
