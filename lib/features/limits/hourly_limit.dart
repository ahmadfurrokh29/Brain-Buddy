import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import 'limits_editor.dart';

/// Hourly limit, under the daily budget: at most N reels in any 60 minutes, so the whole day's reels
/// can't go in one sitting. During a lock it can only get stricter (the native side enforces this too).
class HourlyLimitCard extends ConsumerWidget {
  final AppConfig c;
  const HourlyLimitCard({super.key, required this.c});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cfg = ref.read(limitsEditorProvider);
    final locked = c.isLocked;
    final on = c.hourlyEnabled;
    final perHour = c.hourlyPerHour;
    final auto = c.hourlyLimit == 0;
    final step = perHour > 20 ? 5 : 1;
    void setPerHour(int v) => cfg.set({'hourlyLimit': v.clamp(1, c.budget)});

    return BBCard(
      padding: EdgeInsets.zero,
      child: Column(children: [
        SwitchListTile(
          value: on,
          // Turning it off would loosen the rules during a lock.
          onChanged: locked && on ? null : (v) => cfg.set({'hourlyEnabled': v}),
          title: const Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text('Hourly limit', style: TextStyle(fontWeight: FontWeight.w800)),
            ProTag(),
          ]),
          subtitle: const Text('Stops you from using your whole limit in one go.'),
        ),
        if (on) ...[
          const Divider(height: 1, indent: 16, endIndent: 16),
          Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 12, auto ? 14 : 0),
            child: Row(children: [
              Expanded(
                child: Text(
                  auto ? 'Automatic: ${c.budget} a day over 16 waking hours' : 'Automatic would be ${AppConfig.autoHourly(c.budget)} an hour',
                  style: TextStyle(color: context.muted),
                ),
              ),
              IconButton.filledTonal(
                onPressed: perHour > 1 ? () => setPerHour(perHour - step) : null,
                icon: const Icon(Icons.remove_rounded),
              ),
              SizedBox(
                width: 44,
                child: Text('$perHour', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20)),
              ),
              IconButton.filledTonal(
                onPressed: perHour < c.budget && !locked ? () => setPerHour(perHour + step) : null,
                icon: const Icon(Icons.add_rounded),
              ),
            ]),
          ),
          if (!auto)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Center(
                child: TextButton(
                  // Going back to automatic may raise the limit, which a lock doesn't allow.
                  onPressed: locked && AppConfig.autoHourly(c.budget) > perHour ? null : () => cfg.set({'hourlyLimit': 0}),
                  child: const Text('Use automatic'),
                ),
              ),
            ),
        ],
      ]),
    );
  }
}
