import 'dart:async';

import '../../../models/bangumi_models.dart';
import '../../../models/community_models.dart';
import 'community_account.dart';
import 'community_requests.dart';
import 'community_snapshots.dart';

class CommunityFriends {
  CommunityFriends({
    required this._account,
    required this._requests,
    required this._snapshots,
    required this._maxFriendPages,
    required this._loadFriends,
    required this._addFriend,
  });

  final CommunityAccount _account;
  final CommunityRequests _requests;
  final CommunitySnapshots _snapshots;
  final int _maxFriendPages;
  final Future<CommunityPageResult<BangumiUser>> Function(
    String, {
    required int limit,
    required int offset,
    required bool refresh,
  })
  _loadFriends;
  final Future<void> Function(String) _addFriend;
  final Map<String, _CachedFriends> _friendsCache = {};
  int _friendRevision = 0;

  void clearCache() => _friendsCache.clear();

  Future<String> loadUserBiography(
    String username, {
    bool refresh = false,
  }) async {
    final json = await _requests.getJson(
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
          DateTime.now().difference(cached.createdAt) < _friendsCacheTtl) {
        return cached.page;
      }
    }
    final encoded = Uri.encodeComponent(username);
    final json = await _requests.getJson(
      '/users/$encoded/friends',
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
    final total = (json['total'] as num?)?.toInt() ?? rawCount;
    final page = CommunityPageResult(
      data: users,
      total: total,
      rawCount: rawCount,
    );
    _storeIn(
      _friendsCache,
      cacheKey,
      _CachedFriends(page, DateTime.now()),
      (value) => value.createdAt,
      _friendsCacheTtl,
    );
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
      final page = await _loadFriends(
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
      if (consumed == 0 || pages >= _maxFriendPages) break;
      offset += consumed;
    } while (offset < total);
    return friends;
  }

  Future<void> addFriend(String username) async {
    _account.requireAuthentication();
    final value = username.trim();
    if (value.isEmpty) throw Exception('用户名无效');
    final encoded = Uri.encodeComponent(value);
    await _requests.putJson('/friends/$encoded', data: const {});
    _invalidateFriendRelations();
  }

  /// Accepts exactly the user carried by a P1 friend-request notice.
  Future<void> acceptFriendRequest(BangumiNotice notice) async {
    final sender = notice.sender;
    if (!notice.isFriendRequest || sender == null) {
      throw const FormatException('这不是可接受的好友申请');
    }
    await _addFriend(sender.username);
  }

  Future<void> removeFriend(String username) async {
    _account.requireAuthentication();
    final value = username.trim();
    if (value.isEmpty) throw Exception('用户名无效');
    final encoded = Uri.encodeComponent(value);
    await _requests.deleteJson('/friends/$encoded');
    _invalidateFriendRelations();
  }

  /// Returns whether [username] is already a friend.
  ///
  /// Uses `GET /p1/users/{username}` (`isFriend`) so it matches the same
  /// username lookup as [addFriend], instead of walking a possibly nested
  /// friends list.
  Future<bool> isFriend(String username) async {
    _account.requireAuthentication();
    final context = _friendContext;
    final value = username.trim();
    if (value.isEmpty) return false;
    final me = _account.username;
    if (me != null && value.toLowerCase() == me.toLowerCase()) return false;
    final json = await _requests.getJson(
      '/users/${Uri.encodeComponent(value)}',
    );
    _checkFriendContext(context);
    return json['isFriend'] == true;
  }

  Future<bool?> readCachedFriendStatus(String username) async {
    final snapshot = await _snapshots.read(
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
      _snapshots.write(
        'friend-status:${username.trim().toLowerCase()}',
        {
          'accepted': accepted,
          'checked_at': DateTime.now().toUtc().toIso8601String(),
        },
        identity: _account.identityRevision,
        accountScoped: true,
      );

  (int, int) get _friendContext => (_account.identityRevision, _friendRevision);
  void _checkFriendContext((int, int) context) {
    if (context != _friendContext) {
      throw const FormatException('账号或好友关系已变化，请刷新好友列表');
    }
  }

  void _invalidateFriendRelations() {
    _friendRevision++;
    _friendsCache.clear();
    unawaited(_snapshots.removePrefix('friend-status:'));
    _requests.removeJsonWhere(
      (key) =>
          key.contains('/users/') ||
          key.contains('/notify') ||
          key.startsWith('list:/timeline'),
    );
  }

  /// Bounds the in-memory caches: purge expired entries and cap total size
  /// (Dart maps keep insertion order, so the oldest entries go first).
  static const int _cacheMaxEntries = 400;

  /// Read check and write-time purge must agree: [_storeIn] evicts anything
  /// older than the TTL it is handed, so a shorter write TTL silently caps the
  /// window the read check believes it has.
  static const Duration _friendsCacheTtl = Duration(minutes: 10);

  static void _storeIn<T>(
    Map<String, T> cache,
    String key,
    T entry,
    DateTime Function(T value) createdAtOf,
    Duration ttl,
  ) {
    cache[key] = entry;
    final cutoff = DateTime.now().subtract(ttl);
    cache.removeWhere((_, value) => createdAtOf(value).isBefore(cutoff));
    if (cache.length > _cacheMaxEntries) {
      final excess = cache.length - _cacheMaxEntries;
      for (final old in cache.keys.take(excess).toList()) {
        cache.remove(old);
      }
    }
  }
}

class _CachedFriends {
  const _CachedFriends(this.page, this.createdAt);

  final CommunityPageResult<BangumiUser> page;
  final DateTime createdAt;
}
