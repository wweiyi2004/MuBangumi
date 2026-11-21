import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/account_content_preferences.dart';
import '../../models/bangumi_index.dart';
import '../../models/bangumi_models.dart';
import '../../models/community_models.dart';
import '../auth/website_identity.dart';
import '../auth/website_session.dart';
import '../diagnostics/account_diagnostics.dart';
import '../storage/community_cache.dart';
import 'account_diagnostics_interceptor.dart';
import 'bangumi_user_agent.dart';
import 'community/community_account.dart';
import 'community/community_blogs.dart';
import 'community/community_friends.dart';
import 'community/community_group_publication.dart';
import 'community/community_groups.dart';
import 'community/community_indexes.dart';
import 'community/community_mono_collections.dart';
import 'community/community_notices.dart';
import 'community/community_requests.dart';
import 'community/community_snapshots.dart';
import 'community/community_timeline.dart';
import 'community/community_topic_reads.dart';
import 'community/community_topic_writes.dart';
import 'community_html_parser.dart';
import 'community_p1_parser.dart';

export 'community/community_request_errors.dart'
    show
        bangumiInternalErrorNotice,
        isBangumiInternalError,
        looksLikeWebsiteLoginPage,
        PrivateGroupMembershipException;

/// Per-account entry point for the community network operations.
class CommunityService {
  /// Hard stop so two large public friend lists cannot walk unbounded P1 pages.
  static const maxFriendPages = 100;
  CommunityService({
    Dio? htmlDio,
    Dio? p1Dio,
    WebsiteSessionStore? sessionStore,
    CommunityCache? cache,
    AccountDiagnostics? diagnostics,
  }) : _diagnostics = diagnostics ?? AccountDiagnostics(),
       _sessionStore = sessionStore ?? WebsiteSessionStore(),
       _persistentCache = cache ?? CommunityCache.shared,
       _htmlDio =
           htmlDio ??
           Dio(
             BaseOptions(
               baseUrl: 'https://bgm.tv',
               connectTimeout: const Duration(seconds: 12),
               receiveTimeout: const Duration(seconds: 20),
               responseType: ResponseType.plain,
               headers: const {
                 'User-Agent': muBangumiUserAgent,
                 'Accept': 'text/html,application/xhtml+xml',
               },
             ),
           ),
       _p1Dio =
           p1Dio ??
           Dio(
             BaseOptions(
               baseUrl: 'https://next.bgm.tv',
               connectTimeout: const Duration(seconds: 12),
               receiveTimeout: const Duration(seconds: 20),
               responseType: ResponseType.json,
               headers: const {
                 'User-Agent': muBangumiUserAgent,
                 'Accept': 'application/json',
               },
             ),
           ) {
    _htmlDio.interceptors.add(
      AccountDiagnosticsInterceptor(_diagnostics, AccountArea.communityWebsite),
    );
    _p1Dio.interceptors.add(
      AccountDiagnosticsInterceptor(_diagnostics, AccountArea.communityApi),
    );
  }

  Future<WebsiteSessionSnapshot> Function()? websiteSessionGuard;
  WebsiteSessionFailureReporter? onWebsiteSessionFailure;

  @visibleForTesting
  CommunityService.test({
    Dio? htmlDio,
    Dio? p1Dio,
    WebsiteSessionStore? sessionStore,
    CommunityCache? cache,
  }) : this(
         htmlDio: htmlDio,
         p1Dio: p1Dio,
         sessionStore: sessionStore,
         cache: cache,
       );

  void dispose() {
    _account.invalidateIdentity();
    _htmlDio.close(force: true);
    _p1Dio.close(force: true);
    _requests.clearHtml();
    _requests.clearJson();
    _friends.clearCache();
    _account.dispose();
  }

  final Dio _htmlDio;
  final Dio _p1Dio;
  final AccountDiagnostics _diagnostics;
  final WebsiteSessionStore _sessionStore;
  final CommunityCache _persistentCache;

