import '../../models/community_models.dart';
import '../json_parse.dart';
import 'bangumi_endpoints.dart';

class CommunityP1Parser {
  static final _baseUri = Uri.parse('https://bgm.tv');
  static final _imageTag = RegExp(
    r'\[img(?:=[^\]]+)?\](.*?)\[/img\]',
    caseSensitive: false,
    dotAll: true,
  );
  static final _htmlImage = RegExp(
    r'''<img[^>]+src=["']([^"']+)["'][^>]*>''',
    caseSensitive: false,
  );
  static final _urlTag = RegExp(
    r'\[url(?:=[^\]]+)?\](.*?)\[/url\]',
    caseSensitive: false,
    dotAll: true,
  );
  static final _formatTag = RegExp(
    r'\[/?(?:b|i|u|s|del|quote|code|mask|size|color|align)(?:=[^\]]*)?\]',
    caseSensitive: false,
  );

  List<CommunityTopic> _parseTopics(
    Map<String, dynamic> page,
    CommunityTopicKind kind,
  ) => _pageData(page)
      .map((json) => _parseTopic(json, kind))
      .whereType<CommunityTopic>()
      .toList();

  List<CommunityTopic> parseGroupTopics(Map<String, dynamic> page) =>
      _parseTopics(page, CommunityTopicKind.group);

  List<CommunityTopic> parseSubjectTopics(Map<String, dynamic> page) =>
      _parseTopics(page, CommunityTopicKind.subject);

  List<CommunityTopic> parseRakuenTopics(Map<String, dynamic> page) =>
      _pageData(page)
          .map((json) {
            final kind = switch (jsonString(json['type'])) {
              'group' => CommunityTopicKind.group,
              'subject' => CommunityTopicKind.subject,
              'episode' => CommunityTopicKind.episode,
              'character' => CommunityTopicKind.character,
              'person' => CommunityTopicKind.person,
              _ => CommunityTopicKind.unknown,
            };
            if (kind.isDiscussion) return _parseTopic(json, kind);
            final id = jsonInt(json['id']);
            if (id <= 0 || kind == CommunityTopicKind.unknown) return null;
            final episode = jsonMapOrNull(json['episode']);
            final subject = jsonMapOrNull(json['subject']);
            final title = episode == null
                ? _subjectTitle(json)
                : '${CommunityTimelineEpisode.formatLabel(jsonInt(episode['type']), jsonDouble(episode['sort']))} ${_subjectTitle(episode)}'
                      .trim();
            final path = kind == CommunityTopicKind.episode ? 'ep' : kind.name;
            final rakuenPath = switch (kind) {
              CommunityTopicKind.character => 'crt',
              CommunityTopicKind.person => 'prsn',
              _ => 'ep',
            };
            final updated = _dateTime(json['updatedAt']);
            return CommunityTopic(
              id: id,
              kind: kind,
              title: title,
              url: 'https://bgm.tv/rakuen/topic/$rakuenPath/$id',
              webUrl: 'https://bgm.tv/$path/$id',
              sourceTitle: episode == null
                  ? kind.label
                  : _subjectTitle(subject),
              sourceUrl: episode == null
                  ? 'https://bgm.tv/$path/$id'
                  : _subjectUrl(subject),
              replyCount: jsonInt(episode?['comment'] ?? json['comment']),
              updatedAt: updated,
              updatedText: updated == null ? '' : _formatDateTime(updated),
            );
          })
          .whereType<CommunityTopic>()
          .toList();

  List<CommunityGroup> parseGroups(Map<String, dynamic> page) =>
      _pageData(page).map(_parseGroup).whereType<CommunityGroup>().toList();

