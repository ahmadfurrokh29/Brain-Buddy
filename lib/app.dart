import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:firebase_messaging/firebase_messaging.dart';

import 'core/app_data.dart';
import 'core/nudges.dart';
import 'core/parent_control.dart' show AlertLook, alertLook;
import 'core/providers.dart';
import 'core/squads.dart';
import 'core/startup.dart';
import 'features/parent/add_device_screen.dart';
import 'features/parent/managed_device_screen.dart';
import 'features/parent/pair_code_screen.dart';
import 'features/parent/parent_control_screen.dart';
import 'features/badges/badges_screen.dart';
import 'features/doctor/doctor_screen.dart';
import 'features/game/game_screen.dart';
import 'features/home/home_screen.dart';
import 'features/insights/insights_screen.dart';
import 'features/limits/limits_screen.dart';
import 'features/onboarding/permissions_screen.dart';
import 'features/onboarding/setup_apps_screen.dart';
import 'features/onboarding/sign_in_screen.dart';
import 'features/onboarding/splash_screen.dart';
import 'features/onboarding/welcome_screen.dart';
import 'features/pro/paywall_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/squads/squad_detail_screen.dart';
import 'features/squads/squads_screen.dart';
import 'features/shell/main_shell.dart';
import 'theme/app_theme.dart';
import 'widgets/push_popup.dart';
import 'widgets/tab_top.dart';

final _router = GoRouter(
  initialLocation: '/splash',
  routes: [
    GoRoute(path: '/splash', builder: (_, _) => const SplashScreen()),
    GoRoute(path: '/welcome', builder: (_, _) => const WelcomeScreen()),
    GoRoute(path: '/setup/sign-in', builder: (_, state) => SignInScreen(movedTo: state.uri.queryParameters['movedTo'])),
    GoRoute(
      path: '/setup/apps',
      builder: (_, state) => SetupAppsScreen(restored: state.uri.queryParameters['restored'] == '1'),
    ),
    GoRoute(path: '/setup/permissions', builder: (_, _) => const PermissionsScreen()),
    GoRoute(path: '/doctor', builder: (_, _) => const DoctorScreen()),
    GoRoute(path: '/pro', builder: (_, _) => const PaywallScreen()),
    GoRoute(path: '/badges', builder: (_, _) => const BadgesScreen()),
    GoRoute(path: '/parent', builder: (_, _) => const ParentControlScreen()),
    GoRoute(path: '/parent/add', builder: (_, _) => const AddDeviceScreen()),
    GoRoute(path: '/parent/pair', builder: (_, _) => const PairCodeScreen()),
    GoRoute(path: '/parent/device/:uid', builder: (_, state) => ManagedDeviceScreen(childUid: state.pathParameters['uid']!)),
    GoRoute(path: '/game', builder: (_, state) => GameScreen(fromLock: state.uri.queryParameters['from'] == 'lock')),
    GoRoute(path: '/squads/:id', builder: (_, state) => SquadDetailScreen(squadId: state.pathParameters['id']!)),
    StatefulShellRoute.indexedStack(
      builder: (_, _, shell) => MainShell(shell: shell),
      branches: [
        // TabTop: a tab starts at the top again when you come back to it.
        StatefulShellBranch(routes: [GoRoute(path: '/home', builder: (_, _) => const TabTop(index: 0, child: HomeScreen()))]),
        StatefulShellBranch(routes: [GoRoute(path: '/insights', builder: (_, _) => const TabTop(index: 1, child: InsightsScreen()))]),
        StatefulShellBranch(routes: [GoRoute(path: '/limits', builder: (_, _) => const TabTop(index: 2, child: LimitsScreen()))]),
        StatefulShellBranch(routes: [GoRoute(path: '/squads', builder: (_, _) => const TabTop(index: 3, child: SquadsScreen()))]),
        StatefulShellBranch(routes: [GoRoute(path: '/settings', builder: (_, _) => const TabTop(index: 4, child: SettingsScreen()))]),
      ],
    ),
  ],
);

class BrainBuddyApp extends ConsumerStatefulWidget {
  const BrainBuddyApp({super.key});

  @override
  ConsumerState<BrainBuddyApp> createState() => _BrainBuddyAppState();
}