  // Read the current hook each time the client needs it.
  late final _account = CommunityAccount(
    p1Dio: _p1Dio,
    sessionStore: _sessionStore,
    isAuthenticated: () => isAuthenticated,
    readWebsiteSessionGuard: () => websiteSessionGuard,
  );
  late final _requests = CommunityRequests(
    htmlDio: _htmlDio,
    p1Dio: _p1Dio,
    diagnostics: _diagnostics,
    readIdentity: () => _account.identityRevision,
    checkIdentity: _account.checkIdentity,
    requireAuthentication: _account.requireAuthentication,
    isAuthenticated: () => isAuthenticated,
    requireSession: _account.requireWebsiteSession,
    readUnauthorizedRefresh: () => onUnauthorizedRefresh,
    readFailureReporter: () => onWebsiteSessionFailure,
  );
  late final _snapshots = CommunitySnapshots(
    cache: _persistentCache,
    readIdentity: () => _account.identityRevision,
    readUsername: () => _account.username,
    isAuthenticated: () => isAuthenticated,
  );
  late final _preferences = CommunityAccountPreferences(
    account: _account,
    requests: _requests,
    refreshContent: refreshContentAfterPreferenceChange,
  );
  late final _indexes = CommunityIndexes(
    account: _account,
    requests: _requests,
  );
  final _htmlParser = CommunityHtmlParser();
  final _p1Parser = CommunityP1Parser();

  late final _monoCollections = CommunityMonoCollections(
    account: _account,
    requests: _requests,
    snapshots: _snapshots,
  );
  late final _blogs = CommunityBlogs(
    account: _account,
    requests: _requests,
    snapshots: _snapshots,
    p1Parser: _p1Parser,
    canEditBlog: canEditBlog,
    loadUserBlogs: loadUserBlogs,
    loadBlog: loadBlog,
  );

  late final _friends = CommunityFriends(
    account: _account,
    requests: _requests,
    snapshots: _snapshots,
    maxFriendPages: maxFriendPages,
    loadFriends: loadFriends,
    addFriend: addFriend,
  );
  late final _notices = CommunityNotices(
    account: _account,
    requests: _requests,
    p1Parser: _p1Parser,
    loadTopic: loadTopic,
    parseReplyId: parseReplyId,
  );

  late final _groups = CommunityGroups(
    account: _account,
    requests: _requests,
    snapshots: _snapshots,
    p1Parser: _p1Parser,
  );
  late final _groupPublication = CommunityGroupPublication(
    account: _account,
    requests: _requests,
    createdGroupTopic: createdGroupTopic,
    findSubmittedGroupTopic: findSubmittedGroupTopic,
  );

  late final _topicReads = CommunityTopicReads(
    account: _account,
    requests: _requests,
    snapshots: _snapshots,
    p1Parser: _p1Parser,
    htmlParser: _htmlParser,
    readGroupContext: () => _groups.groupContext,
    checkGroupContext: _groups.checkContext,
    resolveTopicId: resolveTopicId,
  );
  late final _topicWrites = CommunityTopicWrites(
    account: _account,
    requests: _requests,
    canManagePost: canManagePost,
    resolveTopicId: resolveTopicId,
    parseReplyId: parseReplyId,
  );

  late final _timeline = CommunityTimeline(
    account: _account,
    requests: _requests,
    snapshots: _snapshots,
    p1Parser: _p1Parser,
    canDeleteTimeline: canDeleteTimeline,
    decodeCachedTimeline: decodeCachedTimeline,
    loadFreshTimelinePage: loadFreshTimelinePage,
    loadTimeline: loadTimeline,
    loadUserTimeline: loadUserTimeline,
  );

  void releaseMemory() {
    _requests.releaseMemory();
    _friends.clearCache();
  }

  /// A website membership operation must not reuse a pre-operation API read.
  void invalidateGroupMembership() => _groups.invalidateGroupMembership();

  int get identityRevision => _account.identityRevision;

  ValueListenable<String?> get accountChanges => _account.accountChanges;
  ValueListenable<int> get contentPreferencesChanges =>
      _account.contentPreferencesChanges;

  Future<AccountContentPreferences> loadContentPreferences() =>
      _preferences.loadContentPreferences();

  Future<AccountContentPreferences> setNsfwPreference(bool enabled) =>
      _preferences.setNsfwPreference(enabled);

