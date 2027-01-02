import '../widgets/squad_plant.dart';
import 'squads.dart';

/// Under this many reels in a week (about 20 a day) always counts as a good week. Same as the server.
const kPlantLowWeek = 140;

/// A squad's plant, as the server saved it after the last weekly check (see worker judgePlant).
class SquadPlantState {
  final int stage; // 0 seed … 4 blooming tree
  final bool droopy;
  final String week; // the week that was judged ('' before the first check)
  final int from; // the stage before that check
  final String change; // grew, bloomed, drooped, newSeed or none
  final int good, counted;
  final List<String> trees; // the week each finished tree bloomed

  const SquadPlantState({
    this.stage = 0,
    this.droopy = false,
    this.week = '',
    this.from = 0,
    this.change = 'none',
    this.good = 0,
    this.counted = 0,
    this.trees = const [],
  });

  factory SquadPlantState.fromMap(Object? raw) {
    if (raw is! Map) return const SquadPlantState();
    int n(String k) => (raw[k] as num?)?.toInt() ?? 0;
    return SquadPlantState(
      stage: n('stage').clamp(0, 4),
      droopy: raw['droopy'] == true,
      week: raw['week'] as String? ?? '',
      from: n('from').clamp(0, 4),
      change: raw['change'] as String? ?? 'none',
      good: n('good'),
      counted: n('counted'),
      trees: ((raw['trees'] as List?) ?? const []).whereType<String>().toList(),
    );
  }

  PlantStage get plantStage => PlantStage.values[stage];

  /// Good weeks still needed to bloom.
  int get weeksToBloom => 4 - stage;

  /// The stage to grow from in the animation, or null when last week's change wasn't growth.
  PlantStage? get grewFrom => switch (change) {
        // After a bloom a new seed was planted first, so it grows from a seed.
        'grew' || 'bloomed' => PlantStage.values[from == 4 ? 0 : from],
        _ => null,
      };
}

/// This week so far: who's on track for a good week. Someone who hasn't synced this week doesn't count.
/// A partial week is compared by its pace (reels per day so far, times 7).
({int onTrack, int counted}) plantThisWeek(List<SquadMember> members, DateTime now) {
  final week = weekKeyOf(now);
  final lastWeek = weekKeyOf(now.subtract(const Duration(days: 7)));
  final monday = DateTime.parse(week);
  final days = (now.difference(monday).inMinutes / (24 * 60)).clamp(1.0, 7.0);
  var onTrack = 0, counted = 0;
  for (final m in members) {
    if (m.weekKey != week) continue;
    counted++;
    final pace = m.weekWatched / days * 7;
    final before = m.prevWeekKey == lastWeek ? m.prevWeekWatched : null;
    if (pace < kPlantLowWeek || (before != null && pace < before)) onTrack++;
  }
  return (onTrack: onTrack, counted: counted);
}
