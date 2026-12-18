import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/parent_control.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import 'pair_code_screen.dart' show kPairQrPrefix;

/// On the parent's phone: type or scan the child's code, wait for the child to allow it, name the phone.
class AddDeviceScreen extends ConsumerStatefulWidget {
  const AddDeviceScreen({super.key});

  @override
  ConsumerState<AddDeviceScreen> createState() => _AddDeviceScreenState();
}

enum _Step { enter, checking, waiting, declined }

class _AddDeviceScreenState extends ConsumerState<AddDeviceScreen> {
  final _field = TextEditingController();
  _Step _step = _Step.enter;
  String? _error;
  PairCode? _pending;
  StreamSubscription<PairCode?>? _sub;

  ParentControlRepo get _repo => ref.read(parentControlRepoProvider);

  @override
  void dispose() {
    _sub?.cancel();
    _field.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    final code = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const _ScanScreen()));
    if (code == null || !mounted) return;
    _field.text = code;
    await _submit();
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _step = _Step.checking;
      _error = null;
    });
    try {
      final c = await _repo.lookUp(_field.text);
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text("Manage ${c.childName}'s phone?"),
          content: Text(
            "You'll set ${c.childName}'s reel limits from this phone, and see how many reels they watch each day. "
            '${c.childName} has to allow it on their phone.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Continue')),
          ],
        ),
      );
      if (ok != true) {
        if (mounted) setState(() => _step = _Step.enter);
        return;
      }
      await _repo.claim(c);
      if (!mounted) return;
      setState(() {
        _pending = c;
        _step = _Step.waiting;
      });
      _sub = _repo.watchCode(c.code).listen(_onCode);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _step = _Step.enter;
        _error = e is ParentControlException ? e.message : 'Something went wrong. Check your internet and try again.';
      });
    }
  }

  Future<void> _onCode(PairCode? c) async {
    if (c == null || !mounted) return;
    if (c.status == 'declined') {
      _sub?.cancel();
      setState(() => _step = _Step.declined);
    } else if (c.status == 'approved') {
      _sub?.cancel();
      await _nameIt(c);
    }
  }

  Future<void> _nameIt(PairCode c) async {
    final name = TextEditingController(text: "${c.childName}'s phone");
    final chosen = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Linked! Name this phone'),
        content: TextField(
          controller: name,
          autofocus: true,
          maxLength: 30,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: "e.g. Ali's phone"),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(context, name.text.trim()), child: const Text('Save'))],
      ),
    );
    name.dispose();
    if (chosen != null && chosen.isNotEmpty) {
      try {
        await _repo.rename(c.childUid, chosen);
      } catch (_) {}
    }
    if (!mounted) return;
    showSnack(context, "You now manage ${chosen?.isNotEmpty == true ? chosen : "${c.childName}'s phone"}.");
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Add a phone')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
        children: switch (_step) {
          _Step.waiting => [
              const SizedBox(height: 40),
              const Center(child: CircularProgressIndicator()),
              const SizedBox(height: 24),
              Text('Waiting for ${_pending?.childName ?? 'your child'} to tap Allow on their phone…',
                  textAlign: TextAlign.center, style: t.titleMedium),
            ],
          _Step.declined => [
              const SizedBox(height: 40),
              const Icon(Icons.block_rounded, size: 48, color: BB.coral),
              const SizedBox(height: 16),
              Text("${_pending?.childName ?? 'They'} didn't allow it.", textAlign: TextAlign.center, style: t.titleMedium),
              const SizedBox(height: 16),
              Center(
                child: OutlinedButton(
                  onPressed: () => setState(() {
                    _step = _Step.enter;
                    _field.clear();
                  }),
                  child: const Text('Try again'),
                ),
              ),
            ],
          _ => [
              Text("On your child's phone, open Settings → Parent control → Let a parent manage this phone. Then scan "
                  'the code it shows, or type it.', style: t.bodyMedium?.copyWith(color: context.muted)),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: _step == _Step.checking ? null : _scan,
                icon: const Icon(Icons.qr_code_scanner_rounded),
                label: const Text('Scan the code'),
              ),
              const SizedBox(height: 24),
              Text('Or type it', style: t.labelLarge?.copyWith(color: context.muted)),
              const SizedBox(height: 8),
              TextField(
                controller: _field,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                textAlign: TextAlign.center,
                style: t.headlineMedium?.copyWith(letterSpacing: 8, fontWeight: FontWeight.w800),
                decoration: InputDecoration(hintText: '000000', errorText: _error, errorMaxLines: 3),
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 12),
              ValueListenableBuilder(
                valueListenable: _field,
                builder: (context, v, _) => OutlinedButton(
                  onPressed: v.text.length == 6 && _step != _Step.checking ? _submit : null,
                  child: _step == _Step.checking
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Text('Continue'),
                ),
              ),
            ],
        },
      ),
    );
  }
}

/// Camera view that returns the first Brain Bean pairing code it sees.
class _ScanScreen extends StatefulWidget {
  const _ScanScreen();

  @override
  State<_ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<_ScanScreen> {
  final _controller = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  bool _found = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_found) return;
    for (final b in capture.barcodes) {
      final v = b.rawValue ?? '';
      if (v.startsWith(kPairQrPrefix)) {
        _found = true;
        Navigator.of(context).pop(v.substring(kPairQrPrefix.length));
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Scan the code')),
      body: Stack(children: [
        MobileScanner(controller: _controller, onDetect: _onDetect),
        Center(
          child: Container(
            width: 240,
            height: 240,
            decoration: BoxDecoration(border: Border.all(color: Colors.white, width: 3), borderRadius: BorderRadius.circular(24)),
          ),
        ),
        const Positioned(
          left: 24,
          right: 24,
          bottom: 40,
          child: Text("Point the camera at the code on your child's phone.",
              textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16)),
        ),
      ]),
    );
  }
}