  CommunityGroupDetail parseGroupDetail(
    Map<String, dynamic> json, {
    Map<String, dynamic>? membersPage,
    Map<String, dynamic>? moderatorsPage,
    Map<String, dynamic>? topicsPage,
    Set<CommunityGroupSection> unavailableSections = const {},
  }) {
    final group = _parseGroup(json);
    if (group == null) throw const FormatException('小组数据不完整');
    final membership = jsonMapOrNull(json['membership']);
    final role = CommunityGroupRole.fromApi(membership?['role']);
    final hasMembershipIdentity =
        membership != null &&
        (jsonInt(membership['uid']) > 0 ||
            _dateTime(membership['joinedAt']) != null);
    final recentTopics = topicsPage == null
        ? const <CommunityTopic>[]
        : parseGroupTopics(topicsPage)
              .map(
                (t) => CommunityTopic(
                  id: t.id,
                  kind: t.kind,
                  title: t.title,
                  url: t.url,
                  webUrl: t.webUrl,
                  sourceTitle: group.name,
                  sourceUrl: group.url,
                  author: t.author,
                  avatarUrl: t.avatarUrl,
                  replyCount: t.replyCount,
                  updatedText: t.updatedText,
                  updatedAt: t.updatedAt,
                ),
              )
              .toList();
    return CommunityGroupDetail(
      group: group,
      description: jsonString(json['description']),
      postCount: jsonInt(json['posts']),
      accessible: json['accessible'] != false,
      joinedAt: _dateTime(membership?['joinedAt']),
      membershipJoined:
          hasMembershipIdentity &&
          (!membership.containsKey('role') || role?.isActive == true),
      membershipRole: hasMembershipIdentity ? role : null,
      members: membersPage == null ? const [] : parseMembers(membersPage),
      moderators: moderatorsPage == null
          ? const []
          : parseMembers(moderatorsPage),
      recentTopics: recentTopics,
      unavailableSections: unavailableSections,
    );
  }

  List<CommunityUser> parseMembers(Map<String, dynamic> page) {
    final seen = <int>{};
    return _pageData(page)
        .map((json) => _parseUser(jsonMapOrNull(json['user'])))
        .whereType<CommunityUser>()
        .where((user) => seen.add(user.id))
        .toList();
  }

  List<CommunityTimelineItem> parseTimeline(
    List<dynamic> data, {
    String? fallbackUsername,
    String? fallbackNickname,
    String? fallbackAvatarUrl,
  }) => jsonMapList(data)
      .map(
        (json) => _parseTimelineItem(
          json,
          fallbackUsername: fallbackUsername,
          fallbackNickname: fallbackNickname,
          fallbackAvatarUrl: fallbackAvatarUrl,
        ),
      )
      .whereType<CommunityTimelineItem>()
      .toList();

  List<CommunityTimelineReply> parseTimelineReplies(List<dynamic> data) =>
      jsonMapList(data)
          .map(_parseTimelineReply)
          .whereType<CommunityTimelineReply>()
          .toList();

  List<BangumiNotice> parseNotices(Map<String, dynamic> page) =>
      _pageData(page).map(_parseNotice).whereType<BangumiNotice>().toList();

  BangumiNotice? _parseNotice(Map<String, dynamic> json) {
    final id = jsonInt(json['id']);
    final createdAt = _dateTime(json['createdAt']);
    if (id <= 0 || createdAt == null) return null;
    return BangumiNotice(
      id: id,
      title: jsonString(json['title']),
      type: jsonInt(json['type']),
      mainId: jsonInt(json['mainID']),
      relatedId: jsonInt(json['relatedID']),
      unread: json['unread'] == true,
      createdAt: createdAt,
      sender: _parseUser(jsonMapOrNull(json['sender'])),
    );
  }

