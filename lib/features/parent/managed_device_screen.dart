import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/parent_control.dart';
import '../../core/providers.dart' show bridgeProvider;
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../../widgets/skeleton.dart';
import '../limits/limits_editor.dart';
import '../limits/limits_screen.dart' show LimitsBody;
import 'name_dialog.dart';
import 'parent_control_screen.dart' show lastSeenText;

/// On the parent's phone: one child's phone. The same Limits screen as the parent's own, but every change
/// goes to the child's phone.
class ManagedDeviceScreen extends ConsumerWidget {
  final String childUid;
  const ManagedDeviceScreen({super.key, required this.childUid});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final device = ref.watch(linkedDeviceProvider(childUid));
    final d = device.value;
    return Scaffold(
      appBar: AppBar(
        title: Text(d?.deviceName ?? 'Phone'),
        actions: [
          if (d != null)
            PopupMenuButton<String>(
              onSelected: (v) => v == 'rename' ? _rename(context, ref, d) : _unlink(context, ref, d),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'rename', child: Text('Rename')),
                PopupMenuItem(value: 'unlink', child: Text('Stop managing', style: TextStyle(color: BB.coral))),
              ],
            ),
        ],
      ),
      body: device.when(
        skipLoadingOnReload: true,
        loading: () => const SkeletonList(count: 4, cardHeight: 110, avatars: false),
        error: (e, _) => const Center(child: Text('Could not load this phone. Check your internet.')),
        data: (d) => d == null
            ? const Center(child: Text('This phone is no longer linked.'))
            : ProviderScope(
                overrides: [limitsEditorProvider.overrideWithValue(ChildLimitsEditor(ref.read(parentControlRepoProvider), childUid))],
                child: LimitsBody(
                  c: d.limits,
                  header: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    if (d.switchTo != null) _SwitchRequest(device: d),
                    _AlertsCard(device: d),
                    _DeviceHeader(device: d),
                    _PauseCard(device: d),
                  ]),
                ),
              ),
      ),
    );
  }

  Future<void> _rename(BuildContext context, WidgetRef ref, LinkedDevice d) async {
    final chosen = await showNameDialog(context, title: 'Rename phone', initial: d.deviceName);
    if (chosen == null || chosen.isEmpty) return;
    try {
      await ref.read(parentControlRepoProvider).rename(d.childUid, chosen);
    } catch (_) {
      if (context.mounted) showSnack(context, 'Could not rename. Check your internet.');
    }
  }

  Future<void> _unlink(BuildContext context, WidgetRef ref, LinkedDevice d) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Stop managing ${d.deviceName}?'),
        content: Text("Its limits stay as they are, but ${d.childName} will be able to change them, pause tracking and sign out."),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Stop managing', style: TextStyle(color: BB.coral))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(parentControlRepoProvider).unlink(d.childUid);
      if (context.mounted) Navigator.of(context).pop();
    } catch (_) {
      if (context.mounted) showSnack(context, 'Could not stop managing. Check your internet.');
    }
  }
}

/// The child signed in on a new phone and asks to move the account there.
class _SwitchRequest extends ConsumerWidget {
  final LinkedDevice device;
  const _SwitchRequest({required this.device});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.read(parentControlRepoProvider);
    Future<void> answer(Future<void> Function() f) async {
      try {
        await f();
      } catch (_) {
        if (context.mounted) showSnack(context, 'That didn\'t work. Check your internet and try again.');
      }
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: BBCard(
        color: BB.sun.withValues(alpha: 0.2),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${device.childName} wants to use Brain Bean on a new phone',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          const SizedBox(height: 4),
          Text('New phone: ${device.switchTo}. If you allow it, the new phone gets these limits and '
              '${device.deviceName} is signed out.'),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: OutlinedButton(onPressed: () => answer(() => repo.denySwitch(device.childUid)), child: const Text("Don't allow")),
            ),
            const SizedBox(width: 10),
            Expanded(child: FilledButton(onPressed: () => answer(() => repo.allowSwitch(device)), child: const Text('Allow'))),
          ]),
        ]),
      ),
    );
  }
}

class _DeviceHeader extends StatelessWidget {
  final LinkedDevice device;
  const _DeviceHeader({required this.device});

