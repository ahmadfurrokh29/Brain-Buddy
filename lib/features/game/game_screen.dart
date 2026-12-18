import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/haptics.dart';
import '../../core/providers.dart';
import '../../widgets/common.dart';
import 'game_audio.dart';
import 'game_draw.dart';
import 'game_rules.dart';
import 'game_store.dart';
import 'game_world.dart';

/// Scroll Stopper: dodge the reels, catch the healthy things, last as long as you can.
///
/// [fromLock]: opened from a lock screen's "Play Scroll Stopper instead". Those plays don't use up the
/// day's free plays. The game never unlocks reels or adds any.
class GameScreen extends ConsumerStatefulWidget {
  final bool fromLock;
  const GameScreen({super.key, this.fromLock = false});

  /// True while the game is on screen. New badges wait for it to close before they're celebrated.
  static final isOpen = ValueNotifier(false);

  @override
  ConsumerState<GameScreen> createState() => _GameScreenState();
}

class _GameScreenState extends ConsumerState<GameScreen> with SingleTickerProviderStateMixin, WidgetsBindingObserver implements GameEvents {
  late final GameWorld _world = GameWorld(this);
  late final Ticker _ticker;
  final _frame = ValueNotifier(0);
  late final GameAudio _audio;
  late final GameStore _store;
  final _receiptKey = GlobalKey();
  Duration _last = Duration.zero;
  bool _paused = false;
  RunResult? _result;
  bool _newBest = false;
  bool _sharing = false;
  int? _pointer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    GameScreen.isOpen.value = true;
    _store = GameStore(ref.read(prefsProvider));
    _audio = GameAudio(muted: _store.muted)..load();
    _ticker = createTicker(_tick)..start();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    GameScreen.isOpen.value = false;
    _ticker.dispose();
    _audio.dispose();
    _frame.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _world.screen == GameScreenState.playing) _pause();
    if (state == AppLifecycleState.paused) _audio.pauseMusic();
  }

  void _tick(Duration now) {
    final dt = ((now - _last).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _last = now;
    if (_paused) return;
    _world.step(dt);
    _frame.value++;
  }

  void _pause() {
    if (_paused) return;
    setState(() => _paused = true);
    _audio.pauseMusic();
  }

  void _resume() {
    setState(() => _paused = false);
    _audio.resumeMusic();
  }

  // ---------------------------------------------------------------- game events

  @override
  void onReelEaten(int stage) {
    _audio.eat(stage);
    Haptics.tick();
  }

  @override
  void onHealthyCaught() {
    _audio.healthy();
    Haptics.tick();
  }

  @override
  void onMelt() {
    _audio.stopMusic();
    _audio.melt();
    Haptics.tap();
  }

  @override
  void onRush(bool rush) => _audio.setRush(rush);

  @override
  void onRunOver(RunResult result) async {
    final best = await ref.read(gameStatsProvider.notifier).recordRun(result);
    if (best && result.seconds >= 10) _audio.roundComplete();
    if (!mounted) return;
    setState(() {
      _result = result;
      _newBest = best && result.seconds >= 10;
    });
  }

  // ---------------------------------------------------------------- buttons

  bool get _homeLimited => !widget.fromLock && !ref.read(gameStatsProvider).canPlayFromHome;

  Future<void> _play() async {
    if (_homeLimited) return;
    if (!widget.fromLock && !GameStats.unlimited) await ref.read(gameStatsProvider.notifier).countPlay();
    _audio.click();
    Haptics.tap();
    setState(() {
      _result = null;
      _paused = false;
    });
    _world.start();
    _audio.startMusic();
  }

  void _toggleSound() {
    final muted = !_audio.muted;
    _audio.setMuted(muted);
    _store.setMuted(muted);
    Haptics.tick();
    setState(() {});
  }

  void _leave() {
    _audio.stopMusic();
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/home');
    }
  }

  Future<void> _share() async {
    final r = _result;
    if (r == null) return;
    setState(() => _sharing = true);
    try {
      final boundary = _receiptKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 3);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/scroll_stopper.png')..writeAsBytesSync(png!.buffer.asUint8List());
      await SharePlus.instance.share(ShareParams(
        files: [XFile(file.path, mimeType: 'image/png')],
        text: 'My brain lasted ${GameRules.formatTime(r.seconds)} in Scroll Stopper: ${r.diagnosis.title}! 🧠 Brain Bean',
      ));
    } catch (e) {
      if (mounted) showSnack(context, 'Could not share: $e');
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  // ---------------------------------------------------------------- layout

  @override
  Widget build(BuildContext context) {
    final stats = ref.watch(gameStatsProvider);
    return PopScope(
      canPop: _world.screen != GameScreenState.playing || _paused,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _pause();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFBCE9D3),
        body: SafeArea(
          child: LayoutBuilder(builder: (context, box) {
            final size = box.biggest;
            if (size.width != _world.w || size.height != _world.h) _world.resize(size);
            final s = _world.s;
            return Stack(children: [
              Positioned.fill(
                child: Listener(
                  onPointerDown: (e) => _pointer ??= e.pointer,
                  onPointerMove: (e) {
                    if (e.pointer == _pointer && !_paused) _world.dragBy(e.delta.dx);
                  },
                  onPointerUp: (e) => _pointer = e.pointer == _pointer ? null : _pointer,
                  onPointerCancel: (e) => _pointer = e.pointer == _pointer ? null : _pointer,
                  child: RepaintBoundary(child: CustomPaint(painter: GamePainter(_world, _frame))),
                ),
              ),
              // Sound on/off, at the right end of the HUD.
              Positioned(
                right: 12 * s,
                top: 20 * s,
                child: _RoundButton(
                  size: GamePainter.soundButtonSize(s),
                  icon: _audio.muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                  iconColor: _audio.muted ? const Color(0xFFFF5C8A) : kInk,
                  onTap: _toggleSound,
                ),
              ),
              if (_world.screen == GameScreenState.title) ..._title(s, size, stats),
              if (_world.screen == GameScreenState.playing && !_paused)
                Positioned(
                  left: 12 * s,
                  bottom: 8 * s,
                  child: _RoundButton(size: 40 * s, icon: Icons.pause_rounded, iconColor: kInk, onTap: _pause),
                ),
              if (_result != null) ..._over(s, size, stats),
              if (_paused) _pausedOverlay(s),
            ]);
          }),
        ),
      ),
    );
  }

  List<Widget> _title(double s, Size size, GameStats stats) {
    final pw = math.min(230 * s, size.width - 64), ph = 62 * s;
    final limited = _homeLimited;
    final note = widget.fromLock
        ? 'Reels stay locked. Play as much as you like.'
        : GameStats.unlimited
        ? 'Unlimited plays in the beta (${GameRules.freePlaysPerDay} a day on the free plan later)'
        : limited
        ? 'No plays left today. More tomorrow, or unlimited with Pro.'
        : '${stats.playsLeft} of ${GameRules.freePlaysPerDay} plays left today';
    return [
      Positioned(
        left: 8,
        top: 20 * s,
        child: _RoundButton(size: GamePainter.soundButtonSize(s), icon: Icons.close_rounded, iconColor: kInk, onTap: _leave),
      ),
      Positioned(
        left: (size.width - pw) / 2,
        top: size.height * 0.56,
        child: _BouncyButton(
          width: pw,
          height: ph,
          s: s,
          frame: _frame,
          world: _world,
          label: limited ? 'Come back tomorrow' : 'Play',
          color: limited ? const Color(0xFFC9BFD0) : const Color(0xFFFF80AB),
          shadow: limited ? const Color(0xFFA69BAE) : const Color(0xFFD65C87),
          onTap: limited ? null : _play,
        ),
      ),
      Positioned(
        left: 24,
        right: 24,
        top: size.height * 0.56 + ph + 44 * s,
        child: Column(children: [
          Text(note, textAlign: TextAlign.center, style: GoogleFonts.fredoka(fontSize: 13 * s, fontWeight: FontWeight.w600, color: const Color(0xFF53435C))),
          if (limited)
            TextButton(onPressed: () => context.push('/pro'), child: Text('See Pro', style: GoogleFonts.fredoka(fontWeight: FontWeight.w700))),
        ]),
      ),
    ];
  }

  List<Widget> _over(double s, Size size, GameStats stats) {
    final aw = math.min(236 * s, size.width - 64), ah = 58 * s;
    final againY = math.min(size.height - ah - 70 * s, size.height * 0.78);
    final receipt = ReceiptPainter.sizeFor(s, size.width - 36);
    final rh = math.min(receipt.height, againY - 30 * s);
    final pop = 1 - math.pow(1 - _world.receiptPop, 3).toDouble();
    final limited = _homeLimited;
    return [
      ValueListenableBuilder(
        valueListenable: _frame,
        builder: (context, _, _) {
          final p = 1 - math.pow(1 - _world.receiptPop, 3).toDouble();
          return Positioned(
            left: (size.width - receipt.width) / 2,
            top: math.max(16 * s, (againY - rh) / 2) + (1 - p) * 40 * s,
            child: Opacity(
              opacity: p.clamp(0.0, 1.0),
              child: RepaintBoundary(
                key: _receiptKey,
                child: CustomPaint(size: Size(receipt.width, rh), painter: ReceiptPainter(_result!, s, newBest: _newBest)),
              ),
            ),
          );
        },
      ),
      Positioned(
        left: (size.width - aw) / 2,
        top: againY,
        child: Opacity(
          opacity: pop.clamp(0.0, 1.0),
          child: _BouncyButton(
            width: aw,
            height: ah,
            s: s,
            frame: _frame,
            world: _world,
            label: limited ? 'No plays left' : 'Play Again',
            color: limited ? const Color(0xFFC9BFD0) : const Color(0xFF5BD39D),
            shadow: limited ? const Color(0xFFA69BAE) : const Color(0xFF3AA878),
            onTap: limited ? null : _play,
          ),
        ),
      ),
      Positioned(
        left: 16,
        right: 16,
        top: againY + ah + 14 * s,
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          _PillButton(icon: Icons.ios_share_rounded, label: _sharing ? 'Sharing…' : 'Share', onTap: _sharing ? null : _share),
          const SizedBox(width: 12),
          _PillButton(icon: Icons.check_rounded, label: 'Done', onTap: _leave),
        ]),
      ),
      if (!widget.fromLock && !GameStats.unlimited && !limited)
        Positioned(
          left: 16,
          right: 16,
          top: againY - 22 * s,
          child: Text('${stats.playsLeft} of ${GameRules.freePlaysPerDay} plays left today',
              textAlign: TextAlign.center, style: GoogleFonts.fredoka(fontSize: 12 * s, fontWeight: FontWeight.w600, color: Colors.white)),
        ),
    ];
  }

  Widget _pausedOverlay(double s) => Positioned.fill(
    child: GestureDetector(
      onTap: _resume,
      child: Container(
        color: const Color(0x8C2A4A3E),
        alignment: Alignment.center,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Paused', style: GoogleFonts.fredoka(fontSize: 34 * s, fontWeight: FontWeight.w800, color: Colors.white)),
          const SizedBox(height: 18),
          _PillButton(icon: Icons.play_arrow_rounded, label: 'Keep playing', onTap: _resume),
          const SizedBox(height: 10),
          _PillButton(icon: Icons.close_rounded, label: 'Quit', onTap: _leave),
        ]),
      ),
    ),
  );
}

