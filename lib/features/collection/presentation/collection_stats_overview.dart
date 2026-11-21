import 'package:flutter/material.dart';

import '../../../core/insights/collection_insights.dart';
import '../../../core/theme/anime_icon.dart';
import '../../../models/bangumi_models.dart';
import '../../../widgets/insight_widgets.dart';
import 'collection_stats_charts.dart';
import 'collection_stats_ledger.dart';

// Keep these as direct children of the page's scrollable.
List<Widget> collectionOverviewSections({
  required String name,
  required CollectionStatistics statistics,
  required List<UserCollection> items,
  required SubjectType? subjectType,
  required bool partial,
  required int section,
  required ValueChanged<int> onSectionChanged,
  required void Function(String title, Iterable<UserCollection> items) onBrowse,
}) {
  final tags = statistics.tagCounts.entries;
  return [
    CollectionOverviewLedger(
      name: name,
      statistics: statistics,
      partial: partial,
      onBrowse: items.isEmpty ? null : () => onBrowse('全部收藏', items),
    ),
    const SizedBox(height: 16),
    Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        ActionChip(
          avatar: const AnimeIcon(Icons.task_alt_rounded, size: 18),
          label: Text('当前已完成 ${statistics.completedTotal}'),
          onPressed: () => onBrowse(
            '当前已完成',
            items.where((item) => item.type == CollectionType.done),
          ),
        ),
        ActionChip(
          avatar: const AnimeIcon(Icons.favorite_border_rounded, size: 18),
          label: Text('高分收藏 ${statistics.highRatedTotal}'),
          onPressed: () => onBrowse(
            '高分收藏 · 8–10 分',
            items.where(
              (item) => CollectionStatistics.isRated(item) && item.rate >= 8,
            ),
          ),
        ),
        ActionChip(
          avatar: const AnimeIcon(Icons.edit_note_rounded, size: 18),
          label: Text('留下短评 ${statistics.commentedTotal}'),
          onPressed: () => onBrowse(
            '留下短评的收藏',
            items.where((item) => item.comment.trim().isNotEmpty),
          ),
        ),
      ],
    ),
    if (items.isEmpty)
      const InsightSection(
        title: '慢慢积累你的喜好',
        child: Text('收藏、评分和标签，会让这里逐渐成为你的作品地图。'),
      )
    else ...[
      const SizedBox(height: 16),
      CollectionStatsSectionTabs(
        labels: const ['收藏分布', '评分习惯', '喜好标签'],
        selected: section,
        onSelect: onSectionChanged,
      ),
      LayoutBuilder(
        builder: (context, constraints) {
          final composition = InsightSection(
            title: '收藏的不同侧面',
            subtitle: '点击类型或状态，查看对应作品',
            child: CollectionStatsComposition(
              statistics: statistics,
              onType: (type) => onBrowse(
                type.label,
                items.where((item) => item.subject.type == type),
              ),
              onStatus: (type) => onBrowse(
                subjectType == null
                    ? collectionStatsStatusLabel(type)
                    : type.labelFor(subjectType),
                items.where((item) => item.type == type),
              ),
            ),
          );
          final ratings = InsightSection(
            title: '你的评分习惯',
            subtitle: '点击分数，重温当时的评价',
            child: CollectionStatsRatings(
              statistics: statistics,
              onRating: (rating) => onBrowse(
                rating == 0 ? '未评分的收藏' : '你评 $rating 分',
                items.where(
                  (item) => rating == 0
                      ? !CollectionStatistics.isRated(item)
                      : item.rate == rating,
                ),
              ),
            ),
          );
          final tagSection = tags.isEmpty
              ? const SizedBox.shrink()
              : InsightSection(
                  title: '你常用的标签',
                  subtitle: '「${tags.first.key}」出现在 ${tags.first.value} 条收藏中',
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final entry in tags.take(12))
                        ActionChip(
                          label: Text('${entry.key} · ${entry.value}'),
                          onPressed: () => onBrowse(
                            '标签 · ${entry.key}',
                            items.where(
                              (item) => item.tags.any(
                                (tag) => tag.trim() == entry.key,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                );
          return switch (section) {
            0 => composition,
            1 => ratings,
            _ =>
              tags.isEmpty
                  ? const InsightSection(
                      title: '你常用的标签',
                      child: Text('为收藏添加标签，在这里发现自己的喜好。'),
                    )
                  : tagSection,
          };
        },
      ),
    ],
  ];
}