  CommunityTopicDetail parseTopicDetail(
    Map<String, dynamic> json,
    CommunityTopic topic,
  ) {
    final source = jsonMapOrNull(
      topic.kind == CommunityTopicKind.group ? json['group'] : json['subject'],
    );
    final sourceTitle = topic.kind == CommunityTopicKind.subject
        ? _subjectTitle(source)
        : jsonString(source?['title']);
    final sourceUrl = switch (topic.kind) {
      CommunityTopicKind.group => _groupUrl(source),
      CommunityTopicKind.subject => _subjectUrl(source),
      _ => topic.sourceUrl,
    };
    final posts = <CommunityPost>[];
    final replies = jsonList(json['replies']);
    for (var floor = 0; floor < replies.length; floor++) {
      final reply = jsonMapOrNull(replies[floor]);
      if (reply == null) continue;
      posts.add(_parsePost(reply, floor: floor + 1, isOriginal: floor == 0));
      final nested = jsonList(reply['replies']);
      for (var index = 0; index < nested.length; index++) {
        final child = jsonMapOrNull(nested[index]);
        if (child == null) continue;
        posts.add(
          _parsePost(
            child,
            floor: floor + 1,
            nestedFloor: index + 1,
            isNested: true,
            // P1 groups discussion children by the stored related/replyTo ID.
            parentReplyId: jsonInt(reply['id']),
          ),
        );
      }
    }
    final jsonTitle = jsonString(json['title']);
    return CommunityTopicDetail(
      title: jsonTitle.isNotEmpty ? jsonTitle : topic.title,
      sourceTitle: sourceTitle.isNotEmpty ? sourceTitle : topic.sourceTitle,
      sourceUrl: sourceUrl.isNotEmpty ? sourceUrl : topic.sourceUrl,
      posts: posts,
    );
  }

  CommunityTopicDetail parseCommentThread(
    List<dynamic> data,
    CommunityTopic topic,
  ) {
    final posts = <CommunityPost>[];
    void add(Map<String, dynamic> json, int floor, {int? nestedFloor}) {
      posts.add(
        _parsePost(
          {...json, 'creator': json['user'] ?? json['creator']},
          floor: floor,
          nestedFloor: nestedFloor,
          isNested: nestedFloor != null,
        ),
      );
      var index = 0;
      for (final child in jsonMapList(json['replies'])) {
        add(child, floor, nestedFloor: ++index);
      }
    }

    var floor = 0;
    for (final json in jsonMapList(data)) {
      add(json, ++floor);
    }
    return CommunityTopicDetail(
      title: topic.title,
      sourceTitle: topic.sourceTitle,
      sourceUrl: topic.sourceUrl,
      posts: posts,
    );
  }

  CommunityTopic? _parseTopic(
    Map<String, dynamic> json,
    CommunityTopicKind kind,
  ) {
    final id = jsonInt(json['id']);
    final title = jsonString(json['title']);
    if (id <= 0 || title.isEmpty) return null;
    final isGroup = kind == CommunityTopicKind.group;
    final context = jsonMapOrNull(isGroup ? json['group'] : json['subject']);
    final creator = jsonMapOrNull(json['creator']);
    final updatedAt = _dateTime(json['updatedAt']);
    final kindName = isGroup ? 'group' : 'subject';
    return CommunityTopic(
      id: id,
      kind: kind,
      title: title,
      url: _baseUri.resolve('/rakuen/topic/$kindName/$id').toString(),
      webUrl: _baseUri.resolve('/$kindName/topic/$id').toString(),
      sourceTitle: isGroup
          ? jsonString(context?['title'])
          : _subjectTitle(context),
      sourceUrl: isGroup ? _groupUrl(context) : _subjectUrl(context),
      author: _userName(creator),
      avatarUrl: jsonString(jsonMapOrNull(creator?['avatar'])?['small']),
      replyCount: jsonInt(json['replyCount']),
      updatedText: updatedAt == null ? '' : _formatDateTime(updatedAt),
      updatedAt: updatedAt,
    );
  }