/// The game's big pill button, bobbing gently like the original.
class _BouncyButton extends StatelessWidget {
  final double width, height, s;
  final ValueNotifier<int> frame;
  final GameWorld world;
  final String label;
  final Color color, shadow;
  final VoidCallback? onTap;
  const _BouncyButton({
    required this.width,
    required this.height,
    required this.s,
    required this.frame,
    required this.world,
    required this.label,
    required this.color,
    required this.shadow,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(height / 2);
    final text = GoogleFonts.fredoka(fontSize: 23 * s, fontWeight: FontWeight.w800);
    final face = SizedBox(
      width: width,
      height: height + 5 * s,
      child: Stack(children: [
        Positioned(top: 5 * s, left: 0, right: 0, height: height, child: DecoratedBox(decoration: BoxDecoration(color: shadow, borderRadius: radius))),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: height,
          child: Container(
            decoration: BoxDecoration(color: color, borderRadius: radius, border: Border.all(color: kInk, width: 2.8 * s)),
            alignment: Alignment.center,
            child: Stack(children: [
              Text(label, style: text.copyWith(foreground: Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = 4 * s
                ..strokeJoin = StrokeJoin.round
                ..color = kInk)),
              Text(label, style: text.copyWith(color: Colors.white)),
            ]),
          ),
        ),
        Positioned(
          top: 6 * s,
          left: 14 * s,
          right: 14 * s,
          height: height * 0.32,
          child: IgnorePointer(child: DecoratedBox(decoration: BoxDecoration(color: const Color(0x57FFFFFF), borderRadius: BorderRadius.circular(height / 4)))),
        ),
      ]),
    );
    return ValueListenableBuilder(
      valueListenable: frame,
      builder: (context, _, child) => Transform.translate(offset: Offset(0, math.sin(world.elapsed * 3.6) * 2.5 * s), child: child),
      child: GestureDetector(onTap: onTap, child: face),
    );
  }
}

class _RoundButton extends StatelessWidget {
  final double size;
  final IconData icon;
  final Color iconColor;
  final VoidCallback onTap;
  const _RoundButton({required this.size, required this.icon, required this.iconColor, required this.onTap});

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: const Color(0xFFFFFDF7), shape: BoxShape.circle, border: Border.all(color: kInk, width: 2.2)),
      child: Icon(icon, color: iconColor, size: size * 0.5),
    ),
  );
}

class _PillButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  const _PillButton({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
      decoration: BoxDecoration(color: const Color(0xFFFFFDF7), borderRadius: BorderRadius.circular(24), border: Border.all(color: kInk, width: 2)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 18, color: kInk),
        const SizedBox(width: 6),
        Text(label, style: GoogleFonts.fredoka(fontSize: 15, fontWeight: FontWeight.w700, color: kInk)),
      ]),
    ),
  );
}
