import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/parent_control.dart';
import '../../core/providers.dart';
import '../../core/session.dart';
import '../../theme/app_theme.dart';

/// Result of taking the account to this phone after signing in.
typedef TakeOver = ({bool ok, String? note});

/// Right after a Google sign-in: makes this phone the one that holds the account. If another phone holds it,
/// asks first (or, for an account a parent manages, waits for the parent to allow it), then waits for that
/// phone to save and sign out. [TakeOver.ok] is false when the user cancelled: the caller signs out again.
Future<TakeOver> takeOverAccount(BuildContext context, WidgetRef ref) async {
  final sessions = ref.read(sessionRepoProvider);
  final me = await ref.read(bridgeProvider).deviceInfo();
  AccountSession? current;
  try {
    current = await sessions.current();
  } catch (_) {
    current = null; // can't tell (e.g. a blip): this phone takes the account; an old phone still hands over later
  }
  if (current == null || current.deviceId == me.id) {
    await sessions.claim();
    return (ok: true, note: null);
  }
  if (!context.mounted) return (ok: false, note: null);
  final other = current.deviceName;

  LinkedDevice? link;
  try {
    link = await ref.read(parentControlRepoProvider).ownLink();
  } catch (_) {}
  if (!context.mounted) return (ok: false, note: null);

  final go = link != null
      ? await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (_) => _ParentApprovalDialog(parent: link!.parentName, deviceId: me.id, deviceName: me.name),
        )
      : await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Use Brain Bean on this phone?'),
            content: Text(
              'Your account is signed in on $other. Brain Bean works on one phone at a time, so $other will save '
              'your latest counts and sign out.',
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Continue here')),
            ],
          ),
        );
  if (go != true) return (ok: false, note: null);

  await sessions.claim();
  if (!context.mounted) return (ok: true, note: null);
  final handed = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _HandOverDialog(other: other, wait: sessions.waitForHandOver()),
  );
  if (handed == true) return (ok: true, note: null);
  final at = await sessions.lastBackupTime();
  final when = at == null ? '' : ' from ${DateFormat.MMMd().add_jm().format(at)}';
  return (ok: true, note: "$other didn't answer, so your last backup$when was used. It will send anything newer when it's back online.");
}

/// "Moving your account…" while the old phone saves and signs out (up to 15 seconds).
class _HandOverDialog extends StatefulWidget {
  final String other;
  final Future<bool> wait;
  const _HandOverDialog({required this.other, required this.wait});

  @override
  State<_HandOverDialog> createState() => _HandOverDialogState();
}

class _HandOverDialogState extends State<_HandOverDialog> {
  @override
  void initState() {
    super.initState();
    widget.wait.then((ok) {
      if (mounted) Navigator.of(context).pop(ok);
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(children: [
          const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3)),
          const SizedBox(width: 18),
          Expanded(child: Text('Moving your account from ${widget.other}…')),
        ]),
      ),
    );
  }
}

/// A managed child's account moving to a new phone: the parent has to allow it from their phone.
class _ParentApprovalDialog extends ConsumerStatefulWidget {
  final String parent;
  final String deviceId;
  final String deviceName;
  const _ParentApprovalDialog({required this.parent, required this.deviceId, required this.deviceName});

  @override
  ConsumerState<_ParentApprovalDialog> createState() => _ParentApprovalDialogState();
}

class _ParentApprovalDialogState extends ConsumerState<_ParentApprovalDialog> {
  StreamSubscription<LinkedDevice?>? _sub;
  bool _asked = false;
  bool _denied = false;
  String? _error;

  ParentControlRepo get _repo => ref.read(parentControlRepoProvider);

  @override
  void initState() {
    super.initState();
    _ask();
  }

  Future<void> _ask() async {
    setState(() {
      _denied = false;
      _error = null;
      _asked = false;
    });
    try {
      await _repo.askToSwitch(deviceId: widget.deviceId, deviceName: widget.deviceName);
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't send the request. Check your internet.");
      return;
    }
    _sub?.cancel();
    _sub = _repo.watchOwnLink().listen((d) {
      if (!mounted) return;
      if (d == null || d.switchApproved == widget.deviceId) {
        // Allowed (or the parent stopped managing the account): this phone can take it.
        Navigator.of(context).pop(true);
      } else if (d.switchToId == widget.deviceId) {
        _asked = true;
      } else if (_asked) {
        setState(() => _denied = true); // the request is gone without approval
      }
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _cancel() async {
    if (!_denied) {
      try {
        await _repo.cancelSwitch();
      } catch (_) {}
    }
    if (mounted) Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.parent;
    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(_denied ? "$p didn't allow it" : 'Ask $p'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_denied
              ? 'Your account stays on your other phone.'
              : '$p manages your Brain Bean account. To use it on this phone, $p has to allow it: '
                  'open Brain Bean on $p\'s phone → Settings → Parent control.'),
          if (!_denied && _error == null) ...[
            const SizedBox(height: 16),
            const Row(children: [
              SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
              SizedBox(width: 12),
              Text('Waiting…'),
            ]),
          ],
          if (_error != null) ...[const SizedBox(height: 12), Text(_error!, style: const TextStyle(color: BB.coral))],
        ]),
        actions: [
          TextButton(onPressed: _cancel, child: Text(_denied ? 'Close' : 'Cancel')),
          if (_denied || _error != null) FilledButton(onPressed: _ask, child: const Text('Ask again')),
        ],
      ),
    );
  }
}
