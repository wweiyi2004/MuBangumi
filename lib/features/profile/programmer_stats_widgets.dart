import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/models/bangumi_models.dart';
import '../../core/theme/koma_theme.dart';
import '../../core/widgets/koma_ui.dart';

enum _StatsScope {
  anime('番剧'),
  all('全站');

  final String label;
  const _StatsScope(this.label);
}

/// Aggregated programmer-grade statistics computed from a user's Bangumi profile,
/// collections, and timeline activity.
class ProgrammerStatsData {
  // Exact anime-only counts (SubjectType == 2)
  final int animeCollectCount;
  final int animeDoingCount;
  final int animeWishCount;
  final int animeOnHoldCount;
  final int animeDroppedCount;

  // Exact all-category counts (书籍 + 动画 + 音乐 + 游戏 + 三次元)
  final int collectCount;
  final int doingCount;
  final int wishCount;
  final int onHoldCount;
  final int droppedCount;

  /// Number of real personal ratings used for meanScore / stdDev / histogram.
  final int ratedCount;

  /// True only in Guest preview mode (user.id == 0) when global scores are used.
  final bool isGuestScoreFallback;

  /// True when Bangumi's exact per-category breakdown was provided by user.stats.
  final bool hasExactCategoryStats;

  final double meanScore;
  final double stdDev;
  final double completionRate;
  final double animeCompletionRate;
  final int streakDays;
  final int totalHeatmapEvents;
  final int activeDays;
  final bool isEstimatedHeatmap;

  /// 20 weeks x 7 days = 140 days ending on today (oldest at index 0, today at 139).
  final List<int> dailyCounts;
  final List<DateTime> dailyDates;

  /// Index 0 => 1分, Index 9 => 10分.
  final List<int> scoreDistribution;
  final Map<BgmSubjectType, int> typeBreakdown;
  final List<({String label, int count})> monthlyVelocity;
  final List<MapEntry<String, int>> topGenres;

  const ProgrammerStatsData({
    required this.animeCollectCount,
    required this.animeDoingCount,
    required this.animeWishCount,
    required this.animeOnHoldCount,
    required this.animeDroppedCount,
    required this.collectCount,
    required this.doingCount,
    required this.wishCount,
    required this.onHoldCount,
    required this.droppedCount,
    required this.ratedCount,
    required this.isGuestScoreFallback,
    required this.hasExactCategoryStats,
    required this.meanScore,
    required this.stdDev,
    required this.completionRate,
    required this.animeCompletionRate,
    required this.streakDays,
    required this.totalHeatmapEvents,
    required this.activeDays,
    required this.isEstimatedHeatmap,
    required this.dailyCounts,
    required this.dailyDates,
    required this.scoreDistribution,
    required this.typeBreakdown,
    required this.monthlyVelocity,
    required this.topGenres,
  });

  factory ProgrammerStatsData.compute({
    required BgmUser user,
    required List<BgmSubject> collections,
    required List<BgmTimelineItem> timeline,
  }) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    // Deduplicate collections by subject id, preferring entries carrying user interest.
    final uniqueById = <int, BgmSubject>{};
    for (final s in collections) {
      final existing = uniqueById[s.id];
      if (existing == null ||
          (existing.interest == null && s.interest != null) ||
          ((existing.interest?.rate ?? 0) == 0 && (s.interest?.rate ?? 0) > 0)) {
        uniqueById[s.id] = s;
      }
    }
    final uniqueCollections = uniqueById.values.toList();

    // 1. All-category & Anime-specific counts (prefer exact user.stats from Bangumi)
    final hasExactCategoryStats = user.stats.hasCategoryBreakdown;

    int collect = user.stats.collectCount;
    int doing = user.stats.doingCount;
    int wish = user.stats.wishCount;
    int onHold = user.stats.onHoldCount;
    int dropped = user.stats.droppedCount;

    if (collect + doing + wish + onHold + dropped == 0 &&
        uniqueCollections.isNotEmpty) {
      for (final s in uniqueCollections) {
        switch (s.interest?.type) {
          case 1:
            wish++;
          case 2:
            collect++;
          case 3:
            doing++;
          case 4:
            onHold++;
          case 5:
            dropped++;
          default:
            doing++;
        }
      }
    }

    int animeCollect;
    int animeDoing;
    int animeWish;
    int animeOnHold;
    int animeDropped;

    if (hasExactCategoryStats) {
      // Exact SubjectType=2 (动画) breakdown straight from Bangumi p1 user stats.
      animeWish = user.stats.countFor(BgmSubjectType.anime.code, 1);
      animeCollect = user.stats.countFor(BgmSubjectType.anime.code, 2);
      animeDoing = user.stats.countFor(BgmSubjectType.anime.code, 3);
      animeOnHold = user.stats.countFor(BgmSubjectType.anime.code, 4);
      animeDropped = user.stats.countFor(BgmSubjectType.anime.code, 5);
    } else if (user.stats.totalSubjects > 0) {
      animeWish = user.stats.animeWishCount;
      animeCollect = user.stats.animeCollectCount;
      animeDoing = user.stats.animeDoingCount;
      animeOnHold = user.stats.animeOnHoldCount;
      animeDropped = user.stats.animeDroppedCount;
    } else {
      animeCollect = 0;
      animeDoing = 0;
      animeWish = 0;
      animeOnHold = 0;
      animeDropped = 0;
      for (final s in uniqueCollections) {
        if (s.subjectType != BgmSubjectType.anime) continue;
        switch (s.interest?.type) {
          case 1:
            animeWish++;
          case 2:
            animeCollect++;
          case 3:
            animeDoing++;
          case 4:
            animeOnHold++;
          case 5:
            animeDropped++;
          default:
            animeDoing++;
        }
      }
    }

