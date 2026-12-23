import 'package:flutter/material.dart';

import '../core/parent_control.dart' show AlertLook;
import '../theme/app_theme.dart';

/// A push that arrives while Brain Bean is open (Android only shows them by itself in the background):
/// a floating card at the bottom with an icon, a bold title, a line of text and an optional "View".
/// It leaves by itself after a few seconds and can be swiped away.
SnackBar pushPopup({
  required bool dark,
  required String title,
  required String body,
  required AlertLook look,
  VoidCallback? onView,
}) {
  final ink = dark ? Colors.white : BB.ink;
  final muted = dark ? BB.greyOnDark : BB.grey;
  return SnackBar(
    behavior: SnackBarBehavior.floating,
    backgroundColor: dark ? BB.nightRaised : Colors.white,
    elevation: 8,
    margin: const EdgeInsets.fromLTRB(12, 0, 12, 14),
    padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    dismissDirection: DismissDirection.horizontal,
    duration: const Duration(seconds: 6),
    content: Row(children: [
      Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(color: look.color.withValues(alpha: 0.15), shape: BoxShape.circle),
        child: Icon(look.icon, color: look.color, size: 21),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: TextStyle(color: ink, fontWeight: FontWeight.w800, fontSize: 15)),
          if (body.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(body, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: muted, fontSize: 13, height: 1.3)),
          ],
        ]),
      ),
      if (onView != null)
        TextButton(
          onPressed: onView,
          child: const Text('View', style: TextStyle(fontWeight: FontWeight.w800)),
        ),
    ]),
  );
}
