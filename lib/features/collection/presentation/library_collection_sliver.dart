import 'package:flutter/material.dart';

import '../../../models/bangumi_models.dart';
import '../../../widgets/subject_widgets.dart';

class LibraryCollectionSliver extends StatelessWidget {
  const LibraryCollectionSliver({
    super.key,
    required this.items,
    required this.pagePad,
    required this.columns,
    required this.poster,
    required this.selectionMode,
    required this.selected,
    required this.showTypeBadge,
    required this.updating,
    required this.onToggleSelection,
    required this.onOpenSubject,
    required this.onEpisodeGrid,
    required this.onMarkNext,
  });

  final List<UserCollection> items;
  final double pagePad;
  final int columns;
  final bool poster;
  final bool selectionMode;
  final Set<int> selected;
  final bool showTypeBadge;
  final Set<int> updating;
  final ValueChanged<int> onToggleSelection;
  final void Function(BuildContext context, Subject subject) onOpenSubject;
  final void Function(BuildContext context, UserCollection collection)
  onEpisodeGrid;
  final ValueChanged<UserCollection> onMarkNext;

  @override
  Widget build(BuildContext context) => items.isEmpty
      ? const SliverFillRemaining(
          hasScrollBody: false,
          child: Padding(
            padding: EdgeInsets.all(24),
            child: EmptyState(
              scene: ProjectionScene.collection,
              icon: Icons.filter_alt_off_outlined,
              title: '没有符合条件的收藏',
              message: '换个类型、分类、搜索词或清除筛选条件试试看。',
            ),
          ),
        )
      : SliverPadding(
          padding: EdgeInsets.fromLTRB(pagePad, 0, pagePad, 60),
          sliver: SliverLayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.crossAxisExtent;
              final contentWidth = width > 1220 ? 1220.0 : width;
              final side = (width - contentWidth) / 2;
              return SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: side > 0 ? side : 0),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisExtent: poster
                        ? subjectPosterItemHeight(
                            contentWidth,
                            columns,
                            spacing: 14,
                            textScaler: MediaQuery.textScalerOf(context),
                          )
                        : subjectTileHeight(context),
                    mainAxisSpacing: 14,
                    crossAxisSpacing: 14,
                  ),
                  delegate: SliverChildBuilderDelegate((context, index) {
                    final collection = items[index];
                    final supportsEpisodes =
                        collection.subject.type.hasEpisodes;
                    if (poster) {
                      return SubjectPosterCard(
                        key: ValueKey(
                          'library-subject-${collection.subjectId}',
                        ),
                        subject: collection.subject,
                        collection: collection,
                        busy: updating.contains(collection.subjectId),
                        onTap: () => onOpenSubject(context, collection.subject),
                        onNextEpisode:
                            supportsEpisodes &&
                                collection.type == CollectionType.doing
                            ? () => onMarkNext(collection)
                            : null,
                        onEpisodeGrid: supportsEpisodes
                            ? () => onEpisodeGrid(context, collection)
                            : null,
                      );
                    }
                    return SubjectTile(
                      key: ValueKey('library-subject-${collection.subjectId}'),
                      selected: selectionMode
                          ? selected.contains(collection.subjectId)
                          : null,
                      onSelectionChanged: selectionMode
                          ? () => onToggleSelection(collection.subjectId)
                          : null,
                      subject: collection.subject,
                      collection: collection,
                      showTypeBadge: showTypeBadge,
                      busy: updating.contains(collection.subjectId),
                      onTap: selectionMode
                          ? () => onToggleSelection(collection.subjectId)
                          : () => onOpenSubject(context, collection.subject),
                      onEpisodeGrid: supportsEpisodes && !selectionMode
                          ? () => onEpisodeGrid(context, collection)
                          : null,
                      onNextEpisode:
                          supportsEpisodes &&
                              !selectionMode &&
                              collection.type == CollectionType.doing
                          ? () => onMarkNext(collection)
                          : null,
                    );
                  }, childCount: items.length),
                ),
              );
            },
          ),
        );
}