    final denom = collect + doing + onHold + dropped;
    final completionRate = denom > 0 ? collect / denom : 0.0;

    final animeDenom = animeCollect + animeDoing + animeOnHold + animeDropped;
    final animeCompletionRate =
        animeDenom > 0 ? animeCollect / animeDenom : 0.0;

    // 2. Rating distribution, Mean & Standard Deviation σ
    // Strictly computed from real personal s.interest?.rate across loaded collections.
    // ONLY fall back to global s.rating.score in Guest preview mode (user.id == 0).
    final scoreDist = List<int>.filled(10, 0);
    final ratedScores = <double>[];

    for (final s in uniqueCollections) {
      final rate = s.interest?.rate ?? 0;
      if (rate >= 1 && rate <= 10) {
        scoreDist[rate - 1]++;
        ratedScores.add(rate.toDouble());
      }
    }

    final personalRatedCount = ratedScores.length;
    bool isGuestScoreFallback = false;

    if (ratedScores.isEmpty && user.id == 0) {
      // Guest preview showcase only: use global scores of preview trending anime.
      for (final s in uniqueCollections) {
        if (s.rating.score >= 1.0 && s.rating.score <= 10.0) {
          final bucket = s.rating.score.round().clamp(1, 10);
          scoreDist[bucket - 1]++;
          ratedScores.add(s.rating.score);
        }
      }
      isGuestScoreFallback = ratedScores.isNotEmpty;
    }

    double mean = 0.0;
    double stdDev = 0.0;
    if (ratedScores.isNotEmpty) {
      mean = ratedScores.reduce((a, b) => a + b) / ratedScores.length;
      if (ratedScores.length > 1) {
        final variance = ratedScores
                .map((v) => (v - mean) * (v - mean))
                .reduce((a, b) => a + b) /
            ratedScores.length;
        stdDev = math.sqrt(variance);
      }
    }

    // 3. 140-day (20 weeks x 7 days) Heatmap aligned so last column ends cleanly.
    const totalDays = 140;
    final startDate = today.subtract(const Duration(days: totalDays - 1));
    final dates = List<DateTime>.generate(
      totalDays,
      (i) => startDate.add(Duration(days: i)),
    );
    final counts = List<int>.filled(totalDays, 0);

    void recordUnix(int unixSec) {
      if (unixSec <= 0) return;
      final dt = DateTime.fromMillisecondsSinceEpoch(unixSec * 1000);
      final dayOnly = DateTime(dt.year, dt.month, dt.day);
      final diff = dayOnly.difference(startDate).inDays;
      if (diff >= 0 && diff < totalDays) {
        counts[diff]++;
      }
    }

    for (final item in timeline) {
      recordUnix(item.createdAt);
    }
    for (final s in uniqueCollections) {
      final updated = s.interest?.updatedAt ?? 0;
      if (updated > 0) recordUnix(updated);
    }

    bool isEstimated = false;
    final realSum = counts.fold<int>(0, (a, b) => a + b);
    if (realSum == 0 && user.id == 0) {
      // Synthesize a delicate, deterministic preview rhythm for Guest mode only.
      isEstimated = true;
      final seed = user.handle.hashCode ^ 0x5B9C3;
      final rng = math.Random(seed);
      for (var i = 0; i < totalDays; i++) {
        final recencyBoost = i > totalDays - 21 ? 0.16 : 0.0;
        final roll = rng.nextDouble();
        if (roll < 0.34 + recencyBoost) {
          final burst = rng.nextDouble();
          counts[i] = burst > 0.86
              ? 6 + rng.nextInt(3)
              : burst > 0.62
                  ? 3 + rng.nextInt(3)
                  : 1 + rng.nextInt(2);
        }
      }
      for (var k = totalDays - 5; k < totalDays; k++) {
        if (counts[k] == 0) counts[k] = 2 + (k % 3);
      }
    }

    // Compute current streak ending today (or yesterday if today is 0).
    int streak = 0;
    var cursor = totalDays - 1;
    if (counts[cursor] == 0 && cursor > 0 && counts[cursor - 1] > 0) {
      cursor--;
    }
    while (cursor >= 0 && counts[cursor] > 0) {
      streak++;
      cursor--;
    }

    final totalEvents = counts.fold<int>(0, (a, b) => a + b);
    final activeDays = counts.where((c) => c > 0).length;

    // 4. Subject type breakdown: use exact Bangumi per-category totals when available!
    final typeMap = <BgmSubjectType, int>{};
    if (hasExactCategoryStats) {
      for (final t in BgmSubjectType.values) {
        typeMap[t] = user.stats.totalForType(t.code);
      }
    } else {
      for (final t in BgmSubjectType.values) {
        typeMap[t] = 0;
      }
      for (final s in uniqueCollections) {
        final t = s.subjectType;
        typeMap[t] = (typeMap[t] ?? 0) + 1;
      }
      if (typeMap.values.every((v) => v == 0)) {
        typeMap[BgmSubjectType.anime] = math.max(1, collect + doing);
      }
    }

    // 5. Monthly velocity (last 6 months)
    final monthBuckets = <String, int>{};
    final monthKeys = <({int year, int month, String label})>[];
    for (var m = 5; m >= 0; m--) {
      final d = DateTime(today.year, today.month - m, 1);
      final key = '${d.year}-${d.month}';
      monthBuckets[key] = 0;
      monthKeys.add((year: d.year, month: d.month, label: '${d.month}月'));
    }
    for (var i = 0; i < totalDays; i++) {
      final d = dates[i];
      final key = '${d.year}-${d.month}';
      if (monthBuckets.containsKey(key)) {
        monthBuckets[key] = (monthBuckets[key] ?? 0) + counts[i];
      }
    }
    final velocity = monthKeys
        .map(
          (m) => (
            label: m.label,
            count: monthBuckets['${m.year}-${m.month}'] ?? 0,
          ),
        )
        .toList();

