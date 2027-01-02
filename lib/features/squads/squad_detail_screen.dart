import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/nudges.dart';
import '../../core/providers.dart';
import '../../core/squads.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../../widgets/skeleton.dart';
import '../../widgets/squad_mascot.dart';
import '../../widgets/user_avatar.dart';
import '../game/game_rules.dart';
import 'plant_card.dart';

/// One squad: weekly leaderboard (fewest reels wins), last week's winner, invite code.
class SquadDetailScreen extends ConsumerStatefulWidget {
  final String squadId;
  const SquadDetailScreen({super.key, required this.squadId});

  @override
  ConsumerState<SquadDetailScreen> createState() => _SquadDetailScreenState();
}

class _SquadDetailScreenState extends ConsumerState<SquadDetailScreen> {
  @override
  void initState() {
    super.initState();
    // Push our latest counts as soon as the leaderboard opens.
    ref.read(bridgeProvider).syncSquads();
  }

  @override
  Widget build(BuildContext context) {
    final squad = ref.watch(squadProvider(widget.squadId));
    final members = ref.watch(squadMembersProvider(widget.squadId));
    final uid = ref.watch(authUserProvider).value?.uid;
    final s = squad.value;
    return Scaffold(
      appBar: AppBar(
        title: Row(children: [
          if (mascotById(s?.icon) case final m?) ...[MascotIcon(mascot: m, size: 32), const SizedBox(width: 8)],
          Flexible(child: Text(s?.name ?? 'Squad', overflow: TextOverflow.ellipsis)),
        ]),
        actions: [
          if (s != null)
            PopupMenuButton<String>(
              // Same plain white card as the Settings dropdowns, instead of the mint-tinted default.
              color: Theme.of(context).canvasColor,
              surfaceTintColor: Colors.transparent,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              onSelected: (v) => switch (v) {
                'leave' => _leave(s),
                'delete' => _delete(s),
                'mascot' => _changeMascot(s),
                _ => _rename(s),
              },
              itemBuilder: (_) => [
                if (s.ownerUid == uid) const PopupMenuItem(value: 'rename', child: Text('Rename squad')),
                if (s.ownerUid == uid) const PopupMenuItem(value: 'mascot', child: Text('Change mascot')),
                const PopupMenuItem(value: 'leave', child: Text('Leave squad', style: TextStyle(color: BB.coral))),
                if (s.ownerUid == uid)
                  const PopupMenuItem(
                    value: 'delete',
                    child: Text('Delete squad', style: TextStyle(color: BB.coral, fontWeight: FontWeight.w700)),
                  ),
              ],
            ),
        ],
      ),
      body: s == null
          ? (!squad.hasValue && !squad.hasError ? const SkeletonList(count: 4, cardHeight: 64) : const Center(child: Text('This squad no longer exists.')))
          : members.when(
        skipLoadingOnReload: true,
              loading: () => const SkeletonList(count: 4, cardHeight: 64),
              error: (e, _) => Center(child: Text(squadProblem(e))),
              data: (list) => _Board(squad: s, members: list, myUid: uid),
            ),
    );
  }

  Future<void> _leave(Squad s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Leave ${s.name}?'),
        content: const Text('You can join again later with the invite code.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Leave', style: TextStyle(color: BB.coral))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await withSpinner(context, 'Leaving squad…', () => ref.read(squadsRepoProvider).leave(s));
      if (mounted) context.pop();
    } catch (_) {
      if (mounted) showSnack(context, 'Could not leave the squad. Check your internet.');
    }
  }

  Future<void> _delete(Squad s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${s.name}?'),
        content: const Text('The squad, its leaderboard and its invite code are removed for everyone. This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete', style: TextStyle(color: BB.coral, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await withSpinner(context, 'Deleting squad…', () => ref.read(squadsRepoProvider).deleteSquad(s));
      if (!mounted) return;
      showSnack(context, '${s.name} deleted');
      context.pop();
    } catch (_) {
      if (mounted) showSnack(context, 'Could not delete the squad. Check your internet.');
    }
  }

  Future<void> _changeMascot(Squad s) async {
    final icon = await pickMascot(context, current: s.icon, action: 'Save');
    if (icon == null || icon == s.icon || !mounted) return;
    try {
      await ref.read(squadsRepoProvider).setIcon(s, icon);
    } catch (_) {
      if (mounted) showSnack(context, 'Could not change the mascot. Check your internet.');
    }
  }

  Future<void> _rename(Squad s) async {
    final c = TextEditingController(text: s.name);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rename squad'),
        content: TextField(controller: c, autofocus: true, maxLength: 30),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, c.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (name != null && name.isNotEmpty) await ref.read(squadsRepoProvider).rename(s, name);
  }
}