  CommunityPost _parsePost(
    Map<String, dynamic> json, {
    required int floor,
    int? nestedFloor,
    bool isOriginal = false,
    bool isNested = false,
    int? parentReplyId,
  }) {
    final creator = jsonMapOrNull(json['creator']);
    final rawContent = jsonString(json['content']);
    final createdAt = _dateTime(json['createdAt']);
    final floorText = nestedFloor == null ? '#$floor' : '#$floor-$nestedFloor';
    final meta = [
      floorText,
      if (createdAt != null) _formatDateTime(createdAt),
    ].join(' · ');
    var body = _plain(rawContent);
    if (body.isEmpty && jsonInt(json['state']) != 0) {
      body = '（该回复已被删除或不可见）';
    }
    final username = jsonString(creator?['username']);
    final target = json['replyTo'];
    final int? replyTo = json.containsKey('replyTo')
        ? (target is int && target >= 0 ? target : null)
        : !isNested
        ? 0
        : (parentReplyId != null && parentReplyId > 0 ? parentReplyId : null);
    return CommunityPost(
      id: jsonString(json['id']),
      author: _userName(creator),
      body: body,
      rawBody: rawContent,
      userUrl: username.isEmpty
          ? ''
          : _baseUri
                .resolve('/user/${Uri.encodeComponent(username)}')
                .toString(),
      avatarUrl: jsonString(jsonMapOrNull(creator?['avatar'])?['small']),
      meta: meta,
      createdAt: createdAt,
      images: _contentImages(rawContent),
      isOriginal: isOriginal,
      isNested: isNested,
      replyTo: replyTo,
      reactions: _parseReactions(json['reactions']),
      canEdit: jsonInt(json['state']) == 0 && json['content'] is String,
    );
  }

  List<CommunityReaction> _parseReactions(Object? value) => jsonMapList(value)
      .map(
        (json) => CommunityReaction(
          value: jsonInt(json['value']),
          users: jsonMapList(
            json['users'],
          ).map(_parseUser).whereType<CommunityUser>().toList(),
        ),
      )
      .toList();

  CommunityGroup? _parseGroup(Map<String, dynamic> json) {
    final slug = jsonString(json['name']);
    final title = jsonString(json['title']);
    if (slug.isEmpty || title.isEmpty) return null;
    final icon = jsonMapOrNull(json['icon']);
    final members = jsonInt(json['members']);
    return CommunityGroup(
      id: jsonInt(json['id']),
      slug: slug,
      name: title,
      url: _baseUri.resolve('/group/${Uri.encodeComponent(slug)}').toString(),
      imageUrl: _firstString(icon, const ['large', 'small']),
      memberText: members > 0 ? '$members 位成员' : '',
      memberCount: members,
      topicCount: jsonInt(json['topics']),
      createdAt: _dateTime(json['createdAt']),
      nsfw: json['nsfw'] == true,
    );
  }

  CommunityUser? _parseUser(Map<String, dynamic>? json) {
    if (json == null) return null;
    final id = jsonInt(json['id']);
    final username = jsonString(json['username']);
    if (id <= 0 || username.isEmpty) return null;
    return CommunityUser(
      id: id,
      username: username,
      nickname: jsonString(json['nickname']),
      avatarUrl: _firstString(jsonMapOrNull(json['avatar']), const [
        'large',
        'small',
      ]),
      joinedAt: _dateTime(json['joinedAt']),
    );
  }

  CommunityUser? _fallbackUser(
    Map<String, dynamic> json,
    String? fallbackUsername,
    String? fallbackNickname,
    String? fallbackAvatarUrl,
  ) {
    final username = fallbackUsername?.trim() ?? '';
    final uid = jsonInt(json['uid']);
    if (username.isEmpty || uid <= 0) return null;
    final avatar = fallbackAvatarUrl?.trim() ?? '';
    return CommunityUser(
      id: uid,
      username: username,
      nickname: fallbackNickname?.trim() ?? '',
      avatarUrl: avatar.isNotEmpty
          ? avatar
          : BangumiEndpoints.userAvatarUrl(uid),
    );
  }