    // 6. Top Genre DNA tag cloud
    final tagFreq = <String, int>{};
    for (final s in uniqueCollections) {
      for (final tag in s.metaTags) {
        if (tag.isNotEmpty && !RegExp(r'^\d{4}').hasMatch(tag)) {
          tagFreq[tag] = (tagFreq[tag] ?? 0) + 2;
        }
      }
      for (final t in s.tags.take(4)) {
        if (t.name.isNotEmpty && !RegExp(r'^\d{4}').hasMatch(t.name)) {
          tagFreq[t.name] = (tagFreq[t.name] ?? 0) + 1;
        }
      }
      for (final t in s.interest?.tags ?? const <String>[]) {
        if (t.isNotEmpty) {
          tagFreq[t] = (tagFreq[t] ?? 0) + 3;
        }
      }
    }
    final sortedGenres = tagFreq.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return ProgrammerStatsData(
      animeCollectCount: animeCollect,
      animeDoingCount: animeDoing,
      animeWishCount: animeWish,
      animeOnHoldCount: animeOnHold,
      animeDroppedCount: animeDropped,
      collectCount: collect,
      doingCount: doing,
      wishCount: wish,
      onHoldCount: onHold,
      droppedCount: dropped,
      ratedCount: personalRatedCount,
      isGuestScoreFallback: isGuestScoreFallback,
      hasExactCategoryStats: hasExactCategoryStats,
      meanScore: mean,
      stdDev: stdDev,
      completionRate: completionRate,
      animeCompletionRate: animeCompletionRate,
      streakDays: streak,
      totalHeatmapEvents: totalEvents,
      activeDays: activeDays,
      isEstimatedHeatmap: isEstimated,
      dailyCounts: counts,
      dailyDates: dates,
      scoreDistribution: scoreDist,
      typeBreakdown: typeMap,
      monthlyVelocity: velocity,
      topGenres: sortedGenres.take(12).toList(),
    );
  }
}

/// Compact GitHub-style programmer contribution heatmap + rolling KPI Bento card
/// with instant 番剧 ↔ 全站 scope switching engineered for Koma's profile viewport.
class ContributionHeatmapCard extends StatefulWidget {
  final BgmUser user;
  final List<BgmSubject> collections;
  final List<BgmTimelineItem> timeline;
  final bool compact;
  final VoidCallback? onOpenAnalytics;

  const ContributionHeatmapCard({
    super.key,
    required this.user,
    required this.collections,
    required this.timeline,
    this.compact = true,
    this.onOpenAnalytics,
  });

  @override
  State<ContributionHeatmapCard> createState() =>
      _ContributionHeatmapCardState();
}

class _ContributionHeatmapCardState extends State<ContributionHeatmapCard> {
  _StatsScope _scope = _StatsScope.anime;
  int? _selectedIndex;

  static const int _weeks = 20;
  static const int _daysPerWeek = 7;

