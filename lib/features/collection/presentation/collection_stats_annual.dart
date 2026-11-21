import 'package:flutter/material.dart';

import '../../../core/insights/collection_insights.dart';
import '../../../core/insights/collection_year_review.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../models/bangumi_models.dart';
import '../../../widgets/insight_widgets.dart';
import 'collection_stats_ledger.dart';
import 'collection_stats_memories.dart';

// Keep these as direct children of the page's scrollable.
List<Widget> collectionAnnualSections({
  required CollectionYearReview review,
  required int undatedTotal,
  required int? year,
  required int? month,
  required int section,
  required CollectionMemoryOrder order,
  required ValueChanged<int> onSectionChanged,
  required ValueChanged<int> onMonthSelected,
  required ValueChanged<CollectionMemoryOrder> onOrderChanged,
  required VoidCallback onClearMonth,
  required void Function(String title, Iterable<UserCollection> items) onBrowse,
  required void Function(BuildContext context, Subject subject) onOpenSubject,
}) {
  final stats = review.statistics;
  final selected = collectionMemories(review.forMonth(month), order: order);
  return [
    CollectionAnnualLedger(review: review, undatedTotal: undatedTotal),
    if (review.items.isNotEmpty) ...[
      Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ActionChip(
              label: Text('当前已完成 ${stats.completedTotal}'),
              onPressed: () => onBrowse(
                '$year 年 · 当前已完成',
                review.items.where((item) => item.type == CollectionType.done),
              ),
            ),
            ActionChip(
              label: Text('高分收藏 ${stats.highRatedTotal}'),
              onPressed: () => onBrowse(
                '$year 年 · 8–10 分',
                review.items.where(
                  (item) =>
                      CollectionStatistics.isRated(item) && item.rate >= 8,
                ),
              ),
            ),
            ActionChip(
              label: Text('留下短评 ${stats.commentedTotal}'),
              onPressed: () => onBrowse(
                '$year 年 · 短评',
                review.items.where((item) => item.comment.trim().isNotEmpty),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      CollectionStatsSectionTabs(
        labels: const ['月度足迹', '收藏片段'],
        selected: section,
        onSelect: onSectionChanged,
      ),
      if (section == 0)
        InsightSection(
          title: '这一年的记录节奏',
          subtitle: '点击月份，翻看当时更新的收藏',
          child: _MonthActivity(
            counts: review.months,
            selected: month,
            onSelected: onMonthSelected,
          ),
        ),
      if (section == 1)
        CollectionStatsMemoryPreview(
          items: selected,
          year: year,
          month: month,
          order: order,
          onOrderChanged: onOrderChanged,
          onClearMonth: onClearMonth,
          onBrowse: onBrowse,
          onOpenSubject: onOpenSubject,
        ),
    ],
  ];
}

class _MonthActivity extends StatelessWidget {
  const _MonthActivity({
    required this.counts,
    required this.selected,
    required this.onSelected,
  });
  final List<int> counts;
  final int? selected;
  final ValueChanged<int> onSelected;
  @override
  Widget build(BuildContext context) {
    final maxCount = counts.fold<int>(1, (a, b) => a > b ? a : b);
    final scheme = Theme.of(context).colorScheme;
    final labelHeight = MediaQuery.textScalerOf(context).scale(12) * 1.6;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth < 520) {
              final columns = MediaQuery.textScalerOf(context).scale(12) > 20
                  ? 3
                  : 4;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var i = 0; i < 12; i++)
                    SizedBox(
                      width:
                          (constraints.maxWidth - (columns - 1) * 8) / columns,
                      child: Tooltip(
                        message: '${i + 1}月 · ${counts[i]} 条更新',
                        child: Semantics(
                          button: true,
                          selected: selected == i + 1,
                          child: InkWell(
                            onTap: () => onSelected(i + 1),
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                vertical: 10,
                                horizontal: 4,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(12),
                                color: counts[i] > 0
                                    ? scheme.primaryContainer.withValues(
                                        alpha: .3 + .5 * counts[i] / maxCount,
                                      )
                                    : scheme.surfaceContainerLow,
                              ),
                              child: Column(
                                children: [
                                  Text(
                                    '${i + 1}月',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.labelMedium,
                                  ),
                                  Text(
                                    '${counts[i]} 条',
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(
                                          color: scheme.onSurfaceVariant,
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
              );
            }
            final minWidth =
                (MediaQuery.textScalerOf(context).scale(11) * 2 + 6) * 12;
            final width = constraints.maxWidth > minWidth
                ? constraints.maxWidth
                : minWidth;
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: width,
                height: 116 + labelHeight * 2,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (var i = 0; i < 12; i++)
                      Expanded(
                        child: Semantics(
                          button: true,
                          selected: selected == i + 1,
                          label: '${i + 1}月，${counts[i]}条更新',
                          child: InkWell(
                            onTap: () => onSelected(i + 1),
                            borderRadius: AppRadius.small,
                            child: Tooltip(
                              message: '${i + 1}月 · ${counts[i]} 条更新',
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 3,
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    SizedBox(
                                      height: labelHeight,
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          counts[i] == 0 ? '' : '${counts[i]}',
                                          style: Theme.of(
                                            context,
                                          ).textTheme.labelSmall,
                                        ),
                                      ),
                                    ),
                                    Container(
                                      height: 4 + 88 * counts[i] / maxCount,
                                      decoration: BoxDecoration(
                                        color: counts[i] == 0
                                            ? scheme.outlineVariant.withValues(
                                                alpha: .4,
                                              )
                                            : selected == i + 1
                                            ? scheme.primary
                                            : scheme.primary.withValues(
                                                alpha: selected == null
                                                    ? .55
                                                    : .2,
                                              ),
                                        borderRadius: AppRadius.bar,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    SizedBox(
                                      height: labelHeight,
                                      child: Text(
                                        '${i + 1}月',
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall
                                            ?.copyWith(
                                              fontWeight: selected == i + 1
                                                  ? FontWeight.w800
                                                  : null,
                                            ),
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
        ),
      ),
    );
  }
}