  @override
  Widget build(BuildContext context) {
    final seen = device.seenAt;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: BBCard(
        color: BB.mint.withValues(alpha: 0.15),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${device.childName} today', style: t.labelLarge?.copyWith(color: context.muted)),
          Text('${device.todayWatched} reels', style: t.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
          Text(
            seen == null ? 'Their phone hasn\'t reported yet.' : 'Updated ${lastSeenText(seen)}',
            style: TextStyle(color: context.muted, fontSize: 12),
          ),
          const SizedBox(height: 8),
          Text("Changes below reach ${device.childName}'s phone within seconds.", style: const TextStyle(fontWeight: FontWeight.w700)),
        ]),
      ),
    );
  }
}

/// Pause parent control for a while: no limits or locks, and Brain Bean's settings open on the child's phone
/// (to fix something there). Reels are still counted. It turns back on by itself.
class _PauseCard extends ConsumerWidget {
  final LinkedDevice device;
  const _PauseCard({required this.device});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.read(parentControlRepoProvider);
    Future<void> save(int until) async {
      try {
        await repo.setPause(device.childUid, until);
      } catch (e) {
        if (context.mounted) showSnack(context, problemText(e));
      }
    }

    final paused = device.isPaused;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: BBCard(
        color: paused ? BB.sun.withValues(alpha: 0.2) : null,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(paused ? Icons.pause_circle_filled_rounded : Icons.pause_circle_outline_rounded, size: 28, color: BB.mintDark),
            const SizedBox(width: 10),
            Expanded(
              child: Text(paused ? 'Parent control is paused' : 'Pause parent control',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            ),
          ]),
          const SizedBox(height: 6),
          Text(paused
              ? 'Paused ${pausedUntilText(device.pausedUntil)}. No limits or locks on ${device.childName}\'s phone, '
                  'and Brain Bean\'s settings are open. Reels are still counted.'
              : 'For a while: no limits or locks, and Brain Bean\'s settings open on ${device.childName}\'s phone '
                  '(to fix something there). Reels are still counted, and it turns back on by itself.'),
          const SizedBox(height: 12),
          if (paused)
            FilledButton(onPressed: () => save(0), child: const Text('Turn back on now'))
          else
            OutlinedButton.icon(
              onPressed: () async {
                final choice = await _choosePause(context);
                if (choice != null) await save(choice.untilMs(DateTime.now(), dayStartHour: device.dayStartHour));
              },
              icon: const Icon(Icons.pause_rounded),
              label: const Text('Pause'),
            ),
        ]),
      ),
    );
  }

  Future<PauseChoice?> _choosePause(BuildContext context) => showModalBottomSheet<PauseChoice>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('Pause parent control for', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
            ),
            for (final c in PauseChoice.values)
              ListTile(title: Text(c.label), onTap: () => Navigator.pop(context, c)),
            const SizedBox(height: 8),
          ]),
        ),
      );
}

/// What happened on the child's phone, as a stack: the newest alert on top with the others peeking out behind
/// it; a tap opens the full list (Today / Earlier). Alerts that were new when the page opened get a dot;
/// opening the page marks them as seen.
class _AlertsCard extends ConsumerStatefulWidget {
  final LinkedDevice device;
  const _AlertsCard({required this.device});

  @override
  ConsumerState<_AlertsCard> createState() => _AlertsCardState();
}

class _AlertsCardState extends ConsumerState<_AlertsCard> {
  /// How many of the newest alerts were unread when they arrived on this page.
  int _new = 0;
  bool _open = false;

  @override
  void initState() {
    super.initState();
    _markSeen();
  }

  @override
  void didUpdateWidget(covariant _AlertsCard old) {
    super.didUpdateWidget(old);
    // A new alert while the page is open.
    if (widget.device.unreadAlerts > 0) _markSeen();
  }

  void _markSeen() {
    // The notification about this phone goes too (and the badge on Brain Bean's icon with it).
    ref.read(bridgeProvider).clearAlertNotification(widget.device.childUid).catchError((Object _) {});
    final unread = widget.device.unreadAlerts;
    if (unread <= 0) return;
    _new += unread;
    ref.read(parentControlRepoProvider).markAlertsSeen(widget.device).catchError((Object _) {});
  }

