import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/api/bangumi_api.dart';
import '../../../core/models/bangumi_models.dart';
import '../../../core/navigation/koma_navigator.dart';
import '../../../core/theme/koma_theme.dart';
import '../../../core/widgets/koma_ui.dart';
import '../data/anime_scene_match.dart';
import '../data/trace_moe_client.dart';

/// Trace.moe screenshot-to-anime recognition screen with auto embedded-frame
/// cropping and direct Bangumi subject lookup.
class AnimeSceneScreen extends ConsumerStatefulWidget {
  const AnimeSceneScreen({super.key});

  @override
  ConsumerState<AnimeSceneScreen> createState() => _AnimeSceneScreenState();
}

class _AnimeSceneScreenState extends ConsumerState<AnimeSceneScreen> {
  final ImagePicker _picker = ImagePicker();
  final TraceMoeClient _client = TraceMoeClient();
  CancelToken? _cancelToken;

  Uint8List? _selectedBytes;
  Uint8List? _autoCropBytes;
  bool _searching = false;
  bool _openingSubject = false;
  String? _error;
  String? _notice;
  List<AnimeSceneMatch> _candidates = const [];

  @override
  void dispose() {
    _cancelToken?.cancel('disposed');
    _client.close();
    super.dispose();
  }

  Future<void> _pickAndSearch(ImageSource source) async {
    try {
      final file = await _picker.pickImage(source: source);
      if (file == null || !mounted) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      await _runRecognition(bytes);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '读取图片失败：$e');
    }
  }

  Future<void> _runRecognition(Uint8List bytes) async {
    _cancelToken?.cancel('replaced');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _selectedBytes = bytes;
      _autoCropBytes = null;
      _searching = true;
      _error = null;
      _notice = null;
      _candidates = const [];
    });

    try {
      final result = await _client.recognize(bytes, cancelToken: token);
      if (!mounted || token.isCancelled) return;
      setState(() {
        _candidates = result.candidates;
        _autoCropBytes = result.crop;
        _notice = result.notice;
        _searching = false;
        if (result.candidates.isEmpty) {
          _error = '未找到匹配的动画画面，建议尽量裁剪掉黑边或聊天界面后重试。';
        }
      });
    } on TraceMoeFailure catch (e) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = e.message;
        _searching = false;
      });
    } on DioException catch (e) {
      if (CancelToken.isCancel(e) || !mounted) return;
      setState(() {
        _error = '识图请求失败，请检查网络后重试。';
        _searching = false;
      });
    } catch (e) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _error = '识图出错：$e';
        _searching = false;
      });
    }
  }

  Future<void> _openMatchInBangumi(AnimeSceneMatch match) async {
    if (_openingSubject) return;
    setState(() => _openingSubject = true);
    try {
      final api = ref.read(bangumiApiProvider);
      final lookup = await SceneSubjectLookup.find(
        match,
        (keyword) async {
          final res = await api.searchSubjects(
            keyword: keyword,
            types: const [2],
            limit: 10,
          );
          return res.items;
        },
      );
      if (!mounted) return;
      if (lookup.exact != null) {
        await KomaNav.toSubject(context, lookup.exact!);
      } else if (lookup.candidates.length == 1) {
        await KomaNav.toSubject(context, lookup.candidates.single);
      } else if (lookup.candidates.isNotEmpty) {
        await _pickBangumiCandidateSheet(lookup.candidates);
      } else {
        await KomaNav.toSearch(context, initialQuery: match.title);
      }
    } catch (_) {
      if (mounted) {
        await KomaNav.toSearch(context, initialQuery: match.title);
      }
    } finally {
      if (mounted) setState(() => _openingSubject = false);
    }
  }

  Future<void> _pickBangumiCandidateSheet(List<BgmSubject> subjects) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final c = KomaColors.of(ctx);
        return Container(
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '选择对应的 Bangumi 条目',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: c.ink,
                ),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: subjects.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, idx) {
                    final s = subjects[idx];
                    return ListTile(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      tileColor: c.surfaceSubtle,
                      title: Text(
                        s.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        [
                          if (s.subtitleName.isNotEmpty) s.subtitleName,
                          if (s.airdate.isNotEmpty) s.airdate,
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        Navigator.pop(ctx);
                        KomaNav.toSubject(context, s);
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final clearHit = isClearScene(_candidates);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        backgroundColor: c.bg,
        surfaceTintColor: Colors.transparent,
        title: const Text('截图识番'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
        children: [
          // Picker hero card
          KomaCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                if (_selectedBytes != null) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 220),
                      child: Image.memory(
                        _autoCropBytes ?? _selectedBytes!,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                  if (_autoCropBytes != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: c.epBlueSoft,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        '已自动识别并裁切竖屏截图中的动画画面',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: c.epBlue,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                ] else ...[
                  Icon(
                    Icons.image_search_rounded,
                    size: 46,
                    color: c.accent.withValues(alpha: 0.75),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '选一张动画截图，秒查番剧与集数时间点',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    '由 trace.moe 提供画面检索；竖屏聊天/B站截图会自动智能提取画中画区域。',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: c.inkMuted),
                  ),
                  const SizedBox(height: 16),
                ],
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: c.accent,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed: _searching
                            ? null
                            : () {
                                HapticFeedback.lightImpact();
                                _pickAndSearch(ImageSource.gallery);
                              },
                        icon: const Icon(Icons.photo_library_outlined),
                        label: const Text('从相册选图'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed: _searching
                            ? null
                            : () {
                                HapticFeedback.lightImpact();
                                _pickAndSearch(ImageSource.camera);
                              },
                        icon: const Icon(Icons.photo_camera_outlined),
                        label: const Text('拍照识番'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          if (_searching) ...[
            const SizedBox(height: 24),
            const Center(child: CircularProgressIndicator()),
            const SizedBox(height: 10),
            Center(
              child: Text(
                '正在匹配动画画面…',
                style: TextStyle(color: c.inkMuted, fontSize: 13),
              ),
            ),
          ],

          if (_notice != null) ...[
            const SizedBox(height: 12),
            Text(
              _notice!,
              style: TextStyle(fontSize: 12.5, color: c.amber),
            ),
          ],

          if (_error != null) ...[
            const SizedBox(height: 14),
            KomaCard(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Icon(Icons.info_outline_rounded, color: c.danger, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _error!,
                      style: TextStyle(fontSize: 13, color: c.ink),
                    ),
                  ),
                ],
              ),
            ),
          ],

          if (_candidates.isNotEmpty) ...[
            const SizedBox(height: 18),
            Row(
              children: [
                Text(
                  clearHit ? '高置信命中' : '候选匹配结果',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '共 ${_candidates.length} 条 · 点击跳转 Bangumi',
                  style: TextStyle(fontSize: 12, color: c.inkMuted),
                ),
              ],
            ),
            const SizedBox(height: 10),
            for (final match in _candidates) ...[
              KomaCard(
                padding: const EdgeInsets.all(12),
                onTap: () => _openMatchInBangumi(match),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: match.preview != null
                          ? CachedNetworkImage(
                              imageUrl: match.preview.toString(),
                              width: 96,
                              height: 60,
                              fit: BoxFit.cover,
                              errorWidget: (_, _, _) => Container(
                                width: 96,
                                height: 60,
                                color: c.surfaceSubtle,
                                child: Icon(
                                  Icons.movie_outlined,
                                  color: c.inkMuted,
                                ),
                              ),
                            )
                          : Container(
                              width: 96,
                              height: 60,
                              color: c.surfaceSubtle,
                              child: Icon(
                                Icons.movie_outlined,
                                color: c.inkMuted,
                              ),
                            ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            match.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: c.ink,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              _SceneBadge(
                                label: match.similarityLabel,
                                color: match.similarity >= 0.90
                                    ? c.mint
                                    : c.amber,
                              ),
                              if (match.episodeLabel != null)
                                _SceneBadge(
                                  label: match.episodeLabel!,
                                  color: c.epBlue,
                                ),
                              if (match.timeLabel != null)
                                _SceneBadge(
                                  label: match.timeLabel!,
                                  color: c.inkMuted,
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, color: c.inkMuted),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
          ],
        ],
      ),
    );
  }
}

class _SceneBadge extends StatelessWidget {
  const _SceneBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}
