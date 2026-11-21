import 'package:flutter/material.dart';

import '../../../core/layout/app_layout.dart';
import '../../../core/theme/anime_icon.dart';
import '../../../models/bangumi_models.dart';
import '../../../models/library_batch.dart';
import '../../../state/subject_view_controller.dart';
import '../../../widgets/collection_sync_status.dart';
import '../../../widgets/subject_view_menu.dart';

class LibraryHeader extends StatelessWidget {
  const LibraryHeader({
    super.key,
    required this.phone,
    required this.pagePad,
    required this.showTitle,
    required this.view,
    required this.selectionMode,
    required this.visibleCount,
    required this.typedCount,
    required this.totalCount,
    required this.isLoadingCollections,
    required this.filters,
    required this.onViewChanged,
    required this.onOpenIndexes,
    required this.onOpenStatistics,
    required this.onToggleSelection,
  });

  final bool phone;
  final double pagePad;
  final bool showTitle;
  final SubjectView view;
  final bool selectionMode;
  final int visibleCount;
  final int typedCount;
  final int totalCount;
  final bool isLoadingCollections;
  final List<Widget> filters;
  final ValueChanged<SubjectView> onViewChanged;
  final VoidCallback onOpenIndexes;
  final VoidCallback onOpenStatistics;
  final VoidCallback? onToggleSelection;

  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: EdgeInsets.fromLTRB(
      pagePad,
      phone ? 8 : AppLayout.pageTopPadding(context),
      pagePad,
      0,
    ),
    sliver: SliverToBoxAdapter(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1220),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _LibraryHeader(
                phone: phone,
                title: showTitle
                    ? Text(
                        '我的收藏',
                        style: phone
                            ? Theme.of(context).textTheme.titleLarge
                            : AppLayout.pageTitleStyle(context),
                      )
                    : null,
                actions: [
                  SubjectViewMenu(value: view, onChanged: onViewChanged),
                  if (showTitle)
                    TextButton.icon(
                      onPressed: onOpenIndexes,
                      icon: phone && MediaQuery.sizeOf(context).width < 400
                          ? null
                          : const AnimeIcon(Icons.view_list_rounded, size: 18),
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('番剧单', maxLines: 1),
                      ),
                    ),
                  if (showTitle)
                    TextButton.icon(
                      onPressed: onOpenStatistics,
                      icon: phone && MediaQuery.sizeOf(context).width < 400
                          ? null
                          : const AnimeIcon(Icons.insights_outlined, size: 18),
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('统计与回顾', maxLines: 1),
                      ),
                    ),
                  TextButton.icon(
                    key: const ValueKey('library-selection-toggle'),
                    onPressed: onToggleSelection,
                    icon: phone && MediaQuery.sizeOf(context).width < 400
                        ? null
                        : const AnimeIcon(Icons.checklist_rounded, size: 18),
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(selectionMode ? '结束多选' : '批量整理', maxLines: 1),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                phone
                    ? '找到 $visibleCount 部'
                          '${isLoadingCollections ? ' · 同步中' : ''}'
                    : '找到 $visibleCount 部 · '
                          '当前类型 $typedCount 部 · '
                          '全部 $totalCount 部'
                          '${isLoadingCollections ? ' · 同步中' : ''}',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontSize: phone ? 13 : null,
                ),
              ),
              const CollectionSyncStatus(),
              if (isLoadingCollections && totalCount == 0) ...[
                const SizedBox(height: 10),
                const LinearProgressIndicator(minHeight: 3),
              ],
              SizedBox(height: phone ? 8 : 24),
              ...filters,
            ],
          ),
        ),
      ),
    ),
  );
}

class _LibraryHeader extends StatelessWidget {
  const _LibraryHeader({
    required this.phone,
    required this.title,
    required this.actions,
  });
  final bool phone;
  final Widget? title;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) {
    if (!phone) {
      return Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [?title, ...actions],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null) ...[title!, const SizedBox(height: 6)],
        LayoutBuilder(
          builder: (context, box) {
            final iconSpace = MediaQuery.sizeOf(context).width < 400 ? 0 : 26;
            final cell =
                (box.maxWidth - (actions.length - 1) * 6) / actions.length;
            final scale = ((cell - 12 - iconSpace) / 70).clamp(1.0, 1.8);
            return MediaQuery.withClampedTextScaling(
              maxScaleFactor: scale,
              child: TextButtonTheme(
                data: TextButtonThemeData(
                  style: TextButton.styleFrom(
                    textStyle: Theme.of(
                      context,
                    ).textTheme.labelLarge?.copyWith(fontSize: 14),
                    minimumSize: const Size(0, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    backgroundColor: Theme.of(
                      context,
                    ).colorScheme.surfaceContainerLow,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    for (var i = 0; i < actions.length; i++) ...[
                      if (i > 0) const SizedBox(width: 6),
                      Expanded(child: actions[i]),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class LibraryBatchToolbar extends StatelessWidget {
  const LibraryBatchToolbar({
    super.key,
    required this.visible,
    required this.selected,
    required this.canBatch,
    required this.onExit,
    required this.onClear,
    required this.onToggleVisible,
    required this.onOpenBatch,
  });

  final List<UserCollection> visible;
  final Set<int> selected;
  final bool canBatch;
  final VoidCallback onExit;
  final VoidCallback onClear;
  final void Function(Set<int> visibleIds, bool allVisible) onToggleVisible;
  final ValueChanged<LibraryBatchKind> onOpenBatch;

  @override
  Widget build(BuildContext context) {
    final visibleIds = visible.map((item) => item.subjectId).toSet();
    final outside = selected.difference(visibleIds).length;
    final allVisible =
        visibleIds.isNotEmpty && selected.containsAll(visibleIds);
    return SafeArea(
      top: false,
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '已选 ${selected.length} 部${outside > 0 ? ' · $outside 部在当前筛选外' : ''}',
                      key: const ValueKey('library-selected-count'),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  TextButton(onPressed: onExit, child: const Text('退出多选')),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  FilledButton(
                    onPressed: (selected.isEmpty || !canBatch)
                        ? null
                        : () => onOpenBatch(LibraryBatchKind.collection),
                    child: const Text('改状态'),
                  ),
                  FilledButton(
                    onPressed: (selected.isEmpty || !canBatch)
                        ? null
                        : () => onOpenBatch(LibraryBatchKind.schedule),
                    child: const Text('加入新番表'),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: visibleIds.isEmpty
                        ? null
                        : () => onToggleVisible(visibleIds, allVisible),
                    child: Text(allVisible ? '取消当前选择' : '全选当前结果'),
                  ),
                  TextButton(
                    onPressed: selected.isEmpty ? null : onClear,
                    child: const Text('清空选择'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
