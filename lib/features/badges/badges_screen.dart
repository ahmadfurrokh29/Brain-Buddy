import 'dart:math' as math;

import 'package:confetti/confetti.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/avatars.dart';
import '../../core/badges.dart';
import '../../core/haptics.dart';
import '../../core/providers.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../../widgets/squad_mascot.dart';
import '../game/game_screen.dart';

/// A badge as a coloured circle with its emoji. Locked: grey, faded, with a small lock.
class BadgeIcon extends StatelessWidget {
  final BadgeDef badge;
  final bool earned;
  final double size;
  const BadgeIcon({super.key, required this.badge, required this.earned, this.size = 56});

  @override
  Widget build(BuildContext context) {
    final circle = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: earned
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color.lerp(badge.color, Colors.white, 0.35)!, badge.color],
              )
            : null,
        color: earned ? null : context.muted.withValues(alpha: 0.12),
        boxShadow: earned ? [BoxShadow(color: badge.color.withValues(alpha: 0.35), blurRadius: size / 5, offset: Offset(0, size / 14))] : null,
      ),
      child: Opacity(
        opacity: earned ? 1 : 0.35,
        child: Text(badge.emoji, style: TextStyle(fontSize: size * 0.48)),
      ),
    );
    if (earned) return circle;
    return Stack(clipBehavior: Clip.none, children: [
      circle,
      Positioned(
        right: -2,
        bottom: -2,
        child: CircleAvatar(
          radius: size * 0.15,
          backgroundColor: Theme.of(context).colorScheme.surface,
          child: Icon(Icons.lock_rounded, size: size * 0.18, color: context.muted),
        ),
      ),
    ]);
  }
}

/// Home: earned badges first, then the locked ones, in one scrolling row. Also celebrates new badges.
class BadgesRow extends ConsumerStatefulWidget {
  const BadgesRow({super.key});

  @override
  ConsumerState<BadgesRow> createState() => _BadgesRowState();
}

class _BadgesRowState extends ConsumerState<BadgesRow> {
  @override
  void initState() {
    super.initState();
    GameScreen.isOpen.addListener(_gameClosed);
  }

  @override
  void dispose() {
    GameScreen.isOpen.removeListener(_gameClosed);
    super.dispose();
  }

  /// Badges earned in a game are celebrated back on Home, once the game's page has slid away.
  void _gameClosed() {
    if (GameScreen.isOpen.value) return;
    Future<void>.delayed(const Duration(milliseconds: 450), () {
      if (!mounted || GameScreen.isOpen.value) return;
      _celebrate(ref.read(badgesProvider).value?.unseen ?? const []);
    });
  }

  void _celebrate(List<String> unseen) {
    if (unseen.isEmpty || GameScreen.isOpen.value) return;
    // Signing out: Home is still on screen for a moment while the phone is cleared. Nothing to celebrate.
    if (FirebaseAuth.instance.currentUser == null) return;
    celebrateBadges(context, ref, unseen);
  }

  @override
  Widget build(BuildContext context) {
    // While the badges are being worked out again, the old list (with badges just celebrated) is still
    // attached: only a finished list counts.
    ref.listen(badgesProvider, (_, next) {
      if (!next.isLoading) _celebrate(next.value?.unseen ?? const []);
    });
    final state = ref.watch(badgesProvider).value;
    if (state == null) return const SizedBox.shrink();
    final order = [...kBadges.where((b) => state.earned.containsKey(b.id)), ...kBadges.where((b) => !state.earned.containsKey(b.id))];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionTitle(
        'Badges  ${state.earned.length}/${kBadges.length}',
        trailing: TextButton(onPressed: () => context.push('/badges'), child: const Text('See all')),
      ),
      SizedBox(
        height: 92,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: order.length,
          separatorBuilder: (_, _) => const SizedBox(width: 12),
          itemBuilder: (context, i) {
            final b = order[i];
            final earned = state.earned.containsKey(b.id);
            return GestureDetector(
              onTap: () => showBadgeDetails(context, ref, b, state.earned[b.id]),
              child: SizedBox(
                width: 64,
                child: Column(children: [
                  BadgeIcon(badge: b, earned: earned),
                  const SizedBox(height: 6),
                  Text(b.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 11, color: earned ? null : context.muted, fontWeight: FontWeight.w700)),
                ]),
              ),
            ).animate().fadeIn(delay: (40 * i).ms).scale(begin: const Offset(0.85, 0.85));
          },
        ),
      ),
    ]);
  }
}

