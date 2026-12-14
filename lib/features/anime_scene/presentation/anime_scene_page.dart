import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/anime_icon.dart';
import '../../../models/bangumi_models.dart';
import '../../../navigation/app_destination.dart';
import '../../../state/app_providers.dart';
import '../../../widgets/app_ui.dart';
import '../../../widgets/subject_widgets.dart' show SubjectCover;
import '../application/anime_scene_lookup.dart';
import '../application/trace_moe_client.dart';
import '../domain/anime_scene_match.dart';
import 'scene_crop_page.dart';
import 'scene_match_card.dart';

final traceMoeClientProvider = Provider.autoDispose<TraceMoeClient>((ref) {
  final client = TraceMoeClient();
  ref.onDispose(client.close);
  return client;
});

class AnimeScenePage extends ConsumerStatefulWidget {
  const AnimeScenePage({super.key});

  @override
  ConsumerState<AnimeScenePage> createState() => _AnimeScenePageState();
}

class _AnimeScenePageState extends ConsumerState<AnimeScenePage> {
  final _query = TextEditingController();
  Uint8List? _image;
  Uint8List? _region;
  bool _revealWeak = false;
  CancelToken? _request;
  List<AnimeSceneMatch> _scenes = const [];
  AnimeSceneMatch? _selectedScene;
  List<Subject>? _subjects;
  bool _manual = false;
  bool _picking = false;
  bool _working = false;
  String? _error;

