import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/json_parse.dart';
import '../core/network/bangumi_support.dart';
import '../core/theme/anime_icon.dart';
import '../core/theme/app_tokens.dart';
import '../models/community_models.dart';
import '../navigation/app_destination.dart';
import '../state/app_providers.dart';
import '../widgets/app_ui.dart';
import '../widgets/mono_profile_widgets.dart';
import '../widgets/subject_widgets.dart';

class CharacterDetailScreen extends ConsumerStatefulWidget {
  const CharacterDetailScreen({
    super.key,
    required this.characterId,
    this.seedName = '',
    this.seedImageUrl = '',
  });

  final int characterId;
  final String seedName;
  final String seedImageUrl;

  @override
  ConsumerState<CharacterDetailScreen> createState() =>
      _CharacterDetailScreenState();
}

class _CharacterDetailScreenState extends ConsumerState<CharacterDetailScreen> {
  CharacterDetail? _detail;
  List<MonoLinkedSubject> _subjects = const [];
  List<MonoLinkedPerson> _persons = const [];
  bool _loading = true;
  int? _collectionCount;
  String? _error;

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final api = ref.read(bangumiApiProvider);
    Object? detailError;
    // Independent sections: one failing request must not discard the others.
    final results = await Future.wait<Object?>([
      api
          .getCharacter(widget.characterId)
          .then<Object?>((value) => value)
          .catchError((Object error) {
            detailError = error;
            return null;
          }),
      api
          .getCharacterSubjects(widget.characterId)
          .then<Object?>((v) => v)
          .catchError((Object _) => const <MonoLinkedSubject>[]),
      api
          .getCharacterPersons(widget.characterId)
          .then<Object?>((v) => v)
          .catchError((Object _) => const <MonoLinkedPerson>[]),
    ]);
    if (!mounted) return;
    final detail = results[0] as CharacterDetail?;
    setState(() {
      if (detail != null) _detail = detail;
      _subjects = results[1] as List<MonoLinkedSubject>;
      _persons = results[2] as List<MonoLinkedPerson>;
      _loading = false;
      if (detail == null) {
        _error = detailError == null
            ? '角色信息加载失败'
            : cleanErrorMessage(detailError!, fallback: '角色信息加载失败');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    final title =
        detail?.displayName ??
        (widget.seedName.isEmpty ? '角色' : widget.seedName);
    return MonoDetailScaffold(
      title: title,
      id: widget.characterId,
      targetKind: CommunityTimelineTargetKind.character,
      topicKind: CommunityTopicKind.character,
      rakuenSegment: 'crt',
      webSegment: 'character',
      topicTooltip: '角色讨论',
      errorTitle: '角色加载失败',
      loading: _loading,
      hasDetail: detail != null,
      error: _error,
      onRefresh: _load,
      onCollectionCountChanged: (count) {
        if (mounted) setState(() => _collectionCount = count);
      },
      children: [
        MonoProfileHeader(
          fallbackIcon: Icons.face_rounded,
          imageHeight: 128,
          imageRadius: AppRadius.medium,
          name: detail?.displayName ?? title,
          subtitle:
              detail != null &&
                  detail.name.isNotEmpty &&
                  detail.name != detail.displayName
              ? detail.name
              : '',
          imageUrl: detail?.imageUrl.isNotEmpty == true
              ? detail!.imageUrl
              : widget.seedImageUrl,
          meta: [
            if (detail?.gender.isNotEmpty == true) detail!.gender,
            if ((_collectionCount ?? detail?.collectCount ?? 0) > 0)
              '收藏 ${_collectionCount ?? detail!.collectCount}',
            if ((detail?.commentCount ?? 0) > 0) '吐槽 ${detail!.commentCount}',
          ],
        ),
        ...buildMonoSummarySection(context, detail?.summary),
        ...buildMonoSubjectsSection(
          context,
          heading: '出演条目',
          emptyTitle: '暂无出演条目',
          emptyMessage: '这个角色还没有关联作品。',
          subjects: _subjects,
          limit: 40,
          onTap: (subject) =>
              pushPage(context, SubjectRoute(subject: subject.toSubject())),
        ),
        const SizedBox(height: 18),
        Text('声优 / 相关人物', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        if (_persons.isEmpty)
          const EmptyState(
            icon: Icons.record_voice_over_outlined,
            title: '暂无声优信息',
            message: '这个角色还没有关联人物。',
          )
        else
          for (final person in _persons.take(30))
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: MonoThumb(url: person.imageUrl, round: true),
              title: Text(person.name),
              subtitle: Text(
                [
                  if (person.staff.isNotEmpty) person.staff,
                  if (person.subjectName.isNotEmpty) person.subjectName,
                ].join(' · '),
              ),
              trailing: const AnimeIcon(Icons.chevron_right_rounded),
              onTap: () => pushPage(
                context,
                PersonRoute(
                  personId: person.id,
                  seedName: person.name,
                  seedImageUrl: person.imageUrl,
                ),
              ),
            ),
      ],
    );
  }
}