/// All badges in a grid, with what each one takes.
class BadgesScreen extends ConsumerWidget {
  const BadgesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(badgesProvider).value;
    final earned = state?.earned ?? const {};
    // Tall enough for the icon, a two-line name and the date at the phone's text size, so long names like
    // "First clean day" never run out of the tile (a fixed shape did with large text).
    final text = MediaQuery.textScalerOf(context);
    final tileHeight = 8 + 20 + 60 + 8 + 2 * text.scale(13) * 1.35 + 2 + text.scale(11) * 1.35 + 6;
    Widget grid(List<BadgeDef> badges) => SliverGrid.builder(
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 140, mainAxisSpacing: 12, crossAxisSpacing: 12, mainAxisExtent: tileHeight,
      ),
      itemCount: badges.length,
      itemBuilder: (context, i) {
        final b = badges[i];
        final on = earned.containsKey(b.id);
        return BBCard(
          onTap: () => showBadgeDetails(context, ref, b, earned[b.id]),
          padding: const EdgeInsets.all(10),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            BadgeIcon(badge: b, earned: on, size: 60),
            const SizedBox(height: 8),
            Text(b.name, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, height: 1.3)),
            const SizedBox(height: 2),
            Text(
              on ? DateFormat('d MMM').format(DateTime.parse(earned[b.id]!)) : 'Locked',
              maxLines: 1,
              style: TextStyle(fontSize: 11, height: 1.3, color: context.muted),
            ),
          ]),
        ).animate().fadeIn(delay: (30 * i).ms).slideY(begin: 0.1);
      },
    );
    final habits = kBadges.where((b) => !b.game).toList();
    final game = kBadges.where((b) => b.game).toList();
    int count(List<BadgeDef> list) => list.where((b) => earned.containsKey(b.id)).length;
    return Scaffold(
      appBar: AppBar(title: Text('Badges  ${earned.length}/${kBadges.length}')),
      body: CustomScrollView(slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
          sliver: SliverToBoxAdapter(child: SectionTitle('Habits  ${count(habits)}/${habits.length}')),
        ),
        SliverPadding(padding: const EdgeInsets.symmetric(horizontal: 16), sliver: grid(habits)),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          sliver: SliverToBoxAdapter(
            child: SectionTitle(
              'Scroll Stopper  ${count(game)}/${game.length}',
              trailing: TextButton(onPressed: () => context.push('/game'), child: const Text('Play')),
            ),
          ),
        ),
        SliverPadding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), sliver: grid(game)),
      ]),
    );
  }
}

/// What a badge takes, in a card in the middle of the screen (like the celebration).
/// An earned badge can be celebrated again.
void showBadgeDetails(BuildContext context, WidgetRef ref, BadgeDef b, String? earnedOn) {
  Haptics.tick();
  final earned = earnedOn != null;
  showDialog<void>(
    context: context,
    useRootNavigator: true,
    builder: (dialog) {
      final t = Theme.of(dialog).textTheme;
      return Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 32),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 12),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            BadgeIcon(badge: b, earned: earned, size: 96).animate().scale(begin: const Offset(0.7, 0.7), duration: 300.ms, curve: Curves.easeOutBack),
            const SizedBox(height: 16),
            Text(b.name, style: t.headlineSmall, textAlign: TextAlign.center),
            const SizedBox(height: 4),
            Text(b.description, textAlign: TextAlign.center, style: TextStyle(color: dialog.muted)),
            for (final m in mascotsUnlockedBy([b.id])) ...[
              const SizedBox(height: 12),
              Row(mainAxisSize: MainAxisSize.min, children: [
                MascotIcon(mascot: m, size: 32),
                const SizedBox(width: 6),
                Flexible(child: Text('Unlocks the ${m.name} mascot', style: const TextStyle(fontWeight: FontWeight.w700))),
              ]),
            ],
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: (earned ? b.color : dialog.muted).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                earned ? 'Earned on ${DateFormat('d MMMM yyyy').format(DateTime.parse(earnedOn))}' : 'Not earned yet',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(height: 12),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              if (earned)
                TextButton.icon(
                  onPressed: () {
                    Navigator.pop(dialog);
                    celebrateBadges(context, ref, [b.id], replay: true);
                  },
                  icon: const Icon(Icons.celebration_rounded),
                  label: const Text('Celebrate again'),
                ),
              TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Close')),
            ]),
          ]),
        ),
      );
    },
  );
}

bool _celebrating = false;

