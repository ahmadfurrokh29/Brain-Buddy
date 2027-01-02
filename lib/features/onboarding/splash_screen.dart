import 'dart:math';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/nudges.dart' show pendingPushRoute;
import '../../core/providers.dart';
import '../../core/session.dart';
import '../../core/startup.dart';
import '../settings/account_section.dart' show clearAppAfterLeaving, movedToRoute;
import '../../theme/app_theme.dart';

/// The splash: exactly the picture Android shows while Brain Bean starts, so both look like one screen.
/// Opens the app 1.2 s after the user's tap, or as soon as start-up is done if that took longer.
class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen> {
  static const _total = 1200;
  static const _picture = AssetImage('assets/splash/splash.png');
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    // Show the first frame only once the picture is decoded; otherwise it flashes plain mint.
    precacheImage(_picture, context).whenComplete(WidgetsBinding.instance.allowFirstFrame);
    _open();
  }

  Future<void> _open() async {
    final since = await ref.read(bridgeProvider).sinceLaunch().catchError((_) => 0);
    await Future.wait([
      firebaseReady,
      Future<void>.delayed(Duration(milliseconds: max(0, _total - since))),
    ]);
    if (!mounted) return;
    final bridge = ref.read(bridgeProvider);
    // Another phone took the account while Brain Bean was closed: this phone already saved and signed out.
    final movedTo = await bridge.takeSignedOutBy().catchError((_) => null);
    if (!mounted) return;
    if (movedTo != null) {
      clearAppAfterLeaving(ref);
      return context.go(movedToRoute(movedTo));
    }
    final user = FirebaseAuth.instance.currentUser;
    if (!ref.read(onboardingDoneProvider)) {
      // Part way through setup (signed in, apps picked): carry on at the step they'd reached.
      final step = ref.read(onboardingDoneProvider.notifier).reachedStep;
      final signedIn = user != null && !user.isAnonymous;
      return context.go(signedIn && step == '/setup/permissions' ? step! : '/welcome');
    }
    // Signing in is required: someone who skipped it in an older version signs in before going on.
    if (user == null || user.isAnonymous) return context.go('/setup/sign-in');
    // One phone at a time: if another phone holds the account, this one saves and leaves.
    final other = await ref.read(sessionRepoProvider).checkOnStart().catchError((_) => null);
    if (!mounted) return;
    if (other != null) {
      await bridge.handOverNow(other);
      await FirebaseAuth.instance.authStateChanges().firstWhere((u) => u == null).timeout(const Duration(seconds: 20), onTimeout: () => null);
      await bridge.takeSignedOutBy().catchError((_) => null);
      if (!mounted) return;
      clearAppAfterLeaving(ref);
      return context.go(movedToRoute(other));
    }
    // Opened from a lock screen's "Play Scroll Stopper instead": the game, on top of Home.
    final route = await ref.read(bridgeProvider).takeRoute().catchError((_) => null) ?? pendingPushRoute;
    pendingPushRoute = null;
    if (!mounted) return;
    context.go('/home');
    if (route != null) context.push(route);
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: BB.mint,
      // 320 x 400 dp, centred, like Android's start-up screen (tool/render_splash_test.dart).
      body: Center(child: Image(image: _picture, width: 320, height: 400)),
    );
  }
}