  String _formatDate(DateTime dt) {
    final y = dt.year.toString();
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  void _selectFromOffset(Offset localPos, Size gridSize) {
    if (gridSize.width <= 0 || gridSize.height <= 0) return;
    final col = ((localPos.dx / gridSize.width) * _weeks)
        .floor()
        .clamp(0, _weeks - 1);
    final row = ((localPos.dy / gridSize.height) * _daysPerWeek)
        .floor()
        .clamp(0, _daysPerWeek - 1);
    final idx = col * _daysPerWeek + row;
    if (idx >= 0 && idx < _weeks * _daysPerWeek && idx != _selectedIndex) {
      HapticFeedback.selectionClick();
      setState(() => _selectedIndex = idx);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final stats = ProgrammerStatsData.compute(
      user: widget.user,
      collections: widget.collections,
      timeline: widget.timeline,
    );

    final isAnimeScope = _scope == _StatsScope.anime;
    final primaryCollect =
        isAnimeScope ? stats.animeCollectCount : stats.collectCount;
    final primaryDoing =
        isAnimeScope ? stats.animeDoingCount : stats.doingCount;
    final hasValidStdDev =
        stats.ratedCount >= 2 || stats.isGuestScoreFallback;

    final selectedIdx = _selectedIndex ?? (stats.dailyCounts.length - 1);
    final selectedDate = stats.dailyDates[selectedIdx];
    final selectedCount = stats.dailyCounts[selectedIdx];
    final hasExplicitSelection = _selectedIndex != null;

    final levels = _heatmapPalette(c);

    final numStyleBase = TextStyle(
      fontSize: 14.8,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.35,
      height: 1.15,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return KomaCard(
      padding: EdgeInsets.fromLTRB(
        13,
        widget.compact ? 9 : 13,
        13,
        widget.compact ? 9 : 13,
      ),
      radius: 18,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Row 0: Sleek miniature scope switch (番剧 ↔ 全站) + Analytics CTA
          Row(
            children: [
              _ScopeSegmentedPill(
                scope: _scope,
                onChanged: (next) {
                  if (next == _scope) return;
                  HapticFeedback.selectionClick();
                  setState(() => _scope = next);
                },
              ),
              const SizedBox(width: 8),
              if (stats.ratedCount > 0)
                Flexible(
                  child: Text(
                    '${stats.ratedCount} 评分样本',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w500,
                      color: c.inkMuted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              const Spacer(),
              KomaPressScale(
                haptic: true,
                scaleDown: 0.94,
                onTap: widget.onOpenAnalytics ??
                    () => showProgrammerAnalyticsSheet(
                          context,
                          user: widget.user,
                          collections: widget.collections,
                          timeline: widget.timeline,
                        ),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3.5,
                  ),
                  decoration: BoxDecoration(
                    color: c.accentSoft,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: c.accent.withValues(alpha: 0.26),
                      width: 0.6,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '数据洞察',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: c.accentDeep,
                          height: 1.1,
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.arrow_forward_rounded,
                        size: 11.5,
                        color: c.accentDeep,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),

          SizedBox(height: widget.compact ? 7 : 10),

          // Row 1: Ultra-legible 5-KPI Bento strip with rolling tabular numerals
          Row(
            children: [
              Expanded(
                child: _RollingKpiMetric(
                  label: isAnimeScope ? '看过番剧' : '全站看过',
                  valueWidget: KomaRollingInt(
                    value: primaryCollect,
                    style: numStyleBase.copyWith(color: c.accentDeep),
                  ),
                ),
              ),
              _HairlineDivider(color: c.border),
              Expanded(
                child: _RollingKpiMetric(
                  label: isAnimeScope ? '在看番剧' : '全站在看',
                  valueWidget: KomaRollingInt(
                    value: primaryDoing,
                    style: numStyleBase.copyWith(color: c.epBlue),
                  ),
                ),
              ),
              _HairlineDivider(color: c.border),
              Expanded(
                child: _RollingKpiMetric(
                  label: '均分',
                  valueWidget: KomaRollingDouble(
                    value: stats.meanScore,
                    fractionDigits: 2,
                    emptyText: '—',
                    style: numStyleBase.copyWith(color: c.amber),
                  ),
                ),
              ),
              _HairlineDivider(color: c.border),
              Expanded(
                child: _RollingKpiMetric(
                  label: 'σ 波动',
                  valueWidget: hasValidStdDev && stats.stdDev == 0.0
                      ? Text(
                          '0.00',
                          maxLines: 1,
                          style: numStyleBase.copyWith(color: c.ink),
                        )
                      : KomaRollingDouble(
                          value: hasValidStdDev ? stats.stdDev : 0.0,
                          fractionDigits: 2,
                          emptyText: '—',
                          style: numStyleBase.copyWith(color: c.ink),
                        ),
                ),
              ),
              _HairlineDivider(color: c.border),
              Expanded(
                child: _RollingKpiMetric(
                  label: '连续打卡',
                  valueWidget: KomaRollingInt(
                    value: stats.streakDays,
                    suffix: 'd',
                    style: numStyleBase.copyWith(color: c.mint),
                  ),
                ),
              ),
            ],
          ),

          Padding(
            padding: EdgeInsets.symmetric(vertical: widget.compact ? 6.5 : 9),
            child: Divider(height: 0.7, thickness: 0.7, color: c.border),
          ),

          // Row 2: Interactive readout + compact Low-to-High legend
          Row(
            children: [
              Container(
                width: 5.5,
                height: 5.5,
                decoration: BoxDecoration(
                  color: c.accent,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  switchInCurve: Curves.easeOutCubic,
                  layoutBuilder: (currentChild, previousChildren) => Stack(
                    alignment: Alignment.centerLeft,
                    children: [...previousChildren, ?currentChild],
                  ),
                  child: Text(
                    hasExplicitSelection
                        ? '${_formatDate(selectedDate)} · $selectedCount 次点格'
                        : stats.isEstimatedHeatmap
                            ? '近 20 周活跃预览 · 轻触查看'
                            : stats.totalHeatmapEvents > 0
                                ? '近 20 周 · ${stats.totalHeatmapEvents} 次点格 · 活跃 ${stats.activeDays} 天'
                                : '近 20 周暂无点格记录',
                    key: ValueKey(
                      hasExplicitSelection
                          ? 'sel_$selectedIdx'
                          : 'sum_${stats.totalHeatmapEvents}_${stats.activeDays}',
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.8,
                      fontWeight: hasExplicitSelection
                          ? FontWeight.w600
                          : FontWeight.w500,
                      color:
                          hasExplicitSelection ? c.accentDeep : c.inkSecondary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '低',
                style: TextStyle(fontSize: 9.2, color: c.inkMuted),
              ),
              const SizedBox(width: 3),
              for (var i = 0; i < levels.length; i++)
                Container(
                  width: 7.2,
                  height: 7.2,
                  margin: const EdgeInsets.symmetric(horizontal: 1.1),
                  decoration: BoxDecoration(
                    color: levels[i],
                    borderRadius: BorderRadius.circular(2.1),
                  ),
                ),
              const SizedBox(width: 3),
              Text(
                '高',
                style: TextStyle(fontSize: 9.2, color: c.inkMuted),
              ),
            ],
          ),

          SizedBox(height: widget.compact ? 6 : 9),

          // Row 3: 20 weeks x 7 days rounded jewel cell heatmap
          LayoutBuilder(
            builder: (context, constraints) {
              const gap = 2.6;
              final availableW = constraints.maxWidth;
              final cellSize = ((availableW - gap * (_weeks - 1)) / _weeks)
                  .clamp(6.0, widget.compact ? 10.6 : 13.4);
              final gridW = cellSize * _weeks + gap * (_weeks - 1);
              final gridH = cellSize * _daysPerWeek + gap * (_daysPerWeek - 1);

              return Center(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) =>
                      _selectFromOffset(d.localPosition, Size(gridW, gridH)),
                  onHorizontalDragUpdate: (d) =>
                      _selectFromOffset(d.localPosition, Size(gridW, gridH)),
                  child: SizedBox(
                    width: gridW,
                    height: gridH,
                    child: CustomPaint(
                      painter: _HeatmapGridPainter(
                        counts: stats.dailyCounts,
                        weeks: _weeks,
                        days: _daysPerWeek,
                        cellSize: cellSize,
                        gap: gap,
                        levels: levels,
                        selectedIndex: _selectedIndex,
                        focusRingColor: c.ink,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  List<Color> _heatmapPalette(KomaColors c) {
    final base = c.accent;
    if (c.isDark) {
      return [
        c.surfaceSubtle,
        base.withValues(alpha: 0.28),
        base.withValues(alpha: 0.52),
        base.withValues(alpha: 0.78),
        base,
      ];
    }
    return [
      c.surfaceSubtle,
      base.withValues(alpha: 0.25),
      base.withValues(alpha: 0.50),
      base.withValues(alpha: 0.76),
      c.accentDeep,
    ];
  }
}

class _ScopeSegmentedPill extends StatelessWidget {
  final _StatsScope scope;
  final ValueChanged<_StatsScope> onChanged;

  const _ScopeSegmentedPill({
    required this.scope,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: c.surfaceSubtle,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: c.border, width: 0.7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: _StatsScope.values.map((item) {
          final selected = item == scope;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onChanged(item),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2.5),
              decoration: BoxDecoration(
                color: selected ? c.surface : Colors.transparent,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: selected
                      ? c.accent.withValues(alpha: 0.28)
                      : Colors.transparent,
                  width: 0.6,
                ),
                boxShadow: selected
                    ? [
                        BoxShadow(
                          color: Colors.black
                              .withValues(alpha: c.isDark ? 0.24 : 0.06),
                          blurRadius: 5,
                          offset: const Offset(0, 1),
                        ),
                      ]
                    : null,
              ),
              child: Text(
                item.label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? c.accentDeep : c.inkMuted,
                  height: 1.15,
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

class _RollingKpiMetric extends StatelessWidget {
  final String label;
  final Widget valueWidget;

  const _RollingKpiMetric({
    required this.label,
    required this.valueWidget,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        valueWidget,
        const SizedBox(height: 2),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          switchInCurve: Curves.easeOutCubic,
          child: Text(
            label,
            key: ValueKey(label),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 9.6,
              fontWeight: FontWeight.w500,
              color: c.inkMuted,
              height: 1.1,
            ),
          ),
        ),
      ],
    );
  }
}

class _HairlineDivider extends StatelessWidget {
  final Color color;
  const _HairlineDivider({required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 0.7,
      height: 22,
      color: color,
    );
  }
}

class _HeatmapGridPainter extends CustomPainter {
  final List<int> counts;
  final int weeks;
  final int days;
  final double cellSize;
  final double gap;
  final List<Color> levels;
  final int? selectedIndex;
  final Color focusRingColor;

  const _HeatmapGridPainter({
    required this.counts,
    required this.weeks,
    required this.days,
    required this.cellSize,
    required this.gap,
    required this.levels,
    required this.selectedIndex,
    required this.focusRingColor,
  });

  int _levelFor(int count) {
    if (count <= 0) return 0;
    if (count == 1) return 1;
    if (count <= 3) return 2;
    if (count <= 5) return 3;
    return 4;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final radius = Radius.circular((cellSize * 0.28).clamp(2.0, 3.6));
    final paint = Paint()..style = PaintingStyle.fill;

    for (var col = 0; col < weeks; col++) {
      for (var row = 0; row < days; row++) {
        final idx = col * days + row;
        final count = idx < counts.length ? counts[idx] : 0;
        final lv = _levelFor(count);
        final x = col * (cellSize + gap);
        final y = row * (cellSize + gap);
        final rect = Rect.fromLTWH(x, y, cellSize, cellSize);
        paint.color = levels[lv];
        canvas.drawRRect(RRect.fromRectAndRadius(rect, radius), paint);

        if (selectedIndex == idx) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(rect.inflate(0.8), radius),
            Paint()
              ..color = focusRingColor.withValues(alpha: 0.85)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.35,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _HeatmapGridPainter oldDelegate) {
    return oldDelegate.selectedIndex != selectedIndex ||
        oldDelegate.counts != counts ||
        oldDelegate.levels != levels ||
        oldDelegate.cellSize != cellSize;
  }
}

/// Sleek modal sheet with programmer-grade Bangumi analytics:
/// exact Anime & All-Category breakdown, 10-score rating distribution,
/// monthly velocity sparkline, mean, standard deviation σ, completion ratio,
/// and Top Genre DNA tag cloud.
Future<void> showProgrammerAnalyticsSheet(
  BuildContext context, {
  required BgmUser user,
  required List<BgmSubject> collections,
  required List<BgmTimelineItem> timeline,
}) {
  HapticFeedback.lightImpact();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _ProgrammerAnalyticsSheet(
      user: user,
      collections: collections,
      timeline: timeline,
    ),
  );
}

class _ProgrammerAnalyticsSheet extends StatelessWidget {
  final BgmUser user;
  final List<BgmSubject> collections;
  final List<BgmTimelineItem> timeline;

  const _ProgrammerAnalyticsSheet({
    required this.user,
    required this.collections,
    required this.timeline,
  });

  static const _orderedTypes = [
    BgmSubjectType.anime,
    BgmSubjectType.book,
    BgmSubjectType.game,
    BgmSubjectType.music,
    BgmSubjectType.real,
  ];

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final stats = ProgrammerStatsData.compute(
      user: user,
      collections: collections,
      timeline: timeline,
    );

    final maxScoreCount = stats.scoreDistribution.fold<int>(1, math.max);
    final totalTyped = stats.typeBreakdown.values.fold<int>(0, (a, b) => a + b);
    final hasScoreData = stats.ratedCount > 0 || stats.isGuestScoreFallback;
    final hasStdDev = stats.ratedCount >= 2 || stats.isGuestScoreFallback;

    final tileValueStyle = const TextStyle(
      fontSize: 21,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.5,
      fontFeatures: [FontFeature.tabularFigures()],
    );

    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      minChildSize: 0.52,
      maxChildSize: 0.94,
      expand: false,
      builder: (context, scrollController) {
        return ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: Container(
              decoration: BoxDecoration(
                color: c.surface.withValues(alpha: c.isDark ? 0.96 : 0.97),
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(26)),
                border: Border(
                  top: BorderSide(color: c.border, width: 0.8),
                ),
              ),
              child: Column(
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: c.border,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 16, 12),
                    child: Row(
                      children: [
                        KomaAvatar(
                          url: user.avatar,
                          name: user.nickname,
                          size: 38,
                          showBorder: true,
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '程序员数据洞察',
                                style: Theme.of(context)
                                    .textTheme
                                    .titleLarge
                                    ?.copyWith(fontWeight: FontWeight.w800),
                              ),
                              Text(
                                '${user.nickname} · Bangumi 精确统计与观影 DNA',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        KomaIconPill(
                          icon: Icons.close_rounded,
                          onTap: () => Navigator.of(context).pop(),
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 0.7, color: c.border),
                  Expanded(
                    child: ListView(
                      controller: scrollController,
                      padding: const EdgeInsets.fromLTRB(18, 16, 18, 28),
                      children: [
                        // Anime vs All-Category Precision Summary Strip
                        KomaCard(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 11,
                          ),
                          radius: 16,
                          child: Row(
                            children: [
                              Expanded(
                                child: _MiniSummaryStat(
                                  label: '看过番剧',
                                  value: stats.animeCollectCount,
                                  color: c.accentDeep,
                                ),
                              ),
                              _HairlineDivider(color: c.border),
                              Expanded(
                                child: _MiniSummaryStat(
                                  label: '在看番剧',
                                  value: stats.animeDoingCount,
                                  color: c.epBlue,
                                ),
                              ),
                              _HairlineDivider(color: c.border),
                              Expanded(
                                child: _MiniSummaryStat(
                                  label: '想看番剧',
                                  value: stats.animeWishCount,
                                  color: c.amber,
                                ),
                              ),
                              _HairlineDivider(color: c.border),
                              Expanded(
                                child: _MiniSummaryStat(
                                  label: '全站看过',
                                  value: stats.collectCount,
                                  color: c.ink,
                                ),
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(height: 12),

                        // 4 Bento Stat Pills with Rolling Numerals
                        Row(
                          children: [
                            Expanded(
                              child: _AnalyticsBentoTile(
                                title: '个人均分',
                                valueWidget: KomaRollingDouble(
                                  value: stats.meanScore,
                                  fractionDigits: 2,
                                  emptyText: '—',
                                  style: tileValueStyle.copyWith(color: c.amber),
                                ),
                                caption: stats.ratedCount > 0
                                    ? '${_raterArchetype(stats.meanScore, stats.stdDev)} · ${stats.ratedCount}条评分'
                                    : stats.isGuestScoreFallback
                                        ? '访客热门样本均分'
                                        : '暂无个人评分',
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _AnalyticsBentoTile(
                                title: '评分标准差 σ',
                                valueWidget: hasStdDev && stats.stdDev == 0.0
                                    ? Text(
                                        '0.00',
                                        style: tileValueStyle.copyWith(
                                          color: c.accentDeep,
                                        ),
                                      )
                                    : KomaRollingDouble(
                                        value: hasStdDev ? stats.stdDev : 0.0,
                                        fractionDigits: 2,
                                        emptyText: '—',
                                        style: tileValueStyle.copyWith(
                                          color: c.accentDeep,
                                        ),
                                      ),
                                caption: !hasStdDev
                                    ? '至少 2 条评分可计算'
                                    : stats.stdDev < 1.1
                                        ? '尺度克制稳定'
                                        : stats.stdDev < 1.65
                                            ? '分布均衡合理'
                                            : '爱憎分明',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: _AnalyticsBentoTile(
                                title: '番剧完结率',
                                valueWidget: Text(
                                  '${(stats.animeCompletionRate * 100).toStringAsFixed(1)}%',
                                  style: tileValueStyle.copyWith(
                                    color: c.epBlue,
                                  ),
                                ),
                                caption:
                                    '看过 ${stats.animeCollectCount} · 抛弃 ${stats.animeDroppedCount} (全站 ${(stats.completionRate * 100).toStringAsFixed(0)}%)',
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _AnalyticsBentoTile(
                                title: '连续打卡 Streak',
                                valueWidget: KomaRollingInt(
                                  value: stats.streakDays,
                                  suffix: ' 天',
                                  style: tileValueStyle.copyWith(color: c.mint),
                                ),
                                caption: '近 20 周活跃 ${stats.activeDays} 天',
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 16),

                        // 10-Score Rating Distribution Bar Chart
                        KomaCard(
                          padding: const EdgeInsets.all(15),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    '10 档评分分布',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleSmall
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  const Spacer(),
                                  Text(
                                    stats.ratedCount > 0
                                        ? '基于 ${stats.ratedCount} 条个人评分'
                                        : stats.isGuestScoreFallback
                                            ? '访客预览 · 1分 → 10分'
                                            : '暂无个人评分',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: c.inkMuted,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              if (!hasScoreData)
                                Container(
                                  height: 92,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: c.surfaceSubtle,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: c.border,
                                      width: 0.7,
                                    ),
                                  ),
                                  child: Text(
                                    '在条目详情中完成个人评分后，此处将精确绘制 1–10 分分布',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: c.inkMuted,
                                    ),
                                  ),
                                )
                              else
                                SizedBox(
                                  height: 116,
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: List.generate(10, (i) {
                                      final count = stats.scoreDistribution[i];
                                      final ratio = count / maxScoreCount;
                                      final isPeak =
                                          count > 0 && count == maxScoreCount;
                                      return Expanded(
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 2.5,
                                          ),
                                          child: Column(
                                            mainAxisAlignment:
                                                MainAxisAlignment.end,
                                            children: [
                                              Text(
                                                count > 0 ? '$count' : '',
                                                style: TextStyle(
                                                  fontSize: 9.5,
                                                  fontWeight: isPeak
                                                      ? FontWeight.w800
                                                      : FontWeight.w500,
                                                  color: isPeak
                                                      ? c.accentDeep
                                                      : c.inkMuted,
                                                  fontFeatures: const [
                                                    FontFeature
                                                        .tabularFigures(),
                                                  ],
                                                ),
                                              ),
                                              const SizedBox(height: 4),
                                              AnimatedContainer(
                                                duration: const Duration(
                                                  milliseconds: 420,
                                                ),
                                                curve: Curves.easeOutCubic,
                                                height: (ratio * 74).clamp(
                                                  count > 0 ? 8.0 : 4.0,
                                                  74.0,
                                                ),
                                                decoration: BoxDecoration(
                                                  borderRadius:
                                                      BorderRadius.circular(5),
                                                  gradient: LinearGradient(
                                                    begin:
                                                        Alignment.bottomCenter,
                                                    end: Alignment.topCenter,
                                                    colors: isPeak
                                                        ? [
                                                            c.accentDeep,
                                                            c.accent,
                                                          ]
                                                        : count > 0
                                                            ? [
                                                                c.accent
                                                                    .withValues(
                                                                  alpha: 0.45,
                                                                ),
                                                                c.accent
                                                                    .withValues(
                                                                  alpha: 0.78,
                                                                ),
                                                              ]
                                                            : [
                                                                c.surfaceSubtle,
                                                                c.surfaceSubtle,
                                                              ],
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(height: 6),
                                              Text(
                                                '${i + 1}',
                                                style: TextStyle(
                                                  fontSize: 10.5,
                                                  fontWeight: isPeak
                                                      ? FontWeight.w700
                                                      : FontWeight.w500,
                                                  color: isPeak
                                                      ? c.ink
                                                      : c.inkMuted,
                                                  fontFeatures: const [
                                                    FontFeature
                                                        .tabularFigures(),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      );
                                    }),
                                  ),
                                ),
                            ],
                          ),
                        ),

                        const SizedBox(height: 14),

                        // Collection Type Breakdown (100% Bangumi-accurate when hasExactCategoryStats)
                        KomaCard(
                          padding: const EdgeInsets.all(15),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    '条目品类构成',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleSmall
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  const Spacer(),
                                  Text(
                                    stats.hasExactCategoryStats
                                        ? '全站精确 · 共 $totalTyped 项'
                                        : '样本 $totalTyped 项',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: c.inkMuted,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(999),
                                child: SizedBox(
                                  height: 9,
                                  child: totalTyped > 0
                                      ? Row(
                                          children: _orderedTypes.map((t) {
                                            final count =
                                                stats.typeBreakdown[t] ?? 0;
                                            if (count <= 0) {
                                              return const SizedBox.shrink();
                                            }
                                            return Expanded(
                                              flex: count,
                                              child: Container(
                                                color: _typeColor(c, t),
                                              ),
                                            );
                                          }).toList(),
                                        )
                                      : ColoredBox(color: c.surfaceSubtle),
                                ),
                              ),
                              const SizedBox(height: 12),
                              ..._orderedTypes.map((t) {
                                final count = stats.typeBreakdown[t] ?? 0;
                                final pct = totalTyped > 0
                                    ? (count / totalTyped) * 100
                                    : 0.0;
                                final tone = _typeColor(c, t);
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 7),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 8,
                                        height: 8,
                                        decoration: BoxDecoration(
                                          color: tone,
                                          borderRadius:
                                              BorderRadius.circular(2.5),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      SizedBox(
                                        width: 48,
                                        child: Text(
                                          t.label,
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: c.ink,
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        child: ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(999),
                                          child: LinearProgressIndicator(
                                            value: totalTyped > 0
                                                ? count / totalTyped
                                                : 0,
                                            minHeight: 5,
                                            backgroundColor: c.surfaceSubtle,
                                            valueColor:
                                                AlwaysStoppedAnimation(tone),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      SizedBox(
                                        width: 72,
                                        child: Text(
                                          '$count (${pct.toStringAsFixed(0)}%)',
                                          textAlign: TextAlign.right,
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: c.inkSecondary,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }),
                            ],
                          ),
                        ),

                        const SizedBox(height: 14),

                        // Monthly Velocity Sparkline
                        KomaCard(
                          padding: const EdgeInsets.all(15),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    '近 6 月点格速率',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleSmall
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  const Spacer(),
                                  Text(
                                    '月度活跃趋势',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: c.inkMuted,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 14),
                              SizedBox(
                                height: 108,
                                width: double.infinity,
                                child: CustomPaint(
                                  painter: _VelocitySparklinePainter(
                                    points: stats.monthlyVelocity,
                                    lineColor: c.epBlue,
                                    fillColor: c.epBlue.withValues(alpha: 0.16),
                                    gridColor: c.border,
                                    labelColor: c.inkMuted,
                                    valueColor: c.ink,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(height: 14),

                        // Top Genre DNA Tag Cloud
                        KomaCard(
                          padding: const EdgeInsets.all(15),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '题材基因 DNA',
                                style: Theme.of(context)
                                    .textTheme
                                    .titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 10),
                              if (stats.topGenres.isEmpty)
                                Text(
                                  '收藏更多带有标签的条目后，将自动生成专属题材画像',
                                  style: Theme.of(context).textTheme.bodySmall,
                                )
                              else
                                Wrap(
                                  spacing: 7,
                                  runSpacing: 7,
                                  children: List.generate(
                                    stats.topGenres.length,
                                    (idx) {
                                      final entry = stats.topGenres[idx];
                                      final tone = idx < 3
                                          ? c.accentDeep
                                          : idx < 6
                                              ? c.epBlue
                                              : null;
                                      return KomaTagPill(
                                        label: entry.key,
                                        count: entry.value,
                                        color: tone,
                                        filled: idx == 0,
                                      );
                                    },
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
            ),
          ),
        );
      },
    );
  }

  String _raterArchetype(double mean, double sd) {
    if (mean <= 0) return '暂未打分';
    if (mean >= 8.2) return '宽容治愈派';
    if (mean <= 6.2) return '严苛审片人';
    if (sd > 1.7) return '鲜明直觉派';
    return '平衡鉴赏家';
  }

  Color _typeColor(KomaColors c, BgmSubjectType t) {
    return switch (t) {
      BgmSubjectType.anime => c.accent,
      BgmSubjectType.book => c.epBlue,
      BgmSubjectType.music => c.mint,
      BgmSubjectType.game => c.amber,
      BgmSubjectType.real => const Color(0xFF9C84DE),
    };
  }
}

class _MiniSummaryStat extends StatelessWidget {
  final String label;
  final int value;
  final Color color;

  const _MiniSummaryStat({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        KomaRollingInt(
          value: value,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: color,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w500,
            color: c.inkMuted,
          ),
        ),
      ],
    );
  }
}

class _AnalyticsBentoTile extends StatelessWidget {
  final String title;
  final Widget valueWidget;
  final String caption;

  const _AnalyticsBentoTile({
    required this.title,
    required this.valueWidget,
    required this.caption,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return KomaCard(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      radius: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: c.inkSecondary,
            ),
          ),
          const SizedBox(height: 5),
          valueWidget,
          const SizedBox(height: 3),
          Text(
            caption,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10.5,
              color: c.inkMuted,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _VelocitySparklinePainter extends CustomPainter {
  final List<({String label, int count})> points;
  final Color lineColor;
  final Color fillColor;
  final Color gridColor;
  final Color labelColor;
  final Color valueColor;

  const _VelocitySparklinePainter({
    required this.points,
    required this.lineColor,
    required this.fillColor,
    required this.gridColor,
    required this.labelColor,
    required this.valueColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;

    const topPad = 18.0;
    const bottomPad = 22.0;
    const sidePad = 16.0;
    final chartH = size.height - topPad - bottomPad;
    final chartW = size.width - sidePad * 2;
    final maxVal =
        points.map((e) => e.count).fold<int>(1, math.max).toDouble();

    // Subtle horizontal guide lines
    final gridPaint = Paint()
      ..color = gridColor.withValues(alpha: 0.7)
      ..strokeWidth = 0.6;
    for (var i = 0; i <= 2; i++) {
      final y = topPad + (chartH / 2) * i;
      canvas.drawLine(
        Offset(sidePad, y),
        Offset(size.width - sidePad, y),
        gridPaint,
      );
    }

    final coords = <Offset>[];
    final step = points.length > 1 ? chartW / (points.length - 1) : 0.0;
    for (var i = 0; i < points.length; i++) {
      final x = sidePad + step * i;
      final normalized = (points[i].count / maxVal).clamp(0.0, 1.0);
      final y = topPad + chartH * (1.0 - normalized);
      coords.add(Offset(x, y));
    }

    final linePath = Path()..moveTo(coords.first.dx, coords.first.dy);
    for (var i = 0; i < coords.length - 1; i++) {
      final curr = coords[i];
      final next = coords[i + 1];
      final ctrlX = (curr.dx + next.dx) / 2;
      linePath.cubicTo(ctrlX, curr.dy, ctrlX, next.dy, next.dx, next.dy);
    }

    final areaPath = Path.from(linePath)
      ..lineTo(coords.last.dx, topPad + chartH)
      ..lineTo(coords.first.dx, topPad + chartH)
      ..close();

    canvas.drawPath(
      areaPath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [fillColor, fillColor.withValues(alpha: 0.0)],
        ).createShader(Rect.fromLTWH(0, topPad, size.width, chartH)),
    );

    canvas.drawPath(
      linePath,
      Paint()
        ..color = lineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    for (var i = 0; i < coords.length; i++) {
      final pt = coords[i];
      canvas.drawCircle(
        pt,
        4.2,
        Paint()..color = lineColor.withValues(alpha: 0.22),
      );
      canvas.drawCircle(pt, 2.7, Paint()..color = lineColor);

      // Count above dot
      final valTp = TextPainter(
        text: TextSpan(
          text: '${points[i].count}',
          style: TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w700,
            color: valueColor,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      valTp.paint(canvas, Offset(pt.dx - valTp.width / 2, pt.dy - 15));

      // Month label below baseline
      final lblTp = TextPainter(
        text: TextSpan(
          text: points[i].label,
          style: TextStyle(fontSize: 10, color: labelColor),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      lblTp.paint(
        canvas,
        Offset(pt.dx - lblTp.width / 2, topPad + chartH + 6),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _VelocitySparklinePainter oldDelegate) =>
      oldDelegate.points != points || oldDelegate.lineColor != lineColor;
}
