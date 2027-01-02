import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/avatars.dart';
import '../../core/badges.dart';
import '../../core/models.dart';
import '../../core/squads.dart';
import '../../theme/app_theme.dart';
import '../../widgets/brain_buddy.dart';
import '../../widgets/common.dart';
import '../../widgets/skeleton.dart';
import '../../widgets/squad_mascot.dart';
import '../../widgets/squad_plant.dart';
import '../../widgets/user_avatar.dart';
import '../onboarding/sign_in_screen.dart' show signInWithGoogleFlow;
import '../settings/account_section.dart' show isProProvider;

/// Squads tab: sign in, set a nickname, then create or join squads.
class SquadsScreen extends ConsumerWidget {
  const SquadsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authUserProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Squads')),
      body: user.when(
        skipLoadingOnReload: true,
        loading: () => const SkeletonList(),
        error: (e, _) => Center(child: Text(squadProblem(e))),
        data: (u) {
          if (u == null) return const _SignIn();
          final profile = ref.watch(profileProvider);
          return profile.when(
        skipLoadingOnReload: true,
            loading: () => const SkeletonList(),
            error: (e, _) => Center(child: Text(squadProblem(e))),
            data: (p) => p == null ? const ProfileForm() : _SquadList(me: p),
          );
        },
      ),
    );
  }
}

class _SignIn extends ConsumerStatefulWidget {
  const _SignIn();

  @override
  ConsumerState<_SignIn> createState() => _SignInState();
}

class _SignInState extends ConsumerState<_SignIn> {
  bool _busy = false;

  Future<void> _signIn() async {
    setState(() => _busy = true);
    await signInWithGoogleFlow(context, ref);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return ListView(padding: const EdgeInsets.fromLTRB(24, 8, 24, 24), children: [
      const Center(child: BrainBuddy(mood: Mood.fresh, size: 150)),
      const SizedBox(height: 12),
      Text('Scroll less, together', style: t.headlineSmall, textAlign: TextAlign.center),
      const SizedBox(height: 8),
      Text('Make a squad with 2 to 8 friends. Each week, whoever watches the fewest reels wins.',
          style: t.bodyLarge?.copyWith(color: context.muted), textAlign: TextAlign.center),
      const SizedBox(height: 24),
      FilledButton.icon(
        onPressed: _busy ? null : _signIn,
        icon: _busy
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.account_circle_rounded),
        label: const Text('Continue with Google'),
      ),
      const SizedBox(height: 20),
      BBCard(
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.lock_rounded, color: BB.mint),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Only your nickname, avatar and reel counts are shared with your squads. Never which reels, apps or times. '
              'Signing in also backs up your history to your Google account.',
              style: TextStyle(color: context.muted),
            ),
          ),
        ]),
      ),
    ]);
  }
}

/// Nickname + avatar. Shown after the first sign-in, and from Settings to edit.
class ProfileForm extends ConsumerStatefulWidget {
  final Profile? initial;
  final VoidCallback? onSaved;
  const ProfileForm({super.key, this.initial, this.onSaved});

  @override
  ConsumerState<ProfileForm> createState() => _ProfileFormState();
}

