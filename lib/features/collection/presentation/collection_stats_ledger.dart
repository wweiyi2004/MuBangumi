import 'package:flutter/material.dart';

import '../../../core/theme/anime_icon.dart';
import '../../../core/insights/collection_insights.dart';
import '../../../core/insights/collection_year_review.dart';
import '../../../widgets/insight_widgets.dart';

class CollectionOverviewLedger extends StatelessWidget {
  const CollectionOverviewLedger({
    super.key,
    required this.name,
    required this.statistics,
    required this.partial,
    required this.onBrowse,
  });

  final String name;
  final CollectionStatistics statistics;
  final bool partial;
  final VoidCallback? onBrowse;

  @override
  Widget build(BuildContext context) {
    final types =
        statistics.bySubjectType.entries
            .where((entry) => entry.value > 0)
            .toList()
          ..sort((a, b) => b.value.compareTo(a.value));
    final personalLine = statistics.total == 0
        ? '从收藏第一部喜欢的作品开始。'
        : types.length == 1
        ? '这里收下了你记录的 ${statistics.total} 部${types.first.key.label}。'
        : '你记录了 ${types.length} 种类型，${types.first.key.label}在其中占了 ${(types.first.value / statistics.total * 100).round()}%。';
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          colors: [
            Theme.of(
              context,
            ).colorScheme.primaryContainer.withValues(alpha: .55),
            Theme.of(context).colorScheme.surfaceContainerLow,
          ],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _LedgerHeading(
            title: '$name 的收藏手账',
            description: personalLine,
            action: TextButton.icon(
              onPressed: onBrowse,
              icon: const AnimeIcon(Icons.view_list_rounded),
              label: const Text('浏览收藏记录'),
            ),
          ),
          const SizedBox(height: 16),
          _CompactLedgerMetrics(
            children: [
              _LedgerMetric(
                label: partial ? '已加载收藏' : '总收藏',
                value: '${statistics.total}',
              ),
              _LedgerMetric(
                label: '留下评分',
                value: '${statistics.ratedTotal}',
                detail: statistics.total == 0
                    ? '等待你的第一笔评价'
                    : '占收藏的 ${(statistics.ratedTotal / statistics.total * 100).round()}%',
              ),
              _LedgerMetric(
                label: '你的平均分',
                value: statistics.ratedTotal == 0
                    ? '—'
                    : statistics.averageRating.toStringAsFixed(1),
                detail: '未评分作品不计入',
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class CollectionAnnualLedger extends StatelessWidget {
  const CollectionAnnualLedger({
    super.key,
    required this.review,
    required this.undatedTotal,
  });

  final CollectionYearReview review;
  final int undatedTotal;

  @override
  Widget build(BuildContext context) {
    final stats = review.statistics;
    final tag = stats.tagCounts.entries.firstOrNull;
    final peaks = review.peakMonths;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          colors: [
            Theme.of(
              context,
            ).colorScheme.primaryContainer.withValues(alpha: .55),
            Theme.of(context).colorScheme.surfaceContainerLow,
          ],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            review.items.isEmpty
                ? '这一年，暂时还没有可回顾的记录。'
                : '${review.items.length} 条收藏更新，分布在 ${review.activeMonths} 个月里。${tag == null ? '' : '常用标签「${tag.key}」。'}',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (stats.ratedTotal > 0)
                Text(
                  '最高 ${review.items.first.rate} 分',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              if (peaks.isNotEmpty)
                Text(
                  peaks.length == 1
                      ? '${peaks.first} 月更新最活跃'
                      : '${peaks.length} 个月并列最活跃',
                ),
            ],
          ),
          const SizedBox(height: 16),
          Tooltip(
            message:
                '按收藏最后更新时间归档，不代表实际观看、游玩或完成日期；修改旧收藏可能改变归属年份。'
                '${undatedTotal == 0 ? '' : '另有 $undatedTotal 条无日期记录，仅计入收藏概览。'}',
            child: Row(
              children: [
                AnimeIcon(
                  Icons.info_outline_rounded,
                  size: 14,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '按收藏最后更新时间归档${undatedTotal == 0 ? '' : ' · $undatedTotal 条无日期记录未归档'}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          _CompactLedgerMetrics(
            children: [
              _LedgerMetric(label: '收藏更新', value: '${stats.total}'),
              _LedgerMetric(label: '其中已评分', value: '${stats.ratedTotal}'),
              _LedgerMetric(
                label: '你的平均分',
                value: stats.ratedTotal == 0
                    ? '—'
                    : stats.averageRating.toStringAsFixed(1),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class CollectionStatsSectionTabs extends StatelessWidget {
  const CollectionStatsSectionTabs({
    super.key,
    required this.labels,
    required this.selected,
    required this.onSelect,
  });

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (var i = 0; i < labels.length; i++)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: Text(labels[i]),
              selected: selected == i,
              onSelected: (_) => onSelect(i),
            ),
          ),
      ],
    ),
  );
}

class _LedgerHeading extends StatelessWidget {
  const _LedgerHeading({
    required this.title,
    required this.description,
    required this.action,
  });
  final String title;
  final String description;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: Theme.of(
            context,
          ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Text(
          description,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth < 600
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [text, const SizedBox(height: 4), action],
            )
          : Row(
              children: [
                Expanded(child: text),
                const SizedBox(width: 20),
                action,
              ],
            ),
    );
  }
}

class _CompactLedgerMetrics extends StatelessWidget {
  const _CompactLedgerMetrics({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (constraints.maxWidth < 225 ||
          MediaQuery.textScalerOf(context).scale(14) > 20) {
        return InsightMetrics(children: children);
      }
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: children[i]),
            ],
          ],
        ),
      );
    },
  );
}

class _LedgerMetric extends StatelessWidget {
  const _LedgerMetric({required this.label, required this.value, this.detail});
  final String label;
  final String value;
  final String? detail;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(0, 10, 6, 12),
    decoration: BoxDecoration(
      border: Border(
        bottom: BorderSide(
          color: Theme.of(
            context,
          ).colorScheme.outlineVariant.withValues(alpha: .6),
        ),
      ),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: Theme.of(
            context,
          ).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        if (detail != null) ...[
          const SizedBox(height: 4),
          Text(
            detail!,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    ),
  );
}
