import 'package:flutter/material.dart';

import '../../../core/theme/anime_icon.dart';
import '../../../models/bangumi_models.dart';
import '../../../widgets/subject_widgets.dart';
import '../domain/library_filtering.dart';

List<Widget> buildLibraryFilterControls(
  BuildContext context, {
  required bool phone,
  required TextEditingController queryController,
  required SubjectType? subjectType,
  required CollectionType? collectionType,
  required LibraryProgressFilter progress,
  required LibrarySort sort,
  required int minimumRating,
  required ValueChanged<String> onQueryChanged,
  required ValueChanged<SubjectType?> onSubjectTypeChanged,
  required ValueChanged<CollectionType?> onCollectionTypeChanged,
  required VoidCallback onShowFilters,
  required VoidCallback onResetFilters,
}) {
  final activeFilters = libraryActiveFilterCount(progress, sort, minimumRating);
  return [
    Row(
      children: [
        Expanded(
          child: TextField(
            controller: queryController,
            onChanged: onQueryChanged,
            decoration: InputDecoration(
              hintText: '在收藏中搜索',
              isDense: phone,
              prefixIcon: const AnimeIcon(Icons.search_rounded),
            ),
          ),
        ),
        if (phone)
          PopupMenuButton<int>(
            key: const ValueKey('library-status-menu'),
            tooltip: '收藏状态',
            initialValue: collectionType?.value ?? 0,
            icon: const AnimeIcon(Icons.filter_list_rounded),

            onSelected: (value) => onCollectionTypeChanged(
              value == 0
                  ? null
                  : CollectionType.values.firstWhere(
                      (type) => type.value == value,
                    ),
            ),
            itemBuilder: (_) => [
              const PopupMenuItem(value: 0, child: Text('全部状态')),
              for (final type in CollectionType.values)
                PopupMenuItem(
                  value: type.value,
                  child: Text(libraryStatusLabel(type, subjectType)),
                ),
            ],
          ),
        const SizedBox(width: 8),
        Badge.count(
          count: activeFilters,
          isLabelVisible: activeFilters > 0,
          child: phone
              ? IconButton.filledTonal(
                  tooltip: '筛选',
                  onPressed: onShowFilters,
                  icon: const AnimeIcon(Icons.tune_rounded),
                )
              : FilledButton.tonalIcon(
                  onPressed: onShowFilters,
                  icon: const AnimeIcon(Icons.tune_rounded),
                  label: const Text('筛选'),
                ),
        ),
      ],
    ),
    SizedBox(height: phone ? 8 : 16),
    SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          ChoiceChip(
            label: const Text('全部类型'),
            selected: subjectType == null,
            onSelected: (_) => onSubjectTypeChanged(null),
          ),
          const SizedBox(width: 8),
          for (final type in SubjectType.values) ...[
            ChoiceChip(
              avatar: AnimeIcon(subjectTypeIcon(type), size: 16),
              label: Text(type.label),
              selected: subjectType == type,
              onSelected: (_) => onSubjectTypeChanged(type),
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    ),
    if (!phone) ...[
      const SizedBox(height: 12),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            ChoiceChip(
              label: const Text('全部状态'),
              selected: collectionType == null,
              onSelected: (_) => onCollectionTypeChanged(null),
            ),
            const SizedBox(width: 8),
            for (final type in CollectionType.values) ...[
              ChoiceChip(
                label: Text(libraryStatusLabel(type, subjectType)),
                selected: collectionType == type,
                onSelected: (_) => onCollectionTypeChanged(type),
              ),
              const SizedBox(width: 8),
            ],
          ],
        ),
      ),
    ],
    if (phone && collectionType != null)
      Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(
          '状态：${libraryStatusLabel(collectionType, subjectType)}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
    if (activeFilters > 0) ...[
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('已启用：', style: Theme.of(context).textTheme.labelMedium),
          if (progress != LibraryProgressFilter.all)
            Chip(label: Text(libraryProgressLabel(progress))),
          if (minimumRating > 0) Chip(label: Text('个人评分 ≥ $minimumRating')),
          if (sort != LibrarySort.updated)
            Chip(label: Text(librarySortLabel(sort))),
          TextButton(onPressed: onResetFilters, child: const Text('清除')),
        ],
      ),
    ],
    SizedBox(height: phone ? 10 : 18),
  ];
}

Future<void> showLibraryFilters(
  BuildContext context, {
  required LibraryProgressFilter initialProgress,
  required LibrarySort initialSort,
  required int initialMinimumRating,
  required void Function(
    LibraryProgressFilter progress,
    LibrarySort sort,
    int minimumRating,
  )
  onApply,
}) async {
  var progress = initialProgress;
  var sort = initialSort;
  var minimumRating = initialMinimumRating;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 620),
    builder: (sheetContext) => StatefulBuilder(
      builder: (context, setSheetState) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          24,
          4,
          24,
          24 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('筛选与排序', style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 24),
            Text('进度', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final value in LibraryProgressFilter.values)
                  ChoiceChip(
                    label: Text(libraryProgressLabel(value)),
                    selected: progress == value,
                    onSelected: (_) => setSheetState(() => progress = value),
                  ),
              ],
            ),
            const SizedBox(height: 24),
            Text('最低个人评分', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final value in [0, 6, 7, 8, 9])
                  ChoiceChip(
                    label: Text(value == 0 ? '不限' : '$value 分以上'),
                    selected: minimumRating == value,
                    onSelected: (_) =>
                        setSheetState(() => minimumRating = value),
                  ),
              ],
            ),
            const SizedBox(height: 24),
            Text('排序', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final value in LibrarySort.values)
                  ChoiceChip(
                    label: Text(librarySortLabel(value)),
                    selected: sort == value,
                    onSelected: (_) => setSheetState(() => sort = value),
                  ),
              ],
            ),
            const SizedBox(height: 30),
            Row(
              children: [
                TextButton(
                  onPressed: () => setSheetState(() {
                    progress = LibraryProgressFilter.all;
                    sort = LibrarySort.updated;
                    minimumRating = 0;
                  }),
                  child: const Text('重置'),
                ),
                const Spacer(),
                FilledButton.icon(
                  onPressed: () {
                    onApply(progress, sort, minimumRating);
                    Navigator.pop(sheetContext);
                  },
                  icon: const AnimeIcon(Icons.check_rounded),
                  label: const Text('应用筛选'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