  Future<void> _clear(List<ParentAlert> alerts) async {
    try {
      await ref.read(parentControlRepoProvider).clearAlerts(widget.device.childUid, alerts);
      if (!mounted) return;
      setState(() {
        _new = 0;
        _open = false;
      });
    } catch (e) {
      if (mounted) showSnack(context, problemText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final alerts = ref.watch(parentAlertsProvider(widget.device.childUid)).value ?? const <ParentAlert>[];
    if (alerts.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Text('Alerts', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
          if (_new > 0) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: BB.coral, borderRadius: BorderRadius.circular(10)),
              child: Text('$_new new', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12)),
            ),
          ],
          const Spacer(),
          if (_open) TextButton(onPressed: () => setState(() => _open = false), child: const Text('Show less')),
          // Alerts stay as a history until cleared.
          TextButton(onPressed: () => _clear(alerts), child: const Text('Clear')),
        ]),
        const SizedBox(height: 4),
        AnimatedSize(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _open ? _list(alerts) : _stack(alerts),
        ),
      ]),
    );
  }

  /// The newest alert, with up to two cards peeking out behind it.
  Widget _stack(List<ParentAlert> alerts) {
    final behind = min(alerts.length - 1, 2);
    const step = 7.0;
    return GestureDetector(
      onTap: behind > 0 ? () => setState(() => _open = true) : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Stack(clipBehavior: Clip.none, children: [
          for (var i = behind; i >= 1; i--)
            Positioned(
              left: 12.0 * i,
              right: 12.0 * i,
              top: 0,
              bottom: -step * i,
              child: _CardShell(faded: i == 1 ? 0.75 : 0.5, child: const SizedBox.expand()),
            ),
          _AlertTile(alert: alerts.first, isNew: _new > 0),
        ]),
        SizedBox(height: step * behind + (behind > 0 ? 8 : 0)),
        if (behind > 0)
          Center(
            child: Text('Tap to see ${alerts.length - 1} more',
                style: TextStyle(color: context.muted, fontSize: 12, fontWeight: FontWeight.w700)),
          ),
      ]),
    );
  }

  /// Every alert, newest first, under Today and Earlier.
  Widget _list(List<ParentAlert> alerts) {
    final today = [for (final a in alerts) if (isToday(a.at)) a];
    final earlier = [for (final a in alerts) if (!isToday(a.at)) a];
    Widget group(String label, List<ParentAlert> items, int offset) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 6, left: 4),
              child: Text(label.toUpperCase(),
                  style: TextStyle(color: context.muted, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 0.8)),
            ),
            for (var i = 0; i < items.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _AlertTile(alert: items[i], isNew: offset + i < _new),
              ),
          ],
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (today.isNotEmpty) group('Today', today, 0),
      if (earlier.isNotEmpty) group('Earlier', earlier, today.length),
    ]);
  }
}

/// A rounded card with a soft border and shadow (the alert tiles, and the cards behind the stack).
class _CardShell extends StatelessWidget {
  final Widget child;
  final double faded;
  const _CardShell({required this.child, this.faded = 1});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final surface = dark ? BB.nightCard : Colors.white;
    return Container(
      decoration: BoxDecoration(
        color: Color.lerp(dark ? BB.night : BB.cloud, surface, faded),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: dark ? BB.nightBorder : const Color(0x14000000)),
        boxShadow: faded == 1 && !dark ? const [BoxShadow(color: Color(0x0F000000), blurRadius: 12, offset: Offset(0, 4))] : null,
      ),
      child: child,
    );
  }
}

class _AlertTile extends StatelessWidget {
  final ParentAlert alert;
  final bool isNew;
  const _AlertTile({required this.alert, required this.isNew});

  @override
  Widget build(BuildContext context) {
    final look = alert.look;
    return _CardShell(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: look.color.withValues(alpha: 0.14), shape: BoxShape.circle),
            child: Icon(look.icon, color: look.color, size: 21),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: Text(alert.title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
                const SizedBox(width: 8),
                Text(agoText(alert.at), style: TextStyle(color: context.muted, fontSize: 12)),
                if (isNew) ...[
                  const SizedBox(width: 6),
                  const Padding(padding: EdgeInsets.only(top: 4), child: CircleAvatar(radius: 4, backgroundColor: BB.coral)),
                ],
              ]),
              const SizedBox(height: 3),
              Text(alert.detail, style: TextStyle(color: context.muted, fontSize: 13.5, height: 1.3)),
            ]),
          ),
        ]),
      ),
    );
  }
}