  CommunityTimelineItem? _parseTimelineItem(
    Map<String, dynamic> json, {
    String? fallbackUsername,
    String? fallbackNickname,
    String? fallbackAvatarUrl,
  }) {
    final id = jsonInt(json['id']);
    final user =
        _parseUser(jsonMapOrNull(json['user'])) ??
        // Own-timeline endpoint omits the user object and only reports `uid`.
        _fallbackUser(
          json,
          fallbackUsername,
          fallbackNickname,
          fallbackAvatarUrl,
        );
    final createdAt = _dateTime(json['createdAt']);
    if (id <= 0 || user == null || createdAt == null) return null;
    final cat = jsonInt(json['cat']);
    final type = jsonInt(json['type']);
    final memo = jsonMapOrNull(json['memo']) ?? const <String, dynamic>{};
    final source = jsonMapOrNull(json['source']);
    final parsed = _timelineContent(cat, type, memo, json['batch'] == true);
    return CommunityTimelineItem(
      id: id,
      user: user,
      description: parsed.description,
      content: parsed.content,
      rawContent: parsed.rawContent,
      imageUrls: parsed.images,
      replyCount: jsonInt(json['replies']),
      createdAt: createdAt,
      sourceName: jsonString(source?['name']),
      sourceUrl: jsonString(source?['url']),
      isStatus: cat == 5 && type == 1,
      progress: parsed.progress,
      targets: _timelineTargets(cat, memo),
      reactions: _parseReactions(json['reactions']),
    );
  }

  List<CommunityTimelineTarget> _timelineTargets(
    int cat,
    Map<String, dynamic> memo,
  ) {
    final result = <CommunityTimelineTarget>[];
    void add(CommunityTimelineTargetKind kind, Map<String, dynamic>? data) {
      final id = jsonInt(data?['id']);
      if (data == null || id <= 0) return;
      final title = kind == CommunityTimelineTargetKind.blog
          ? jsonString(data['title'])
          : _subjectTitle(data);
      result.add(
        CommunityTimelineTarget(
          kind: kind,
          id: id,
          title: title.isEmpty ? '#$id' : title,
          imageUrl: _firstString(jsonMapOrNull(data['images']), const [
            'small',
            'medium',
          ]),
          subjectType: jsonInt(data['type']),
        ),
      );
    }

    if (cat == 2) {
      add(
        CommunityTimelineTargetKind.subject,
        jsonMapOrNull(jsonMapOrNull(memo['wiki'])?['subject']),
      );
    } else if (cat == 3) {
      for (final item in jsonMapList(memo['subject'])) {
        add(CommunityTimelineTargetKind.subject, jsonMapOrNull(item['subject']));
      }
    } else if (cat == 6) {
      add(CommunityTimelineTargetKind.blog, jsonMapOrNull(memo['blog']));
    } else if (cat == 8) {
      final mono = jsonMapOrNull(memo['mono']);
      for (final item in jsonMapList(mono?['characters'])) {
        add(CommunityTimelineTargetKind.character, item);
      }
      for (final item in jsonMapList(mono?['persons'])) {
        add(CommunityTimelineTargetKind.person, item);
      }
    }
    return result;
  }

  CommunityBlog parseBlog(
    Map<String, dynamic> json, {
    String? fallbackUsername,
  }) {
    final id = jsonInt(json['id']);
    if (id <= 0) throw const FormatException('日志编号无效');
    final user =
        _parseUser(jsonMapOrNull(json['user'])) ??
        CommunityUser(
          id: jsonInt(json['uid']),
          username: fallbackUsername ?? '',
          nickname: fallbackUsername ?? '',
        );
    return CommunityBlog(
      id: id,
      title: jsonString(json['title']),
      user: user,
      content: jsonString(json['content']),
      summary: jsonString(json['summary']),
      tags: jsonList(
        json['tags'],
      ).map(jsonString).where((tag) => tag.isNotEmpty).toList(),
      isPublic: json['public'] != false,
      replyCount: jsonInt(json['replies']),
      createdAt: _dateTime(json['createdAt']),
      updatedAt: _dateTime(json['updatedAt']),
    );
  }

