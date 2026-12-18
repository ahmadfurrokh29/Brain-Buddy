import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/parent_control.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../limits/limits_editor.dart';
import '../limits/limits_screen.dart' show LimitsBody;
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
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => const Center(child: Text('Could not load this phone. Check your internet.')),
        data: (d) => d == null
            ? const Center(child: Text('This phone is no longer linked.'))
            : ProviderScope(
                overrides: [limitsEditorProvider.overrideWithValue(ChildLimitsEditor(ref.read(parentControlRepoProvider), childUid))],
                child: LimitsBody(c: d.limits, header: _DeviceHeader(device: d)),
              ),
      ),
    );
  }

  Future<void> _rename(BuildContext context, WidgetRef ref, LinkedDevice d) async {
    final name = TextEditingController(text: d.deviceName);
    final chosen = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rename phone'),
        content: TextField(controller: name, autofocus: true, maxLength: 30, textCapitalization: TextCapitalization.sentences),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, name.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    name.dispose();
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
