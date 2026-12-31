import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';

import 'common.dart';

/// Placeholders shaped like the cards that are loading, with a soft shimmer. When the content arrives it
/// crossfades in over 200 ms ([LoadFade]).

/// A grey rounded block standing in for text, a number or an icon.
class Bone extends StatelessWidget {
  final double? width;
  final double height;
  final double radius;
  const Bone({super.key, this.width, this.height = 14, this.radius = 8});

  /// A round one, for avatars and badges.
  const Bone.circle(double size, {super.key})
      : width = size,
        height = size,
        radius = size / 2;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: dark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

/// The shimmer that sweeps across a skeleton, again and again.
class Shimmer extends StatelessWidget {
  final Widget child;
  const Shimmer({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return child
        .animate(onPlay: (c) => c.repeat())
        .shimmer(duration: 1300.ms, delay: 200.ms, color: dark ? Colors.white10 : Colors.white70);
  }
}

/// A card-shaped skeleton: a title line, then [lines] shorter lines, at least [height] tall.
class SkeletonCard extends StatelessWidget {
  final double height;
  final int lines;
  final Widget? leading;
  const SkeletonCard({super.key, this.height = 88, this.lines = 2, this.leading});

  @override
  Widget build(BuildContext context) {
    return BBCard(
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: height - 32),
        child: Row(children: [
          if (leading != null) ...[leading!, const SizedBox(width: 14)],
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              const FractionallySizedBox(widthFactor: 0.55, child: Bone(height: 16)),
              for (var i = 0; i < lines; i++) ...[
                const SizedBox(height: 10),
                FractionallySizedBox(widthFactor: i.isEven ? 0.85 : 0.4, child: const Bone(height: 12)),
              ],
            ]),
          ),
        ]),
      ),
    );
  }
}

/// The same shape as a [StatTile]: icon, number, label.
class SkeletonStatTile extends StatelessWidget {
  const SkeletonStatTile({super.key});

  @override
  Widget build(BuildContext context) {
    return const Expanded(
      child: BBCard(
        padding: EdgeInsets.symmetric(vertical: 14, horizontal: 8),
        child: Column(children: [
          Bone.circle(32),
          SizedBox(height: 8),
          Bone(width: 40, height: 22),
          SizedBox(height: 6),
          Bone(width: 56, height: 11),
        ]),
      ),
    );
  }
}

/// A row of three [SkeletonStatTile]s.
class SkeletonStatRow extends StatelessWidget {
  const SkeletonStatRow({super.key});

  @override
  Widget build(BuildContext context) => const Row(children: [
        SkeletonStatTile(),
        SizedBox(width: 10),
        SkeletonStatTile(),
        SizedBox(width: 10),
        SkeletonStatTile(),
      ]);
}

/// A list of card skeletons, for lists loading from the internet (squads, a parent's phones…).
class SkeletonList extends StatelessWidget {
  final int count;
  final double cardHeight;
  final bool avatars;
  final EdgeInsetsGeometry padding;
  const SkeletonList({super.key, this.count = 3, this.cardHeight = 88, this.avatars = true, this.padding = const EdgeInsets.all(20)});

  @override
  Widget build(BuildContext context) {
    return Shimmer(
      child: ListView(
        padding: padding,
        physics: const NeverScrollableScrollPhysics(),
        children: [
          for (var i = 0; i < count; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SkeletonCard(height: cardHeight, leading: avatars ? const Bone.circle(44) : null),
            ),
        ],
      ),
    );
  }
}

/// Crossfades from a skeleton to the content (or between any two states) in 200 ms.
/// Give each state its own [stateKey] (for example `loading` true / false).
class LoadFade extends StatelessWidget {
  final Object stateKey;
  final Widget child;
  const LoadFade({super.key, required this.stateKey, required this.child});

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      // Both states fill the space they're given (the old one fades out on top of the new one's place).
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topCenter,
        children: [...previous, ?current],
      ),
      child: KeyedSubtree(key: ValueKey(stateKey), child: child),
    );
  }
}
