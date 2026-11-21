import '../../../models/community_models.dart';
import '../community_p1_parser.dart';
import 'community_account.dart';
import 'community_requests.dart';
import 'community_snapshots.dart';

class CommunityGroups {
  CommunityGroups({
    required this._account,
    required this._requests,
    required this._snapshots,
    required this._p1Parser,
  });

  final CommunityAccount _account;
  final CommunityRequests _requests;
  final CommunitySnapshots _snapshots;
  final CommunityP1Parser _p1Parser;
  int _groupMembershipRevision = 0;

  Future<CommunityPageResult<CommunityGroup>?> readCachedGroups(
    CommunityGroupMode mode,
    CommunityGroupSort sort,
  ) async {
    if (mode.requiresLogin && !_account.isAuthenticated) return null;
    final context = groupContext;
    final json = await _snapshots.read(_groupCacheKey(mode, sort));
    if (json == null ||
        context != groupContext ||
        (mode.requiresLogin && !_account.isAuthenticated)) {
      return null;
    }
    return CommunityPageResult(
      data: _p1Parser.parseGroups(json),
      total: communityPageTotal(json),
      rawCount: (json['data'] as List?)?.length ?? 0,
    );
  }

  Future<CommunityPageResult<CommunityGroup>> loadGroupPage({
    CommunityGroupMode mode = CommunityGroupMode.all,
    CommunityGroupSort sort = CommunityGroupSort.members,
    int limit = 20,
    int offset = 0,
    bool refresh = false,
  }) async {
    if (mode.requiresLogin) _account.requireAuthentication();
    final identity = _account.identityRevision;
    final context = groupContext;
    final json = await _requests.getJson(
      '/groups',
      query: {
        'mode': mode.name,
        'sort': sort.name,
        'limit': limit,
        'offset': offset,
      },
      refresh: refresh,
    );
    checkContext(context);
    if (mode.requiresLogin) _account.requireAuthentication();
    if (offset == 0) {
      await _snapshots.write(
        _groupCacheKey(mode, sort),
        json,
        identity: identity,
        accountScoped: mode.requiresLogin,
      );
    }
    checkContext(context);
    if (mode.requiresLogin) _account.requireAuthentication();
    return CommunityPageResult(
      data: _p1Parser.parseGroups(json),
      total: communityPageTotal(json),
      rawCount: (json['data'] as List?)?.length ?? 0,
    );
  }

  Future<CommunityGroupDetail?> readCachedGroupDetail(String slug) async {
    final context = groupContext;
    final bundle = await _snapshots.read('group:$slug');
    if (bundle == null || context != groupContext) return null;
    return _parseGroupBundle(bundle);
  }

  Future<CommunityGroupDetail> loadGroupPreview(String slug) async {
    final context = groupContext;
    final json = await _requests.getJson(
      '/groups/${Uri.encodeComponent(slug)}',
      refresh: true,
    );
    checkContext(context);
    return _p1Parser.parseGroupDetail(json);
  }

  Future<CommunityPageResult<CommunityTopic>> loadGroupTopics(
    String slug, {
    int offset = 0,
    int limit = 20,
    bool refresh = false,
  }) async {
    final context = groupContext;
    final page = await _requests.getJson(
      '/groups/${Uri.encodeComponent(slug)}/topics',
      query: {'limit': limit.clamp(1, 100), 'offset': offset},
      refresh: refresh,
    );
    checkContext(context);
    return CommunityPageResult(
      data: _p1Parser.parseGroupTopics(page),
      total: communityPageTotal(page),
      rawCount: (page['data'] as List?)?.length ?? 0,
    );
  }

