import 'package:flutter/material.dart';

import '../core/avatars.dart';
import '../theme/app_theme.dart';
import 'squad_mascot.dart';

/// Someone's profile picture: their Brain Bean mascot in a soft mint circle.
class UserAvatar extends StatelessWidget {
  final String? avatar;
  final double size;
  final bool highlight;
  const UserAvatar({super.key, required this.avatar, this.size = 40, this.highlight = false});

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: highlight ? BB.mint.withValues(alpha: 0.22) : BB.mintLight.withValues(alpha: 0.6),
          border: highlight ? Border.all(color: BB.mint, width: size > 48 ? 2.5 : 2) : null,
        ),
        child: MascotIcon(mascot: avatarMascot(avatar), size: size * 0.86),
      );
}
