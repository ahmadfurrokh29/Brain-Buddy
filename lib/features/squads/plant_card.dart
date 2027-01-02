import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/providers.dart';
import '../../core/squad_plant_state.dart';
import '../../core/squads.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../../widgets/squad_plant.dart';

/// The squad's plant on its page: the plant itself, its stage, how the squad is doing this week, what
/// happened on Monday (once per person), and the forest of finished trees.
class PlantCard extends ConsumerStatefulWidget {
  final Squad squad;
  final List<SquadMember> members;
  const PlantCard({super.key, required this.squad, required this.members});

  @override
  ConsumerState<PlantCard> createState() => _PlantCardState();
}

class _PlantCardState extends ConsumerState<PlantCard> {
  /// Monday's change, when this person hasn't seen it yet. Kept while the page is open.
  String? _news;
  PlantStage? _grewFrom;

  String get _seenKey => 'plantSeen.${widget.squad.id}';

  @override
  void initState() {
    super.initState();
    _checkNews();
  }

  @override
  void didUpdateWidget(PlantCard old) {
    super.didUpdateWidget(old);
    if (old.squad.plant.week != widget.squad.plant.week) _checkNews();
  }

  void _checkNews() {
    final p = widget.squad.plant;
    final prefs = ref.read(prefsProvider);
    if (p.week.isEmpty || p.change == 'none' || prefs.getString(_seenKey) == p.week) return;
    _news = _newsText(p);
    _grewFrom = p.grewFrom;
    prefs.setString(_seenKey, p.week);
  }

  String _newsText(SquadPlantState p) => switch (p.change) {
        'bloomed' => 'Full bloom! Tree #${p.trees.length} is saved in your forest.',
        'grew' when p.from == 4 => 'A new seed was planted, and it already sprouted!',
        'grew' => 'Your plant grew! It\'s a ${p.plantStage.label.toLowerCase()} now.',
        'drooped' => 'Your plant drooped. Let\'s bring it back this week.',
        'newSeed' => 'A new seed is planted. Time to grow the next tree.',
        _ => '',
      };

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final p = widget.squad.plant;
    final week = plantThisWeek(widget.members, DateTime.now());
    final half = (week.counted + 1) ~/ 2;
    final bloom = p.stage == 4;

    return BBCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_news != null && _news!.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: (p.change == 'drooped' ? BB.sun : BB.mint).withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(_news!, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800)),
          ).animate().fadeIn(duration: 400.ms).slideY(begin: -0.2),
        Row(children: [
          Expanded(child: Text(p.plantStage.label, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
          Text('Stage ${p.stage + 1} of 5', style: TextStyle(color: context.muted, fontWeight: FontWeight.w700)),
        ]),
        Center(
          child: SquadPlantView(stage: p.plantStage, droopy: p.droopy, grewFrom: _grewFrom, size: 220),
        ),
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: LinearProgressIndicator(
            value: p.stage / 4,
            minHeight: 8,
            backgroundColor: BB.mintLight,
            color: p.droopy ? BB.sun : BB.mint,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          bloom
              ? 'In full bloom! This tree is saved in your forest. A new seed is planted on Monday.'
              : p.droopy
                  ? 'Needs some care this week. ${p.weeksToBloom} good ${p.weeksToBloom == 1 ? 'week' : 'weeks'} to bloom.'
                  : '${p.weeksToBloom} good ${p.weeksToBloom == 1 ? 'week' : 'weeks'} to bloom.',
          style: TextStyle(color: context.muted),
        ),
        const Divider(height: 24),
        Row(children: [
          Icon(week.counted > 0 && week.onTrack >= half ? Icons.check_circle_rounded : Icons.water_drop_rounded,
              size: 20, color: week.counted > 0 && week.onTrack >= half ? context.accent : BB.sun),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              week.counted == 0 ? 'Nobody has synced this week yet.' : 'This week: ${week.onTrack} of ${week.counted} on track',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ]),
        const SizedBox(height: 4),
        Text(
          'It grows on Monday if at least half of you watch fewer reels than last week, or stay under 20 a day.',
          style: t.bodySmall?.copyWith(color: context.muted),
        ),
        if (p.trees.isNotEmpty) ...[
          const Divider(height: 24),
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _showForest(context, p.trees),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text('Our forest', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w800))),
                Flexible(
                  child: Text('${p.trees.length} ${p.trees.length == 1 ? 'tree' : 'trees'}',
                      textAlign: TextAlign.end, style: TextStyle(color: context.accent, fontWeight: FontWeight.w800)),
                ),
                const Icon(Icons.chevron_right_rounded),
              ]),
              const SizedBox(height: 4),
              SizedBox(
                height: 48,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (var i = 0; i < p.trees.length && i < 12; i++)
                      const SquadPlantView(stage: PlantStage.tree, size: 48, animate: false),
                  ],
                ),
              ),
            ]),
          ),
        ],
      ]),
    );
  }
}

/// Every tree the squad has grown, with the week it bloomed.
void _showForest(BuildContext context, List<String> trees) {
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheet).height * 0.7),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Our forest', style: Theme.of(sheet).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('Every tree this squad has grown together.', style: TextStyle(color: sheet.muted)),
          const SizedBox(height: 8),
          Flexible(
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
              for (var i = trees.length - 1; i >= 0; i--)
                ListTile(
                  leading: const SquadPlantView(stage: PlantStage.tree, size: 48, animate: false),
                  title: Text('Tree #${i + 1}', style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text('Bloomed the week of ${_weekLabel(trees[i])}'),
                ),
            ]),
          ),
        ]),
      ),
    ),
  );
}

String _weekLabel(String week) {
  final d = DateTime.tryParse(week);
  return d == null ? week : DateFormat('d MMM yyyy').format(d);
}