  Future<CommunityPageResult<CommunityUser>> loadGroupMembers(
    String slug, {
    int offset = 0,
    int limit = 20,
    int? role,
    bool refresh = false,
  }) async {
    final context = groupContext;
    final page = await _requests.getJson(
      '/groups/${Uri.encodeComponent(slug)}/members',
      query: {'limit': limit.clamp(1, 100), 'offset': offset, 'role': ?role},
      refresh: refresh,
    );
    checkContext(context);
    return CommunityPageResult(
      data: _p1Parser.parseMembers(page),
      total: communityPageTotal(page),
      rawCount: (page['data'] as List?)?.length ?? 0,
    );
  }

  Future<CommunityGroupDetail> loadGroupDetail(
    String slug, {
    bool refresh = false,
  }) async {
    final identity = _account.identityRevision;
    final context = groupContext;
    final encoded = Uri.encodeComponent(slug);
    Future<Map<String, dynamic>?> optionalPage(
      String path,
      Map<String, dynamic> query,
    ) async {
      try {
        final page = await _requests
            .getJson(path, query: query, refresh: refresh)
            .timeout(const Duration(seconds: 12));
        if (page['data'] is! List) return null;
        return page;
      } catch (_) {
        return null;
      }
    }

    final values = await Future.wait([
      _requests.getJson('/groups/$encoded', refresh: refresh),
      optionalPage('/groups/$encoded/members', {
        'role': CommunityGroupRole.member.value,
        'limit': 20,
        'offset': 0,
      }),
      optionalPage('/groups/$encoded/members', {
        'role': CommunityGroupRole.creator.value,
        'limit': 10,
        'offset': 0,
      }),
      optionalPage('/groups/$encoded/members', {
        'role': CommunityGroupRole.moderator.value,
        'limit': 10,
        'offset': 0,
      }),
      optionalPage('/groups/$encoded/topics', const {'limit': 20, 'offset': 0}),
    ]);
    checkContext(context);
    final managementRows = <dynamic>[
      ...(values[2]?['data'] as List? ?? const []),
      ...(values[3]?['data'] as List? ?? const []),
    ];
    final bundle = <String, dynamic>{
      'group': values[0],
      'members': values[1],
      'moderators': {'data': managementRows},
      'topics': values[4],
      'unavailable_sections': [
        if (values[1] == null) CommunityGroupSection.members.name,
        if (values[2] == null || values[3] == null)
          CommunityGroupSection.moderators.name,
        if (values[4] == null) CommunityGroupSection.topics.name,
      ],
    };
    await _snapshots.write(
      'group:$slug',
      bundle,
      identity: identity,
      accountScoped: true,
    );
    checkContext(context);
    return _parseGroupBundle(bundle);
  }

  (int, int, int) get groupContext => (
    _account.identityRevision,
    _groupMembershipRevision,
    _account.contentRevision,
  );
  void checkContext((int, int, int) context) {
    if (context != groupContext) {
      throw const FormatException('账号或小组状态已变化，请刷新小组');
    }
  }

  /// A website membership operation must not reuse a pre-operation API read.
  void invalidateGroupMembership() {
    _groupMembershipRevision++;
    _requests.removeJsonWhere((key) => key.startsWith('/groups'));
    _requests.removeHtmlWhere((key) => key.contains('/group'));
  }

  CommunityGroupDetail _parseGroupBundle(Map<String, dynamic> bundle) {
    final group = _map(bundle['group']);
    if (group == null) throw const FormatException('小组缓存损坏');
    return _p1Parser.parseGroupDetail(
      group,
      membersPage: _map(bundle['members']),
      moderatorsPage: _map(bundle['moderators']),
      topicsPage: _map(bundle['topics']),
      unavailableSections: {
        for (final section in CommunityGroupSection.values)
          if ((bundle['unavailable_sections'] as List?)?.contains(
                section.name,
              ) ==
              true)
            section,
      },
    );
  }

  String _groupCacheKey(CommunityGroupMode mode, CommunityGroupSort sort) =>
      'groups:${mode.name}:${sort.name}';

  Map<String, dynamic>? _map(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : null;
}
