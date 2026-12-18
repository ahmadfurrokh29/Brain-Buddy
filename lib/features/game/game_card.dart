import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/haptics.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import 'game_draw.dart';
import 'game_rules.dart';
import 'game_store.dart';
import 'game_world.dart';

/// Home: Scroll Stopper's banner, a Play button and how many plays are left today.
class GameCard extends ConsumerWidget {
  const GameCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref.watch(gameStatsProvider);
    final t = Theme.of(context).textTheme;
    final note = GameStats.unlimited
        ? 'Unlimited plays in the beta'
        : stats.canPlayFromHome
        ? '${stats.playsLeft} of ${GameRules.freePlaysPerDay} plays left today'
        : 'No plays left today. Back tomorrow!';
    return BBCard(
      padding: EdgeInsets.zero,
      onTap: () {
        Haptics.tap();
        context.push('/game');
      },
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          child: const SizedBox(height: 120, child: CustomPaint(painter: _BannerPainter())),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Scroll Stopper', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(
                  stats.bestSeconds > 0 ? 'Best ${GameRules.formatTime(stats.bestSeconds)} · $note' : 'Dodge the reels, save your brain · $note',
                  style: t.bodySmall?.copyWith(color: context.muted),
                ),
              ]),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: () {
                Haptics.tap();
                context.push('/game');
              },
              // The theme's buttons are full width; in this row it must size to its label.
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44), padding: const EdgeInsets.symmetric(horizontal: 18)),
              icon: const Icon(Icons.sports_esports_rounded, size: 20),
              label: const Text('Play'),
            ),
          ]),
        ),
      ]),
    );
  }
}

/// A still from the game: falling reels, a water drop and the happy brain on its hill.
class _BannerPainter extends CustomPainter {
  const _BannerPainter();

  @override
  void paint(Canvas c, Size size) {
    final w = size.width, h = size.height;
    final rect = Offset.zero & size;
    c.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFDFF8EC), Color(0xFFCFF2E0), Color(0xFFBCE9D3)],
        ).createShader(rect),
    );
    final cloud = Paint()..color = Colors.white.withValues(alpha: 0.45);
    for (final (x, y, r) in [(w * 0.18, h * 0.3, 18.0), (w * 0.62, h * 0.2, 14.0), (w * 0.9, h * 0.45, 16.0)]) {
      c.drawCircle(Offset(x, y), r, cloud);
      c.drawCircle(Offset(x + r * 0.72, y + r * 0.14), r * 0.72, cloud);
      c.drawCircle(Offset(x - r * 0.68, y + r * 0.18), r * 0.64, cloud);
    }
    c.drawPath(
      Path()
        ..moveTo(0, h)
        ..lineTo(0, h - 22)
        ..quadraticBezierTo(w / 2, h - 36, w, h - 22)
        ..lineTo(w, h)
        ..close(),
      Paint()..color = const Color(0xFFA9E2C7),
    );
    const s = 0.7;
    drawReelCard(c, x: w * 0.2, y: h * 0.32, w: 46 * s, h: 66 * s, phase: 0.4, theme: ReelTheme.all[1], tempting: false, s: s);
    drawReelCard(c, x: w * 0.78, y: h * 0.42, w: 46 * s, h: 66 * s, phase: 2.1, theme: ReelTheme.all[0], tempting: true, s: s);
    drawReelCard(c, x: w * 0.36, y: h * 0.1, w: 46 * s, h: 66 * s, phase: 1.3, theme: ReelTheme.all[2], tempting: false, s: s);
    drawHealthyItem(c, ItemKind.drop, w * 0.62, h * 0.24, 30, 0.6);
    drawHealthyItem(c, ItemKind.sun, w * 0.92, h * 0.16, 26, 2.0);
    drawBrain(c, w * 0.5, h - 34, 26, 0, tilt: -0.06);
    drawGameText(c, 'SCROLL STOPPER', w * 0.06, h - 14, size: 14, weight: FontWeight.w900, color: const Color(0xFFFF8CB3), outline: kInk, outlineWidth: 3.5, align: -1);
    final pulse = Paint()..color = const Color(0xFFFF5484);
    c.drawCircle(Offset(w * 0.5 + 30, h - 70), 3, pulse);
    c.drawCircle(Offset(w * 0.5 - 34, h - 66), 2.2, pulse..color = const Color(0xFF5BD39D));
    c.drawCircle(Offset(w * 0.5 + math.cos(1) * 40, h - 52), 2, pulse..color = const Color(0xFFFFE066));
  }

  @override
  bool shouldRepaint(_BannerPainter old) => false;
}