  /// Also used after the user saves through the official website fallback.
  Future<void> refreshContentAfterPreferenceChange() async {
    _account.requireAuthentication();
    final identity = _account.identityRevision;
    _account.invalidateContent();
    _requests.clearJson();
    _requests.clearHtml();
    await _snapshots.removeTimeline();
    if (identity == _account.identityRevision && isAuthenticated) {
      _account.notifyContentPreferencesChanged();
    }
  }

  /// Called once on HTTP 401; return true if a new token was applied.
  Future<bool> Function()? onUnauthorizedRefresh;

  bool get isAuthenticated => _account.hasAccessToken;

  String? get currentUsername => _account.username;
  void setAccessToken(String? token) {
    _account.setAccessToken(token);
    _requests.clearJson();
    _friends.clearCache();
  }

  void setCurrentUsername(
    String? username, {
    String nickname = '',
    String avatarUrl = '',
  }) {
    _account.setCurrentUsername(
      username,
      nickname: nickname,
      avatarUrl: avatarUrl,
      invalidateCaches: () {
        _requests.clearJson();
        _requests.clearHtml();
        _friends.clearCache();
      },
      rememberOwner: _snapshots.rememberOwner,
    );
  }

  Future<void> clearAccountCache() async {
    _requests.clearJson();
    _requests.clearHtml();
    return _snapshots.clearAccountData(afterClear: _friends.clearCache);
  }

  /// HTML posts use ids like `post_3999409`; P1 uses bare integers.
  static int? parseReplyId(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return null;
    final direct = int.tryParse(value);
    if (direct != null && direct > 0) return direct;
    final match = RegExp(r'(\d+)').firstMatch(value);
    if (match == null) return null;
    return int.tryParse(match.group(1)!);
  }

  Future<CommunityPageResult<BangumiIndex>> loadIndexes({
    BangumiIndexMode mode = BangumiIndexMode.hot,
    String? username,
    int offset = 0,
    int limit = 24,
    bool refresh = false,
  }) => _indexes.loadIndexes(
    mode: mode,
    username: username,
    offset: offset,
    limit: limit,
    refresh: refresh,
  );

  Future<BangumiIndex> loadIndex(int id, {bool refresh = false}) =>
      _indexes.loadIndex(id, refresh: refresh);

  Future<CommunityPageResult<BangumiIndexEntry>> loadIndexEntries(
    int id, {
    int offset = 0,
    int limit = 24,
    bool animeOnly = true,
    bool refresh = false,
  }) => _indexes.loadIndexEntries(
    id,
    offset: offset,
    limit: limit,
    animeOnly: animeOnly,
    refresh: refresh,
  );

  Future<int> saveIndex({
    BangumiIndex? original,
    required String title,
    required String description,
    required bool isPrivate,
  }) => _indexes.saveIndex(
    original: original,
    title: title,
    description: description,
    isPrivate: isPrivate,
  );

  Future<void> collectIndex(int id, bool collected) =>
      _indexes.collectIndex(id, collected);

  Future<void> addIndexSubject(int id, int subjectId, {String comment = ''}) =>
      _indexes.addIndexSubject(id, subjectId, comment: comment);

  Future<void> updateIndexEntry(
    int id,
    BangumiIndexEntry entry, {
    required int order,
    required String comment,
  }) => _indexes.updateIndexEntry(id, entry, order: order, comment: comment);

  Future<void> removeIndexEntry(int id, int entryId) =>
      _indexes.removeIndexEntry(id, entryId);

  Future<void> deleteIndex(int id) => _indexes.deleteIndex(id);

  Future<CommunityMonoCollection> loadMonoCollection(
    CommunityTimelineTargetKind kind,
    int id, {
    bool refresh = false,
  }) => _monoCollections.loadMonoCollection(kind, id, refresh: refresh);

  Future<void> setMonoCollection(
    CommunityTimelineTargetKind kind,
    int id, {
    required bool collected,
  }) => _monoCollections.setMonoCollection(kind, id, collected: collected);

