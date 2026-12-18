import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../core/providers.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';

/// Hourly limit, under the daily budget: at most N reels in any 60 minutes, so the whole day's reels
/// can't go in one sitting. During a lock it can only get stricter (the native side enforces this too).
class HourlyLimitCard extends ConsumerWidget {
  final AppConfig c;
  const HourlyLimitCard({super.key, required this.c});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cfg = ref.read(configProvider.notifier);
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
          secondary: const CircleAvatar(backgroundColor: BB.mintLight, child: Icon(Icons.schedule_rounded, color: BB.mintDark)),
          title: const Text('Hourly limit', style: TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text(on
              ? 'At most $perHour reels in any 60 minutes.'
              : "Spread your reels over the day, so you can't use them all in one go."),
        ),
        if (on) ...[
          const Divider(height: 1, indent: 16, endIndent: 16),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 4),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Reels an hour', style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(
                    auto ? 'Automatic: ${c.budget} a day over 16 waking hours' : 'Automatic would be ${AppConfig.autoHourly(c.budget)}',
                    style: TextStyle(color: context.muted, fontSize: 12),
                  ),
                ]),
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
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(left: 8),
                child: TextButton(
                  // Going back to automatic may raise the limit, which a lock doesn't allow.
                  onPressed: locked && AppConfig.autoHourly(c.budget) > perHour ? null : () => cfg.set({'hourlyLimit': 0}),
                  child: const Text('Use automatic'),
                ),
              ),
            ),
          SwitchListTile(
            value: c.hourlyCarry,
            onChanged: locked && !c.hourlyCarry ? null : (v) => cfg.set({'hourlyCarry': v}),
            title: const Text('Save unused reels', style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text("Reels you don't use earlier in the day carry over, up to $perHour extra in an hour."),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            child: Text(
              'Uses your lock style below. Your daily budget still applies.',
              style: TextStyle(color: context.muted, fontSize: 12),
            ),
          ),
        ],
      ]),
    );
  }
}
