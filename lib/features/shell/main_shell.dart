import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/haptics.dart';
import '../../core/parent_control.dart';
import '../../core/providers.dart';
import '../../core/session.dart';
import '../../core/squads.dart';
import '../../widgets/sliding_pill.dart';
import '../../widgets/tab_top.dart';
import '../settings/account_section.dart' show clearAppAfterLeaving, movedToRoute;

/// Bottom navigation for the main tabs. Switching tabs fades the new tab in and rises it slightly.
class MainShell extends ConsumerStatefulWidget {
  final StatefulNavigationShell shell;
  const MainShell({super.key, required this.shell});

  @override
  ConsumerState<MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<MainShell> with SingleTickerProviderStateMixin {
  late final _fade = AnimationController(vsync: this, duration: const Duration(milliseconds: 260), value: 1);
  late final _curve = CurvedAnimation(parent: _fade, curve: Curves.easeOutCubic);

  @override
  void initState() {
    super.initState();
    currentTab.value = widget.shell.currentIndex;
    ref.listenManual(myLinkProvider, (_, next) {
      if (next.hasValue) _syncLink(next.value);
    }, fireImmediately: true);
    // Signed out while the app was open. Another phone took the account (this phone has saved and signed out),
    // or anything else: Brain Bean is never used signed out, so it goes back to signing in either way.
    ref.listenManual(authUserProvider, (prev, next) async {
      if (prev?.value == null || !next.hasValue || next.value != null) return;
      final movedTo = await ref.read(bridgeProvider).takeSignedOutBy();
      if (!mounted) return;
      if (movedTo == null) {
        if (!SquadsRepo.leavingOnPurpose) context.go('/setup/sign-in');
        return;
      }
      clearAppAfterLeaving(ref);
      context.go(movedToRoute(movedTo));
    });
    // The old phone was offline when this one took the account and has now sent what it had: bring in the days
    // this phone has no counts for.
    ref.listenManual(sessionProvider, (_, next) async {
      final s = next.value;
      final at = s?.handedOffAt;
      if (s == null || !s.handedOff || at == null) return;
      final importedAt = ref.read(prefsProvider).getInt(kImportedAtKey) ?? 0;
      if (at.millisecondsSinceEpoch <= importedAt) return;
      try {
        await ref.read(squadsRepoProvider).restoreFromCloud(withSettings: false);
        refreshAll(ref);
      } catch (e) {
        debugPrint('BrainBuddy late hand-over: $e');
      }
    });
  }

  @override
  void didUpdateWidget(MainShell old) {
    super.didUpdateWidget(old);
    if (old.shell.currentIndex != widget.shell.currentIndex) {
      _fade.forward(from: 0);
      // After this frame: the tab that was left scrolls back to the top, out of sight.
      final index = widget.shell.currentIndex;
      WidgetsBinding.instance.addPostFrameCallback((_) => currentTab.value = index);
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  String? _lastLink;

  /// Parent control: a link seen here (e.g. right after approving, or a parent's change) is applied at once;
  /// the background counter does the same when the app is closed.
  Future<void> _syncLink(LinkedDevice? link) async {
    final bridge = ref.read(bridgeProvider);
    // Only a real change (parent, name or settings) is applied: a new count report changes nothing here.
    final key = link == null ? '' : '${link.parentUid}|${link.parentName}|${jsonEncode(link.config)}';
    if (key == _lastLink) return;
    _lastLink = key;
    if (link != null) {
      await bridge.applyManaged(link.parentUid, parentName: link.parentName, config: link.config);
    } else if (ref.read(configProvider).value?.isManaged == true) {
      await bridge.applyManaged(null);
    }
    // Also when the background counter got there first: the screens must show the new state.
    ref.invalidate(configProvider);
  }

  @override
  Widget build(BuildContext context) {
    final shell = widget.shell;
    return Scaffold(
      body: FadeTransition(
        opacity: Tween<double>(begin: 0.3, end: 1).animate(_curve),
        child: SlideTransition(
          position: Tween<Offset>(begin: const Offset(0, 0.015), end: Offset.zero).animate(_curve),
          child: shell,
        ),
      ),
      // One pill slides on a spring to the selected tab.
      bottomNavigationBar: SlidingNavBar(
        selectedIndex: shell.currentIndex,
        onSelected: (i) {
          if (i != shell.currentIndex) Haptics.tick();
          if (i == shell.currentIndex) tabTappedAgain.value++;
          shell.goBranch(i, initialLocation: i == shell.currentIndex);
        },
        items: const [
          NavItem(Icons.home_outlined, Icons.home_rounded, 'Home'),
          NavItem(Icons.insights_outlined, Icons.insights_rounded, 'Insights'),
          NavItem(Icons.lock_clock_outlined, Icons.lock_clock_rounded, 'Limits'),
          NavItem(Icons.groups_outlined, Icons.groups_rounded, 'Squads'),
          NavItem(Icons.settings_outlined, Icons.settings_rounded, 'Settings'),
        ],
      ),
    );
  }
}
