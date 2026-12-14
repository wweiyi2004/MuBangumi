import '../core/external_link.dart';
import '../core/network/bangumi_endpoints.dart';
import '../core/network/bangumi_support.dart';
import '../core/theme/anime_icon.dart';
import '../core/theme/app_tokens.dart';
import '../models/community_models.dart';
import '../navigation/app_destination.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'app_ui.dart';
import 'mono_collection_button.dart';
import 'subject_widgets.dart';

class MonoProfileHeader extends StatelessWidget {
  const MonoProfileHeader({
    super.key,
    required this.name,
    required this.subtitle,
    required this.imageUrl,
    required this.meta,
    required this.fallbackIcon,
    required this.imageHeight,
    required this.imageRadius,
  });

  final String name;
  final String subtitle;
  final String imageUrl;
  final List<String> meta;
  final IconData fallbackIcon;
  final double imageHeight;
  final BorderRadius imageRadius;

  static const double _imageWidth = 96;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: imageRadius,
              child: SizedBox(
                width: _imageWidth,
                height: imageHeight,
                child: imageUrl.isEmpty
                    ? ColoredBox(
                        color: scheme.surfaceContainerHighest,
                        child: AnimeIcon(fallbackIcon, size: 40),
                      )
                    : CachedNetworkImage(
                        imageUrl: BangumiEndpoints.imageUrl(imageUrl),
                        fit: BoxFit.cover,
                        memCacheWidth: (_imageWidth * 2).round(),
                        memCacheHeight: (imageHeight * 2).round(),
                        errorWidget: (_, _, _) => ColoredBox(
                          color: scheme.surfaceContainerHighest,
                          child: const AnimeIcon(Icons.broken_image_outlined),
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, style: Theme.of(context).textTheme.headlineSmall),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  ],
                  if (meta.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final item in meta)
                          Chip(
                            label: Text(item),
                            visualDensity: VisualDensity.compact,
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class MonoThumb extends StatelessWidget {
  const MonoThumb({
    super.key,
    required this.url,
    this.round = false,
    this.roundFallbackIcon = Icons.person_rounded,
  });

  final String url;
  final bool round;
  final IconData roundFallbackIcon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final child = url.isEmpty
        ? ColoredBox(
            color: scheme.surfaceContainerHighest,
            child: AnimeIcon(
              round ? roundFallbackIcon : Icons.movie_filter_outlined,
              size: 20,
            ),
          )
        : CachedNetworkImage(
            imageUrl: BangumiEndpoints.imageUrl(url),
            fit: BoxFit.cover,
            memCacheWidth: 96,
            memCacheHeight: 96,
            errorWidget: (_, _, _) => ColoredBox(
              color: scheme.surfaceContainerHighest,
              child: const AnimeIcon(Icons.broken_image_outlined, size: 18),
            ),
          );
    if (round) {
      return CircleAvatar(
        radius: 22,
        backgroundColor: scheme.surfaceContainerHighest,
        child: ClipOval(child: SizedBox(width: 44, height: 44, child: child)),
      );
    }
    return ClipRRect(
      borderRadius: AppRadius.small,
      child: SizedBox(width: 44, height: 60, child: child),
    );
  }
}

/// Shared scaffold for character and person detail pages.
class MonoDetailScaffold extends StatelessWidget {
  const MonoDetailScaffold({
    super.key,
    required this.title,
    required this.id,
    required this.targetKind,
    required this.topicKind,
    required this.rakuenSegment,
    required this.webSegment,
    required this.topicTooltip,
    required this.errorTitle,
    required this.loading,
    required this.hasDetail,
    required this.error,
    required this.onRefresh,
    required this.onCollectionCountChanged,
    required this.children,
  });

  final String title;
  final int id;
  final CommunityTimelineTargetKind targetKind;
  final CommunityTopicKind topicKind;
  final String rakuenSegment;
  final String webSegment;
  final String topicTooltip;
  final String errorTitle;
  final bool loading;
  final bool hasDetail;
  final String? error;
  final Future<void> Function() onRefresh;
  final ValueChanged<int> onCollectionCountChanged;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(title),
      actions: [
        MonoCollectionButton(
          kind: targetKind,
          id: id,
          onChanged: (value) => onCollectionCountChanged(value.count),
        ),
        IconButton(
          tooltip: topicTooltip,
          icon: const AnimeIcon(Icons.forum_outlined),
          onPressed: () => pushPage(
            context,
            TopicRoute(
              topic: CommunityTopic(
                id: id,
                kind: topicKind,
                title: title,
                url: 'https://bgm.tv/rakuen/topic/$rakuenSegment/$id',
                webUrl: 'https://bgm.tv/$webSegment/$id',
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: '在 Bangumi 打开',
          onPressed: () =>
              launchExternalLink(Uri.parse('https://bgm.tv/$webSegment/$id')),
          icon: const AnimeIcon(Icons.open_in_new_rounded),
        ),
      ],
    ),
    body: RefreshIndicator(
      onRefresh: onRefresh,
      child: loading && !hasDetail
          ? const ScrollableLoadingView()
          : error != null && !hasDetail
          ? ScrollableErrorView(
              title: errorTitle,
              message: error!,
              onRetry: onRefresh,
            )
          : ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                MediaQuery.sizeOf(context).width < 420 ? 12 : 16,
                12,
                MediaQuery.sizeOf(context).width < 420 ? 12 : 16,
                40,
              ),
              children: children,
            ),
    ),
  );
}

List<Widget> buildMonoSummarySection(BuildContext context, String? summary) {
  if (summary == null || summary.isEmpty) return const [];
  return [
    const SizedBox(height: 18),
    Text('简介', style: Theme.of(context).textTheme.titleLarge),
    const SizedBox(height: 8),
    Text(
      summary.replaceAll('\r\n', '\n'),
      style: Theme.of(context).textTheme.bodyLarge,
    ),
  ];
}

List<Widget> buildMonoSubjectsSection(
  BuildContext context, {
  required String heading,
  required String emptyTitle,
  required String emptyMessage,
  required List<MonoLinkedSubject> subjects,
  required int limit,
  required ValueChanged<MonoLinkedSubject> onTap,
}) => [
  const SizedBox(height: 22),
  Text(heading, style: Theme.of(context).textTheme.titleLarge),
  const SizedBox(height: 8),
  if (subjects.isEmpty)
    EmptyState(
      icon: Icons.movie_filter_outlined,
      title: emptyTitle,
      message: emptyMessage,
    )
  else
    for (final subject in subjects.take(limit))
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: MonoThumb(url: subject.imageUrl),
        title: Text(subject.displayName),
        subtitle: Text(
          [
            subject.type.label,
            if (subject.staff.isNotEmpty) subject.staff,
          ].join(' · '),
        ),
        trailing: const AnimeIcon(Icons.chevron_right_rounded),
        onTap: () => onTap(subject),
      ),
];