/// The pop-up for new badges: confetti from the top, the badge bouncing in, and a happy vibration.
/// Marks them as seen first, so they are celebrated only once.
Future<void> celebrateBadges(BuildContext context, WidgetRef ref, List<String> ids, {bool replay = false}) async {
  if (!replay) {
    // A list worked out before the last celebration can still hold badges celebrated since.
    final seen = BadgeStore(ref.read(prefsProvider)).seen;
    ids = [for (final id in ids) if (!seen.contains(id)) id];
  }
  if (_celebrating || ids.isEmpty) return;
  _celebrating = true;
  if (!replay) BadgeStore(ref.read(prefsProvider)).markSeen(ids);
  // Wait for the current frame (this can be called from a provider listener during build).
  await Future<void>.delayed(Duration.zero);
  if (!context.mounted) {
    _celebrating = false;
    return;
  }
  Haptics.success();
  await showGeneralDialog<void>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: Colors.black54,
    transitionDuration: const Duration(milliseconds: 250),
    pageBuilder: (_, _, _) => _Celebration(badges: ids.map(badgeById).toList()),
    transitionBuilder: (_, anim, _, child) => FadeTransition(opacity: anim, child: child),
  );
  _celebrating = false;
  if (!replay) ref.invalidate(badgesProvider);
}

class _Celebration extends StatefulWidget {
  final List<BadgeDef> badges;
  const _Celebration({required this.badges});

  @override
  State<_Celebration> createState() => _CelebrationState();
}

class _CelebrationState extends State<_Celebration> {
  final _confetti = ConfettiController(duration: const Duration(milliseconds: 1600));

  @override
  void initState() {
    super.initState();
    _confetti.play();
  }

  @override
  void dispose() {
    _confetti.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final main = widget.badges.first;
    final more = widget.badges.length - 1;
    final mascots = mascotsUnlockedBy(widget.badges.map((b) => b.id));
    return Stack(alignment: Alignment.center, children: [
      Material(
        color: Colors.transparent,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 32),
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 16),
          decoration: BoxDecoration(color: Theme.of(context).colorScheme.surface, borderRadius: BorderRadius.circular(28)),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(more > 0 ? '${widget.badges.length} new badges!' : 'New badge!', style: t.titleMedium?.copyWith(color: BB.mintDark, fontWeight: FontWeight.w800))
                .animate()
                .fadeIn(),
            const SizedBox(height: 16),
            BadgeIcon(badge: main, earned: true, size: 110)
                .animate()
                .scale(begin: const Offset(0.2, 0.2), duration: 600.ms, curve: Curves.elasticOut)
                .then()
                .shimmer(duration: 900.ms, color: Colors.white54),
            const SizedBox(height: 16),
            Text(main.name, style: t.headlineSmall, textAlign: TextAlign.center).animate().fadeIn(delay: 200.ms).slideY(begin: 0.3),
            const SizedBox(height: 4),
            Text(main.description, style: TextStyle(color: context.muted), textAlign: TextAlign.center).animate().fadeIn(delay: 300.ms),
            if (more > 0) ...[
              const SizedBox(height: 16),
              Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
                for (final (i, b) in widget.badges.skip(1).indexed)
                  BadgeIcon(badge: b, earned: true, size: 44).animate().fadeIn(delay: (400 + 80 * i).ms).scale(begin: const Offset(0.5, 0.5)),
              ]),
            ],
            if (mascots.isNotEmpty) ...[
              const SizedBox(height: 16),
              _MascotUnlocked(mascots: mascots).animate().fadeIn(delay: 500.ms).slideY(begin: 0.2),
            ],
            const SizedBox(height: 20),
            FilledButton(
              onPressed: () {
                Haptics.tap();
                Navigator.pop(context);
              },
              child: const Text('Nice!'),
            ),
          ]),
        ),
      ),
      Align(
        alignment: Alignment.topCenter,
        child: ConfettiWidget(
          confettiController: _confetti,
          blastDirection: math.pi / 2,
          blastDirectionality: BlastDirectionality.explosive,
          emissionFrequency: 0.06,
          numberOfParticles: 18,
          maxBlastForce: 22,
          minBlastForce: 8,
          gravity: 0.25,
          colors: const [BB.mint, BB.coral, BB.sun, Color(0xFF7B61FF), Color(0xFF4D96FF)],
        ),
      ),
    ]);
  }
}

/// In the badge celebration: the profile mascots this badge unlocked.
class _MascotUnlocked extends StatelessWidget {
  final List<SquadMascot> mascots;
  const _MascotUnlocked({required this.mascots});

  @override
  Widget build(BuildContext context) {
    final names = mascots.map((m) => m.name).join(' and ');
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
      decoration: BoxDecoration(color: BB.mint.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(18)),
      child: Row(children: [
        for (final m in mascots) MascotIcon(mascot: m, size: 48),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(mascots.length > 1 ? 'New mascots unlocked!' : 'New mascot unlocked!',
                style: TextStyle(fontWeight: FontWeight.w800, color: context.accent)),
            Text('$names. ${mascots.length > 1 ? 'Pick one' : 'Pick it'} from your name in Settings.', style: TextStyle(color: context.muted, fontSize: 13)),
          ]),
        ),
      ]),
    );
  }
}
