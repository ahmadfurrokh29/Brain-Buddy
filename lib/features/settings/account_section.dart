import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/squads.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../onboarding/sign_in_screen.dart' show signInWithGoogleFlow;
import '../squads/squads_screen.dart' show ProfileForm;

/// Settings → Account. Signed out: one "Sign in with Google" row. Signed in: nickname, sign out, delete.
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
      'Your squads and backup stay saved in your Google account. Counts on this phone stay too.',
      'Sign out',
    );
    if (!ok) return;
    await ref.read(squadsRepoProvider).signOut();
  }

  Future<void> _deleteAccount() async {
    final ok = await _confirm(
      'Delete account?',
      'You\'ll leave every squad, and your nickname and cloud backup are deleted. This can\'t be undone. '
          'Your counts on this phone are not affected.',
      'Delete',
    );
    if (!ok || !mounted) return;
    // A spinner while the server deletes everything, so it's clear something is happening.
    // It can't be dismissed; it closes itself when the deletion finishes or fails.
    final navigator = Navigator.of(context, rootNavigator: true);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder: (_) => const PopScope(
        canPop: false,
        child: Center(
          child: Card(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 28, vertical: 24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                CircularProgressIndicator(),
                SizedBox(height: 16),
                Text('Deleting your account…'),
              ]),
            ),
          ),
        ),
      ),
    );
    var deleted = false;
    try {
      await ref.read(squadsRepoProvider).deleteAccount();
      deleted = true;
    } catch (e) {
      debugPrint('BrainBuddy delete account failed: $e');
    } finally {
      navigator.pop();
    }
    if (deleted) ref.invalidate(authUserProvider);
    if (!mounted) return;
    showSnack(
      context,
      deleted
          ? 'Account deleted ✅'
          : 'Could not delete the account. Check your internet and try again.',
    );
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
