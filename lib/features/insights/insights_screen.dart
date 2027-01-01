import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/haptics.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../../widgets/skeleton.dart';
import '../../widgets/sliding_pill.dart';
import '../onboarding/setup_apps_screen.dart' show AppBadge;
import 'patterns_section.dart';
import 'receipt_sheet.dart';

enum _Range { day, week, month }

class InsightsScreen extends ConsumerStatefulWidget {
  const InsightsScreen({super.key});

  @override
  ConsumerState<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState extends ConsumerState<InsightsScreen> {
  _Range _range = _Range.week;

  /// 0 = this day / week / month, -1 = the one before, and so on.
  int _offset = 0;

  /// The last period that finished loading. It stays on screen while the next one loads, so switching
  /// only changes the numbers (and the bars animate) instead of flashing a spinner.
  (_Period, List<DaySummary>)? _last;

  /// Offsets of the periods that have data, nearest first in each direction; the current period always counts.
  ({int? earlier, int? later}) _neighbours(List<String> dataDays, DateTime today) {
    final offsets = <int>{0, for (final d in dataDays) _Period.offsetOf(_range, DateTime.parse(d), today)};
    int? earlier, later;
    for (final o in offsets) {
      if (o < _offset && (earlier == null || o > earlier)) earlier = o;
      if (o > _offset && o <= 0 && (later == null || o < later)) later = o;
    }
    return (earlier: earlier, later: later);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final config = ref.watch(configProvider).value;
    final today = _today(config?.dayStartHour ?? 0);
    final period = _Period.of(_range, _offset, today);
    // Every day from the period's first day up to today (the native side counts back from today).
    final days = ref.watch(daysProvider(today.difference(period.start).inDays + 1));
    if (days.hasValue) _last = (period, days.value!);
    final nav = _neighbours(ref.watch(dataDaysProvider).value ?? const [], today);

    return Scaffold(
      appBar: AppBar(title: const Text('Insights')),
      body: LoadFade(
        stateKey: _last == null,
        child: Builder(
        builder: (context) {
          if (_last == null) {
            return days.hasError ? Center(child: Text('${days.error}')) : const _InsightsSkeleton();
          }
          final (period, list) = _last!;
          final budget = config?.budget ?? 30;
          final byKey = {for (final d in list) d.day: d};
          // The whole period; days still to come are empty and drawn as blank slots.
          final all = [
            for (var d = period.start; !d.isAfter(period.end); d = DateTime(d.year, d.month, d.day + 1))
              byKey[_key(d)] ?? DaySummary.empty(_key(d)),
          ];
          final shown = all.where((d) => !d.date.isAfter(today)).toList();
          final total = shown.fold(0, (s, d) => s + d.watched);
          final minutes = shown.fold(0, (s, d) => s + d.minutes);
          final skimmed = shown.fold(0, (s, d) => s + d.skimmed);
          final unlocks = shown.fold(0, (s, d) => s + d.unlocks);
          final isDay = period.range == _Range.day;
          final isCurrent = !period.start.isAfter(today) && !period.end.isBefore(today);
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            children: [
              SlidingSegments<_Range>(
                values: _Range.values,
                label: (r) => switch (r) { _Range.day => 'Day', _Range.week => 'Week', _Range.month => 'Month' },
                selected: _range,
                onChanged: (r) {
                  if (r == _range) return;
                  Haptics.tick();
                  setState(() {
                    _range = r;
                    _offset = 0;
                  });
                },
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  IconButton(
                    tooltip: 'Earlier',
                    onPressed: nav.earlier == null ? null : () {
                          Haptics.tick();
                          setState(() => _offset = nav.earlier!);
                        },
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                  Expanded(
                    child: Text(period.label(today), style: t.titleMedium, textAlign: TextAlign.center),
                  ),
                  IconButton(
                    tooltip: 'Later',
                    onPressed: nav.later == null ? null : () {
                          Haptics.tick();
                          setState(() => _offset = nav.later!);
                        },
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  StatTile(icon: Icons.movie_filter_rounded, color: BB.mint, value: '$total', label: 'reels'),
                  const SizedBox(width: 10),
                  StatTile(
                    icon: Icons.av_timer_rounded,
                    color: const Color(0xFF8BD17C),
                    value: isDay ? formatMinutes(minutes) : '${shown.isEmpty ? 0 : (total / shown.length).round()}',
                    label: isDay ? 'in reels' : 'daily average',
                  ),
                  const SizedBox(width: 10),
                  StatTile(icon: Icons.lock_open_rounded, color: BB.coral, value: '$unlocks', label: 'extra unlocks'),
                ],
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () => showWeeklyReceipt(context),
                icon: const Icon(Icons.receipt_long_rounded),
                label: const Text('My Weekly Reel Receipt'),
              ),
              SectionTitle(isDay ? 'Reels by hour' : 'Reels per day'),
              BBCard(
                padding: const EdgeInsets.fromLTRB(8, 20, 16, 8),
                child: SizedBox(
                  height: 200,
                  // Day, week and month have different numbers of bars, so the chart can't morph from one to
                  // the other: the old one fades out and the new one's bars grow up from the floor.
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 300),
                    switchInCurve: Curves.easeOut,
                    switchOutCurve: Curves.easeIn,
                    child: _GrowIn(
                      key: ValueKey((period.range, all.length)),
                      builder: (grow) => isDay
                          ? _HourChart(day: all.single, grow: grow)
                          : _DaysChart(days: all, today: today, budget: budget, month: period.range == _Range.month, grow: grow),
                    ),
                  ),
                ),
              ),
              if (!isDay) ...[
                const SectionTitle('Time in reels'),
                BBCard(
                  child: Row(
                    children: [
                      const Icon(Icons.timer_rounded, color: BB.mint, size: 32),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(text: formatMinutes(minutes), style: t.titleLarge),
                              TextSpan(
                                text: '  in ${shown.length} days • $skimmed skimmed',
                                style: t.bodyMedium?.copyWith(color: context.muted),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SectionTitle('Apps'),
              _AppsBreakdown(days: shown),
              // Patterns look back from today, so they belong to the current week or month only.
              if (!isDay && isCurrent) PatternsSection(days: period.range == _Range.month ? 30 : 7, appTotals: _watchedByApp(shown)),
              if (isDay && all.single.intents.isNotEmpty) ...[
                const SectionTitle('Why you opened reels'),
                BBCard(
                  child: Column(
                    children: [
                      for (final e in all.single.intents.entries)
                        ListTile(contentPadding: EdgeInsets.zero, dense: true, title: Text(e.key), trailing: Text('${e.value}×')),
                    ],
                  ),
                ),
              ],
            ],
          );
        },
        ),
      ),
    );
  }
}

/// Today's date as the app counts it: a day starts at the "New day starts at" hour, not at midnight.
DateTime _today(int dayStartHour) {
  final now = DateTime.now().subtract(Duration(hours: dayStartHour));
  return DateTime(now.year, now.month, now.day);
}

String _key(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

/// A calendar day, week (Monday to Sunday) or month, [offset] periods before the current one.
class _Period {
  final _Range range;
  final DateTime start;
  final DateTime end;
  const _Period(this.range, this.start, this.end);

  /// Which period [date] falls in: 0 = the current one, -1 = the one before …
  static int offsetOf(_Range range, DateTime date, DateTime today) {
    switch (range) {
      case _Range.day:
        return -today.difference(DateTime(date.year, date.month, date.day)).inDays;
      case _Range.week:
        DateTime mondayOf(DateTime d) => DateTime(d.year, d.month, d.day - (d.weekday - 1));
        return -(mondayOf(today).difference(mondayOf(date)).inDays / 7).round();
      case _Range.month:
        return (date.year * 12 + date.month) - (today.year * 12 + today.month);
    }
  }

  factory _Period.of(_Range range, int offset, DateTime today) {
    switch (range) {
      case _Range.day:
        final d = DateTime(today.year, today.month, today.day + offset);
        return _Period(range, d, d);
      case _Range.week:
        final monday = DateTime(today.year, today.month, today.day - (today.weekday - 1) + 7 * offset);
        return _Period(range, monday, DateTime(monday.year, monday.month, monday.day + 6));
      case _Range.month:
        final first = DateTime(today.year, today.month + offset, 1);
        return _Period(range, first, DateTime(first.year, first.month + 1, 0));
    }
  }

  String label(DateTime today) {
    switch (range) {
      case _Range.day:
        final ago = today.difference(start).inDays;
        if (ago == 0) return 'Today';
        if (ago == 1) return 'Yesterday';
        return DateFormat('EEE d MMM${start.year == today.year ? '' : ' yyyy'}').format(start);
      case _Range.week:
        if (!start.isAfter(today) && !end.isBefore(today)) return 'This week';
        final sameMonth = start.month == end.month;
        final year = end.year == today.year ? '' : ' ${end.year}';
        return sameMonth
            ? '${start.day} to ${DateFormat('d MMM').format(end)}$year'
            : '${DateFormat('d MMM').format(start)} to ${DateFormat('d MMM').format(end)}$year';
      case _Range.month:
        return DateFormat(start.year == today.year ? 'MMMM' : 'MMMM yyyy').format(start);
    }
  }
}

/// Watched reels per app name over [days].
Map<String, int> _watchedByApp(List<DaySummary> days) {
  final totals = <String, int>{};
  for (final d in days) {
    for (final a in d.apps) {
      totals[a.name] = (totals[a.name] ?? 0) + a.watched;
    }
  }
  return totals;
}

/// Builds a chart with its bars at 0 first, then at full height, so the chart animates them growing.
class _GrowIn extends StatefulWidget {
  final Widget Function(double grow) builder;
  const _GrowIn({super.key, required this.builder});

  @override
  State<_GrowIn> createState() => _GrowInState();
}

class _GrowInState extends State<_GrowIn> {
  double _grow = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _grow = 1);
    });
  }

  @override
  Widget build(BuildContext context) => widget.builder(_grow);
}

/// How the bars move to new heights (growing in, or the next week or day).
const _barsMove = Duration(milliseconds: 450);

class _DaysChart extends StatelessWidget {
  final List<DaySummary> days;
  final DateTime today;
  final int budget;
  final bool month;

