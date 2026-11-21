import 'package:flutter/material.dart';

import '../../../core/insights/collection_insights.dart';
import '../../../core/theme/anime_icon.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../models/bangumi_models.dart';
import '../../../widgets/subject_widgets.dart';

String collectionStatsStatusLabel(CollectionType type) => switch (type) {
  CollectionType.wish => '待体验',
  CollectionType.done => '已完成',
  CollectionType.doing => '进行中',
  CollectionType.onHold => '搁置',
  CollectionType.dropped => '已放弃',
};

class CollectionStatsComposition extends StatelessWidget {
  const CollectionStatsComposition({
    super.key,
    required this.statistics,
    required this.onType,
    required this.onStatus,
  });
  final CollectionStatistics statistics;
  final ValueChanged<SubjectType> onType;
  final ValueChanged<CollectionType> onStatus;
  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final entry in statistics.bySubjectType.entries)
            if (entry.value > 0)
              _DistributionRow(
                label: entry.key.label,
                count: entry.value,
                total: statistics.total,
                icon: subjectTypeIcon(entry.key),
                onTap: () => onType(entry.key),
              ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Divider(),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final entry in statistics.byCollectionType.entries)
                if (entry.value > 0)
                  ActionChip(
                    label: Text(
                      '${collectionStatsStatusLabel(entry.key)} · ${entry.value}',
                    ),
                    onPressed: () => onStatus(entry.key),
                  ),
            ],
          ),
        ],
      ),
    ),
  );
}

class CollectionStatsRatings extends StatelessWidget {
  const CollectionStatsRatings({
    super.key,
    required this.statistics,
    required this.onRating,
  });
  final CollectionStatistics statistics;
  final ValueChanged<int> onRating;
  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        children: [
          if (statistics.ratedTotal == 0)
            const Text('还没有评分。遇到喜欢的作品时，留下你的感受吧。')
          else ...[
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '评分中位数 ${statistics.medianRating!.toStringAsFixed(1)} · 共 ${statistics.ratedTotal} 条评分',
              ),
            ),
            const SizedBox(height: 12),
            _RatingChart(
              counts: statistics.ratingDistribution,
              onRating: onRating,
            ),
          ],
          if (statistics.total > statistics.ratedTotal)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => onRating(0),
                child: Text(
                  '未评分 ${statistics.total - statistics.ratedTotal} 条 · 查看',
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class _RatingChart extends StatelessWidget {
  const _RatingChart({required this.counts, required this.onRating});
  final Map<int, int> counts;
  final ValueChanged<int> onRating;

  @override
  Widget build(BuildContext context) {
    final peak = counts.values.fold(1, (a, b) => a > b ? a : b);
    final scheme = Theme.of(context).colorScheme;
    final labelHeight = MediaQuery.textScalerOf(context).scale(12) * 1.6;
    return LayoutBuilder(
      builder: (context, constraints) {
        final minWidth =
            (MediaQuery.textScalerOf(context).scale(12) * 1.5 + 6) * 10;
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: constraints.maxWidth < minWidth
                ? minWidth
                : constraints.maxWidth,
            height: 108 + labelHeight * 2,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var rating = 1; rating <= 10; rating++)
                  Expanded(
                    child: Tooltip(
                      message: '$rating 分 · ${counts[rating]} 条收藏',
                      child: Semantics(
                        label: '$rating 分，${counts[rating]} 条收藏',
                        button: counts[rating]! > 0,
                        child: InkWell(
                          onTap: counts[rating] == 0
                              ? null
                              : () => onRating(rating),
                          borderRadius: AppRadius.small,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 3),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                SizedBox(
                                  height: labelHeight,
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      counts[rating] == 0
                                          ? ''
                                          : '${counts[rating]}',
                                      style: Theme.of(
                                        context,
                                      ).textTheme.labelSmall,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Container(
                                  height: counts[rating] == 0
                                      ? 2
                                      : 8 + 80 * counts[rating]! / peak,
                                  decoration: BoxDecoration(
                                    color: counts[rating] == 0
                                        ? scheme.outlineVariant
                                        : rating >= 8
                                        ? scheme.primary
                                        : scheme.primary.withValues(alpha: .45),
                                    borderRadius: AppRadius.bar,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                SizedBox(
                                  height: labelHeight,
                                  child: Text(
                                    '$rating',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.labelSmall,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _DistributionRow extends StatelessWidget {
  const _DistributionRow({
    required this.label,
    required this.count,
    required this.total,
    this.icon,
    this.onTap,
  });
  final String label;
  final int count;
  final int total;
  final IconData? icon;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: AppRadius.small,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        children: [
          Row(
            children: [
              if (icon != null) ...[
                AnimeIcon(icon, size: 16),
                const SizedBox(width: 6),
              ],
              Expanded(child: Text(label)),
              Text(
                '$count · ${total == 0 ? 0 : (count / total * 100).round()}%',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              if (onTap != null)
                const AnimeIcon(Icons.chevron_right_rounded, size: 18),
            ],
          ),
          const SizedBox(height: 6),
          LinearProgressIndicator(
            value: total == 0 ? 0 : count / total,
            minHeight: 6,
            borderRadius: AppRadius.small,
            backgroundColor: Theme.of(
              context,
            ).colorScheme.surfaceContainerHighest,
          ),
        ],
      ),
    ),
  );
}