class _BrainBuddyAppState extends ConsumerState<BrainBuddyApp> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Coming back from Android settings or a reel app: refresh counts and permission status.
    _lifecycle = AppLifecycleListener(
      onResume: () {
        refreshAll(ref);
        _openAskedRoute();
      },
      // Game records and badges go to the native settings, so the next online save includes them.
      onHide: () => pushAppData(ref.read(prefsProvider), ref.read(bridgeProvider)).catchError((Object e) => debugPrint('BrainBuddy app data: $e')),
    );
    // Firebase finishes starting behind the splash screen; these need it.
    firebaseReady.then((_) {
      if (mounted) _listenToFirebase();
    });
  }

  void _listenToFirebase() {
    // Guest accounts no longer exist: remove one left over from an older version.
    ref.read(squadsRepoProvider).removeGuestAccount().catchError((Object e) => debugPrint('BrainBuddy guest removal: $e'));
    // After signing in (on this or a new phone), tell the background counter which squads to sync.
    ref.listenManual(authUserProvider, (prev, next) {
      if (next.value != null && prev?.value?.uid != next.value!.uid) {
        ref.read(squadsRepoProvider).refreshSync().catchError((_) {});
        // Only the account's phone: a phone still asking to take the account over mustn't take its pushes too.
        // (Signing in registers it once the account has moved here.)
        _registerPushIfHeld();
      }
    }, fireImmediately: true);
    // A nudge or parent alert while Brain Bean is open: Android only shows pushes automatically in the background.
    FirebaseMessaging.onMessage.listen((m) {
      final n = m.notification;
      if (n == null) return;
      final route = pushRoute(m);
      final messenger = _messenger.currentState;
      // The app's own screens are under its theme: a dark-mode phone gets the dark card.
      final screen = _router.routerDelegate.navigatorKey.currentContext;
      if (messenger == null || screen == null || !screen.mounted) return;
      final dark = Theme.of(screen).brightness == Brightness.dark;
      final AlertLook look = m.data['type'] == 'parentAlert'
          ? alertLook(m.data['alertType'] as String?)
          : (icon: Icons.waving_hand_rounded, color: BB.mint);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(pushPopup(
          dark: dark,
          title: n.title ?? 'Brain Bean',
          body: n.body ?? '',
          look: look,
          onView: route == null
              ? null
              : () {
                  messenger.hideCurrentSnackBar();
                  _openPushRoute(route);
                },
        ));
    });
    // A tapped notification: opens its page (a parent alert opens that child's phone).
    FirebaseMessaging.onMessageOpenedApp.listen((m) => _openPushRoute(pushRoute(m)));
    FirebaseMessaging.instance.getInitialMessage().then((m) => _openPushRoute(pushRoute(m))).catchError((_) {});
  }

  Future<void> _registerPushIfHeld() async {
    try {
      if ((await ref.read(bridgeProvider).deviceInfo()).held) await registerPushToken();
    } catch (e) {
      debugPrint('BrainBuddy push: could not register: $e');
    }
  }

  void _openPushRoute(String? route) {
    if (route == null) return;
    final here = _router.routerDelegate.currentConfiguration.uri.path;
    // Still starting up or signing in: the splash screen opens it after Home.
    if (here == '/splash' || here.startsWith('/setup') || here == '/welcome') {
      pendingPushRoute = route;
    } else if (here != route) {
      // (Not when that child's page is open already: it shows the new alert by itself.)
      _router.push(route);
    }
  }

  final _messenger = GlobalKey<ScaffoldMessengerState>();

  /// A lock screen's "Play Scroll Stopper instead" while Brain Bean was open in the background.
  /// While starting up (or before sign-in) the splash screen handles it instead.
  Future<void> _openAskedRoute() async {
    final here = _router.routerDelegate.currentConfiguration.uri.path;
    if (here == '/splash' || here.startsWith('/setup') || here == '/welcome') return;
    final route = await ref.read(bridgeProvider).takeRoute().catchError((_) => null);
    if (route == null) return;
    // Already in the game from Home: switch it to the lock-screen game, whose plays are free.
    if (_router.routerDelegate.currentConfiguration.uri.path == '/game') {
      _router.pushReplacement(route);
    } else {
      _router.push(route);
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Brain Bean',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ref.watch(themeModeProvider),
      routerConfig: _router,
      scaffoldMessengerKey: _messenger,
    );
  }
}