  /// 0 → 1 while the bars grow in.
  final double grow;
  const _DaysChart({required this.days, required this.today, required this.budget, required this.month, this.grow = 1});

  @override
  Widget build(BuildContext context) {
    final most = days.fold(0, (a, d) => d.watched > a ? d.watched : a);
    // Sized to the user's own days. The limit line is included only when it's near them: a 500 limit
    // would otherwise squash normal 100-reel days into slivers. An empty period shows the limit.
    final limitFits = most == 0 || budget <= most * 1.5;
    final axis = _Axis.of(limitFits ? (most > budget ? most : budget) : most);
    final dayCount = days.length;
    return Stack(
      children: [
        BarChart(
          duration: _barsMove,
          curve: Curves.easeOutCubic,
          BarChartData(
            maxY: axis.max,
            gridData: FlGridData(
              drawVerticalLine: false,
              horizontalInterval: axis.step,
              getDrawingHorizontalLine: (_) => FlLine(color: context.muted.withValues(alpha: 0.15), strokeWidth: 1),
            ),
            borderData: FlBorderData(show: false),
            barTouchData: BarTouchData(
              touchTooltipData: BarTouchTooltipData(
                // Keep the box inside the chart: above a tall bar it was cut off at the top.
                fitInsideVertically: true,
                fitInsideHorizontally: true,
                getTooltipItem: (group, _, rod, _) {
                  final d = days[group.x];
                  if (d.date.isAfter(today)) return null;
                  return BarTooltipItem(
                    '${DateFormat('EEE d MMM').format(d.date)}\n${d.watched} reels',
                    const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                  );
                },
              ),
            ),
            extraLinesData: ExtraLinesData(
              horizontalLines: [
                if (limitFits)
                  HorizontalLine(
                    y: budget.toDouble(),
                    color: BB.coral.withValues(alpha: 0.7),
                    strokeWidth: 1.5,
                    dashArray: [6, 4],
                    label: HorizontalLineLabel(
                      show: true,
                      alignment: Alignment.topRight,
                      style: const TextStyle(color: BB.coral, fontSize: 11, fontWeight: FontWeight.w700),
                      labelResolver: (_) => 'Limit',
                    ),
                  ),
              ],
            ),
            titlesData: FlTitlesData(
              topTitles: const AxisTitles(),
              rightTitles: const AxisTitles(),
              leftTitles: axis.titles,
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 24,
                  interval: 1,
                  getTitlesWidget: (value, meta) {
                    final i = value.toInt();
                    if (i < 0 || i >= dayCount) return const SizedBox.shrink();
                    final date = days[i].date;
                    // Month: 1, 5, 10, 15, 20, 25, 30. Week: Mon … Sun.
                    if (month && date.day != 1 && date.day % 5 != 0) return const SizedBox.shrink();
                    final isToday = !date.isBefore(today) && !date.isAfter(today);
                    return SideTitleWidget(
                      meta: meta,
                      child: Text(
                        month ? '${date.day}' : DateFormat('E').format(date),
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 11,
                          color: isToday ? BB.mintDark : context.muted,
                          fontWeight: isToday ? FontWeight.w800 : FontWeight.w400,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            barGroups: [
              for (var i = 0; i < dayCount; i++)
                BarChartGroupData(
                  x: i,
                  barRods: [
                    BarChartRodData(
                      toY: days[i].watched * grow,
                      width: month ? 6 : 18,
                      color: days[i].watched > budget ? BB.coral : BB.mint,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ],
                ),
            ],
          ),
        ),
        if (!limitFits)
          Positioned(
            top: 0,
            right: 0,
            child: Text(
              'Limit $budget ↑',
              style: const TextStyle(color: BB.coral, fontSize: 11, fontWeight: FontWeight.w700),
            ),
          ),
      ],
    );
  }
}

class _HourChart extends StatelessWidget {
  final DaySummary day;

  /// 0 → 1 while the bars grow in.
  final double grow;
  const _HourChart({required this.day, this.grow = 1});

  @override
  Widget build(BuildContext context) {
    final axis = _Axis.of(day.hours.fold(0, (a, b) => a > b ? a : b));
    return BarChart(
      duration: _barsMove,
      curve: Curves.easeOutCubic,
      BarChartData(
        maxY: axis.max,
        gridData: FlGridData(
          drawVerticalLine: false,
          horizontalInterval: axis.step,
          getDrawingHorizontalLine: (_) => FlLine(color: context.muted.withValues(alpha: 0.15), strokeWidth: 1),
        ),
        borderData: FlBorderData(show: false),
        barTouchData: BarTouchData(
          touchTooltipData: BarTouchTooltipData(
            fitInsideVertically: true,
            fitInsideHorizontally: true,
            getTooltipItem: (group, _, rod, _) => BarTooltipItem(
              '${day.hours[group.x]} reels\n${_hourName(group.x)} to ${_hourName(group.x + 1)}',
              const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
            ),
          ),
        ),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          leftTitles: axis.titles,
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 24,
              interval: 1,
              getTitlesWidget: (value, meta) {
                final h = value.toInt();
                if (h % 6 != 0) return const SizedBox.shrink();
                return SideTitleWidget(
                  meta: meta,
                  child: Text(_hourName(h), maxLines: 1, softWrap: false, style: TextStyle(fontSize: 11, color: context.muted)),
                );
              },
            ),
          ),
        ),
        barGroups: [
          for (var h = 0; h < 24; h++)
            BarChartGroupData(
              x: h,
              barRods: [BarChartRodData(toY: day.hours[h] * grow, width: 7, color: BB.mint, borderRadius: BorderRadius.circular(4))],
            ),
        ],
      ),
    );
  }
}

class _AppsBreakdown extends StatelessWidget {
  final List<DaySummary> days;
  const _AppsBreakdown({required this.days});

  @override
  Widget build(BuildContext context) {
    final byApp = <String, (int, int)>{};
    final pkgOf = <String, String>{};
    for (final d in days) {
      for (final a in d.apps) {
        final prev = byApp[a.name] ?? (0, 0);
        byApp[a.name] = (prev.$1 + a.watched, prev.$2 + a.ms);
        pkgOf[a.name] = a.pkg;
      }
    }
    if (byApp.isEmpty) {
      return BBCard(
        child: Text('Nothing counted yet. Scroll some reels and they will show up here.', style: TextStyle(color: context.muted)),
      );
    }
    final total = byApp.values.fold(0, (s, v) => s + v.$1);
    final sorted = byApp.entries.toList()..sort((a, b) => b.value.$1.compareTo(a.value.$1));
    return BBCard(
      child: Column(
        children: [
          for (final e in sorted)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  AppBadge(name: e.key, pkg: pkgOf[e.key], size: 32),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(e.key, style: const TextStyle(fontWeight: FontWeight.w700)),
                            ),
                            Text(
                              '${e.value.$1} reels • ${formatMinutes((e.value.$2 / 60000).round())}',
                              style: TextStyle(color: context.muted, fontSize: 13),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: total == 0 ? 0 : e.value.$1 / total,
                            minHeight: 6,
                            color: BB.mint,
                            backgroundColor: BB.mint.withValues(alpha: 0.12),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// 0 → 12am, 9 → 9am, 13 → 1pm, 24 → 12am.
String _hourName(int h) {
  final x = h % 24;
  return x == 0
      ? '12am'
      : x == 12
      ? '12pm'
      : x < 12
      ? '${x}am'
      : '${x - 12}pm';
}

/// A value axis with round steps (1, 2 or 5 × 10ⁿ) and 3–5 labels, sized to [most]:
/// 0 / 10 / 20 / 30 / 40 or 0 / 100 / 200 / 300. Labels are short (1.2k) and never wrap,
/// and the label column is as wide as its longest label, so numbers can't break onto two lines.
class _Axis {
  final double max;
  final double step;
  const _Axis(this.max, this.step);

  factory _Axis.of(int most) {
    if (most <= 0) return const _Axis(10, 5);
    final raw = most / 4;
    final magnitude = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
    final step = [1, 2, 5, 10].map((m) => m * magnitude).firstWhere((s) => s >= raw).clamp(1, double.infinity).toDouble();
    // A little headroom so the tallest bar never touches the top line.
    return _Axis((most * 1.05 / step).ceil() * step, step);
  }

  static String format(double v) {
    if (v < 1000) return v.round().toString();
    final k = v / 1000;
    return '${k == k.roundToDouble() ? k.round() : k.toStringAsFixed(1)}k';
  }

  AxisTitles get titles {
    final longest = format(max).length;
    return AxisTitles(
      sideTitles: SideTitles(
        showTitles: true,
        interval: step,
        reservedSize: 12 + longest * 8.0,
        getTitlesWidget: (value, meta) {
          // Only the round steps; fl_chart can also ask for the top edge when it isn't one.
          if ((value / step - (value / step).round()).abs() > 0.001) return const SizedBox.shrink();
          return SideTitleWidget(
            meta: meta,
            child: Text(format(value), maxLines: 1, softWrap: false, overflow: TextOverflow.visible, style: const TextStyle(fontSize: 12)),
          );
        },
      ),
    );
  }
}

/// Insights while the first numbers load: the same cards, as skeletons.
class _InsightsSkeleton extends StatelessWidget {
  const _InsightsSkeleton();

  @override
  Widget build(BuildContext context) {
    return Shimmer(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        physics: const NeverScrollableScrollPhysics(),
        children: const [
          Bone(height: 44, radius: 22),
          SizedBox(height: 18),
          Center(child: Bone(width: 140, height: 18)),
          SizedBox(height: 18),
          SkeletonStatRow(),
          SizedBox(height: 12),
          Bone(height: 44, radius: 22),
          SizedBox(height: 22),
          Bone(width: 120, height: 16),
          SizedBox(height: 12),
          BBCard(child: SizedBox(height: 196)),
        ],
      ),
    );
  }
}