  Future<CommunityPageResult<CommunityBlog>> loadUserBlogs(
    String username, {
    int offset = 0,
    int limit = 20,
    bool refresh = false,
  }) => _blogs.loadUserBlogs(
    username,
    offset: offset,
    limit: limit,
    refresh: refresh,
  );

  Future<CommunityBlog> loadBlog(int id, {bool refresh = false}) =>
      _blogs.loadBlog(id, refresh: refresh);

  bool canEditBlog(CommunityBlog blog) => _blogs.canEditBlog(blog);

  Future<void> saveBlog({
    CommunityBlog? original,
    required String title,
    required String content,
    required List<String> tags,
    required bool isPublic,
    String? turnstileToken,
  }) => _blogs.saveBlog(
    original: original,
    title: title,
    content: content,
    tags: tags,
    isPublic: isPublic,
    turnstileToken: turnstileToken,
  );

  Future<String> loadUserBiography(String username, {bool refresh = false}) =>
      _friends.loadUserBiography(username, refresh: refresh);

  Future<CommunityPageResult<BangumiUser>> loadFriends(
    String username, {
    int limit = 30,
    int offset = 0,
    bool refresh = false,
  }) => _friends.loadFriends(
    username,
    limit: limit,
    offset: offset,
    refresh: refresh,
  );

  /// Loads every public friend page for [username].
  Future<List<BangumiUser>> loadAllFriends(
    String username, {
    bool refresh = false,
    int pageSize = 30,
  }) => _friends.loadAllFriends(username, refresh: refresh, pageSize: pageSize);

  Future<void> addFriend(String username) => _friends.addFriend(username);

  /// Accepts exactly the user carried by a P1 friend-request notice.
  Future<void> acceptFriendRequest(BangumiNotice notice) =>
      _friends.acceptFriendRequest(notice);

  Future<void> removeFriend(String username) => _friends.removeFriend(username);

  /// Returns whether [username] is already a friend.
  ///
  /// Uses `GET /p1/users/{username}` (`isFriend`) so it matches the same
  /// username lookup as [addFriend], instead of walking a possibly nested
  /// friends list.
  Future<bool> isFriend(String username) => _friends.isFriend(username);

  Future<bool?> readCachedFriendStatus(String username) =>
      _friends.readCachedFriendStatus(username);

  Future<void> cacheFriendStatus(String username, bool accepted) =>
      _friends.cacheFriendStatus(username, accepted);

  /// 电波提醒（P1 OAuth，无需网站 Cookie）。
  Future<CommunityPageResult<BangumiNotice>> loadNotices({
    int limit = 40,
    bool unreadOnly = false,
    bool refresh = false,
  }) => _notices.loadNotices(
    limit: limit,
    unreadOnly: unreadOnly,
    refresh: refresh,
  );

  /// Loads the reply excerpts referenced by a page of notices.
  ///
  /// Notices for the same topic share one request. Unsupported notice types,
  /// deleted replies without visible content, and transient failures are
  /// omitted so the notification list itself remains usable.
  Future<Map<int, String>> loadNoticeContents(
    Iterable<BangumiNotice> notices, {
    bool refresh = false,
    void Function(Map<int, String> contents, Set<int> completedIds)? onProgress,
  }) => _notices.loadNoticeContents(
    notices,
    refresh: refresh,
    onProgress: onProgress,
  );

  /// Mark notices read. Empty [ids] clears all unread.
  Future<void> clearNotices({List<int> ids = const []}) =>
      _notices.clearNotices(ids: ids);

  Future<CommunityPageResult<CommunityGroup>?> readCachedGroups(
    CommunityGroupMode mode,
    CommunityGroupSort sort,
  ) => _groups.readCachedGroups(mode, sort);

  Future<CommunityPageResult<CommunityGroup>> loadGroupPage({
    CommunityGroupMode mode = CommunityGroupMode.all,
    CommunityGroupSort sort = CommunityGroupSort.members,
    int limit = 20,
    int offset = 0,
    bool refresh = false,
  }) => _groups.loadGroupPage(
    mode: mode,
    sort: sort,
    limit: limit,
    offset: offset,
    refresh: refresh,
  );