class _Board extends ConsumerWidget {
  final Squad squad;
  final List<SquadMember> members;
  final String? myUid;
  const _Board({required this.squad, required this.members, required this.myUid});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final now = DateTime.now();
    final week = weekKeyOf(now);
    final lastWeek = weekKeyOf(now.subtract(const Duration(days: 7)));
    final ranked = rankForWeek(members, week);
    final winner = lastWeekWinner(members, lastWeek);

    return RefreshIndicator(
      onRefresh: () => ref.read(bridgeProvider).syncSquads(),
      child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 24), children: [
        if (winner != null)
          BBCard(
            color: BB.sun.withValues(alpha: 0.2),
            child: Row(children: [
              const Text('🏆', style: TextStyle(fontSize: 28)),
              const SizedBox(width: 10),
              Expanded(
                child: Text.rich(
                  TextSpan(children: [
                    const TextSpan(text: 'Last week\'s winner: '),
                    WidgetSpan(alignment: PlaceholderAlignment.middle, child: UserAvatar(avatar: winner.avatar, size: 24)),
                    TextSpan(text: ' ${winner.name} with ${winner.prevWeekWatched} reels'),
                  ]),
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ]),
          ),
        SectionTitle('This week', trailing: Text('Fewest reels wins', style: t.bodySmall?.copyWith(color: context.muted))),
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text('Monday to today · scores update every 30 minutes',
              style: t.bodySmall?.copyWith(color: context.muted)),
        ),
        _Leaderboard(squad: squad, ranked: ranked, week: week, myUid: myUid),
        const SectionTitle('Our plant'),
        PlantCard(squad: squad, members: members),
        const SectionTitle('Invite friends'),
        BBCard(
          child: Column(children: [
            Text('Squad code', style: TextStyle(color: context.muted)),
            const SizedBox(height: 4),
            SelectableText(squad.code, style: t.displaySmall?.copyWith(letterSpacing: 4, color: BB.mintDark)),
            const SizedBox(height: 4),
            Text('${squad.memberUids.length} of $kMaxSquadSize places used', style: t.bodySmall?.copyWith(color: context.muted)),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: squad.code));
                    showSnack(context, 'Code copied');
                  },
                  icon: const Icon(Icons.copy_rounded),
                  label: const Text('Copy'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => SharePlus.instance.share(ShareParams(
                    text: 'Join my Brain Bean squad "${squad.name}" and let\'s scroll less together! '
                        'Open Brain Bean → Squads → Join with code: ${squad.code}',
                  )),
                  icon: const Icon(Icons.share_rounded),
                  label: const Text('Share'),
                ),
              ),
            ]),
          ]),
        ),
      ]),
    );
  }
}

/// Friends with a nudge on its way, so a double tap doesn't send two.
final _sending = <String>{};

Future<void> _nudge(BuildContext context, String squadId, SquadMember m) async {
  if (!_sending.add(m.uid)) return;
  // Answer the tap straight away; the push itself takes a second or two.
  showSnack(context, 'Sending a nudge to ${m.name}…');
  final (NudgeResult, int) out;
  try {
    out = await sendNudge(squadId, m.uid);
  } finally {
    _sending.remove(m.uid);
  }
  final (result, minutes) = out;
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).hideCurrentSnackBar();
  showSnack(context, switch (result) {
    NudgeResult.sent => 'Nudge sent to ${m.name} 👋',
    NudgeResult.tooSoon => 'You can nudge ${m.name} 3 times an hour. Try again in $minutes min.',
    NudgeResult.friendHasNoNotifications => '${m.name} has notifications turned off.',
    NudgeResult.failed => 'Could not send the nudge. Check your internet.',
  });
}

