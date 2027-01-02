import '../widgets/squad_mascot.dart';
import 'badges.dart';

/// Profile pictures are Brain Bean mascots. A few are free, most are unlocked by a badge, and the shiny
/// ones are for Pro members. The mascot's id is what's saved as the profile's "avatar".

/// Free from the start, in the order old emoji avatars are moved to them.
const kFreeMascotIds = ['classic', 'cool', 'sweet', 'cheeky'];

/// Mascot id → the badge that unlocks it.
const kMascotBadge = {
  'party': 'clean_day',
  'sporty': 'streak_3',
  'star': 'streak_7',
  'champ': 'streak_30',
  'zen': 'zero_day',
  'ninja': 'night_owl',
  'vibes': 'morning_win',
  'scholar': 'halved',
};

/// Every profile mascot: the free ones first, then the badge ones, then Pro.
final List<SquadMascot> kAvatarMascots = [
  for (final id in kFreeMascotIds) mascotById(id)!,
  for (final id in kMascotBadge.keys) mascotById(id)!,
  ...kProMascots,
];

/// The emoji avatars from before mascots, in their old order (they map onto the free mascots).
const _oldEmojiAvatars = ['🦊', '🐼', '🐯', '🐸', '🐙', '🦄', '🐧', '🐨', '🦁', '🐵', '🐳', '🦉'];

/// The mascot to show for a saved avatar. Old emoji avatars (from this phone or a friend's older app)
/// become one of the free mascots, always the same one for the same emoji.
SquadMascot avatarMascot(String? avatar) {
  final m = mascotById(avatar);
  if (m != null) return m;
  final i = avatar == null ? -1 : _oldEmojiAvatars.indexOf(avatar);
  return mascotById(kFreeMascotIds[(i < 0 ? 0 : i) % kFreeMascotIds.length])!;
}

/// Whether a saved avatar is still an old emoji (it's moved to a mascot the next time the profile loads).
bool isOldAvatar(String? avatar) => mascotById(avatar) == null;

bool mascotUnlocked(SquadMascot m, Set<String> earnedBadges, {required bool isPro}) {
  if (m.pro) return isPro;
  if (kFreeMascotIds.contains(m.id)) return true;
  return earnedBadges.contains(kMascotBadge[m.id]);
}

/// What it takes to unlock [m], for the picker. Null when it's free.
String? unlockHint(SquadMascot m) {
  if (m.pro) return '${m.name} is for Brain Bean Pro members.';
  final badge = kMascotBadge[m.id];
  if (badge == null) return null;
  return 'Earn the ${badgeById(badge).name} badge to unlock ${m.name}.';
}

/// The mascots that come with these badges.
List<SquadMascot> mascotsUnlockedBy(Iterable<String> badgeIds) => [
      for (final e in kMascotBadge.entries)
        if (badgeIds.contains(e.value)) mascotById(e.key)!,
    ];