  @override
  void dispose() {
    _request?.cancel();
    _query.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    if (_picking) return;
    _request?.cancel();
    setState(() {
      _picking = true;
      _working = false;
      _error = null;
    });
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: false,
        withData: false,
      );
      if (!mounted || result == null || result.files.isEmpty) return;
      final file = result.files.single;
      if (file.size > TraceMoeClient.maxImageBytes) {
        throw const TraceMoeFailure('请选择 25 MB 以内的截图。');
      }
      final bytes = file.bytes ?? await file.xFile.readAsBytes();
      if (bytes.isEmpty || bytes.length > TraceMoeClient.maxImageBytes) {
        throw const TraceMoeFailure('请选择可以读取、且在 25 MB 以内的截图。');
      }
      if (!mounted) return;
      setState(() {
        _image = bytes;
        _region = null;
        _revealWeak = false;
        _scenes = const [];
        _clearSubjectLookup();
      });
    } on TraceMoeFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '无法读取所选图片，请换一张截图。');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _selectRegion(TraceMoeClient client) async {
    final original = _image;
    if (original == null || _picking || _working) return;
    final region = await pushPage<Uint8List>(
      context,
      SceneCropPage(bytes: original),
    );
    if (!mounted || region == null || !identical(original, _image)) return;
    setState(() => _region = region);
    await _recognize(client);
  }

  void _clearSubjectLookup() {
    _selectedScene = null;
    _subjects = null;
    _manual = false;
    _query.clear();
  }

  CancelToken _beginRequest() {
    _request?.cancel();
    final token = _request = CancelToken();
    setState(() {
      _working = true;
      _error = null;
    });
    return token;
  }

  bool _isCurrent(CancelToken token) =>
      mounted &&
      !token.isCancelled &&
      identical(_request, token) &&
      (ModalRoute.of(context)?.isCurrent ?? true);

  Future<void> _recognize(TraceMoeClient client) async {
    final image = _region ?? _image;
    if (image == null || _working || _picking) return;
    final token = _beginRequest();
    setState(() {
      _scenes = const [];
      _revealWeak = false;
      _clearSubjectLookup();
    });
    try {
      final result = await client.recognize(
        image,
        cancelToken: token,
        tryEmbeddedFrame: _region == null,
      );
      if (!_isCurrent(token)) return;
      final scenes = result.candidates;
      setState(() {
        _scenes = scenes;
        if (result.crop != null) _region = result.crop;
        _error =
            result.notice ??
            (scenes.isEmpty ? '没有找到候选画面。可以框选动画部分重试，或者换一张原片截图。' : null);
      });
      if (isClearScene(scenes)) {
        await _lookup(scenes.first, token);
      }
    } on TraceMoeFailure catch (error) {
      if (_isCurrent(token)) setState(() => _error = error.message);
    } catch (_) {
      if (_isCurrent(token)) setState(() => _error = '识图失败，请稍后重试。');
    } finally {
      _finishRequest(token);
    }
  }

  Future<void> _chooseScene(AnimeSceneMatch scene) async {
    if (_working || _picking) return;
    final token = _beginRequest();
    try {
      await _lookup(scene, token);
    } finally {
      _finishRequest(token);
    }
  }

  Future<void> _lookup(AnimeSceneMatch scene, CancelToken token) async {
    setState(() {
      _selectedScene = scene;
      _subjects = null;
      _manual = false;
      _query.text = scene.nativeTitle.isEmpty
          ? scene.aliases.firstOrNull ?? ''
          : scene.nativeTitle;
    });
    try {
      final search = ref.read(bangumiApiProvider).searchSubjects;
      final lookup = await SceneSubjectLookup.find(scene, (title) {
        if (token.isCancelled) throw token.cancelError!;
        return search(title);
      });
      if (!_isCurrent(token)) return;
      setState(() => _subjects = lookup.candidates);
      if (lookup.exact case final subject?) {
        _finishRequest(token);
        await _openSubject(subject, scene);
      }
    } catch (_) {
      if (_isCurrent(token)) {
        setState(() => _error = '暂时无法查询 Bangumi 条目，请重试或手动搜索。');
      }
    }
  }

  Future<void> _manualSearch() async {
    final title = _query.text.trim();
    if (title.isEmpty || _working || _picking) return;
    FocusScope.of(context).unfocus();
    final token = _beginRequest();
    try {
      final subjects = await ref.read(bangumiApiProvider).searchSubjects(title);
      if (_isCurrent(token)) setState(() => _subjects = subjects);
    } catch (_) {
      if (_isCurrent(token)) setState(() => _error = '搜索失败，请检查网络后重试。');
    } finally {
      _finishRequest(token);
    }
  }

  void _finishRequest(CancelToken token) {
    if (mounted && identical(_request, token)) {
      setState(() {
        _working = false;
        _request = null;
      });
    }
  }

  Future<void> _openSubject(Subject subject, AnimeSceneMatch scene) async {
    final pickAgain = await pushPage<bool>(
      context,
      SubjectRoute(subject: subject, sceneMatch: scene),
    );
    if (mounted && pickAgain == true) await _pickImage();
  }

  @override
  Widget build(BuildContext context) {
    final client = ref.watch(traceMoeClientProvider);
    final theme = Theme.of(context);
    final image = _region ?? _image;
    final scene = _selectedScene;
    final subjects = _subjects;
    final canInteract = !_working && !_picking;
    final weakOnly =
        _scenes.isNotEmpty &&
        _scenes.first.similarity < reliableSceneSimilarity;
    final hasResults = _scenes.isNotEmpty && (!weakOnly || _revealWeak);
    final pickedPreview = image == null
        ? null
        : ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: Image.memory(
                image,
                fit: BoxFit.contain,
                cacheWidth: 820,
                semanticLabel: '你的截图',
                errorBuilder: (_, _, _) =>
                    const Center(child: FittedBox(child: Text('这张图片无法预览'))),
              ),
            ),
          );
    return Scaffold(
      appBar: AppBar(title: const Text('截图识番')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (hasResults && pickedPreview != null)
                  Row(
                    children: [
                      SizedBox(width: 84, child: pickedPreview),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(_region == null ? '你的截图' : '用于识别的选区'),
                      ),
                      TextButton(
                        onPressed: _picking ? null : _pickImage,
                        child: const Text('换一张'),
                      ),
                    ],
                  )
                else ...[
                  pickedPreview ?? const Text('选一张动画截图，找找它出自哪一集。'),
                  const SizedBox(height: 12),
                  if (image == null)
                    FilledButton.icon(
                      onPressed: _picking ? null : _pickImage,
                      icon: const AnimeIcon(Icons.photo_library_outlined),
                      label: const Text('选择截图'),
                    )
                  else
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: canInteract
                                ? () => _recognize(client)
                                : null,
                            icon: const AnimeIcon(
                              Icons.document_scanner_outlined,
                            ),
                            label: const Text('识别这张截图'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: _picking ? null : _pickImage,
                          child: const Text('换一张'),
                        ),
                      ],
                    ),
                  const SizedBox(height: 6),
                  Text(
                    '开始识别后，截图会发送至 trace.moe。原图匹配不佳时，会尝试截取其中的动画画面再搜一次。',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                if (image != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: canInteract
                          ? () => _selectRegion(client)
                          : null,
                      icon: const AnimeIcon(Icons.crop),
                      label: Text(_region == null ? '框选动画画面' : '重新框选动画画面'),
                    ),
                  ),
                if (_working) ...[
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(),
                  const SizedBox(height: 6),
                  Semantics(
                    liveRegion: true,
                    child: Text(scene == null ? '正在匹配画面…' : '正在查找 Bangumi 条目…'),
                  ),
                ],
                if (_error case final error?) ...[
                  const SizedBox(height: 12),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      error,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                ],
                if (weakOnly && scene == null) ...[
                  const Text('没有可靠匹配。可以框选动画画面重试，也可以对照相似度较低的候选。'),
                  if (!_revealWeak)
                    TextButton(
                      onPressed: canInteract
                          ? () => setState(() => _revealWeak = true)
                          : null,
                      child: Text('查看 ${_scenes.length} 个低相似度候选'),
                    ),
                ],
                if (scene == null && hasResults) ...[
                  const SizedBox(height: 18),
                  Text('这张截图更像哪一个画面？', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 4),
                  const Text('对照画面、集数和时间，选择对应的一项。'),
                  for (final match in _scenes)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Card.outlined(
                        margin: EdgeInsets.zero,
                        child: ListTile(
                          onTap: canInteract ? () => _chooseScene(match) : null,
                          leading: SizedBox(
                            width: 76,
                            child: ScenePreview(match: match),
                          ),
                          title: Text(match.title),
                          subtitle: Text(
                            [
                              match.episodeLabel,
                              match.timeLabel,
                              '相似度 ${match.similarityLabel}',
                            ].nonNulls.join(' · '),
                          ),
                          trailing: const AnimeIcon(Icons.chevron_right),
                        ),
                      ),
                    ),
                ],
                if (scene != null) ...[
                  const SizedBox(height: 18),
                  Text(scene.title, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 6),
                  SceneMatchCard(match: scene),
                  const SizedBox(height: 8),
                  if (_scenes.length > 1)
                    TextButton(
                      onPressed: canInteract
                          ? () => setState(() {
                              _clearSubjectLookup();
                              _error = null;
                            })
                          : null,
                      child: const Text('返回画面候选'),
                    ),
                  if (subjects != null)
                    Text(
                      subjects.isEmpty
                          ? '没有找到对应的 Bangumi 条目。'
                          : '选择对应的 Bangumi 条目',
                      style: theme.textTheme.titleMedium,
                    ),
                  if (_error != null && subjects == null && !_manual)
                    TextButton(
                      onPressed: canInteract ? () => _chooseScene(scene) : null,
                      child: const Text('重试条目查找'),
                    ),
                  if (_manual)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: TextField(
                        controller: _query,
                        enabled: canInteract,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => unawaited(_manualSearch()),
                        decoration: InputDecoration(
                          labelText: '番剧名称',
                          suffixIcon: IconButton(
                            tooltip: '搜索',
                            onPressed: canInteract ? _manualSearch : null,
                            icon: const AnimeIcon(Icons.search),
                          ),
                        ),
                      ),
                    )
                  else
                    TextButton(
                      onPressed: canInteract
                          ? () => setState(() => _manual = true)
                          : null,
                      child: const Text('手动搜索 Bangumi'),
                    ),
                  for (final subject in subjects ?? const <Subject>[])
                    ListTile(
                      enabled: canInteract,
                      leading: SubjectCover(
                        subject: subject,
                        width: 38,
                        height: 52,
                        borderRadius: 5,
                      ),
                      title: Text(subject.displayName),
                      subtitle: Text(
                        [
                          if (subject.displayName != subject.name) subject.name,
                          if (subject.date.isNotEmpty) subject.date,
                          if (subject.platform.isNotEmpty) subject.platform,
                        ].join(' · '),
                      ),
                      trailing: const AnimeIcon(Icons.chevron_right),
                      onTap: () => _openSubject(subject, scene),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
