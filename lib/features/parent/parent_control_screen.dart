import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/parent_control.dart';
import '../../core/providers.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../../widgets/skeleton.dart';

/// Settings → Parent control. On a parent's phone: the phones it manages and "Add a phone". On a child's
/// phone: "Let a parent manage this phone", or who manages it.
class ParentControlScreen extends ConsumerWidget {
  const ParentControlScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The phone's own settings decide, like Limits and Settings, so the screens always agree.
    final managedBy = ref.watch(configProvider).value?.managedBy;
    final devices = ref.watch(myDevicesProvider);
    final t = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Parent control')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
        children: [
          if (managedBy != null)
            _ManagedHere(parent: managedBy)
          else ...[
            Text(
              "Set a child's reel limits from your phone. Their Limits screen is locked, so only you can change it.",
              style: t.bodyMedium?.copyWith(color: context.muted),
            ),
            const SectionTitle('Phones you manage', trailing: ProTag()),
            devices.when(
        skipLoadingOnReload: true,
              loading: () => const Shimmer(child: Column(children: [SkeletonCard(leading: Bone.circle(44)), SizedBox(height: 10), SkeletonCard(leading: Bone.circle(44))])),
              error: (e, _) => BBCard(child: Text(problemText(e), style: TextStyle(color: context.muted))),
              data: (list) => Column(children: [
                for (final d in list) _DeviceTile(device: d),
                if (list.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    child: Center(child: Text('No phones yet', style: TextStyle(color: context.muted))),
                  ),
              ]),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () => context.push('/parent/add'),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add a phone'),
            ),
            const SizedBox(height: 10),
            // On a child's phone: shows the code the parent scans (it asks before anything changes).
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(54)),
              onPressed: () => context.push('/parent/pair'),
              icon: const Icon(Icons.qr_code_2_rounded),
              label: const Text('Let a parent manage this phone'),
            ),
          ],
        ],
      ),
    );
  }
}

class _ManagedHere extends StatelessWidget {
  final String parent;
  const _ManagedHere({required this.parent});

  @override
  Widget build(BuildContext context) {
    return BBCard(
      color: BB.mint.withValues(alpha: 0.15),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.family_restroom_rounded, color: BB.mintDark, size: 32),
          const SizedBox(width: 12),
          Expanded(child: Text('Managed by $parent', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
        ]),
        const SizedBox(height: 10),
        Text(
          "$parent sets this phone's reel limits, lock style and schedules, and sees how many reels you watch each day "
          '(only the number). Tracking can\'t be paused and you can\'t sign out. Only $parent can stop this, from their phone.',
        ),
      ]),
    );
  }
}

/// One managed phone: its name, and a red badge with the number of new alerts. Tap it for everything else.
class _DeviceTile extends StatelessWidget {
  final LinkedDevice device;
  const _DeviceTile({required this.device});

  @override
  Widget build(BuildContext context) {
    final alerts = device.unreadAlerts;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: BBCard(
        onTap: () => context.push('/parent/device/${device.childUid}'),
        child: Row(children: [
          const CircleAvatar(backgroundColor: BB.mintLight, child: Icon(Icons.smartphone_rounded, color: BB.mintDark)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(device.deviceName, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              // Only what needs the parent: a pause that's on, or a request waiting for an answer.
              if (device.isPaused)
                Text('Paused ${pausedUntilText(device.pausedUntil)}',
                    style: const TextStyle(color: BB.mintDark, fontWeight: FontWeight.w800, fontSize: 12)),
              if (device.switchTo != null)
                const Text('Wants to move to a new phone',
                    style: TextStyle(color: BB.coral, fontWeight: FontWeight.w800, fontSize: 12)),
            ]),
          ),
          if (alerts > 0) _AlertBadge(count: alerts),
        ]),
      ),
    );
  }
}

class _AlertBadge extends StatelessWidget {
  final int count;
  const _AlertBadge({required this.count});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$count new alert${count == 1 ? '' : 's'}',
      excludeSemantics: true,
      child: Container(
        constraints: const BoxConstraints(minWidth: 26),
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 7),
        alignment: Alignment.center,
        decoration: BoxDecoration(color: BB.coral, borderRadius: BorderRadius.circular(13)),
        child: Text(count > 99 ? '99+' : '$count',
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13)),
      ),
    );
  }
}

/// "just now", "5 min ago", "3 h ago", "2 days ago".
String lastSeenText(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 2) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return d.inDays == 1 ? '1 day ago' : '${d.inDays} days ago';
}
