import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/badges.dart';
import '../../core/parent_control.dart';
import '../../core/providers.dart';

import '../../core/squads.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../../widgets/user_avatar.dart';
import '../game/game_store.dart';
import '../onboarding/sign_in_screen.dart' show signInWithGoogleFlow;
import '../squads/squads_screen.dart' show ProfileForm;

/// The app's own data goes with the account when this phone signs out (the native side clears the rest).
void clearAppAfterLeaving(WidgetRef ref) {
  ref.read(onboardingDoneProvider.notifier).reset();
  // Game records before badges, and both at once: badges worked out from the old game records would
  // otherwise come back as new ones and pop up over the sign-in page.
  GameStore.clear(ref.read(prefsProvider));
  ref.invalidate(gameStatsProvider);
  BadgeStore.clear(ref.read(prefsProvider));
  ref.read(prefsProvider).remove(kImportedAtKey);
  refreshAll(ref);
}

/// Where a phone goes after another phone took its account.
String movedToRoute(String phone) => Uri(path: '/setup/sign-in', queryParameters: {'movedTo': phone}).toString();

/// Set by billing (RevenueCat) once it's in; until then nobody has bought Pro.
final isProProvider = Provider<bool>((ref) => false);

/// Which part of the account Settings shows: the name card at the top, or Sign out / Delete at the bottom.
enum AccountPart { profile, actions }

/// Settings → the name card (nickname, email and the Pro strip) at the top, and the Account card (sign out,
/// delete) at the bottom. Signing in is required, so the signed-out row only shows for a moment while leaving.
/// Cloud backup is automatic while signed in, so it has no switch.
class AccountSection extends ConsumerStatefulWidget {
  final AccountPart part;
  const AccountSection({super.key, required this.part});

  @override
  ConsumerState<AccountSection> createState() => _AccountSectionState();
}

class _AccountSectionState extends ConsumerState<AccountSection> {
  bool _signingIn = false;

  @override
  Widget build(BuildContext context) =>
      widget.part == AccountPart.profile ? _profile(context) : _actions(context);

