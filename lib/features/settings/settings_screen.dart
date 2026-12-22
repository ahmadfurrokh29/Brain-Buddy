import 'dart:io';

import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/models.dart';
import '../../core/parent_control.dart' show unreadAlertDevicesProvider;
import '../../core/providers.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../home/home_screen.dart' show showPauseSheet;
import '../limits/limits_screen.dart' show ManagedBanner;
import 'account_section.dart';
import '../onboarding/setup_apps_screen.dart' show AppBadge;

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(configProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: config.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('$e')),
        data: (c) => _SettingsBody(c: c),
      ),
    );
  }
}

class _SettingsBody extends ConsumerWidget {
  final AppConfig c;
  const _SettingsBody({required this.c});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cfg = ref.read(configProvider.notifier);
    final themeMode = ref.watch(themeModeProvider);
    // On a phone a parent manages, what gets counted can't be changed or paused.
    final managed = c.isManaged;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
      children: [
        if (managed) ...[const SizedBox(height: 8), ManagedBanner(parent: c.managedBy!, pausedUntil: c.isParentPaused ? c.parentPausedUntil : 0)],
        const SectionTitle('Tracking'),
        _Group(children: [
          ListTile(
            leading: const Icon(Icons.apps_rounded),
            title: const Text('Apps to track'),
            trailing: const Icon(Icons.chevron_right_rounded),
            enabled: !managed,
            onTap: () => _pickApps(context, ref, c),
          ),
          ListTile(
            enabled: !managed,
            leading: const Icon(Icons.timer_outlined),
            title: const Text('Watch time to count'),
            trailing: BBDropdown<int>(value: c.dwellSec.clamp(1, 5), options: const [1, 2, 3, 4, 5], label: (v) => '$v sec', onChanged: managed ? null : (v) => cfg.set({'dwellSec': v})),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.fast_forward_rounded),
            value: c.showSkimmed,
            onChanged: managed ? null : (v) => cfg.set({'showSkimmed': v}),
            title: const Text('Show skimmed reels'),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.campaign_outlined),
            value: c.ignoreAds,
            onChanged: managed ? null : (v) => cfg.set({'ignoreAds': v}),
            title: const Text('Ignore ads'),
            subtitle: const Text('Sponsored reels are not counted'),
          ),
          ListTile(
            enabled: !managed,
            leading: const Icon(Icons.wb_twilight_rounded),
            title: const Text('New day starts at'),
            trailing: BBDropdown<int>(
              value: c.dayStartHour,
              options: const [0, 2, 4, 6],
              label: (v) => v == 0 ? '12 am' : '$v am',
              onChanged: managed ? null : (v) => cfg.set({'dayStartHour': v}),
            ),
          ),
          ListTile(
            enabled: !managed,
            leading: const Icon(Icons.pause_circle_outline_rounded),
            title: Text(c.isPaused ? 'Tracking paused — tap to resume' : 'Pause tracking'),
            onTap: () => c.isPaused ? cfg.pause(0) : showPauseSheet(context, ref),
          ),
        ]),
        const SectionTitle('Pop-ups'),
        _Group(children: [
          SwitchListTile(
            secondary: const Icon(Icons.bubble_chart_outlined),
            value: c.floatingCounter,
            onChanged: (v) => cfg.set({'floatingCounter': v}),
            title: const Text('Floating counter'),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.visibility_off_outlined),
            value: c.autoHideCounter,
            onChanged: c.floatingCounter ? (v) => cfg.set({'autoHideCounter': v}) : null,
            title: const Text('Auto-hide counter'),
            subtitle: const Text('Fades away 3 seconds after each reel'),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.psychology_alt_outlined),
            value: c.intentPause,
            onChanged: (v) => cfg.set({'intentPause': v}),
            title: const Text('"Why are you here?" pause'),
          ),
        ]),
        const SectionTitle('Look & feel'),
        _Group(children: [
          ListTile(
            leading: const Icon(Icons.palette_outlined),
            title: const Text('Theme'),
            trailing: BBDropdown<ThemeMode>(
              value: themeMode,
              options: ThemeMode.values,
              label: (m) => switch (m) { ThemeMode.system => 'Same as phone', ThemeMode.light => 'Light', ThemeMode.dark => 'Dark' },
              onChanged: (m) => ref.read(themeModeProvider.notifier).set(m),
            ),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.vibration_rounded),
            value: ref.watch(vibrationProvider),
            onChanged: (v) => ref.read(vibrationProvider.notifier).set(v),
            title: const Text('Vibration'),
            subtitle: const Text('Small taps on buttons, badges and limits'),
          ),
        ]),
        const AccountSection(),
        const SectionTitle('Family'),
        _Group(children: [
          ListTile(
            leading: const Icon(Icons.family_restroom_rounded, color: BB.mint),
            title: const Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [Text('Parent control'), ProTag()]),
            subtitle: Text(managed ? 'Managed by ${c.managedBy}' : "Manage a child's reel limits from your phone"),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              // New alerts from a phone this parent manages.
              if (ref.watch(unreadAlertDevicesProvider).isNotEmpty) const CircleAvatar(radius: 5, backgroundColor: BB.coral),
              const Icon(Icons.chevron_right_rounded),
            ]),
            onTap: () => context.push('/parent'),
          ),
        ]),
        const SectionTitle('Subscription'),
        _Group(children: [
          ListTile(
            leading: const Icon(Icons.workspace_premium_rounded, color: Color(0xFFE0A800)),
            title: const Text('Brain Bean Pro'),
            subtitle: Text(kBetaAllPro ? 'All Pro features are free during the beta' : 'Locks, schedules, insights and more'),
            // Opens the Pro page even in the beta, to see what Pro includes (buying is off until launch).
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => context.push('/pro'),
          ),
        ]),
        const SectionTitle('Privacy & data'),
        _Group(children: [
          ListTile(
            leading: const Icon(Icons.shield_outlined),
            title: const Text('What we collect'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _showPrivacy(context),
          ),
          const _CrashReportsTile(),
          ListTile(
            leading: const Icon(Icons.table_view_rounded),
            title: const Text('Export to spreadsheet (CSV)'),
            subtitle: const Text('Every counted reel: day, time, app'),
            trailing: const ProTag(),
            onTap: () => _exportCsv(context, ref),
          ),
        ]),
        const SectionTitle('Help & about'),
        _Group(children: [
          ListTile(
            leading: const Icon(Icons.healing_rounded),
            title: const Text('Reliability Doctor'),
            subtitle: const Text('Check that counting works on this phone'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => context.push('/doctor'),
          ),
          const ListTile(leading: Icon(Icons.info_outline_rounded), title: Text('Version'), trailing: Text('1.0.0 (beta)')),
        ]),
      ],
    );
  }

  Future<void> _pickApps(BuildContext context, WidgetRef ref, AppConfig c) async {
    final targets = await ref.read(targetsProvider.future);
    final selected = targets.where((a) => a.pkgs.any(c.tracked.contains)).map((a) => a.name).toSet();
    if (!context.mounted) return;
    final result = await showModalBottomSheet<Set<String>>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            // The list scrolls on small screens (or with large text); Save stays in view below it.
            Flexible(
              child: ListView(shrinkWrap: true, children: [
                for (final a in targets)
                  SwitchListTile(
                    secondary: AppBadge(name: a.name, pkg: a.pkg, size: 32),
                    title: Text(a.name),
                    subtitle: Text(a.installed ? 'Installed' : 'Not installed'),
                    value: selected.contains(a.name),
                    onChanged: (v) => setState(() => v ? selected.add(a.name) : selected.remove(a.name)),
                  ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton(onPressed: () => Navigator.pop(context, selected), child: const Text('Save')),
            ),
          ]),
        ),
      ),
    );
    if (result == null) return;
    final pkgs = targets.where((a) => result.contains(a.name)).expand((a) => a.pkgs).toList();
    await ref.read(configProvider.notifier).set({'tracked': pkgs});
  }

  Future<void> _exportCsv(BuildContext context, WidgetRef ref) async {
    try {
      final csv = await ref.read(bridgeProvider).exportCsv();
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/brain_buddy_reels_${DateFormat('yyyy-MM-dd').format(DateTime.now())}.csv');
      await file.writeAsString(csv);
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: 'text/csv')], title: 'Brain Bean reels'));
    } catch (e) {
      if (context.mounted) showSnack(context, 'Export failed: $e');
    }
  }

  void _showPrivacy(BuildContext context) {
    const heading = TextStyle(fontSize: 18, fontWeight: FontWeight.w800);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useRootNavigator: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('On this phone', style: heading),
            const SizedBox(height: 8),
            const Text('• How many reels you watched or skimmed, in which app, and when'),
            const Text('• Minutes spent on reel screens'),
            const Text('• Your answers to "Why are you here?"'),
            const Text('• Your settings'),
            const SizedBox(height: 16),
            const Text('Backed up to your account', style: heading),
            const SizedBox(height: 8),
            const Text('• Your daily totals (reels, minutes, per app, busiest hours) and your settings, stored in your '
                'Brain Bean account, linked to your Google sign-in. Never individual reels.'),
            const SizedBox(height: 16),
            const Text('Shared only if you use it', style: heading),
            const SizedBox(height: 8),
            const Text('• Squads: your nickname, avatar and reel counts (this week and today) are shown to your squad. '
                'Never which reels, apps or times.'),
            const Text('• Nudges: a push address, so squad friends can send you a nudge.'),
            const Text('• Parent control: a parent who manages this phone sees its limits, today\'s reel total (only the number) and alerts '
                '(the clock was changed, counting was turned off, a sign-in on another phone). '
                'On that phone Brain Bean also watches Settings and the Play Store, only to keep its own pages locked there.'),
            const Text('• Crash reports (you can turn them off): technical details when the app crashes.'),
            const SizedBox(height: 16),
            const Text('Never collected', style: heading),
            const SizedBox(height: 8),
            const Text('• Messages, passwords or anything you type'),
            const Text('• Screenshots or the content of reels'),
            const Text('• Anything from apps you did not pick'),
            const SizedBox(height: 16),
            Text('You can delete your online account and everything in it anytime: Settings → Delete account.',
                style: TextStyle(color: context.muted)),
          ]),
        ),
      ),
    );
  }
}

/// Anonymous crash reports (Firebase Crashlytics), on by default during the beta.
class _CrashReportsTile extends ConsumerStatefulWidget {
  const _CrashReportsTile();

  @override
  ConsumerState<_CrashReportsTile> createState() => _CrashReportsTileState();
}

class _CrashReportsTileState extends ConsumerState<_CrashReportsTile> {
  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(prefsProvider);
    return SwitchListTile(
      secondary: const Icon(Icons.bug_report_outlined),
      value: prefs.getBool(kCrashReportsKey) ?? true,
      title: const Text('Send crash reports'),
      subtitle: const Text('Anonymous reports help fix bugs. Never includes your reels.'),
      onChanged: (v) async {
        await prefs.setBool(kCrashReportsKey, v);
        await FirebaseCrashlytics.instance.setCrashlyticsCollectionEnabled(v);
        setState(() {});
      },
    );
  }
}

class _Group extends StatelessWidget {
  final List<Widget> children;
  const _Group({required this.children});

  @override
  Widget build(BuildContext context) => BBCard(padding: EdgeInsets.zero, child: Column(children: children));
}
