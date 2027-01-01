import 'package:flutter/material.dart';

/// Which bottom tab is showing; set by the main shell.
final ValueNotifier<int> currentTab = ValueNotifier(0);

/// Bumped when the tab that's already showing is tapped again.
final ValueNotifier<int> tabTappedAgain = ValueNotifier(0);

/// Wraps a tab's first screen. When the user switches to another tab, this tab's list goes back to the top
/// (out of sight), so coming back always starts at the top. Tapping the tab while on it scrolls up too.
class TabTop extends StatefulWidget {
  final int index;
  final Widget child;
  const TabTop({super.key, required this.index, required this.child});

  @override
  State<TabTop> createState() => _TabTopState();
}

class _TabTopState extends State<TabTop> {
  late bool _showing = currentTab.value == widget.index;

  @override
  void initState() {
    super.initState();
    currentTab.addListener(_tabChanged);
    tabTappedAgain.addListener(_tappedAgain);
  }

  @override
  void dispose() {
    currentTab.removeListener(_tabChanged);
    tabTappedAgain.removeListener(_tappedAgain);
    super.dispose();
  }

  void _tabChanged() {
    final showing = currentTab.value == widget.index;
    if (_showing && !showing) {
      for (final p in _positions()) {
        p.jumpTo(p.minScrollExtent);
      }
    }
    _showing = showing;
  }

  void _tappedAgain() {
    if (currentTab.value != widget.index) return;
    for (final p in _positions()) {
      p.animateTo(p.minScrollExtent, duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic);
    }
  }

  /// The tab's main list (the screen's scrolling list uses the page's primary scroll controller).
  Iterable<ScrollPosition> _positions() {
    if (!mounted) return const [];
    final c = PrimaryScrollController.maybeOf(context);
    return c == null ? const [] : c.positions.where((p) => p.hasContentDimensions).toList();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
