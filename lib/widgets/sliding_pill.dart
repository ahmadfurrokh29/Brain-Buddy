import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

/// A spring for the selection pill: about 300 ms, with a small overshoot before it settles.
class SpringCurve extends Curve {
  const SpringCurve();

  static final _sim = SpringSimulation(const SpringDescription(mass: 1, stiffness: 500, damping: 30), 0, 1, 0);

  /// The animation's 300 ms, in the spring's seconds.
  static const _seconds = 0.3;

  @override
  double transformInternal(double t) => _sim.x(t * _seconds);
}

const kPillMove = Duration(milliseconds: 300);

/// One tab of [SlidingNavBar].
class NavItem {
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  const NavItem(this.icon, this.selectedIcon, this.label);
}

/// The bottom bar: one pill slides on a spring to the selected tab. Colours and label styles come from the
/// theme's NavigationBarTheme, so it looks like the rest of the app.
class SlidingNavBar extends StatelessWidget {
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final List<NavItem> items;
  const SlidingNavBar({super.key, required this.selectedIndex, required this.onSelected, required this.items});

  static const _height = 80.0;
  static const _pillWidth = 64.0;
  static const _pillHeight = 32.0;
  static const _pillTop = 12.0;

  @override
  Widget build(BuildContext context) {
    final theme = NavigationBarTheme.of(context);
    Color iconColor(bool selected) =>
        theme.iconTheme?.resolve({if (selected) WidgetState.selected})?.color ?? Theme.of(context).colorScheme.onSurface;
    TextStyle? labelStyle(bool selected) => theme.labelTextStyle?.resolve({if (selected) WidgetState.selected});

    return Material(
      color: theme.backgroundColor ?? Theme.of(context).colorScheme.surface,
      child: SafeArea(
        top: false,
        // Very large system text would push the labels out of the bar; they grow up to 1.3×.
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child: SizedBox(
          height: _height,
          child: LayoutBuilder(builder: (context, box) {
            final slot = box.maxWidth / items.length;
            return Stack(children: [
              AnimatedPositioned(
                duration: kPillMove,
                curve: const SpringCurve(),
                left: slot * selectedIndex + (slot - _pillWidth) / 2,
                top: _pillTop,
                width: _pillWidth,
                height: _pillHeight,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: theme.indicatorColor ?? Theme.of(context).colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(_pillHeight / 2),
                  ),
                ),
              ),
              Row(children: [
                for (final (i, item) in items.indexed)
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: i == selectedIndex,
                      label: item.label,
                      excludeSemantics: true,
                      child: InkResponse(
                        onTap: () => onSelected(i),
                        radius: 36,
                        child: Column(children: [
                          const SizedBox(height: _pillTop),
                          SizedBox(
                            height: _pillHeight,
                            child: Center(
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 150),
                                child: Icon(
                                  i == selectedIndex ? item.selectedIcon : item.icon,
                                  key: ValueKey(i == selectedIndex),
                                  color: iconColor(i == selectedIndex),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          AnimatedDefaultTextStyle(
                            duration: const Duration(milliseconds: 150),
                            style: labelStyle(i == selectedIndex) ?? const TextStyle(fontSize: 12),
                            child: Text(item.label, maxLines: 1, overflow: TextOverflow.fade, softWrap: false),
                          ),
                        ]),
                      ),
                    ),
                  ),
              ]),
            ]);
          }),
          ),
        ),
      ),
    );
  }
}

/// A row of choices (like Day / Week / Month) with one pill that slides on a spring to the selected one.
class SlidingSegments<T> extends StatelessWidget {
  final List<T> values;
  final String Function(T) label;
  final T selected;
  final ValueChanged<T> onChanged;
  const SlidingSegments({super.key, required this.values, required this.label, required this.selected, required this.onChanged});

  static const _height = 44.0;
  static const _inset = 4.0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final index = values.indexOf(selected);
    final textStyle = Theme.of(context).textTheme.labelLarge;
    final nav = NavigationBarTheme.of(context);
    final selectedColor = nav.iconTheme?.resolve({WidgetState.selected})?.color ?? scheme.primary;

    return Container(
      height: _height,
      padding: const EdgeInsets.all(_inset),
      decoration: BoxDecoration(
        color: dark ? Colors.white.withValues(alpha: 0.06) : Colors.black.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(_height / 2),
      ),
      child: LayoutBuilder(builder: (context, box) {
        final slot = box.maxWidth / values.length;
        return Stack(children: [
          AnimatedPositioned(
            duration: kPillMove,
            curve: const SpringCurve(),
            left: slot * index,
            top: 0,
            bottom: 0,
            width: slot,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: dark ? scheme.surfaceContainerHighest : Colors.white,
                borderRadius: BorderRadius.circular(_height / 2),
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: dark ? 0.3 : 0.08), blurRadius: 6, offset: const Offset(0, 2))],
              ),
            ),
          ),
          Row(children: [
            for (final v in values)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: v == selected,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(_height / 2),
                    onTap: () => onChanged(v),
                    child: Center(
                      child: AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 150),
                        style: (textStyle ?? const TextStyle()).copyWith(
                          fontWeight: v == selected ? FontWeight.w800 : FontWeight.w600,
                          color: v == selected ? selectedColor : (dark ? Colors.white70 : Colors.black54),
                        ),
                        child: Text(label(v)),
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        ]);
      }),
    );
  }
}
