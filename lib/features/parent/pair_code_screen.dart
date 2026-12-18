import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/parent_control.dart';
import '../../core/providers.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';

/// What the QR code holds, so a parent's phone only accepts Brain Bean codes.
const kPairQrPrefix = 'brainbean:pair:';

/// On the child's phone: shows a code for the parent's phone to scan or type, then asks the child to approve.
class PairCodeScreen extends ConsumerStatefulWidget {
  const PairCodeScreen({super.key});

  @override
  ConsumerState<PairCodeScreen> createState() => _PairCodeScreenState();
}

class _PairCodeScreenState extends ConsumerState<PairCodeScreen> {
  String? _code;
  String? _error;
  DateTime? _expiresAt;
  StreamSubscription<PairCode?>? _sub;
  Timer? _ticker;
  bool _asking = false;
  bool _done = false;

  ParentControlRepo get _repo => ref.read(parentControlRepoProvider);

  @override
  void initState() {
    super.initState();
    _newCode();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _sub?.cancel();
    final code = _code;
    if (code != null && !_done) _repo.cancelCode(code);
    super.dispose();
  }

  Future<void> _newCode() async {
    final old = _code;
    if (old != null) _repo.cancelCode(old);
    _sub?.cancel();
    setState(() {
      _code = null;
      _error = null;
    });
    try {
      final code = await _repo.createCode();
      if (!mounted) return;
      setState(() {
        _code = code;
        _expiresAt = DateTime.now().add(const Duration(minutes: kPairCodeMinutes));
      });
      _sub = _repo.watchCode(code).listen(_onCode);
    } catch (e) {
      if (mounted) setState(() => _error = e is ParentControlException ? e.message : 'Could not make a code. Check your internet.');
    }
  }

  Future<void> _onCode(PairCode? c) async {
    if (c == null || c.parentUid == null || c.status != null || _asking || !mounted) return;
    _asking = true;
    final parent = c.parentName ?? 'A parent';
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text('Let $parent manage your limits?'),
        content: Text(
          '• $parent sets your daily reel limit, lock style and schedules.\n'
          '• $parent sees how many reels you watch each day (only the number).\n'
          "• You can't change your limits, pause tracking or sign out.\n"
          '• Only $parent can stop this, from their phone.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Not now')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Allow')),
        ],
      ),
    );
    if (!mounted) return;
    try {
      if (ok == true) {
        await _repo.approve(c);
        _done = true;
        ref.invalidate(configProvider);
        if (!mounted) return;
        showSnack(context, '$parent now manages your limits.');
        Navigator.of(context).pop();
      } else {
        await _repo.decline(c.code);
        _done = true;
        if (mounted) Navigator.of(context).pop();
      }
    } catch (e) {
      _asking = false;
      if (mounted) showSnack(context, 'That didn\'t work. Check your internet and try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final code = _code;
    final left = _expiresAt == null ? Duration.zero : _expiresAt!.difference(DateTime.now());
    final expired = code != null && left.isNegative;

    return Scaffold(
      appBar: AppBar(title: const Text('Parent control')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
        children: [
          Text("On the parent's phone, open Settings → Parent control → Add a phone, then scan this code or type it.",
              textAlign: TextAlign.center, style: t.bodyMedium?.copyWith(color: context.muted)),
          const SizedBox(height: 24),
          if (_error != null) ...[
            Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: BB.coral, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            Center(child: OutlinedButton(onPressed: _newCode, child: const Text('Try again'))),
          ] else if (code == null)
            const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator()))
          else if (expired) ...[
            Text('This code has expired.', textAlign: TextAlign.center, style: t.titleMedium),
            const SizedBox(height: 12),
            Center(child: FilledButton(onPressed: _newCode, child: const Text('Make a new code'))),
          ] else ...[
            Center(
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
                child: QrImageView(data: '$kPairQrPrefix$code', size: 210, backgroundColor: Colors.white),
              ),
            ),
            const SizedBox(height: 20),
            Text('${code.substring(0, 3)} ${code.substring(3)}',
                textAlign: TextAlign.center, style: t.displayMedium?.copyWith(letterSpacing: 6, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Text('Works for ${left.inMinutes}:${(left.inSeconds % 60).toString().padLeft(2, '0')}',
                textAlign: TextAlign.center, style: TextStyle(color: context.muted)),
            const SizedBox(height: 24),
            Text("Nothing changes until you tap Allow on this phone.",
                textAlign: TextAlign.center, style: t.bodySmall?.copyWith(color: context.muted)),
          ],
        ],
      ),
    );
  }
}