class _ProfileFormState extends ConsumerState<ProfileForm> {
  // First time: suggest the Google first name. It can be changed; no real name is needed.
  late final _name = TextEditingController(text: widget.initial?.name ?? ref.read(squadsRepoProvider).suggestedNickname());
  late String _avatar = avatarMascot(widget.initial?.avatar ?? kDefaultAvatar).id;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      await ref.read(squadsRepoProvider).saveProfile(Profile(_name.text.trim(), _avatar));
      ref.invalidate(profileProvider);
      widget.onSaved?.call();
    } catch (e) {
      if (mounted) showSnack(context, squadProblem(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final valid = _name.text.trim().isNotEmpty && _name.text.trim().length <= 24;
    return ListView(padding: const EdgeInsets.fromLTRB(24, 8, 24, 24), shrinkWrap: true, children: [
      Text('Pick a nickname', style: t.headlineSmall),
      const SizedBox(height: 4),
      Text('This is how friends see you. No real name needed.', style: TextStyle(color: context.muted)),
      const SizedBox(height: 16),
      TextField(
        controller: _name,
        maxLength: 24,
        decoration: const InputDecoration(labelText: 'Nickname', border: OutlineInputBorder()),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 8),
      Text('Your mascot', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
      const SizedBox(height: 2),
      Text('Earn badges to unlock more.', style: TextStyle(color: context.muted)),
      const SizedBox(height: 10),
      AvatarPicker(selected: _avatar, onPicked: (id) => setState(() => _avatar = id)),
      const SizedBox(height: 20),
      FilledButton(onPressed: valid && !_busy ? _save : null, child: const Text('Save')),
      // Signed in with the wrong Google account? Go back before anything is saved.
      if (widget.initial == null)
        TextButton(
          onPressed: _busy ? null : _useDifferentAccount,
          child: const Text('Use a different Google account'),
        ),
    ]);
  }

  Future<void> _useDifferentAccount() async {
    setState(() => _busy = true);
    try {
      await ref.read(squadsRepoProvider).signOut();
    } catch (e) {
      if (mounted) showSnack(context, squadProblem(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

class _SquadList extends ConsumerWidget {
  final Profile me;
  const _SquadList({required this.me});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final squads = ref.watch(mySquadsProvider);
    return LoadFade(stateKey: squads.hasValue, child: squads.when(
        skipLoadingOnReload: true,
      loading: () => const SkeletonList(),
      error: (e, _) => Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('Could not load squads: $e'))),
      data: (list) => ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 24), children: [
        Row(children: [
          UserAvatar(avatar: me.avatar, size: 40),
          const SizedBox(width: 10),
          Expanded(child: Text('Hi ${me.name}!', style: Theme.of(context).textTheme.titleLarge)),
        ]),
        const SizedBox(height: 12),
        if (list.isEmpty)
          BBCard(
            child: Text('You\'re not in a squad yet. Create one and share the code, or join a friend\'s.',
                style: TextStyle(color: context.muted)),
          ),
        for (final s in list) ...[_SquadCard(squad: s), const SizedBox(height: 10)],
        const SizedBox(height: 6),
        // Full-width and stacked, so the labels fit even with large text/display size settings.
        FilledButton.icon(
          onPressed: () => _create(context, ref),
          icon: const Icon(Icons.add_rounded),
          label: const Text('Create squad'),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(54)),
          onPressed: () => _join(context, ref),
          icon: const Icon(Icons.vpn_key_rounded),
          label: const Text('Join with code'),
        ),
      ]),
    ));
  }

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final name = await _ask(context, 'Name your squad', 'e.g. The Detox Club', maxLength: 30);
    if (name == null || !context.mounted) return;
    final icon = await pickMascot(context, action: 'Create squad');
    if (icon == null || !context.mounted) return;
    try {
      final s = await withSpinner(context, 'Creating squad…', () => ref.read(squadsRepoProvider).create(name, me, icon: icon));
      if (context.mounted) context.push('/squads/${s.id}');
    } catch (e) {
      if (context.mounted) showSnack(context, squadProblem(e));
    }
  }

  Future<void> _join(BuildContext context, WidgetRef ref) async {
    final code = await _ask(context, 'Enter invite code', 'e.g. K7M2QX', maxLength: 8, caps: true);
    if (code == null || !context.mounted) return;
    try {
      final s = await withSpinner(context, 'Joining squad…', () => ref.read(squadsRepoProvider).join(code, me));
      if (context.mounted) context.push('/squads/${s.id}');
    } catch (e) {
      if (context.mounted) showSnack(context, squadProblem(e));
    }
  }
}

Future<String?> _ask(BuildContext context, String title, String hint, {int maxLength = 30, bool caps = false}) {
  final c = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: c,
        autofocus: true,
        maxLength: maxLength,
        textCapitalization: caps ? TextCapitalization.characters : TextCapitalization.sentences,
        decoration: InputDecoration(hintText: hint),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(
          onPressed: () {
            final v = c.text.trim();
            if (v.isNotEmpty) Navigator.pop(context, v);
          },
          child: const Text('OK'),
        ),
      ],
    ),
  );
}

class _SquadCard extends ConsumerWidget {
  final Squad squad;
  const _SquadCard({required this.squad});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = ref.watch(authUserProvider).value?.uid;
    final members = ref.watch(squadMembersProvider(squad.id)).value ?? const <SquadMember>[];
    final ranked = rankForWeek(members, weekKeyOf(DateTime.now()));
    final myRank = ranked.indexWhere((m) => m.uid == uid) + 1;
    return BBCard(
      onTap: () => context.push('/squads/${squad.id}'),
      child: Row(children: [
        SquadBadge(squad: squad, fallback: ranked.isEmpty ? null : ranked.first.avatar),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(squad.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            Text.rich(
              TextSpan(children: [
                TextSpan(text: '${squad.memberUids.length} ${squad.memberUids.length == 1 ? 'member' : 'members'}'),
                if (myRank > 0 && ranked.length > 1) ...[
                  const TextSpan(text: ' · '),
                  TextSpan(
                    text: 'you\'re #$myRank this week',
                    style: TextStyle(color: context.accent, fontWeight: FontWeight.w700),
                  ),
                ],
              ]),
              style: TextStyle(color: context.muted),
            ),
          ]),
        ),
        // The squad's plant, small and still.
        Semantics(
          label: 'Plant: ${squad.plant.plantStage.label}',
          child: SquadPlantView(stage: squad.plant.plantStage, droopy: squad.plant.droopy, size: 44, animate: false),
        ),
        const Icon(Icons.chevron_right_rounded),
      ]),
    );
  }
}

