import 'package:flutter/material.dart';

import '../../../core/theme/anime_icon.dart';
import '../domain/anime_scene_match.dart';

class SceneMatchCard extends StatelessWidget {
  const SceneMatchCard({super.key, required this.match, this.onPickAgain});

  final AnimeSceneMatch match;
  final VoidCallback? onPickAgain;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final episode = match.episodeLabel;
    final time = match.timeLabel;
    final location = [episode, time].nonNulls.join(' · ');
    return Card.outlined(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                AnimeIcon(
                  Icons.document_scanner_outlined,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('截图识别结果', style: theme.textTheme.titleSmall),
                ),
                if (onPickAgain case final pick?)
                  TextButton(onPressed: pick, child: const Text('重新选图')),
              ],
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: ScenePreview(match: match),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              location.isEmpty ? '时间未知' : location,
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 4),
            Text(
              '画面相似度 ${match.similarityLabel} · trace.moe',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class ScenePreview extends StatelessWidget {
  const ScenePreview({super.key, required this.match});
  final AnimeSceneMatch match;

  @override
  Widget build(BuildContext context) {
    final preview = match.preview;
    final fallback = ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainer,
      child: const Center(
        child: FittedBox(fit: BoxFit.scaleDown, child: Text('预览暂不可用')),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: preview == null
            ? fallback
            : Image.network(
                preview.toString(),
                fit: BoxFit.contain,
                cacheWidth: 640,
                semanticLabel: '匹配画面',
                errorBuilder: (_, _, _) => fallback,
              ),
      ),
    );
  }
}