  CommunityTimelineReply? _parseTimelineReply(Map<String, dynamic> json) {
    final id = jsonInt(json['id']);
    final creatorId = jsonInt(json['creatorID']);
    final createdAt = _dateTime(json['createdAt']);
    if (id <= 0 || createdAt == null) return null;
    final user =
        _parseUser(jsonMapOrNull(json['user'])) ??
        CommunityUser(
          id: creatorId,
          username: creatorId > 0 ? '$creatorId' : 'unknown',
          nickname: creatorId > 0 ? '用户 $creatorId' : '未知用户',
        );
    final rawContent = jsonString(json['content']);
    var content = _plain(rawContent);
    final isDeleted = jsonInt(json['state']) != 0 && content.isEmpty;
    if (isDeleted) content = '（该回复已被删除或不可见）';
    return CommunityTimelineReply(
      id: id,
      creatorId: creatorId,
      user: user,
      content: content,
      rawContent: rawContent,
      createdAt: createdAt,
      relatedId: jsonInt(json['relatedID']),
      imageUrls: _contentImages(rawContent),
      replies: jsonMapList(json['replies'])
          .map(_parseTimelineReply)
          .whereType<CommunityTimelineReply>()
          .toList(),
      isDeleted: isDeleted,
    );
  }

  _TimelineContent _timelineContent(
    int cat,
    int type,
    Map<String, dynamic> memo,
    bool batch,
  ) {
    switch (cat) {
      case 1:
        final daily = jsonMapOrNull(memo['daily']) ?? memo;
        final target = (type == 2
                ? jsonMapList(daily['users']).map(_userName)
                : jsonMapList(daily['groups']).map((g) => jsonString(g['title'])))
            .where((name) => name.isNotEmpty)
            .take(3)
            .join('、');
        return _TimelineContent(switch (type) {
          1 => '注册成为了 Bangumi 成员',
          2 => '将 $target 加为了好友',
          3 => '加入了 $target 小组',
          4 => '创建了 $target 小组',
          _ => '进行了日常活动',
        });
      case 2:
        final wiki = jsonMapOrNull(memo['wiki']) ?? memo;
        return _TimelineContent(
          '添加或编辑了条目 ${_subjectTitle(jsonMapOrNull(wiki['subject']))}',
        );
      case 3:
        final collections = jsonMapList(memo['subject']);
        final subjects = collections
            .map((item) => jsonMapOrNull(item['subject']))
            .whereType<Map<String, dynamic>>()
            .toList();
        final names = subjects
            .map(_subjectTitle)
            .where((name) => name.isNotEmpty);
        const actions = {
          1: '想读', 2: '想看', 3: '想听', 4: '想玩',
          5: '读过', 6: '看过', 7: '听过', 8: '玩过',
          9: '在读', 10: '在看', 11: '在听', 12: '在玩',
          13: '搁置了', 14: '抛弃了',
        };
        final label = names.isEmpty
            ? '一个条目（详情暂不可用）'
            : batch
            ? '${names.take(3).join('、')} 等 ${subjects.length} 个条目'
            : names.first;
        return _TimelineContent(
          '${actions[type] ?? '更新了收藏'} $label',
          content: collections.isEmpty
              ? ''
              : jsonString(collections.first['comment']),
          images: subjects
              .map((s) => jsonString(jsonMapOrNull(s['images'])?['small']))
              .where((url) => url.isNotEmpty)
              .take(5)
              .toList(),
        );
      case 4:
        final progress = jsonMapOrNull(memo['progress']) ?? memo;
        final batchProgress = jsonMapOrNull(progress['batch']);
        final single = jsonMapOrNull(progress['single']);
        final subject =
            jsonMapOrNull(batchProgress?['subject']) ??
            jsonMapOrNull(single?['subject']);
        final title = _subjectTitle(subject);
        final timelineProgress = _parseTimelineProgress(
          batchProgress: batchProgress,
          single: single,
          subject: subject,
        );
        if (batchProgress != null) {
          final epsUpdate = jsonInt(batchProgress['epsUpdate']);
          final volsUpdate = jsonInt(batchProgress['volsUpdate']);
          final description = jsonInt(subject?['type']) == 1
              ? [
                  '读过 $title',
                  if (volsUpdate > 0) '第 $volsUpdate 卷',
                  if (epsUpdate > 0) '第 $epsUpdate 话',
                ].join(' ')
              : '观看 $title 的进度到第 $epsUpdate 话';
          return _TimelineContent(description, progress: timelineProgress);
        }
        final action = const {1: '想看', 2: '看过', 3: '抛弃了'}[type] ?? '更新了';
        final epLabel = timelineProgress?.episode?.shortLabel ?? '';
        return _TimelineContent(
          '$action $title${epLabel.isEmpty ? '' : ' $epLabel'}',
          progress: timelineProgress,
        );
      case 5:
        final status = jsonMapOrNull(memo['status']) ?? memo;
        if (type == 1) {
          final content = jsonString(status['tsukkomi']);
          return _TimelineContent(
            '发表了吐槽',
            content: _plain(content),
            rawContent: content,
          );
        }
        if (type == 0) {
          return _TimelineContent('更新了签名', content: jsonString(status['sign']));
        }
        final nickname = jsonMapOrNull(status['nickname']);
        return _TimelineContent(
          '从 ${jsonString(nickname?['before'])} 改名为 ${jsonString(nickname?['after'])}',
        );
      case 6:
        final blog = jsonMapOrNull(memo['blog']) ?? memo;
        return _TimelineContent('发表了新日志 ${jsonString(blog['title'])}');
      case 7:
        final index = jsonMapOrNull(memo['index']) ?? memo;
        return _TimelineContent(
          '${type == 0 ? '创建了' : '收藏了'}目录 ${jsonString(index['title'])}',
        );
      case 8:
        final mono = jsonMapOrNull(memo['mono']);
        final characters = jsonMapList(mono?['characters']);
        final persons = jsonMapList(mono?['persons']);
        final labels = [
          for (final (kind, entries) in [('角色', characters), ('人物', persons)])
            if (entries.map(_subjectTitle).where((n) => n.isNotEmpty).isNotEmpty)
              '$kind ${entries.map(_subjectTitle).where((n) => n.isNotEmpty).join('、')}',
        ];
        final action = type == 0 ? '创建了' : '收藏了';
        return _TimelineContent(
          labels.isEmpty
              ? '$action人物或角色（详情暂不可用）'
              : '$action${labels.join('、')}',
          images: [...characters, ...persons]
              .map(
                (t) => _absolute(
                  _firstString(jsonMapOrNull(t['images']), const [
                    'small',
                    'medium',
                    'large',
                    'grid',
                  ]),
                ),
              )
              .where((url) => url.isNotEmpty)
              .take(5)
              .toList(),
        );
      default:
        return const _TimelineContent('进行了新的活动');
    }
  }

