import 'package:flutter/material.dart';

/// Which bottom tab is showing; set by the main shell.
final ValueNotifier<int> currentTab = ValueNotifier(0);

/// Bumped when the tab that's already showing is tapped again.
final ValueNotifier<int> tabTappedAgain = ValueNotifier(0);

/// Wraps a tab's first screen. When the user switches to another tab, every list on it goes back to its
/// start (out of sight): the page to the top, and side-scrolling rows like Badges and App activity to the
/// left. Coming back always starts fresh. Tapping the tab while on it scrolls the page up too.
class TabTop extends StatefulWidget {
  final int index;
  final Widget child;
  const TabTop({super.key, required this.index, required this.child});

  @override
  State<TabTop> createState() => _TabTopState();
}

class _TabTopState extends State<TabTop> {
  /// Whether this tab was the one showing, as of the last change. Set when the tab is first built.
  late bool _showing;

  /// Where this tab's lists keep their scroll positions. Replaced when the tab is left, so a row that was
  /// scrolled out of view (and comes back later) starts at the beginning too, not where it was.
  PageStorageBucket _bucket = PageStorageBucket();

  @override
  void initState() {
    super.initState();
    _showing = currentTab.value == widget.index;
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
      for (final p in _allPositions()) {
        p.jumpTo(p.minScrollExtent);
      }
      setState(() => _bucket = PageStorageBucket());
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

  /// Every scrolling list under this tab, the page itself and the rows inside it.
  List<ScrollPosition> _allPositions() {
    if (!mounted) return const [];
    final found = <ScrollPosition>[];
    void visit(Element e) {
      if (e is StatefulElement && e.state is ScrollableState) {
        final p = (e.state as ScrollableState).position;
        if (p.hasContentDimensions) found.add(p);
      }
      e.visitChildren(visit);
    }
    context.visitChildElements(visit);
    return found;
  }

  @override
  Widget build(BuildContext context) => PageStorage(bucket: _bucket, child: widget.child);
}