/// A squad's picture: its mascot, or (for squads made before mascots) [fallback], the leader's avatar.
class SquadBadge extends StatelessWidget {
  final Squad squad;
  final String? fallback;
  final double radius;
  const SquadBadge({super.key, required this.squad, required this.fallback, this.radius = 24});

  @override
  Widget build(BuildContext context) {
    final mascot = mascotById(squad.icon) ?? (fallback == null ? null : avatarMascot(fallback));
    return CircleAvatar(
      radius: radius,
      backgroundColor: BB.mintLight,
      child: mascot != null
          ? MascotIcon(mascot: mascot, size: radius * 1.7)
          : Text('👥', style: TextStyle(fontSize: radius * 0.92)),
    );
  }
}

/// The profile mascots in a grid. Locked ones are greyed out with a lock; tapping one says how to get it.
class AvatarPicker extends ConsumerStatefulWidget {
  final String selected;
  final ValueChanged<String> onPicked;
  const AvatarPicker({super.key, required this.selected, required this.onPicked});

  @override
  ConsumerState<AvatarPicker> createState() => _AvatarPickerState();
}

class _AvatarPickerState extends ConsumerState<AvatarPicker> {
  String? _hint;

  @override
  Widget build(BuildContext context) {
    final earned = ref.watch(badgesProvider).value?.earned.keys.toSet() ?? const <String>{};
    final isPro = ref.watch(isProProvider);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      GridView.count(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        crossAxisCount: 4,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: 0.78,
        children: [
          for (final m in kAvatarMascots) _tile(context, m, mascotUnlocked(m, earned, isPro: isPro)),
        ],
      ),
      AnimatedSize(
        duration: const Duration(milliseconds: 200),
        child: _hint == null
            ? const SizedBox(width: double.infinity)
            : Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Row(children: [
                  Icon(Icons.lock_rounded, size: 16, color: context.accent),
                  const SizedBox(width: 6),
                  Expanded(child: Text(_hint!, style: TextStyle(color: context.accent, fontWeight: FontWeight.w700))),
                ]),
              ),
      ),
    ]);
  }

  Widget _tile(BuildContext context, SquadMascot m, bool open) {
    final picked = widget.selected == m.id;
    return Semantics(
      button: true,
      selected: picked,
      label: open ? m.name : '${m.name}, locked',
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () {
          if (open) {
            setState(() => _hint = null);
            widget.onPicked(m.id);
          } else {
            setState(() => _hint = unlockHint(m));
          }
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            color: picked ? BB.mint.withValues(alpha: 0.15) : null,
            border: Border.all(color: picked ? BB.mint : Colors.transparent, width: 2),
          ),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Flexible(
              child: FittedBox(
                child: Stack(clipBehavior: Clip.none, children: [
                  Opacity(
                    opacity: open ? 1 : 0.45,
                    child: ColorFiltered(
                      colorFilter: open
                          ? const ColorFilter.mode(Colors.transparent, BlendMode.dst)
                          : const ColorFilter.matrix(_greyscale),
                      child: MascotIcon(mascot: m, size: 56),
                    ),
                  ),
                  if (!open)
                    Positioned(
                      right: -2,
                      bottom: 0,
                      child: CircleAvatar(
                        radius: 10,
                        backgroundColor: m.pro ? const Color(0xFFFFC233) : context.muted,
                        child: Icon(m.pro ? Icons.workspace_premium_rounded : Icons.lock_rounded, size: 12, color: Colors.white),
                      ),
                    ),
                ]),
              ),
            ),
            const SizedBox(height: 4),
            Text(m.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: open ? null : context.muted)),
          ]),
        ),
      ),
    );
  }
}

const _greyscale = <double>[
  0.2126, 0.7152, 0.0722, 0, 0,
  0.2126, 0.7152, 0.0722, 0, 0,
  0.2126, 0.7152, 0.0722, 0, 0,
  0, 0, 0, 1, 0,
];