  String _plain(String rawContent) => rawContent
      .replaceAll(_imageTag, '')
      .replaceAll(_htmlImage, '')
      .replaceAllMapped(_urlTag, (match) => match.group(1) ?? '')
      .replaceAll(_formatTag, '')
      .replaceAll('\r\n', '\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();

  CommunityTimelineProgress? _parseTimelineProgress({
    required Map<String, dynamic>? batchProgress,
    required Map<String, dynamic>? single,
    required Map<String, dynamic>? subject,
  }) {
    final subjectId = jsonInt(subject?['id']);
    if (subjectId <= 0) return null;
    final rating = jsonMapOrNull(subject?['rating']);
    final episodeJson = jsonMapOrNull(single?['episode']);
    return CommunityTimelineProgress(
      subjectId: subjectId,
      subjectName: jsonString(subject?['name']),
      subjectNameCn: jsonString(subject?['nameCN']),
      subjectType: jsonInt(subject?['type']),
      imageUrl: _firstString(jsonMapOrNull(subject?['images']), const [
        'small',
        'common',
      ]),
      score: jsonDouble(rating?['score']),
      rank: jsonInt(rating?['rank']),
      episode: episodeJson == null ? null : _parseTimelineEpisode(episodeJson),
      episodeProgress: batchProgress == null
          ? null
          : _nullablePositiveInteger(batchProgress['epsUpdate']),
      episodeTotal: jsonString(batchProgress?['epsTotal']),
      volumeProgress: batchProgress == null
          ? null
          : _nullablePositiveInteger(batchProgress['volsUpdate']),
      volumeTotal: jsonString(batchProgress?['volsTotal']),
    );
  }

  CommunityTimelineEpisode? _parseTimelineEpisode(
    Map<String, dynamic> episode,
  ) {
    final id = jsonInt(episode['id']);
    if (id <= 0) return null;
    return CommunityTimelineEpisode(
      id: id,
      subjectId: jsonInt(episode['subjectID']),
      type: jsonInt(episode['type']),
      sort: jsonDouble(episode['sort']),
      name: jsonString(episode['name']),
      nameCn: jsonString(episode['nameCN']),
      airDate: jsonString(episode['airdate']),
    );
  }

  List<String> _contentImages(String rawContent) => <String>{
    for (final match in _imageTag.allMatches(rawContent))
      if (_absolute(match.group(1)).isNotEmpty) _absolute(match.group(1)),
    for (final match in _htmlImage.allMatches(rawContent))
      if (_absolute(match.group(1)).isNotEmpty) _absolute(match.group(1)),
  }.toList();

  int? _nullablePositiveInteger(Object? value) {
    final number = jsonInt(value);
    return number > 0 ? number : null;
  }

  List<Map<String, dynamic>> _pageData(Map<String, dynamic> page) =>
      jsonMapList(page['data']);

  String _firstString(Map<String, dynamic>? map, List<String> keys) {
    if (map == null) return '';
    for (final key in keys) {
      final value = jsonString(map[key]);
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  String _subjectTitle(Map<String, dynamic>? subject) =>
      _firstString(subject, const ['nameCN', 'name']);

  String _groupUrl(Map<String, dynamic>? group) {
    final slug = jsonString(group?['name']);
    return slug.isEmpty
        ? ''
        : _baseUri.resolve('/group/${Uri.encodeComponent(slug)}').toString();
  }

  String _subjectUrl(Map<String, dynamic>? subject) {
    final id = jsonInt(subject?['id']);
    return id <= 0 ? '' : _baseUri.resolve('/subject/$id').toString();
  }

  String _userName(Map<String, dynamic>? creator) =>
      _firstString(creator, const ['nickname', 'username']);

  DateTime? _dateTime(Object? value) {
    final seconds = jsonInt(value);
    return seconds <= 0
        ? null
        : DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  }

  String _formatDateTime(DateTime value) {
    String two(int n) => n.toString().padLeft(2, '0');
    return value.year == DateTime.now().year
        ? '${two(value.month)}-${two(value.day)} ${two(value.hour)}:${two(value.minute)}'
        : '${value.year}-${two(value.month)}-${two(value.day)}';
  }

  String _absolute(String? value) {
    final url = value?.trim() ?? '';
    if (url.isEmpty) return '';
    if (url.startsWith('//')) return 'https:$url';
    return _baseUri.resolve(url).toString();
  }
}

class _TimelineContent {
  const _TimelineContent(
    this.description, {
    this.content = '',
    this.rawContent = '',
    this.images = const [],
    this.progress,
  });

  final String description;
  final String content;
  final String rawContent;
  final List<String> images;
  final CommunityTimelineProgress? progress;
}
