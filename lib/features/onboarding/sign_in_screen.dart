import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models.dart';
import '../../core/providers.dart';
import '../../core/squads.dart';
import '../../theme/app_theme.dart';
import '../../widgets/brain_buddy.dart';
import '../../widgets/common.dart';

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
  var days = 0;
  try {
    days = await repo.restoreAfterSignIn();
    refreshAll(ref);
  } catch (e) {
    // Signed in anyway; the backup can still be restored later and new days are backed up as usual.
    debugPrint('BrainBuddy restore after sign-in failed: $e');
  }
  if (context.mounted && days > 0) showSnack(context, 'Welcome back! Restored $days days of history ✅');
  return days;
}

/// Setup: sign in with Google, or skip. Signing in is optional; it backs up history and unlocks Squads.
class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> {
  bool _busy = false;

  Future<void> _signIn() async {
    setState(() => _busy = true);
    final days = await signInWithGoogleFlow(context, ref);
    if (!mounted) return;
    setState(() => _busy = false);
    if (days != null) _next(restored: days > 0);
  }

  /// A restored backup brings back the old apps and budget, so the next step starts from them.
  void _next({bool restored = false}) => context.go(restored ? '/setup/apps?restored=1' : '/setup/apps');

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final user = ref.watch(authUserProvider).value;
    return Scaffold(
      appBar: AppBar(leading: BackButton(onPressed: () => context.go('/welcome'))),
      body: SafeArea(
        top: false,
        child: ListView(padding: const EdgeInsets.fromLTRB(24, 0, 24, 24), children: [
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
            if (user != null) ...[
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
              const SizedBox(height: 4),
              TextButton(onPressed: _busy ? null : _next, child: const Text('Skip for now')),
              Text('You can sign in later in Settings.',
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
