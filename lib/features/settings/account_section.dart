import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/badges.dart';
import '../../core/parent_control.dart';
import '../../core/providers.dart';

import '../../core/squads.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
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

/// Settings → Account: nickname, sign out, delete. (Signing in is required, so the signed-out row only shows
/// for a moment while leaving.)
/// Cloud backup is automatic while signed in, so it has no switch.
class AccountSection extends ConsumerStatefulWidget {
  const AccountSection({super.key});

  @override
  ConsumerState<AccountSection> createState() => _AccountSectionState();
}

class _AccountSectionState extends ConsumerState<AccountSection> {
  bool _signingIn = false;

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authUserProvider).value;
    final profile = ref.watch(profileProvider).value;
    // A parent-managed phone can't sign out or delete its account: that would end the parent's control.
    final managedBy = ref.watch(configProvider).value?.managedBy;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionTitle('Account'),
      BBCard(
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
          else ...[
            ListTile(
              leading: Text(profile?.avatar ?? '🙂', style: const TextStyle(fontSize: 26)),
              title: Text(profile?.name ?? 'Set a nickname'),
              subtitle: Text('${user.email ?? 'Google account'}\nHistory backed up automatically'),
              isThreeLine: true,
              trailing: const Icon(Icons.edit_rounded),
              onTap: () => _editProfile(profile),
            ),
            if (managedBy != null)
              ListTile(
                leading: const Icon(Icons.lock_outline_rounded),
                title: const Text('Sign out and delete account are off'),
                subtitle: Text('This phone is managed by $managedBy. Only $managedBy can stop that, from their phone.'),
              )
            else ...[
              ListTile(
                leading: const Icon(Icons.logout_rounded),
                title: const Text('Sign out'),
                onTap: _signOut,
              ),
              ListTile(
                leading: const Icon(Icons.person_remove_rounded, color: BB.coral),
                title: const Text('Delete account', style: TextStyle(color: BB.coral, fontWeight: FontWeight.w700)),
                subtitle: const Text('Deletes your online account and backup. Counts on this phone stay.'),
                onTap: _deleteAccount,
              ),
            ],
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

  /// A spinner that can't be dismissed while [work] runs, so it's clear something is happening.
  Future<T> _withSpinner<T>(String label, Future<T> Function() work) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder: (_) => PopScope(
        canPop: false,
        child: Center(
          child: Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 16),
                Text(label),
              ]),
            ),
          ),
        ),
      ),
    );
    try {
      return await work();
    } finally {
      navigator.pop();
    }
  }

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