  Future<CommunityGroupDetail?> readCachedGroupDetail(String slug) =>
      _groups.readCachedGroupDetail(slug);

  Future<CommunityGroupDetail> loadGroupPreview(String slug) =>
      _groups.loadGroupPreview(slug);

  Future<CommunityPageResult<CommunityTopic>> loadGroupTopics(
    String slug, {
    int offset = 0,
    int limit = 20,
    bool refresh = false,
  }) => _groups.loadGroupTopics(
    slug,
    offset: offset,
    limit: limit,
    refresh: refresh,
  );

  Future<CommunityPageResult<CommunityUser>> loadGroupMembers(
    String slug, {
    int offset = 0,
    int limit = 20,
    int? role,
    bool refresh = false,
  }) => _groups.loadGroupMembers(
    slug,
    offset: offset,
    limit: limit,
    role: role,
    refresh: refresh,
  );

  Future<CommunityGroupDetail> loadGroupDetail(
    String slug, {
    bool refresh = false,
  }) => _groups.loadGroupDetail(slug, refresh: refresh);

  Future<CommunityTopic> createGroupTopic({
    required String slug,
    required String title,
    required String content,
    required String turnstileToken,
  }) => _groupPublication.createGroupTopic(
    slug: slug,
    title: title,
    content: content,
    turnstileToken: turnstileToken,
  );

  CommunityTopic createdGroupTopic({
    required String slug,
    required String title,
    required int id,
  }) => _groupPublication.createdGroupTopic(slug: slug, title: title, id: id);

  /// Read-only reconciliation. A missing match is inconclusive (moderation,
  /// indexing delay, or an older page), never permission to replay the POST.
  Future<CommunityTopic?> findSubmittedGroupTopic({
    required String slug,
    required String title,
    required String content,
    required DateTime? attemptedAt,
  }) => _groupPublication.findSubmittedGroupTopic(
    slug: slug,
    title: title,
    content: content,
    attemptedAt: attemptedAt,
  );

  Future<CommunityPageResult<CommunityTopic>?> readCachedTopics(
    RakuenMode mode,
  ) => _topicReads.readCachedTopics(mode);

  Future<CommunityPageResult<CommunityTopic>> loadTopicPage(
    RakuenMode mode, {
    int limit = 20,
    int offset = 0,
    bool refresh = false,
  }) => _topicReads.loadTopicPage(
    mode,
    limit: limit,
    offset: offset,
    refresh: refresh,
  );

  Future<CommunityTopicDetail> loadTopic(
    CommunityTopic topic, {
    bool refresh = false,
  }) => _topicReads.loadTopic(topic, refresh: refresh);

  /// Topics under a single subject (条目讨论).
  Future<List<CommunityTopic>> loadTopicsForSubject(
    int subjectId, {
    int limit = 20,
    int offset = 0,
    bool refresh = false,
  }) => _topicReads.loadTopicsForSubject(
    subjectId,
    limit: limit,
    offset: offset,
    refresh: refresh,
  );

  /// Prefer the numeric topic id; fall back to parsing web/rakuen URLs.
  int? resolveTopicId(CommunityTopic topic) =>
      _topicReads.resolveTopicId(topic);

  Future<void> createSubjectTopic({
    required int subjectId,
    required String title,
    required String content,
    required String turnstileToken,
  }) => _topicWrites.createSubjectTopic(
    subjectId: subjectId,
    title: title,
    content: content,
    turnstileToken: turnstileToken,
  );

  /// Read-back never interprets an absent match as permission to post again.
  Future<int?> findSubmittedSubjectTopic({
    required int subjectId,
    required String title,
    required String content,
    required DateTime? attemptedAt,
  }) => _topicWrites.findSubmittedSubjectTopic(
    subjectId: subjectId,
    title: title,
    content: content,
    attemptedAt: attemptedAt,
  );

  bool canManagePost(CommunityTopic topic, CommunityPost post) =>
      _topicWrites.canManagePost(topic, post);

  Future<void> editPost({
    required CommunityTopic topic,
    required CommunityPost post,
    required String content,
    String? title,
  }) => _topicWrites.editPost(
    topic: topic,
    post: post,
    content: content,
    title: title,
  );

