import 'package:flutter/material.dart';

import '../../../core/format/date_format.dart';
import '../../../core/insights/collection_insights.dart';
import '../../../core/insights/collection_year_review.dart';
import '../../../core/theme/anime_icon.dart';
import '../../../models/bangumi_models.dart';
import '../../../widgets/insight_widgets.dart';
import '../../../widgets/readable_subject_title.dart';
import '../../../widgets/subject_widgets.dart';

class CollectionStatsMemoryPreview extends StatelessWidget {
  const CollectionStatsMemoryPreview({
    super.key,
    required this.items,
    required this.year,
    required this.month,
    required this.order,
    required this.onOrderChanged,
    required this.onClearMonth,
    required this.onBrowse,
    required this.onOpenSubject,
  });

  final List<UserCollection> items;
  final int? year;
  final int? month;
  final CollectionMemoryOrder order;
  final ValueChanged<CollectionMemoryOrder> onOrderChanged;
  final VoidCallback onClearMonth;
  final void Function(String title, Iterable<UserCollection> items) onBrowse;
  final void Function(BuildContext context, Subject subject) onOpenSubject;

  @override
  Widget build(BuildContext context) => InsightSection(
    title: month == null ? '你的评分与收藏片段' : '$month 月的收藏片段',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DropdownButton<CollectionMemoryOrder>(
              borderRadius: BorderRadius.circular(16),
              dropdownColor: Theme.of(context).colorScheme.surface,
              value: order,
              items: [
                for (final order in CollectionMemoryOrder.values)
                  DropdownMenuItem(value: order, child: Text(order.label)),
              ],
              onChanged: (order) {
                if (order != null) onOrderChanged(order);
              },
            ),
            TextButton.icon(
              onPressed: items.isEmpty
                  ? null
                  : () => onBrowse(
                      '$year 年${month == null ? '' : ' $month 月'}的收藏',
                      items,
                    ),
              icon: const AnimeIcon(Icons.search_rounded),
              label: Text('查看全部 ${items.length} 条'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (month != null)
          Align(
            alignment: Alignment.centerLeft,
            child: ActionChip(
              label: const Text('查看全年'),
              avatar: const AnimeIcon(Icons.close_rounded, size: 16),
              onPressed: onClearMonth,
            ),
          ),
        if (items.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Text('这个月没有收藏更新记录。'),
          ),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns =
                constraints.maxWidth >= 760 &&
                    MediaQuery.textScalerOf(context).scale(14) < 22
                ? 2
                : 1;
            return Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                for (final item in items.take(3))
                  SizedBox(
                    width:
                        (constraints.maxWidth - (columns - 1) * 14) / columns,
                    child: CollectionStatsMemoryCard(
                      item: item,
                      onTap: () => onOpenSubject(context, item.subject),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 10),
        if (items.length > 3)
          Text(
            '预览 3 条 · 点击「查看全部」继续浏览和搜索',
            style: Theme.of(context).textTheme.bodySmall,
          ),
      ],
    ),
  );
}

class CollectionStatsMemoryCard extends StatelessWidget {
  const CollectionStatsMemoryCard({
    super.key,
    required this.item,
    required this.onTap,
    this.showFullComment = false,
  });
  final UserCollection item;
  final VoidCallback onTap;
  final bool showFullComment;
  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SubjectCover(
              subject: item.subject,
              width: 62,
              height: 88,
              borderRadius: 10,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ReadableSubjectTitle(
                    item.subject.displayName,
                    maxLines: 2,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      Text(
                        CollectionStatistics.isRated(item)
                            ? '你评 ${item.rate} 分'
                            : '还未评分',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        item.type.labelFor(item.subject.type),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    item.updatedAt == null
                        ? '更新时间未知'
                        : '${formatDate(item.updatedAt!.toLocal(), separator: '.')} 更新',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (item.comment.trim().isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      '“${item.comment.trim()}”',
                      maxLines: showFullComment ? null : 2,
                      overflow: showFullComment
                          ? TextOverflow.visible
                          : TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
