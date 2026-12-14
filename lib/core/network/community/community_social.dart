part of '../community_service.dart';

mixin _CommunitySocialMixin on _CommunityServiceBase {
  static const _cacheMaxEntries = 400;
  static const _friendsCacheTtl = Duration(minutes: 10);

  final Map<String, ({CommunityPageResult<BangumiUser> page, DateTime at})>
  _friendsCache = {};
  int _friendRevision = 0;

  @override
  void _clearFriendsCache() => _friendsCache.clear();

  (int, int) get _friendContext => (_identityRevision, _friendRevision);

  void _checkFriendContext((int, int) context) {
    if (context != _friendContext) {
      throw const FormatException('账号或好友关系已变化，请刷新好友列表');
    }
  }

  void _invalidateFriendRelations() {
    _friendRevision++;
    _friendsCache.clear();
    unawaited(_removeSnapshotPrefix('friend-status:'));
    _jsonCache.removeWhere(
      (key) =>
          key.contains('/users/') ||
          key.contains('/notify') ||
          key.startsWith('list:/timeline'),
    );
  }

  Future<String> loadUserBiography(
    String username, {
    bool refresh = false,
  }) async {
    final json = await _getJson(
      '/users/${Uri.encodeComponent(username.trim())}',
      refresh: refresh,
    );
    return json['bio'] is String ? json['bio'] as String : '';
  }

  Future<CommunityPageResult<BangumiUser>> loadFriends(
    String username, {
    int limit = 30,
    int offset = 0,
    bool refresh = false,
  }) async {
    final context = _friendContext;
    final cacheKey = '$username:$limit:$offset';
    if (!refresh) {
      final cached = _friendsCache[cacheKey];
      if (cached != null &&
          DateTime.now().difference(cached.at) < _friendsCacheTtl) {
        return cached.page;
      }
    }
    final json = await _getJson(
      '/users/${Uri.encodeComponent(username)}/friends',
      query: {'limit': limit, 'offset': offset},
      refresh: refresh,
    );
    _checkFriendContext(context);
    final data = json['data'];
    final users = data is List
        ? data
              .whereType<Map>()
              .map(
                (item) => BangumiUser.fromJson(Map<String, dynamic>.from(item)),
              )
              .where((user) => user.username.isNotEmpty)
              .toList()
        : const <BangumiUser>[];
    final rawCount = data is List ? data.length : 0;
    final page = CommunityPageResult(
      data: users,
      total: (json['total'] as num?)?.toInt() ?? rawCount,
      rawCount: rawCount,
    );
    _friendsCache[cacheKey] = (page: page, at: DateTime.now());
    final cutoff = DateTime.now().subtract(_friendsCacheTtl);
    _friendsCache.removeWhere((_, entry) => entry.at.isBefore(cutoff));
    if (_friendsCache.length > _cacheMaxEntries) {
      for (final old
          in _friendsCache.keys
              .take(_friendsCache.length - _cacheMaxEntries)
              .toList()) {
        _friendsCache.remove(old);
      }
    }
    return page;
  }

  /// Loads every public friend page for [username].
  Future<List<BangumiUser>> loadAllFriends(
    String username, {
    bool refresh = false,
    int pageSize = 30,
  }) async {
    final context = _friendContext;
    final friends = <BangumiUser>[];
    final known = <String>{};
    var offset = 0;
    var total = 0;
    var pages = 0;
    do {
      final page = await loadFriends(
        username,
        limit: pageSize.clamp(1, 100),
        offset: offset,
        refresh: refresh,
      );
      _checkFriendContext(context);
      for (final friend in page.data) {
        final key = friend.username.trim().toLowerCase();
        if (key.isNotEmpty && known.add(key)) friends.add(friend);
      }
      total = page.total;
      pages++;
      final consumed = page.rawCount ?? page.data.length;
      if (consumed == 0 || pages >= CommunityService.maxFriendPages) break;
      offset += consumed;
    } while (offset < total);
    return friends;
  }

  Future<void> addFriend(String username) async {
    _requireAuthentication();
    final value = username.trim();
    if (value.isEmpty) throw Exception('用户名无效');
    await _putJson('/friends/${Uri.encodeComponent(value)}', data: const {});
    _invalidateFriendRelations();
  }

  /// Accepts exactly the user carried by a P1 friend-request notice.
  Future<void> acceptFriendRequest(BangumiNotice notice) async {
    final sender = notice.sender;
    if (!notice.isFriendRequest || sender == null) {
      throw const FormatException('这不是可接受的好友申请');
    }
    await addFriend(sender.username);
  }

  Future<void> removeFriend(String username) async {
    _requireAuthentication();
    final value = username.trim();
    if (value.isEmpty) throw Exception('用户名无效');
    await _deleteJson('/friends/${Uri.encodeComponent(value)}');
    _invalidateFriendRelations();
  }

  /// Returns whether [username] is already a friend.
  Future<bool> isFriend(String username) async {
    _requireAuthentication();
    final context = _friendContext;
    final value = username.trim();
    if (value.isEmpty) return false;
    final me = _currentUsername;
    if (me != null && value.toLowerCase() == me.toLowerCase()) return false;
    final json = await _getJson('/users/${Uri.encodeComponent(value)}');
    _checkFriendContext(context);
    return json['isFriend'] == true;
  }

  Future<bool?> readCachedFriendStatus(String username) async {
    final snapshot = await _readSnapshot(
      'friend-status:${username.trim().toLowerCase()}',
    );
    final time = DateTime.tryParse(snapshot?['checked_at']?.toString() ?? '');
    if (time == null ||
        DateTime.now().difference(time) > const Duration(minutes: 10)) {
      return null;
    }
    return snapshot?['accepted'] is bool ? snapshot!['accepted'] as bool : null;
  }

  Future<void> cacheFriendStatus(String username, bool accepted) =>
      _writeSnapshot(
        'friend-status:${username.trim().toLowerCase()}',
        {
          'accepted': accepted,
          'checked_at': DateTime.now().toUtc().toIso8601String(),
        },
        identity: _identityRevision,
        accountScoped: true,
      );

  // --- Notices (电波提醒) ---

  Future<CommunityPageResult<BangumiNotice>> loadNotices({
    int limit = 40,
    bool unreadOnly = false,
    bool refresh = false,
  }) async {
    _requireAuthentication();
    final page = await _getJson(
      '/notify',
      query: {'limit': limit.clamp(1, 40), if (unreadOnly) 'unread': true},
      refresh: refresh,
    );
    return CommunityPageResult(
      data: _p1Parser.parseNotices(page),
      total: _communityPageTotal(page),
    );
  }

  /// Loads the reply excerpts referenced by a page of notices.
  Future<Map<int, String>> loadNoticeContents(
    Iterable<BangumiNotice> notices, {
    bool refresh = false,
    void Function(Map<int, String> contents, Set<int> completedIds)? onProgress,
  }) async {
    final identity = _identityRevision;
    final batches =
        <String, ({CommunityTopic topic, List<BangumiNotice> notices})>{};
    for (final notice in notices) {
      final topic = notice.nativeTopic;
      if (topic == null || !notice.canLoadReplyContent) continue;
      final key = '${topic.kind.name}:${notice.mainId}';
      batches
          .putIfAbsent(key, () => (topic: topic, notices: []))
          .notices
          .add(notice);
    }

    final contents = <int, String>{};
    final pending = batches.values.toList();
    for (var index = 0; index < pending.length; index += 4) {
      final end = (index + 4).clamp(0, pending.length);
      await Future.wait(
        pending.sublist(index, end).map((batch) async {
          try {
            final detail = await loadTopic(batch.topic, refresh: refresh);
            final postsById = <int, CommunityPost>{};
            for (final post in detail.posts) {
              final id = CommunityService.parseReplyId(post.id);
              if (id != null) postsById[id] = post;
            }
            for (final notice in batch.notices) {
              final post = postsById[notice.relatedId];
              if (post == null) continue;
              final body = post.body.trim();
              if (body.isNotEmpty) {
                contents[notice.id] = body;
              } else if (post.images.isNotEmpty) {
                contents[notice.id] = '（图片回复）';
              }
            }
          } catch (_) {
            // A detail failure must not hide or fail the parent notice list.
          }
          if (identity == _identityRevision) {
            onProgress?.call(Map.unmodifiable(contents), {
              for (final notice in batch.notices) notice.id,
            });
          }
        }),
      );
    }
    return identity == _identityRevision ? contents : {};
  }

  /// Mark notices read. Empty [ids] clears all unread.
  Future<void> clearNotices({List<int> ids = const []}) async {
    _requireAuthentication();
    await _postJson('/clear-notify', data: {if (ids.isNotEmpty) 'id': ids});
    _jsonCache.removeWhere((key) => key.contains('/notify'));
  }
}