  Future<void> deletePost({
    required CommunityTopic topic,
    required CommunityPost post,
  }) => _topicWrites.deletePost(topic: topic, post: post);

  Future<void> replyToTopic({
    required CommunityTopic topic,
    required String content,
    required String turnstileToken,
    int? replyTo,
  }) => _topicWrites.replyToTopic(
    topic: topic,
    content: content,
    turnstileToken: turnstileToken,
    replyTo: replyTo,
  );

  /// Adds, changes, or removes the signed-in user's reaction on a reply.
  Future<void> updatePostReaction({
    required CommunityTopic topic,
    required CommunityPost post,
    required int? value,
  }) => _topicWrites.updatePostReaction(topic: topic, post: post, value: value);

  Future<void> updateTimelineReaction(CommunityTimelineItem item, int? value) =>
      _timeline.updateTimelineReaction(item, value);

  bool canDeleteTimeline(CommunityTimelineItem item) =>
      _timeline.canDeleteTimeline(item);

  Future<void> deleteTimeline(CommunityTimelineItem item) =>
      _timeline.deleteTimeline(item);

  Future<int?> findSubmittedTimeline({
    required String content,
    required DateTime? attemptedAt,
  }) => _timeline.findSubmittedTimeline(
    content: content,
    attemptedAt: attemptedAt,
  );

  Future<List<CommunityTimelineItem>?> readCachedTimeline(
    CommunityTimelineMode mode,
  ) => _timeline.readCachedTimeline(mode);

  Future<CommunityTimelinePageResult?> readCachedTimelinePage(
    CommunityTimelineMode mode,
  ) => _timeline.readCachedTimelinePage(mode);

  /// Cached own-timeline rows omit `user`; rebuild identity the same way
  /// [loadTimeline] does for a live `/users/{username}/timeline` response.
  @visibleForTesting
  List<CommunityTimelineItem> decodeCachedTimeline(
    CommunityTimelineMode mode,
    List<dynamic> data,
  ) => _timeline.decodeCachedTimeline(mode, data);

  /// Read the classic site first: P1 inboxes can remain days behind the site.
  /// On a failed first-page read, keep API data explicitly marked as stale.
  /// A website pagination failure must not jump into a different API history.
  Future<CommunityTimelinePageResult> loadFreshTimelinePage(
    CommunityTimelineMode mode, {
    String? username,
    int? until,
    int? websitePage,
    bool refresh = false,
  }) => _timeline.loadFreshTimelinePage(
    mode,
    username: username,
    until: until,
    websitePage: websitePage,
    refresh: refresh,
  );

  Future<List<CommunityTimelineItem>> loadTimeline(
    CommunityTimelineMode mode, {
    int limit = 20,
    int? until,
    bool refresh = false,
  }) => _timeline.loadTimeline(
    mode,
    limit: limit,
    until: until,
    refresh: refresh,
  );

  /// Public timeline for any username (user profile surface).
  Future<List<CommunityTimelineItem>> loadUserTimeline(
    String username, {
    int limit = 12,
    int? until,
    bool refresh = false,
    String? fallbackAvatarUrl,
    String? fallbackNickname,
  }) => _timeline.loadUserTimeline(
    username,
    limit: limit,
    until: until,
    refresh: refresh,
    fallbackAvatarUrl: fallbackAvatarUrl,
    fallbackNickname: fallbackNickname,
  );

  Future<List<CommunityTimelineReply>> loadTimelineReplies(
    int timelineId, {
    bool refresh = false,
  }) => _timeline.loadTimelineReplies(timelineId, refresh: refresh);

  Future<void> postTimeline({
    required String content,
    required String turnstileToken,
  }) =>
      _timeline.postTimeline(content: content, turnstileToken: turnstileToken);

  Future<void> replyToTimeline({
    required int timelineId,
    required String content,
    required String turnstileToken,
    int? replyTo,
  }) => _timeline.replyToTimeline(
    timelineId: timelineId,
    content: content,
    turnstileToken: turnstileToken,
    replyTo: replyTo,
  );
}