  Widget _profile(BuildContext context) {
    final user = ref.watch(authUserProvider).value;
    final profile = ref.watch(profileProvider).value;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: BBCard(
        padding: EdgeInsets.zero,
        child: Column(children: [
          if (user == null)
            ListTile(
              leading: _signingIn
                  ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.account_circle_rounded, color: BB.mint),
              title: const Text('Sign in with Google'),
              subtitle: const Text('Back up your history and compete with friends in Squads.'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: _signingIn ? null : _signIn,
            )
          else
            ListTile(
              leading: UserAvatar(avatar: profile?.avatar, size: 44),
              title: Text(profile?.name ?? 'Set a nickname'),
              subtitle: Text(user.email ?? 'Google account'),
              trailing: Icon(Icons.edit_rounded, color: context.accent),
              onTap: () => _editProfile(profile),
            ),
          _ProStrip(isPro: ref.watch(isProProvider)),
        ]),
      ),
    );
  }

  Widget _actions(BuildContext context) {
    final user = ref.watch(authUserProvider).value;
    if (user == null) return const SizedBox.shrink();
    // A parent-managed phone can't sign out or delete its account: that would end the parent's control.
    final managedBy = ref.watch(configProvider).value?.managedBy;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionTitle('Account'),
      BBCard(
        padding: EdgeInsets.zero,
        child: Column(children: [
          if (managedBy != null)
            ListTile(
              leading: const Icon(Icons.lock_outline_rounded),
              title: const Text('Sign out and delete account are off'),
              subtitle: Text('This phone is managed by $managedBy. Only $managedBy can stop that, from their phone.'),
            )
          else ...[
            ListTile(
              leading: const Icon(Icons.logout_rounded, color: BB.coral),
              title: const Text('Sign out', style: TextStyle(color: BB.coral)),
              onTap: _signOut,
            ),
            ListTile(
              leading: const Icon(Icons.person_remove_rounded, color: BB.coral),
              title: const Text('Delete account', style: TextStyle(color: BB.coral, fontWeight: FontWeight.w700)),
              onTap: _deleteAccount,
            ),
          ],
        ]),
      ),
    ]);
  }

  Future<void> _signIn() async {
    setState(() => _signingIn = true);
    await signInWithGoogleFlow(context, ref);
    if (mounted) setState(() => _signingIn = false);
  }

  Future<void> _editProfile(Profile? current) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(sheet).viewInsets.bottom),
        child: ProfileForm(initial: current, onSaved: () => Navigator.pop(sheet)),
      ),
    );
  }

  Future<void> _signOut() async {
    final ok = await _confirm(
      'Sign out?',
      'Your latest counts are backed up first, then removed from this phone. '
          'Sign in again to get everything back.',
      'Sign out',
    );
    if (!ok || !mounted) return;
    final repo = ref.read(squadsRepoProvider);
    var done = await _withSpinner('Backing up…', () => repo.signOutAndClearPhone());
    if (!done && mounted) {
      final anyway = await _confirm(
        'Backup failed',
        'Your latest counts could not be saved. Check your internet and try again, '
            'or sign out anyway and lose the counts since the last backup.',
        'Sign out anyway',
      );
      if (!anyway || !mounted) return;
      done = await _withSpinner('Signing out…', () => repo.signOutAndClearPhone(force: true));
    }
    if (done) _leave();
  }

  /// After signing out or deleting the account the phone is empty: back to the sign-in page.
  void _leave() {
    clearAppAfterLeaving(ref);
    if (mounted) context.go('/setup/sign-in');
  }

  Future<T> _withSpinner<T>(String label, Future<T> Function() work) => withSpinner(context, label, work);

  Future<void> _deleteAccount() async {
    final ok = await _confirm(
      'Delete account?',
      'You\'ll leave every squad, and your nickname, cloud backup and all counts on this phone are deleted. '
          'This can\'t be undone.',
      'Delete',
    );
    if (!ok || !mounted) return;
    final bridge = ref.read(bridgeProvider);
    final repo = ref.read(squadsRepoProvider);
    final deleted = await _withSpinner('Deleting your account…', () async {
      try {
        // Phones this account manages are freed first, so none stays locked to a parent who no longer exists.
        await ref.read(parentControlRepoProvider).unlinkAll();
        await repo.deleteAccount();
        // The account is gone, so its data goes from this phone too.
        await bridge.deleteAllData();
        return true;
      } catch (e) {
        debugPrint('BrainBuddy delete account failed: $e');
        return false;
      }
    });
    if (!mounted) return;
    if (!deleted) return showSnack(context, 'Could not delete the account. Check your internet and try again.');
    ref.invalidate(authUserProvider);
    showSnack(context, 'Account deleted ✅');
    _leave();
  }

  Future<bool> _confirm(String title, String body, String action) async {
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(title),
            content: Text(body),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
              TextButton(onPressed: () => Navigator.pop(context, true), child: Text(action, style: const TextStyle(color: BB.coral))),
            ],
          ),
        ) ??
        false;
  }
}

/// The gold strip along the bottom of the name card, with the Pro badge: "Get Brain Bean Pro", or "You're Pro" once bought.
/// Either way it opens the Pro page.
class _ProStrip extends StatelessWidget {
  final bool isPro;
  const _ProStrip({required this.isPro});

  static const _gold = Color(0xFFF5B700);
  static const _goldLight = Color(0xFFFFD96A);

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Ink(
        decoration: const BoxDecoration(gradient: LinearGradient(colors: [_goldLight, _gold])),
        child: InkWell(
          onTap: () => context.push('/pro'),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            // The same badge as the Subscription row, in a darker gold so it shows on the gold strip.
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              const Icon(Icons.workspace_premium_rounded, color: Color(0xFF8A5A00), size: 22),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  isPro ? "You're Pro ✓" : 'Get Brain Bean Pro',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: BB.ink, fontWeight: FontWeight.w800, fontSize: 16),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
