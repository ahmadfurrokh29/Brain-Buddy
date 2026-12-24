import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/badges.dart';
import '../../core/models.dart';
import '../../core/nudges.dart';
import '../../core/providers.dart';
import '../../core/squads.dart';
import '../../theme/app_theme.dart';
import '../../widgets/brain_buddy.dart';
import '../../widgets/common.dart';
import '../game/game_store.dart';
import 'take_over.dart';

/// Signs in with Google and brings back the account's cloud backup. Used by setup, Settings and Squads.
/// Returns how many days of history came back, or null if signing in failed or was cancelled
/// (the reason is shown in a snack bar).
Future<int?> signInWithGoogleFlow(BuildContext context, WidgetRef ref) async {
  final repo = ref.read(squadsRepoProvider);
  try {
    await repo.signInWithGoogle();
  } catch (e) {
    debugPrint('BrainBuddy sign-in failed: $e');
    if (context.mounted) showSnack(context, signInErrorMessage(e));
    return null;
  }
  // One phone at a time: take the account to this phone (asks first if another phone holds it).
  if (!context.mounted) return null;
  TakeOver take;
  try {
    take = await takeOverAccount(context, ref);
  } catch (e) {
    debugPrint('BrainBuddy take-over failed: $e');
    take = (ok: false, note: null);
    if (context.mounted) showSnack(context, "Couldn't sign in on this phone. Check your internet and try again.");
  }
  if (!take.ok) {
    // Not repo.signOut(): that would free the account and remove the push address of the phone that has it.
    await repo.abandonSignIn();
    // A parent's settings may have arrived while deciding: this phone isn't the account's phone.
    await ref.read(bridgeProvider).applyManaged(null);
    return null;
  }
  // Only now is this the account's phone: nudges and alerts come here from now on.
  registerPushToken().catchError((Object e) => debugPrint('BrainBuddy push: could not register: $e'));
  var days = 0;
  try {
    days = await repo.restoreAfterSignIn();
    refreshAll(ref);
  } catch (e) {
    // Signed in anyway; the backup can still be restored later and new days are backed up as usual.
    debugPrint('BrainBuddy restore after sign-in failed: $e');
  }
  ref.invalidate(gameStatsProvider);
  ref.invalidate(badgesProvider);
  if (context.mounted && take.note != null) {
    showSnack(context, take.note!);
  } else if (context.mounted && days > 0) {
    showSnack(context, 'Welcome back! Restored $days days of history ✅');
  }
  return days;
}

/// Setup: sign in with Google. Required: the account holds the user's history (backed up automatically).
/// Also where the app lands after signing out or deleting the account.
class SignInScreen extends ConsumerStatefulWidget {
  /// Set when this phone was signed out because the account is now used on another phone.
  final String? movedTo;
  const SignInScreen({super.key, this.movedTo});

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> {
  bool _busy = false;

  /// This phone holds the signed-in account. A Google sign-in alone isn't enough: until the account has moved
  /// here (a managed child's parent allowed it, or the other phone was told), there's nothing to continue with.
  bool _held = false;

  @override
  void initState() {
    super.initState();
    _checkHalfSignedIn();
  }

  /// A sign-in that never finished (Brain Bean was closed while asking to move the account): back out of it,
  /// so the only way on is signing in again, which asks again.
  Future<void> _checkHalfSignedIn() async {
    if (ref.read(authUserProvider).value == null && FirebaseAuth.instance.currentUser == null) return;
    final held = (await ref.read(bridgeProvider).deviceInfo()).held;
    if (!mounted || _busy) return;
    if (held) return setState(() => _held = true);
    await ref.read(squadsRepoProvider).abandonSignIn();
    ref.invalidate(authUserProvider);
  }

  Future<void> _signIn() async {
    setState(() => _busy = true);
    final days = await signInWithGoogleFlow(context, ref);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _held = days != null;
    });
    if (days != null) _next(restored: days > 0);
  }

  /// A restored backup brings back the old apps and budget, so the next step starts from them.
  /// Someone who already finished setup (an older version let them skip signing in) goes straight home.
  void _next({bool restored = false}) {
    if (ref.read(onboardingDoneProvider)) return context.go('/home');
    context.go(restored ? '/setup/apps?restored=1' : '/setup/apps');
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final user = ref.watch(authUserProvider).value;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: ref.watch(onboardingDoneProvider) ? null : BackButton(onPressed: () => context.go('/welcome')),
      ),
      body: SafeArea(
        top: false,
        child: ListView(padding: const EdgeInsets.fromLTRB(24, 0, 24, 24), children: [
          if (widget.movedTo != null) ...[
            BBCard(
              color: BB.sun.withValues(alpha: 0.18),
              child: Text(
                'You were signed out because your account is now used on ${widget.movedTo}. '
                'Brain Bean works on one phone at a time. Sign in to use it here again.',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(height: 16),
          ],
          const Center(child: BrainBuddy(mood: Mood.fresh, size: 130)).animate().fadeIn().scale(begin: const Offset(0.9, 0.9)),
          const SizedBox(height: 20),
          Text('Keep your progress safe', style: t.headlineMedium, textAlign: TextAlign.center)
              .animate()
              .fadeIn(delay: 100.ms)
              .slideY(begin: 0.2),
          const SizedBox(height: 8),
          Text('Sign in with Google to back up your history and scroll less with friends.',
                  style: t.bodyLarge?.copyWith(color: context.muted), textAlign: TextAlign.center)
              .animate()
              .fadeIn(delay: 200.ms),
          const SizedBox(height: 24),
          ...[
            (Icons.cloud_done_rounded, 'Automatic backup', 'Your history comes back on a new phone.'),
            (Icons.groups_rounded, 'Squads', 'Compete with friends to watch the fewest reels.'),
            (Icons.lock_rounded, 'Still private', 'Only daily totals are saved, never which reels you watch.'),
          ].indexed.map((e) => _Benefit(icon: e.$2.$1, title: e.$2.$2, body: e.$2.$3)
              .animate()
              .fadeIn(delay: (300 + 100 * e.$1).ms)
              .slideX(begin: 0.1)),
        ]),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            // While signing in (and asking to move the account) Google already says "signed in": Continue only
            // appears once the account is this phone's.
            if (user != null && _held && !_busy) ...[
              Text('Signed in as ${user.email ?? 'your Google account'}',
                  style: TextStyle(color: context.muted), textAlign: TextAlign.center),
              const SizedBox(height: 8),
              FilledButton(onPressed: _next, child: const Text('Continue')),
            ] else ...[
              FilledButton.icon(
                onPressed: _busy ? null : _signIn,
                icon: _busy
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.account_circle_rounded),
                label: const Text('Continue with Google'),
              ),
              const SizedBox(height: 8),
              Text('Only daily totals are backed up, never which reels you watch.',
                  style: t.bodySmall?.copyWith(color: context.muted), textAlign: TextAlign.center),
            ],
          ]),
        ),
      ),
    );
  }
}

class _Benefit extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;
  const _Benefit({required this.icon, required this.title, required this.body});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: BBCard(
        child: Row(children: [
          CircleAvatar(backgroundColor: BB.mintLight, child: Icon(icon, color: BB.mintDark)),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              Text(body, style: TextStyle(color: context.muted)),
            ]),
          ),
        ]),
      ),
    );
  }
}