/// This week's standings: the top 3 on a podium (1st in the middle on the tallest step), everyone else in a
/// list under it. Tap someone on the podium for their details and a nudge; list rows have the nudge on them.
class _Leaderboard extends ConsumerWidget {
  final Squad squad;
  final List<SquadMember> ranked;
  final String week;
  final String? myUid;
  const _Leaderboard({required this.squad, required this.ranked, required this.week, required this.myUid});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Only people with counts this week stand on the podium; the rest wait at the end of the list.
    final synced = ranked.where((m) => m.weekKey == week).toList();
    final podium = synced.take(3).toList();
    final rest = ranked.where((m) => !podium.contains(m)).toList();
    final latest = ranked.map((m) => m.updatedAt).whereType<DateTime>().fold<DateTime?>(
        null, (a, b) => a == null || b.isAfter(a) ? b : a);

    _Member info(SquadMember m) => _Member(
          m: m,
          rank: ranked.indexOf(m) + 1,
          synced: m.weekKey == week,
          gameBest: m.gameBestIn(week),
          isMe: m.uid == myUid,
          canRemove: squad.ownerUid == myUid && m.uid != myUid,
          onRemove: () => ref.read(squadsRepoProvider).removeMember(squad, m.uid),
          onNudge: m.uid == myUid || !nudgesAvailable ? null : () => _nudge(context, squad.id, m),
        );

    return BBCard(
      padding: const EdgeInsets.fromLTRB(0, 16, 0, 12),
      child: Column(children: [
        if (podium.isNotEmpty) _Podium(members: [for (final m in podium) info(m)]),
        if (podium.isNotEmpty && rest.isNotEmpty) const Divider(height: 24, indent: 16, endIndent: 16),
        for (final m in rest) _MemberRow(info: info(m)),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(latest == null ? 'Not updated yet' : 'Updated ${_ago(DateTime.now().difference(latest))}',
              style: TextStyle(fontSize: 12, color: context.muted)),
        ),
      ]),
    );
  }
}

/// Everything about one member that the podium, the list and the details sheet need.
class _Member {
  final SquadMember m;
  final int rank;
  final bool synced;

  /// Best Scroll Stopper time this week, in seconds.
  final int? gameBest;
  final bool isMe;
  final bool canRemove;
  final VoidCallback onRemove;
  final VoidCallback? onNudge;
  const _Member({
    required this.m,
    required this.rank,
    required this.synced,
    required this.gameBest,
    required this.isMe,
    required this.canRemove,
    required this.onRemove,
    required this.onNudge,
  });

  String get name => isMe ? 'You' : m.name;
  String get reels => '${m.weekWatched} reels';
  String get details => [
        '${m.todayWatched} today',
        if (gameBest != null) '🎮 best ${GameRules.formatTime(gameBest!.toDouble())}',
      ].join(' · ');
}

const _medals = ['🥇', '🥈', '🥉'];

class _Podium extends StatelessWidget {
  final List<_Member> members;
  const _Podium({required this.members});

  // Step colours and heights for 1st, 2nd and 3rd.
  static const _steps = [Color(0xFFFFD166), Color(0xFFDDE2E8), Color(0xFFEBB98E)];
  static const _heights = [92.0, 66.0, 48.0];

  @override
  Widget build(BuildContext context) {
    // Left to right: 2nd, 1st, 3rd. An empty place keeps 1st in the middle.
    Widget place(int i) => Expanded(child: i < members.length ? _step(context, members[i], i) : const SizedBox());
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [place(1), place(0), place(2)]),
    );
  }

  Widget _step(BuildContext context, _Member p, int i) {
    final first = i == 0;
    // The steps rise one after another: 3rd, then 2nd, then 1st; each person pops in after their step.
    final delay = Duration(milliseconds: [240, 120, 0][i]);
    final avatar = first ? 64.0 : 52.0;
    return GestureDetector(
      onTap: () => _showMember(context, p),
      behavior: HitTestBehavior.opaque,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_medals[i], style: TextStyle(fontSize: first ? 24 : 20)),
          const SizedBox(height: 2),
          UserAvatar(avatar: p.m.avatar, size: avatar, highlight: p.isMe),
          const SizedBox(height: 6),
          Text(p.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: p.isMe ? FontWeight.w900 : FontWeight.w800, fontSize: first ? 16 : 14)),
          Text(p.reels, maxLines: 1, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: context.muted)),
          const SizedBox(height: 8),
        ])
            .animate()
            .fadeIn(delay: delay + 280.ms, duration: 250.ms)
            .scale(begin: const Offset(0.6, 0.6), delay: delay + 280.ms, duration: 350.ms, curve: Curves.easeOutBack),
        Container(
          height: _heights[i],
          margin: const EdgeInsets.symmetric(horizontal: 3),
          alignment: Alignment.topCenter,
          padding: const EdgeInsets.only(top: 8),
          decoration: BoxDecoration(
            color: _steps[i],
            borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
          ),
          child: Text('${i + 1}', style: TextStyle(fontSize: first ? 30 : 24, fontWeight: FontWeight.w900, color: BB.ink.withValues(alpha: 0.75))),
        )
            .animate()
            .scaleY(begin: 0, alignment: Alignment.bottomCenter, delay: delay, duration: 400.ms, curve: Curves.easeOutCubic),
      ]),
    );
  }
}

/// Someone on the podium: today's reels, their game best, a nudge, and (for the owner) remove.
Future<void> _showMember(BuildContext context, _Member p) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Text(_medals[p.rank - 1], style: const TextStyle(fontSize: 36)),
            const SizedBox(width: 10),
            UserAvatar(avatar: p.m.avatar, size: 64),
          ]),
          const SizedBox(height: 8),
          Text(p.isMe ? '${p.m.name} (you)' : p.m.name,
              textAlign: TextAlign.center, style: Theme.of(sheet).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('${p.reels} this week', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text(p.details, textAlign: TextAlign.center, style: TextStyle(color: sheet.muted)),
          if (p.onNudge != null) ...[
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: () {
                Navigator.pop(sheet);
                p.onNudge!();
              },
              icon: const Text('👋', style: TextStyle(fontSize: 18)),
              label: Text('Nudge ${p.m.name}'),
            ),
          ],
          if (p.canRemove) ...[
            const SizedBox(height: 8),
            TextButton(
              onPressed: () async {
                Navigator.pop(sheet);
                if (await _confirmRemove(context, p.m.name)) p.onRemove();
              },
              child: Text('Remove from squad', style: const TextStyle(color: BB.coral)),
            ),
          ],
        ]),
      ),
    ),
  );
}

/// 4th place and lower, and anyone who hasn't counted reels this week yet.
class _MemberRow extends StatelessWidget {
  final _Member info;
  const _MemberRow({required this.info});

  @override
  Widget build(BuildContext context) {
    final p = info;
    return Container(
      color: p.isMe ? BB.mint.withValues(alpha: 0.12) : null,
      child: ListTile(
        onLongPress: p.canRemove ? () async { if (await _confirmRemove(context, p.m.name)) p.onRemove(); } : null,
        leading: SizedBox(
          width: 64,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(children: [
              SizedBox(
                width: 24,
                child: Text(p.synced ? '${p.rank}' : '', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              ),
              UserAvatar(avatar: p.m.avatar, size: 36),
            ]),
          ),
        ),
        title: Row(children: [
          Expanded(
            child: Text(p.name,
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: p.isMe ? FontWeight.w900 : FontWeight.w700)),
          ),
          if (p.synced) ...[
            const SizedBox(width: 8),
            // Shrinks rather than pushing out of the row with large text.
            Flexible(
              child: FittedBox(fit: BoxFit.scaleDown, child: Text(p.reels, style: const TextStyle(fontWeight: FontWeight.w800))),
            ),
          ],
        ]),
        subtitle: Text(p.synced ? p.details : 'No reels yet this week'),
        trailing: p.onNudge == null
            ? null
            : IconButton(tooltip: 'Nudge ${p.m.name}', onPressed: p.onNudge, icon: const Text('👋', style: TextStyle(fontSize: 20))),
      ),
    );
  }
}

String _ago(Duration d) {
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}

Future<bool> _confirmRemove(BuildContext context, String name) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Remove $name?'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove', style: TextStyle(color: BB.coral))),
      ],
    ),
  );
  return ok == true;
}
