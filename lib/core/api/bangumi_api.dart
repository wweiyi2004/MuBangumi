import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../auth/auth_provider.dart';
import '../models/bangumi_models.dart';
import '../storage/app_database.dart';
import 'bgm_html_parser.dart';
import 'koma_http.dart';

class PmFetchResult {
  final List<BgmChatConversation> conversations;
  final bool needsChallenge;
  final bool needsLogin;
  final String? error;

  const PmFetchResult({
    this.conversations = const [],
    this.needsChallenge = false,
    this.needsLogin = false,
    this.error,
  });
}

class PmSendResult {
  final bool ok;
  final bool needsChallenge;
  final bool needsLogin;
  final bool isAmbiguous;
  final int? statusCode;
  final String? error;

  const PmSendResult({
    required this.ok,
    this.needsChallenge = false,
    this.needsLogin = false,
    this.isAmbiguous = false,
    this.statusCode,
    this.error,
  });
}

class CommunityWriteResult {
  final bool ok;
  final int? createdId;
  final bool needsTurnstile;
  final bool needsWebLogin;
  final bool needsChallenge;
  final String? error;

  const CommunityWriteResult({
    required this.ok,
    this.createdId,
    this.needsTurnstile = false,
    this.needsWebLogin = false,
    this.needsChallenge = false,
    this.error,
  });
}

class BangumiApiClient {
  final AuthState auth;
  final Future<void> Function(List<String>? setCookies)? onSetCookies;
  late final Dio _p1;
  late final Dio _v0;
  late final Dio _web;
  late final bool _useSharedPool;

  // Lightweight process-wide TTL + in-flight read cache (cleared on account switch).
  static int _cacheRevision = -1;
  static final Map<String, ({DateTime expiresAt, Object value})> _readCache = {};
  static final Map<String, Future<Object>> _inFlightReads = {};

  static void _syncCacheRevision(int rev) {
    if (_cacheRevision != rev) {
      _cacheRevision = rev;
      _readCache.clear();
      _inFlightReads.clear();
    }
  }

  static void _invalidatePrefix(String prefix) {
    _readCache.removeWhere((k, _) => k.startsWith(prefix));
  }

  static void _invalidateSubject(int subjectId) {
    _readCache.remove('subject:$subjectId');
    _invalidatePrefix('episodes:$subjectId:');
    _invalidatePrefix('comments:$subjectId:');
  }

  Future<void> _saveRawSnapshot(
    AppDatabase? db, {
    required String cacheKey,
    required String accountKey,
    required String category,
    required List<Map<String, dynamic>> rawItems,
  }) async {
    if (db == null || rawItems.isEmpty) return;
    try {
      await db.putSnapshot(
        cacheKey: cacheKey,
        accountKey: accountKey,
        category: category,
        payload: jsonEncode(rawItems),
        completeness: 'partial',
      );
    } catch (_) {}
  }

  /// Reads cached first-page Rakuen topics from SQLite for instant cold start.
  Future<List<BgmRakuenTopic>?> readCachedRakuenSnapshot(
    AppDatabase db, {
    String type = 'all',
  }) async {
    try {
      final snap = await db.getSnapshot('rakuen:$type');
      if (snap == null) return null;
      final decoded = jsonDecode(snap.payload);
      if (decoded is! List) return null;
      final items = decoded
          .whereType<Map>()
          .map((e) => BgmRakuenTopic.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      return items.isEmpty ? null : items;
    } catch (_) {
      return null;
    }
  }

  /// Reads cached first-page Timeline items from SQLite for instant cold start.
  Future<List<BgmTimelineItem>?> readCachedTimelineSnapshot(
    AppDatabase db, {
    required String mode,
    int? cat,
  }) async {
    try {
      final acc = mode == 'all' ? 'public' : auth.accountKey;
      final snap = await db.getSnapshot('timeline:$acc:$mode:${cat ?? 'all'}');
      if (snap == null) return null;
      final decoded = jsonDecode(snap.payload);
      if (decoded is! List) return null;
      final items = decoded
          .whereType<Map>()
          .map((e) => BgmTimelineItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      return items.isEmpty ? null : items;
    } catch (_) {
      return null;
    }
  }

  Future<T> _cachedRead<T extends Object>(
    String key,
    Duration ttl,
    Future<T> Function() loader,
  ) async {
    if (!_useSharedPool) return loader();
    final rev = auth.accountRevision;
    _syncCacheRevision(rev);
    final now = DateTime.now();
    final hit = _readCache[key];
    if (hit != null && now.isBefore(hit.expiresAt) && hit.value is T) {
      return hit.value as T;
    }
    final existing = _inFlightReads[key];
    if (existing != null) {
      final result = await existing;
      if (result is T) return result;
    }
    final future = loader();
    _inFlightReads[key] = future;
    try {
      final value = await future;
      if (_cacheRevision == rev) {
        if (_readCache.length >= 160) {
          _readCache.remove(_readCache.keys.first);
        }
        _readCache[key] = (
          expiresAt: DateTime.now().add(ttl),
          value: value,
        );
      }
      return value;
    } finally {
      if (identical(_inFlightReads[key], future)) {
        _inFlightReads.remove(key);
      }
    }
  }

  int get accountRevision => auth.accountRevision;

  @visibleForTesting
  Map<String, dynamic> get v0HeadersForTest => Map.unmodifiable(_v0.options.headers);

  @visibleForTesting
  Map<String, dynamic> get webHeadersForTest => Map.unmodifiable(_web.options.headers);

  @visibleForTesting
  Map<String, dynamic> get p1HeadersForTest => Map.unmodifiable(_p1.options.headers);

  BangumiApiClient(
    this.auth, {
    this.onSetCookies,
    @visibleForTesting Dio? p1Dio,
    @visibleForTesting Dio? v0Dio,
    @visibleForTesting Dio? webDio,
  }) {
    _useSharedPool = p1Dio == null && v0Dio == null && webDio == null;
    if (_useSharedPool) {
      _syncCacheRevision(auth.accountRevision);
    }

    final hasToken = auth.accessToken != null && auth.accessToken!.isNotEmpty;
    final hasCookie = auth.webCookie != null && auth.webCookie!.isNotEmpty;

    // Official v0 API strictly uses Bearer token only (never leaks website cookies).
    final v0Headers = <String, dynamic>{
      'User-Agent': komaUserAgent,
      'Accept': 'application/json',
      if (hasToken) 'Authorization': 'Bearer ${auth.accessToken}',
    };

    // next.bgm.tv/p1 prefers Bearer token; only attaches next session cookie
    // when no PAT is configured (keeps credential domains cleanly isolated).
    final useCookieForP1 =
        !hasToken && hasCookie && auth.hasNextSessionCookie;
    final p1Headers = <String, dynamic>{
      'User-Agent': useCookieForP1 ? auth.effectiveWebUserAgent : komaUserAgent,
      'Accept': 'application/json',
      if (hasToken)
        'Authorization': 'Bearer ${auth.accessToken}'
      else if (useCookieForP1)
        'Cookie': auth.webCookie,
    };

    _p1 = p1Dio ??
        KomaHttpPool.createPooledDio(
          BaseOptions(
            baseUrl: 'https://next.bgm.tv/p1',
            connectTimeout: const Duration(seconds: 12),
            receiveTimeout: const Duration(seconds: 15),
            headers: p1Headers,
          ),
        );
    _v0 = v0Dio ??
        KomaHttpPool.createPooledDio(
          BaseOptions(
            baseUrl: 'https://api.bgm.tv',
            connectTimeout: const Duration(seconds: 12),
            receiveTimeout: const Duration(seconds: 15),
            headers: v0Headers,
          ),
        );
    // Classic bgm.tv web strictly uses Cookie + matched WebView UA (never Bearer token).
    _web = webDio ??
        KomaHttpPool.createPooledDio(
          BaseOptions(
            baseUrl: 'https://bgm.tv',
            connectTimeout: const Duration(seconds: 14),
            receiveTimeout: const Duration(seconds: 20),
            responseType: ResponseType.plain,
            validateStatus: (s) => s != null && s < 600,
            headers: {
              'User-Agent': auth.effectiveWebUserAgent,
              'Accept': 'text/html,application/xhtml+xml',
              if (hasCookie) 'Cookie': auth.webCookie,
            },
          ),
        );
  }

  Future<void> _absorb(Response<dynamic> res) async {
    final setCookies = res.headers['set-cookie'];
    if (setCookies != null && setCookies.isNotEmpty) {
      await onSetCookies?.call(setCookies);
    }
  }

  // ==================== DISCOVER & RANKINGS ====================

  Future<List<BgmSubject>> getTrendingSubjects({
    int type = 2,
    int limit = 20,
    int offset = 0,
  }) async {
    return _cachedRead<List<BgmSubject>>(
      'trending:$type:$limit:$offset',
      const Duration(seconds: 90),
      () async {
        final res = await _p1.get<Map<String, dynamic>>(
          '/trending/subjects',
          queryParameters: {'type': type, 'limit': limit, 'offset': offset},
        );
        final data = res.data?['data'] as List? ?? const [];
        return data
            .whereType<Map<String, dynamic>>()
            .map((e) => BgmSubject.fromJson(
                  (e['subject'] as Map<String, dynamic>?) ?? e,
                ))
            .toList();
      },
    );
  }

  /// Bilibili-style multi-facet subject browsing via /p1/subjects.
  Future<({List<BgmSubject> items, int total})> browseSubjects({
    required int type,
    String sort = 'rank', // rank, trends, collects, date, title
    int page = 1,
    int? year,
    int? month,
    int? cat,
    List<String> tags = const [],
    String tagsCat = 'meta',
  }) async {
    final cacheKey =
        'browse:$type:$sort:$page:${year ?? ''}:${month ?? ''}:${cat ?? ''}:${tags.join(',')}:$tagsCat';
    return _cachedRead<({List<BgmSubject> items, int total})>(
      cacheKey,
      const Duration(seconds: 90),
      () async {
        final query = <String, dynamic>{
          'type': type,
          'sort': sort,
          'page': page,
          'year': ?year,
          'month': ?month,
          'cat': ?cat,
          if (tags.isNotEmpty) 'tags': tags,
          if (tags.isNotEmpty) 'tagsCat': tagsCat,
        };
        final res = await _p1.get<Map<String, dynamic>>(
          '/subjects',
          queryParameters: query,
        );
        final list = (res.data?['data'] as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(BgmSubject.fromJson)
            .toList();
        final total = (res.data?['total'] as num?)?.toInt() ?? list.length;
        return (items: list, total: total);
      },
    );
  }

  /// Advanced search via POST /p1/search/subjects (with v0 fallback).
  Future<({List<BgmSubject> items, int total})> searchSubjects({
    required String keyword,
    String sort = 'match', // match, heat, rank, score
    List<int>? types,
    List<String>? tags,
    List<String>? metaTags,
    List<String>? dateRange,
    List<String>? ratingRange,
    List<String>? rankRange,
    int limit = 20,
    int offset = 0,
  }) async {
    final filter = <String, dynamic>{
      if (types != null && types.isNotEmpty) 'type': types,
      if (tags != null && tags.isNotEmpty) 'tags': tags,
      if (metaTags != null && metaTags.isNotEmpty) 'metaTags': metaTags,
      if (dateRange != null && dateRange.isNotEmpty) 'date': dateRange,
      if (ratingRange != null && ratingRange.isNotEmpty) 'rating': ratingRange,
      if (rankRange != null && rankRange.isNotEmpty) 'rank': rankRange,
    };
    try {
      final res = await _p1.post<Map<String, dynamic>>(
        '/search/subjects',
        queryParameters: {'limit': limit, 'offset': offset},
        data: {
          'keyword': keyword,
          'sort': sort,
          if (filter.isNotEmpty) 'filter': filter,
        },
      );
      final list = (res.data?['data'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(BgmSubject.fromJson)
          .toList();
      final total = (res.data?['total'] as num?)?.toInt() ?? list.length;
      return (items: list, total: total);
    } catch (_) {
      final v0Filter = <String, dynamic>{
        if (types != null && types.isNotEmpty) 'type': types,
        if (tags != null && tags.isNotEmpty) 'tag': tags,
        if (metaTags != null && metaTags.isNotEmpty) 'meta_tags': metaTags,
        if (dateRange != null && dateRange.isNotEmpty) 'air_date': dateRange,
        if (ratingRange != null && ratingRange.isNotEmpty)
          'rating': ratingRange,
        if (rankRange != null && rankRange.isNotEmpty) 'rank': rankRange,
      };
      final res = await _v0.post<Map<String, dynamic>>(
        '/v0/search/subjects',
        queryParameters: {'limit': limit, 'offset': offset},
        data: {
          'keyword': keyword,
          'sort': sort,
          if (v0Filter.isNotEmpty) 'filter': v0Filter,
        },
      );
      final list = (res.data?['data'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(BgmSubject.fromJson)
          .toList();
      final total = (res.data?['total'] as num?)?.toInt() ?? list.length;
      return (items: list, total: total);
    }
  }

  /// Daily airing calendar keyed by weekday 1 (Mon) .. 7 (Sun).
  Future<Map<int, List<BgmCalendarEntry>>> getCalendar() async {
    return _cachedRead<Map<int, List<BgmCalendarEntry>>>(
      'calendar',
      const Duration(minutes: 5),
      () async {
        final map = <int, List<BgmCalendarEntry>>{
          for (var d = 1; d <= 7; d++) d: [],
        };
        try {
          final res = await _p1.get<Map<String, dynamic>>('/calendar');
          res.data?.forEach((k, v) {
            final day = int.tryParse(k);
            if (day != null && day >= 1 && day <= 7 && v is List) {
              map[day] = v
                  .whereType<Map<String, dynamic>>()
                  .map((item) => BgmCalendarEntry(
                        subject: BgmSubject.fromJson(
                          (item['subject'] as Map<String, dynamic>?) ?? item,
                        ),
                        watchers: (item['watchers'] as num?)?.toInt() ?? 0,
                      ))
                  .toList();
            }
          });
          return map;
        } catch (_) {
          final res = await _v0.get<List<dynamic>>('/calendar');
          for (final dayObj in res.data ?? const []) {
            if (dayObj is Map<String, dynamic>) {
              final id = (dayObj['weekday']?['id'] as num?)?.toInt() ?? 1;
              final items = dayObj['items'] as List? ?? const [];
              map[id] = items
                  .whereType<Map<String, dynamic>>()
                  .map((s) => BgmCalendarEntry(subject: BgmSubject.fromJson(s)))
                  .toList();
            }
          }
          return map;
        }
      },
    );
  }

  // ==================== SUBJECT DETAIL & PROGRESS (点格子) ====================

  Future<BgmSubject> getSubjectDetail(int subjectId) async {
    return _cachedRead<BgmSubject>(
      'subject:$subjectId',
      const Duration(seconds: 90),
      () async {
        try {
          final res =
              await _p1.get<Map<String, dynamic>>('/subjects/$subjectId');
          if (res.data != null) return BgmSubject.fromJson(res.data!);
        } catch (_) {}
        final res =
            await _v0.get<Map<String, dynamic>>('/v0/subjects/$subjectId');
        return BgmSubject.fromJson(res.data ?? {'id': subjectId, 'name': ''});
      },
    );
  }

  Future<List<BgmEpisode>> getSubjectEpisodes(
    int subjectId, {
    int limit = 100,
    int offset = 0,
  }) async {
    return _cachedRead<List<BgmEpisode>>(
      'episodes:$subjectId:$limit:$offset',
      const Duration(seconds: 60),
      () async {
        try {
          final res = await _p1.get<Map<String, dynamic>>(
            '/subjects/$subjectId/episodes',
            queryParameters: {'limit': limit, 'offset': offset},
          );
          final data = res.data?['data'] as List? ?? const [];
          return data
              .whereType<Map<String, dynamic>>()
              .map(BgmEpisode.fromJson)
              .toList();
        } catch (_) {
          final hasToken =
              auth.accessToken != null && auth.accessToken!.isNotEmpty;
          if (hasToken) {
            final res = await _v0.get<Map<String, dynamic>>(
              '/v0/users/-/collections/$subjectId/episodes',
              queryParameters: {'limit': limit, 'offset': offset},
            );
            final data = res.data?['data'] as List? ?? const [];
            return data
                .whereType<Map<String, dynamic>>()
                .map(BgmEpisode.fromJson)
                .toList();
          }
          final res = await _v0.get<Map<String, dynamic>>(
            '/v0/episodes',
            queryParameters: {
              'subject_id': subjectId,
              'limit': limit,
              'offset': offset,
            },
          );
          final data = res.data?['data'] as List? ?? const [];
          return data
              .whereType<Map<String, dynamic>>()
              .map(BgmEpisode.fromJson)
              .toList();
        }
      },
    );
  }

  /// 点格子: Update single episode OR batch watch up to episodeID.
  Future<void> updateEpisodeProgress({
    required int episodeId,
    required int subjectId,
    required BgmEpisodeStatus status,
    bool batchWatchUpTo = false,
    List<int> batchEpisodeIds = const [],
  }) async {
    if (!auth.isAuthenticated) return;
    _invalidateSubject(subjectId);
    final hasToken = auth.accessToken != null && auth.accessToken!.isNotEmpty;
    try {
      await _p1.patch<dynamic>(
        '/collections/episodes/$episodeId',
        data: {
          'type': status.code,
          if (batchWatchUpTo) 'batch': true,
        },
      );
      return;
    } catch (_) {
      if (!hasToken) rethrow;
    }

    // Fallback to official v0 endpoint (requires Bearer PAT).
    if (batchWatchUpTo && batchEpisodeIds.isNotEmpty) {
      await _v0.patch<dynamic>(
        '/v0/users/-/collections/$subjectId/episodes',
        data: {
          'episode_id': batchEpisodeIds,
          'type': status.code,
        },
      );
    } else {
      await _v0.put<dynamic>(
        '/v0/users/-/collections/-/episodes/$episodeId',
        data: {'type': status.code},
      );
    }
  }

  /// Book/Manga chapter & volume stepper update.
  Future<void> updateBookProgress({
    required int subjectId,
    int? epStatus,
    int? volStatus,
  }) async {
    if (!auth.isAuthenticated) return;
    _invalidateSubject(subjectId);
    final hasToken = auth.accessToken != null && auth.accessToken!.isNotEmpty;
    try {
      await _p1.patch<dynamic>(
        '/collections/subjects/$subjectId',
        data: {
          'epStatus': ?epStatus,
          'volStatus': ?volStatus,
        },
      );
      return;
    } catch (_) {
      if (!hasToken) rethrow;
    }
    await _v0.patch<dynamic>(
      '/v0/users/-/collections/$subjectId',
      data: {
        'ep_status': ?epStatus,
        'vol_status': ?volStatus,
      },
    );
  }

  /// Create or update a subject collection (想看/看过/在看/搁置/抛弃 + 评分 + 吐槽 + 标签).
  Future<void> collectSubject({
    required int subjectId,
    required int collectionType,
    int? rate,
    String? comment,
    List<String>? tags,
    bool isPrivate = false,
    bool autoFinishProgress = false,
  }) async {
    if (!auth.isAuthenticated) return;
    _invalidateSubject(subjectId);
    final hasToken = auth.accessToken != null && auth.accessToken!.isNotEmpty;
    try {
      await _p1.put<dynamic>(
        '/collections/subjects/$subjectId',
        data: {
          'type': collectionType,
          'rate': ?rate,
          'comment': ?comment,
          'tags': ?tags,
          'private': isPrivate,
          if (autoFinishProgress && collectionType == 2) 'progress': true,
        },
      );
      return;
    } catch (_) {
      if (!hasToken) rethrow;
    }
    await _v0.post<dynamic>(
      '/v0/users/-/collections/$subjectId',
      data: {
        'type': collectionType,
        'rate': ?rate,
        'comment': ?comment,
        'tags': ?tags,
        'private': isPrivate,
      },
    );
  }

  Future<List<BgmCharacter>> getSubjectCharacters(int subjectId) async {
    return _cachedRead<List<BgmCharacter>>(
      'characters:$subjectId',
      const Duration(minutes: 5),
      () async {
        try {
          final res = await _p1.get<Map<String, dynamic>>(
            '/subjects/$subjectId/characters',
            queryParameters: {'limit': 20},
          );
          final data = res.data?['data'] as List? ?? const [];
          return data
              .whereType<Map<String, dynamic>>()
              .map(BgmCharacter.fromJson)
              .toList();
        } catch (_) {
          final res = await _v0.get<List<dynamic>>(
            '/v0/subjects/$subjectId/characters',
          );
          return (res.data ?? const [])
              .whereType<Map<String, dynamic>>()
              .map(BgmCharacter.fromJson)
              .toList();
        }
      },
    );
  }

  Future<List<BgmPerson>> getSubjectStaff(int subjectId) async {
    return _cachedRead<List<BgmPerson>>(
      'staff:$subjectId',
      const Duration(minutes: 5),
      () async {
        try {
          final res = await _p1.get<Map<String, dynamic>>(
            '/subjects/$subjectId/staffs/persons',
            queryParameters: {'limit': 20},
          );
          final data = res.data?['data'] as List? ?? const [];
          return data
              .whereType<Map<String, dynamic>>()
              .map(BgmPerson.fromJson)
              .toList();
        } catch (_) {
          final res = await _v0.get<List<dynamic>>(
            '/v0/subjects/$subjectId/persons',
          );
          return (res.data ?? const [])
              .whereType<Map<String, dynamic>>()
              .map(BgmPerson.fromJson)
              .toList();
        }
      },
    );
  }

  Future<List<BgmRelation>> getSubjectRelations(int subjectId) async {
    return _cachedRead<List<BgmRelation>>(
      'relations:$subjectId',
      const Duration(minutes: 5),
      () async {
        try {
          final res = await _p1.get<Map<String, dynamic>>(
            '/subjects/$subjectId/relations',
            queryParameters: {'limit': 20},
          );
          final data = res.data?['data'] as List? ?? const [];
          return data
              .whereType<Map<String, dynamic>>()
              .map(BgmRelation.fromJson)
              .toList();
        } catch (_) {
          final res = await _v0.get<List<dynamic>>(
            '/v0/subjects/$subjectId/subjects',
          );
          return (res.data ?? const [])
              .whereType<Map<String, dynamic>>()
              .map(BgmRelation.fromJson)
              .toList();
        }
      },
    );
  }

  Future<List<BgmComment>> getSubjectComments(
    int subjectId, {
    int limit = 20,
    int offset = 0,
  }) async {
    return _cachedRead<List<BgmComment>>(
      'comments:$subjectId:$limit:$offset',
      const Duration(seconds: 45),
      () async {
        final res = await _p1.get<Map<String, dynamic>>(
          '/subjects/$subjectId/comments',
          queryParameters: {'limit': limit, 'offset': offset},
        );
        final data = res.data?['data'] as List? ?? const [];
        return data
            .whereType<Map<String, dynamic>>()
            .map(BgmComment.fromJson)
            .toList();
      },
    );
  }

  Future<List<BgmComment>> getEpisodeComments(int episodeId) async {
    final res = await _p1.get<List<dynamic>>('/episodes/$episodeId/comments');
    return (res.data ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(BgmComment.fromJson)
        .toList();
  }

  Future<List<BgmRakuenTopic>> getSubjectTopics(int subjectId) async {
    final res = await _p1.get<Map<String, dynamic>>(
      '/subjects/$subjectId/topics',
      queryParameters: {'limit': 20},
    );
    final data = res.data?['data'] as List? ?? const [];
    return data
        .whereType<Map<String, dynamic>>()
        .map((e) => BgmRakuenTopic.fromJson({...e, 'type': 'subject'}))
        .toList();
  }

  // ==================== COLLECTIONS & USER ====================

  Future<List<BgmSubject>> getMyCollections({
    int? subjectType,
    int? collectionType,
    int limit = 30,
    int offset = 0,
  }) async {
    if (!auth.isAuthenticated) return const [];
    try {
      final res = await _p1.get<Map<String, dynamic>>(
        '/collections/subjects',
        queryParameters: {
          'subjectType': ?subjectType,
          'type': ?collectionType,
          'limit': limit,
          'offset': offset,
        },
      );
      final data = res.data?['data'] as List? ?? const [];
      return data
          .whereType<Map<String, dynamic>>()
          .map(BgmSubject.fromJson)
          .toList();
    } catch (_) {
      final uname = auth.user?.handle;
      if (uname == null || uname.isEmpty) return const [];
      return getUserCollections(
        uname,
        subjectType: subjectType,
        collectionType: collectionType,
        limit: limit,
        offset: offset,
      );
    }
  }

  Future<List<BgmSubject>> getUserCollections(
    String username, {
    int? subjectType,
    int? collectionType,
    int limit = 30,
    int offset = 0,
  }) async {
    try {
      final res = await _p1.get<Map<String, dynamic>>(
        '/users/${Uri.encodeComponent(username)}/collections/subjects',
        queryParameters: {
          'subjectType': ?subjectType,
          'type': ?collectionType,
          'limit': limit,
          'offset': offset,
        },
      );
      final data = res.data?['data'] as List? ?? const [];
      return data
          .whereType<Map<String, dynamic>>()
          .map(BgmSubject.fromJson)
          .toList();
    } catch (_) {
      final res = await _v0.get<Map<String, dynamic>>(
        '/v0/users/${Uri.encodeComponent(username)}/collections',
        queryParameters: {
          'subject_type': ?subjectType,
          'type': ?collectionType,
          'limit': limit,
          'offset': offset,
        },
      );
      final data = res.data?['data'] as List? ?? const [];
      return data.whereType<Map<String, dynamic>>().map((item) {
        final subJson = item['subject'] as Map<String, dynamic>? ?? {};
        final base = BgmSubject.fromJson(subJson);
        return base.copyWith(interest: BgmInterest.fromJson(item));
      }).toList();
    }
  }

  Future<BgmUser> getUserProfile(String username) async {
    return _cachedRead<BgmUser>(
      'user:${username.trim().toLowerCase()}',
      const Duration(seconds: 60),
      () async {
        try {
          final res = await _p1.get<Map<String, dynamic>>(
            '/users/${Uri.encodeComponent(username)}',
          );
          if (res.data != null) return BgmUser.fromJson(res.data!);
        } catch (_) {}
        final res = await _v0.get<Map<String, dynamic>>(
          '/v0/users/${Uri.encodeComponent(username)}',
        );
        return BgmUser.fromJson(res.data ?? {'id': 0, 'username': username});
      },
    );
  }

  Future<List<BgmUser>> getUserFriends(
    String username, {
    int limit = 40,
    int offset = 0,
  }) async {
    return _cachedRead<List<BgmUser>>(
      'friends:user:${username.trim().toLowerCase()}:$limit:$offset',
      const Duration(seconds: 60),
      () async {
        final res = await _p1.get<Map<String, dynamic>>(
          '/users/${Uri.encodeComponent(username)}/friends',
          queryParameters: {'limit': limit, 'offset': offset},
        );
        final data = res.data?['data'] as List? ?? const [];
        return data
            .whereType<Map<String, dynamic>>()
            .map(BgmUser.fromJson)
            .where((u) => u.id > 0 || u.username.isNotEmpty)
            .toList();
      },
    );
  }

  Future<List<BgmUser>> getMyFriends({int limit = 50, int offset = 0}) async {
    if (!auth.isAuthenticated) return const [];
    return _cachedRead<List<BgmUser>>(
      'friends:me:$limit:$offset',
      const Duration(seconds: 60),
      () async {
        try {
          final res = await _p1.get<Map<String, dynamic>>(
            '/friends',
            queryParameters: {'limit': limit, 'offset': offset},
          );
          final data = res.data?['data'] as List? ?? const [];
          final parsed = data
              .whereType<Map<String, dynamic>>()
              .map(BgmUser.fromJson)
              .where((u) => u.id > 0 || u.username.isNotEmpty)
              .toList();
          if (parsed.isNotEmpty) return parsed;
        } catch (_) {
          // Fallback below to public user friends list when `/p1/friends` is unavailable.
        }
        final handle = auth.user?.handle;
        if (handle != null && handle.isNotEmpty) {
          try {
            return await getUserFriends(handle, limit: limit, offset: offset);
          } catch (_) {}
        }
        return const [];
      },
    );
  }

  Future<void> toggleFriend(String username, {required bool add}) async {
    if (!auth.isAuthenticated) return;
    _invalidatePrefix('friends:');
    final path = '/friends/${Uri.encodeComponent(username)}';
    if (add) {
      await _p1.put<dynamic>(path);
    } else {
      await _p1.delete<dynamic>(path);
    }
  }

  // ==================== TIMELINE (时光机 + REAL-TIME SSE) ====================

  Future<List<BgmTimelineItem>> getTimeline({
    String mode = 'all', // all | friends
    int? cat,
    int? until,
    int limit = 20,
    CancelToken? cancelToken,
    AppDatabase? snapshotDb,
  }) async {
    Future<List<BgmTimelineItem>> fetch() async {
      final res = await _p1.get<dynamic>(
        '/timeline',
        queryParameters: {
          'mode': mode,
          'limit': limit.clamp(1, 20),
          'cat': ?cat,
          'until': ?until,
        },
        cancelToken: cancelToken,
      );
      final rawList = res.data is List
          ? res.data as List
          : (res.data is Map ? (res.data['data'] as List? ?? const []) : const []);
      final rawMaps = rawList.whereType<Map<String, dynamic>>().toList();
      if (until == null && rawMaps.isNotEmpty && snapshotDb != null) {
        final acc = mode == 'all' ? 'public' : auth.accountKey;
        unawaited(
          _saveRawSnapshot(
            snapshotDb,
            cacheKey: 'timeline:$acc:$mode:${cat ?? 'all'}',
            accountKey: acc,
            category: 'timeline',
            rawItems: rawMaps.take(20).toList(),
          ),
        );
      }
      return rawMaps.map(BgmTimelineItem.fromJson).toList();
    }

    if (until != null || cancelToken != null) {
      return fetch();
    }
    return _cachedRead<List<BgmTimelineItem>>(
      'timeline:$mode:${cat ?? 'all'}:$limit',
      const Duration(seconds: 25),
      fetch,
    );
  }

  /// Fetches a user's public timeline via `/p1/users/{username}/timeline`.
  /// Bangumi P1 enforces `limit <= 20` per request (returning HTTP 400 if > 20),
  /// so requests > 20 automatically paginate safely via `until`.
  Future<List<BgmTimelineItem>> getUserTimeline(
    String username, {
    int limit = 20,
    int? until,
    BgmUser? fallbackUser,
    CancelToken? cancelToken,
  }) async {
    final handle = username.trim();
    if (handle.isEmpty) return const [];
    final desired = limit.clamp(1, 40);
    final pageLimit = desired > 20 ? 20 : desired;
    final collected = <BgmTimelineItem>[];
    int? cursor = until;

    for (var page = 0; page < 2 && collected.length < desired; page++) {
      Response<dynamic> res;
      try {
        res = await _p1.get<dynamic>(
          '/users/${Uri.encodeComponent(handle)}/timeline',
          queryParameters: {
            'limit': pageLimit,
            'until': ?cursor,
          },
          cancelToken: cancelToken,
        );
      } catch (_) {
        if (page == 0) rethrow;
        break;
      }
      final rawList = res.data is List
          ? res.data as List
          : (res.data is Map ? (res.data['data'] as List? ?? const []) : const []);
      final parsed = <BgmTimelineItem>[];
      for (final raw in rawList) {
        if (raw is Map<String, dynamic>) {
          try {
            parsed.add(
              BgmTimelineItem.fromJson(raw, fallbackUser: fallbackUser),
            );
          } catch (_) {}
        }
      }
      if (parsed.isEmpty) break;
      collected.addAll(parsed);
      if (parsed.length < pageLimit || collected.length >= desired) break;
      cursor = parsed.last.id;
    }
    return collected.length > desired
        ? collected.sublist(0, desired)
        : collected;
  }

  Future<List<BgmComment>> getTimelineReplies(int timelineId) async {
    final res = await _p1.get<List<dynamic>>('/timeline/$timelineId/replies');
    return (res.data ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(BgmComment.fromJson)
        .toList();
  }

  /// Likes a Timeline status (`cat == 5`) via `/p1/timeline/{id}/like` OR
  /// a Subject collection event (`cat == 3`) via `/p1/subjects/-/collects/{collectId}/like`.
  Future<({bool ok, String? error})> reactToTimelineItem(
    BgmTimelineItem item, {
    required bool like,
    int value = 79,
  }) async {
    if (!auth.isAuthenticated) {
      return (ok: false, error: '请先登录 Bangumi 账号');
    }
    if (!item.supportsReactions) {
      return (ok: false, error: '此类动态暂不支持贴贴');
    }
    final String path;
    if (item.cat == 5) {
      path = '/timeline/${item.id}/like';
    } else if (item.cat == 3 && item.collectId != null && item.collectId! > 0) {
      path = '/subjects/-/collects/${item.collectId}/like';
    } else {
      return (ok: false, error: '此类动态暂不支持贴贴');
    }

    try {
      if (like) {
        await _p1.put<dynamic>(path, data: {'value': value});
      } else {
        await _p1.delete<dynamic>(path);
      }
      return (ok: true, error: null);
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 401 || code == 403) {
        return (
          ok: false,
          error: '缺少贴贴权限，请确认令牌包含社区权限或先完成网页登录',
        );
      }
      return (ok: false, error: _extractDioError(e, '贴贴同步失败'));
    } catch (_) {
      return (ok: false, error: '贴贴同步失败，请稍后再试');
    }
  }

  Future<void> likeTimeline(int timelineId, {int value = 79}) async {
    if (!auth.isAuthenticated) return;
    await _p1.put<dynamic>(
      '/timeline/$timelineId/like',
      data: {'value': value},
    );
  }

  Future<void> unlikeTimeline(int timelineId) async {
    if (!auth.isAuthenticated) return;
    await _p1.delete<dynamic>('/timeline/$timelineId/like');
  }

  /// Real-time Server-Sent Events (SSE) stream from /p1/timeline/-/events
  /// so friends' Moments arrive instantly without delay!
  Stream<BgmTimelineItem> connectTimelineSse({
    required String mode,
    int? cat,
    CancelToken? cancelToken,
  }) async* {
    final res = await _p1.get<ResponseBody>(
      '/timeline/-/events',
      queryParameters: {
        'mode': mode,
        'cat': ?cat,
      },
      options: Options(
        responseType: ResponseType.stream,
        headers: {'Accept': 'text/event-stream'},
        receiveTimeout: const Duration(hours: 1),
      ),
      cancelToken: cancelToken,
    );

    final stream = res.data?.stream;
    if (stream == null) return;

    final buffer = StringBuffer();
    await for (final chunk in stream.cast<List<int>>().transform(utf8.decoder)) {
      buffer.write(chunk);
      final raw = buffer.toString();
      final parts = raw.split('\n\n');
      buffer.clear();
      buffer.write(parts.removeLast());

      for (final frame in parts) {
        final dataLines = frame
            .split('\n')
            .where((l) => l.startsWith('data:'))
            .map((l) => l.substring(5).trim())
            .join('\n');
        if (dataLines.isEmpty) continue;
        try {
          final parsed = jsonDecode(dataLines);
          if (parsed is Map<String, dynamic> &&
              parsed['event'] == 'timeline' &&
              parsed['timeline'] is Map<String, dynamic>) {
            yield BgmTimelineItem.fromJson(
              parsed['timeline'] as Map<String, dynamic>,
            );
          }
        } catch (_) {}
      }
    }
  }

  // ==================== RAKUEN & GROUPS (超展开 / 小组) ====================

  Future<List<BgmRakuenTopic>> getRakuenTopics({
    String type = 'all', // all, group, my_group, subject, episode, character, person
    int limit = 40,
    AppDatabase? snapshotDb,
  }) async {
    return _cachedRead<List<BgmRakuenTopic>>(
      'rakuen:$type:$limit',
      const Duration(seconds: 45),
      () async {
        final res = await _p1.get<Map<String, dynamic>>(
          '/rakuen/topics',
          queryParameters: {'type': type, 'limit': limit},
        );
        final data = res.data?['data'] as List? ?? const [];
        final rawMaps = data.whereType<Map<String, dynamic>>().toList();
        if (rawMaps.isNotEmpty && snapshotDb != null) {
          unawaited(
            _saveRawSnapshot(
              snapshotDb,
              cacheKey: 'rakuen:$type',
              accountKey: type == 'my_group' ? auth.accountKey : 'public',
              category: 'rakuen',
              rawItems: rawMaps.take(40).toList(),
            ),
          );
        }
        return rawMaps.map(BgmRakuenTopic.fromJson).toList();
      },
    );
  }

  Future<List<BgmGroup>> getGroups({
    String mode = 'all', // all, joined, managed
    String sort = 'updated', // updated, members, topics, posts, created
    int limit = 24,
    int offset = 0,
  }) async {
    final res = await _p1.get<Map<String, dynamic>>(
      '/groups',
      queryParameters: {
        'mode': mode,
        'sort': sort,
        'limit': limit,
        'offset': offset,
      },
    );
    final data = res.data?['data'] as List? ?? const [];
    return data
        .whereType<Map<String, dynamic>>()
        .map(BgmGroup.fromJson)
        .toList();
  }

  Future<BgmGroup> getGroupDetail(String groupName) async {
    final res = await _p1.get<Map<String, dynamic>>(
      '/groups/${Uri.encodeComponent(groupName)}',
    );
    return BgmGroup.fromJson(res.data ?? {'id': 0, 'name': groupName, 'title': groupName});
  }

  Future<List<BgmRakuenTopic>> getGroupTopics(
    String groupName, {
    int limit = 25,
    int offset = 0,
  }) async {
    final res = await _p1.get<Map<String, dynamic>>(
      '/groups/${Uri.encodeComponent(groupName)}/topics',
      queryParameters: {'limit': limit, 'offset': offset},
    );
    final data = res.data?['data'] as List? ?? const [];
    return data
        .whereType<Map<String, dynamic>>()
        .map((e) => BgmRakuenTopic.fromJson({...e, 'type': 'group'}))
        .toList();
  }

  Future<BgmTopicDetail> getTopicDetail(int topicId, String kind) async {
    final path = kind == 'subject'
        ? '/subjects/-/topics/$topicId'
        : '/groups/-/topics/$topicId';
    try {
      final res = await _p1.get<Map<String, dynamic>>(path);
      return BgmTopicDetail.fromJson(res.data ?? {'id': topicId}, kind);
    } on DioException catch (e) {
      // Private groups return 403/404 from P1; fall back to classic website HTML.
      if (kind == 'group' &&
          (_isPrivateGroupError(e) || e.response?.statusCode == 404)) {
        final htmlDetail = await _getGroupTopicDetailViaWebsite(topicId);
        if (htmlDetail != null) return htmlDetail;
      }
      rethrow;
    }
  }

  Future<BgmTopicDetail?> _getGroupTopicDetailViaWebsite(int topicId) async {
    try {
      final res = await _web.get<String>('/group/topic/$topicId');
      await _absorb(res);
      final status = res.statusCode ?? 0;
      if (status < 200 || status >= 300) return null;
      final page = BgmHtmlPage(res.data ?? '');
      if (page.isCloudflareChallenge(
        cfMitigated: res.headers.value('cf-mitigated'),
      )) {
        return null;
      }
      if (page.looksLikeLoginPage) return null;
      return page.parseGroupTopicDetail(topicId);
    } catch (_) {
      return null;
    }
  }

  Future<void> likeTopicPost(int postId, String kind, {int value = 79}) async {
    if (!auth.isAuthenticated) return;
    final prefix = kind == 'subject' ? '/subjects' : '/groups';
    await _p1.put<dynamic>(
      '$prefix/-/posts/$postId/like',
      data: {'value': value},
    );
  }

  /// Edits the user's own reply post in a Group or Subject topic.
  Future<CommunityWriteResult> editTopicPost({
    required int postId,
    required String kind,
    required String content,
  }) async {
    if (!auth.isAuthenticated) {
      return const CommunityWriteResult(ok: false, error: '请先登录 Bangumi 账号');
    }
    final text = content.trim();
    if (text.isEmpty) {
      return const CommunityWriteResult(ok: false, error: '回复内容不能为空');
    }
    final prefix = kind == 'subject' ? '/subjects' : '/groups';
    try {
      await _p1.put<dynamic>(
        '$prefix/-/posts/$postId',
        data: {'content': text},
      );
      return const CommunityWriteResult(ok: true);
    } on DioException catch (e) {
      return CommunityWriteResult(
        ok: false,
        error: _extractDioError(e, '编辑回复失败'),
      );
    } catch (e) {
      return CommunityWriteResult(ok: false, error: '编辑回复失败：$e');
    }
  }

  /// Deletes the user's own reply post in a Group or Subject topic.
  Future<CommunityWriteResult> deleteTopicPost({
    required int postId,
    required String kind,
  }) async {
    if (!auth.isAuthenticated) {
      return const CommunityWriteResult(ok: false, error: '请先登录 Bangumi 账号');
    }
    final prefix = kind == 'subject' ? '/subjects' : '/groups';
    try {
      await _p1.delete<dynamic>('$prefix/-/posts/$postId');
      return const CommunityWriteResult(ok: true);
    } on DioException catch (e) {
      return CommunityWriteResult(
        ok: false,
        error: _extractDioError(e, '删除回复失败'),
      );
    } catch (e) {
      return CommunityWriteResult(ok: false, error: '删除回复失败：$e');
    }
  }

  /// Joins or leaves a Bangumi group via classic website formhash action
  /// (`/group/{slug}/join?gh={formhash}` or `/group/{slug}/bye?gh={formhash}`).
  Future<CommunityWriteResult> joinOrLeaveGroup(
    String groupName, {
    required bool join,
  }) async {
    if (!auth.hasPmCookie && !auth.hasWebSession) {
      return const CommunityWriteResult(
        ok: false,
        needsWebLogin: true,
        error: '加入/退出小组需要主站网页登录态，请先完成「网页一键登录」',
      );
    }
    final slug = Uri.encodeComponent(groupName.trim());
    final groupPath = '/group/$slug';
    final hashResult = await _loadWebFormhash(groupPath);
    if (hashResult.error != null) return hashResult.error!;
    final formhash = hashResult.formhash!;

    final actionPath =
        '/group/$slug/${join ? 'join' : 'bye'}?gh=${Uri.encodeQueryComponent(formhash)}';
    try {
      final res = await _web.post<String>(
        actionPath,
        data: {'action': join ? 'join-bye' : 'join-bye'},
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          followRedirects: false,
          headers: {
            'Referer': 'https://bgm.tv$groupPath',
            'Origin': 'https://bgm.tv',
          },
        ),
      );
      await _absorb(res);
      final status = res.statusCode ?? 0;
      final body = res.data ?? '';
      final respPage = BgmHtmlPage(body);
      if (respPage.isCloudflareChallenge(
        cfMitigated: res.headers.value('cf-mitigated'),
      )) {
        return const CommunityWriteResult(
          ok: false,
          needsChallenge: true,
          error: '触发网页安全核验，请完成验证后重试',
        );
      }
      if (status == 401 || respPage.looksLikeLoginPage) {
        return const CommunityWriteResult(
          ok: false,
          needsWebLogin: true,
          error: '网页登录态已过期，请重新完成网页一键登录',
        );
      }
      if (status == 302 || status == 303 || (status >= 200 && status < 300)) {
        final err = respPage.submissionError;
        if (err != null) {
          return CommunityWriteResult(ok: false, error: err);
        }
        return const CommunityWriteResult(ok: true);
      }
      return CommunityWriteResult(
        ok: false,
        error: '${join ? '加入' : '退出'}小组失败 (HTTP $status)',
      );
    } catch (e) {
      return CommunityWriteResult(
        ok: false,
        error: '${join ? '加入' : '退出'}小组失败：$e',
      );
    }
  }

  Future<({String? formhash, CommunityWriteResult? error})> _loadWebFormhash(
    String path,
  ) async {
    try {
      final getRes = await _web.get<String>(path);
      await _absorb(getRes);
      final page = BgmHtmlPage(getRes.data ?? '');
      if (page.isCloudflareChallenge(
        cfMitigated: getRes.headers.value('cf-mitigated'),
      )) {
        return (
          formhash: null,
          error: const CommunityWriteResult(
            ok: false,
            needsChallenge: true,
            error: '触发网页安全核验，请完成验证后重试',
          ),
        );
      }
      if (page.looksLikeLoginPage) {
        return (
          formhash: null,
          error: const CommunityWriteResult(
            ok: false,
            needsWebLogin: true,
            error: '网页会话已过期，请重新完成网页一键登录',
          ),
        );
      }
      final fromPage = page.formhash;
      if (fromPage != null && fromPage.isNotEmpty) {
        return (formhash: fromPage, error: null);
      }
      // Private-group or restricted pages sometimes omit the form; fallback to `/`
      // which always carries the session-wide formhash on the logout link.
      if (path != '/') {
        final homeRes = await _web.get<String>('/');
        await _absorb(homeRes);
        final homePage = BgmHtmlPage(homeRes.data ?? '');
        if (homePage.isCloudflareChallenge(
          cfMitigated: homeRes.headers.value('cf-mitigated'),
        )) {
          return (
            formhash: null,
            error: const CommunityWriteResult(
              ok: false,
              needsChallenge: true,
              error: '触发网页安全核验，请完成验证后重试',
            ),
          );
        }
        if (homePage.looksLikeLoginPage) {
          return (
            formhash: null,
            error: const CommunityWriteResult(
              ok: false,
              needsWebLogin: true,
              error: '网页会话已过期，请重新完成网页一键登录',
            ),
          );
        }
        final fromHome = homePage.formhash;
        if (fromHome != null && fromHome.isNotEmpty) {
          return (formhash: fromHome, error: null);
        }
      }
      return (
        formhash: null,
        error: const CommunityWriteResult(
          ok: false,
          error: '未能获取网页安全校验码，请确认已登录并有操作权限',
        ),
      );
    } catch (e) {
      return (
        formhash: null,
        error: CommunityWriteResult(ok: false, error: '获取网页校验码失败：$e'),
      );
    }
  }

  // ==================== REAL COMMUNITY WRITES (TURNSTILE + CLASSIC FALLBACK) ====================

  String _extractDioError(DioException e, String fallback) {
    final data = e.response?.data;
    if (data is Map) {
      final msg = data['message'] ?? data['error'] ?? data['description'];
      if (msg != null && msg.toString().trim().isNotEmpty) {
        return msg.toString().trim();
      }
    }
    return '$fallback (HTTP ${e.response?.statusCode ?? "网络异常"})';
  }

  bool _isTurnstileError(DioException e) {
    final code = e.response?.statusCode;
    final raw = '${e.response?.data ?? ''}'.toLowerCase();
    return code == 400 &&
        (raw.contains('turnstile') || raw.contains('captcha'));
  }

  bool _isPrivateGroupError(DioException e) {
    final code = e.response?.statusCode;
    if (code != 401 && code != 403) return false;
    final data = e.response?.data;
    if (data is Map) {
      final errCode = data['code']?.toString() ?? '';
      final msg = '${data['message'] ?? data['error'] ?? ''}'.toLowerCase();
      if (errCode == 'NOT_JOIN_PRIVATE_GROUP_ERROR' ||
          errCode == 'NOT_ALLOWED') {
        return true;
      }
      if (msg.contains('private') ||
          msg.contains('join group') ||
          msg.contains('member') ||
          msg.contains('小组')) {
        return true;
      }
    }
    final raw = '${data ?? ''}'.toLowerCase();
    return code == 403 ||
        raw.contains('private') ||
        raw.contains('join group') ||
        raw.contains('member') ||
        raw.contains('小组');
  }

  bool _isP1InternalError(DioException e) {
    final code = e.response?.statusCode ?? 0;
    if (code < 500) return false;
    final raw = '${e.response?.data ?? ''}'.toLowerCase();
    return raw.contains('internal error') ||
        raw.contains('contact admin') ||
        code == 500;
  }

  String _resolveSameSitePath(String rawAction, String fallbackPath) {
    if (rawAction.trim().isEmpty) return fallbackPath;
    final resolved = Uri.parse('https://bgm.tv$fallbackPath').resolve(rawAction);
    const allowedHosts = {'bgm.tv', 'bangumi.tv', 'chii.in'};
    if (resolved.scheme != 'https' ||
        resolved.userInfo.isNotEmpty ||
        !allowedHosts.contains(resolved.host.toLowerCase())) {
      return fallbackPath;
    }
    return resolved.hasQuery ? '${resolved.path}?${resolved.query}' : resolved.path;
  }

  Future<int?> _findRecentGroupTopicId({
    required String groupName,
    required String title,
  }) async {
    try {
      final topics = await getGroupTopics(groupName, limit: 15, offset: 0);
      final myHandle = auth.user?.handle.trim().toLowerCase() ?? '';
      final myId = auth.user?.id ?? 0;
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      for (final topic in topics) {
        if (topic.title.trim() != title.trim()) continue;
        final age = (nowSec - topic.updatedAt).abs();
        if (topic.updatedAt > 0 && age > 300) continue;
        final creator = topic.creator;
        final matchesAuthor = creator == null ||
            (myId > 0 && creator.id == myId) ||
            (myHandle.isNotEmpty &&
                creator.handle.trim().toLowerCase() == myHandle);
        if (matchesAuthor && topic.id > 0) return topic.id;
      }
    } catch (_) {}
    return null;
  }

  /// Creates a new Group Topic (`POST /p1/groups/{groupName}/topics` with Turnstile).
  /// Mirrors MuBangumi's `6175c6c` reliability flow:
  /// - On private-group 401/403: falls back to classic `bgm.tv/group/{slug}/topic/new`.
  /// - On Bangumi P1 HTTP 500 (`internal error, please contact admin`): first
  ///   reads back recent group topics to prevent duplicates; if confirmed not
  ///   published, falls back to classic website `/group/{slug}/topic/new` (`submit=加上去`).
  Future<CommunityWriteResult> createGroupTopic({
    required String groupName,
    required String title,
    required String content,
    required String turnstileToken,
  }) async {
    if (!auth.isAuthenticated) {
      return const CommunityWriteResult(ok: false, error: '请先登录 Bangumi 账号');
    }
    final t = title.trim();
    final b = content.trim();
    if (t.isEmpty || b.isEmpty) {
      return const CommunityWriteResult(ok: false, error: '请填写完整的标题和正文');
    }
    try {
      final res = await _p1.post<Map<String, dynamic>>(
        '/groups/${Uri.encodeComponent(groupName)}/topics',
        data: {
          'title': t,
          'content': b,
          'turnstileToken': turnstileToken.trim(),
        },
        options: Options(contentType: Headers.jsonContentType),
      );
      final id = (res.data?['id'] as num?)?.toInt();
      return CommunityWriteResult(ok: true, createdId: id);
    } on DioException catch (e) {
      if (_isTurnstileError(e)) {
        return const CommunityWriteResult(
          ok: false,
          needsTurnstile: true,
          error: '人机验证令牌已过期或无效，请重新完成安全验证',
        );
      }
      if (_isPrivateGroupError(e)) {
        if (auth.hasPmCookie || auth.hasWebSession) {
          return _createGroupTopicViaWebsite(
            slug: groupName,
            title: t,
            content: b,
          );
        }
        return const CommunityWriteResult(
          ok: false,
          needsWebLogin: true,
          error: '此小组需要网页会话权限发帖（或尚未加入小组），请完成「网页一键登录」后重试',
        );
      }
      if (_isP1InternalError(e)) {
        // Bangumi P1 frequently returns HTTP 500 after Turnstile passes.
        // First check if the post actually landed so we never double-post.
        final existingId = await _findRecentGroupTopicId(
          groupName: groupName,
          title: t,
        );
        if (existingId != null) {
          return CommunityWriteResult(ok: true, createdId: existingId);
        }
        if (auth.hasPmCookie || auth.hasWebSession) {
          return _createGroupTopicViaWebsite(
            slug: groupName,
            title: t,
            content: b,
          );
        }
        return const CommunityWriteResult(
          ok: false,
          needsWebLogin: true,
          error: 'Bangumi 接口返回内部错误 (HTTP 500)，请点击「去网页登录」后自动改走官网表单发帖',
        );
      }
      return CommunityWriteResult(
        ok: false,
        error: _extractDioError(e, '发帖失败'),
      );
    } catch (e) {
      return CommunityWriteResult(ok: false, error: '发帖失败：$e');
    }
  }

  Future<CommunityWriteResult> _createGroupTopicViaWebsite({
    required String slug,
    required String title,
    required String content,
  }) async {
    try {
      final encoded = Uri.encodeComponent(slug);
      final pagePath = '/group/$encoded/new_topic';
      final getRes = await _web.get<String>(pagePath);
      await _absorb(getRes);
      final html = getRes.data ?? '';
      final page = BgmHtmlPage(html);
      if (page.isCloudflareChallenge(
        cfMitigated: getRes.headers.value('cf-mitigated'),
      )) {
        return const CommunityWriteResult(
          ok: false,
          needsChallenge: true,
          error: 'Bangumi 主站触发了安全验证，请点击「去网页验证」通过后重试',
        );
      }
      if ((getRes.statusCode ?? 0) == 401 || page.looksLikeLoginPage) {
        return const CommunityWriteResult(
          ok: false,
          needsWebLogin: true,
          error: '网页登录态已失效，请重新完成网页一键登录',
        );
      }

      final form = page.parseCreateForm();
      var formhash = form?.fields['formhash']?.trim();
      if (formhash == null || formhash.isEmpty) {
        formhash = page.formhash;
      }
      if (formhash == null || formhash.isEmpty) {
        final fallbackHash = await _loadWebFormhash(pagePath);
        if (fallbackHash.error != null) return fallbackHash.error!;
        formhash = fallbackHash.formhash;
      }
      if (formhash == null || formhash.isEmpty) {
        return const CommunityWriteResult(
          ok: false,
          error: '未能获取小组发帖校验码，请确认已加入该小组',
        );
      }

      // The editor lives at /group/{slug}/new_topic, while the real submission
      // handler is /group/{slug}/topic/new and requires submit = 加上去.
      var action = '/group/$encoded/topic/new';
      if (form != null && form.action.isNotEmpty) {
        action = _resolveSameSitePath(form.action, action);
        if (action.endsWith('/new_topic')) {
          action = action.replaceFirst(RegExp(r'/new_topic$'), '/topic/new');
        }
      }

      final payload = <String, String>{
        if (form != null) ...form.fields,
        'formhash': formhash,
        'title': title,
        'content': content,
        'submit': (form?.fields['submit']?.trim().isNotEmpty == true)
            ? form!.fields['submit']!.trim()
            : '加上去',
      };

      final postRes = await _web.post<String>(
        action,
        data: payload,
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          followRedirects: false,
          headers: {
            'Referer': 'https://bgm.tv$pagePath',
            'Origin': 'https://bgm.tv',
          },
        ),
      );
      await _absorb(postRes);
      final status = postRes.statusCode ?? 0;
      final loc = postRes.headers.value('location') ?? '';
      final redirect = loc.isNotEmpty
          ? Uri.parse('https://bgm.tv$pagePath').resolve(loc)
          : null;
      final topicMatch = redirect == null
          ? null
          : RegExp(r'^/group/topic/([1-9][0-9]*)/?$').firstMatch(redirect.path);
      if ((status == 302 || status == 303) &&
          redirect != null &&
          const {'bgm.tv', 'bangumi.tv', 'chii.in'}
              .contains(redirect.host.toLowerCase()) &&
          topicMatch != null) {
        return CommunityWriteResult(
          ok: true,
          createdId: int.tryParse(topicMatch.group(1)!),
        );
      }

      final body = postRes.data ?? '';
      final respPage = BgmHtmlPage(body);
      if (respPage.isCloudflareChallenge(
        cfMitigated: postRes.headers.value('cf-mitigated'),
      )) {
        return const CommunityWriteResult(
          ok: false,
          needsChallenge: true,
          error: '触发网页安全核验，请点击「去网页验证」完成后重试',
        );
      }
      if (status == 401 ||
          respPage.looksLikeLoginPage ||
          ((status == 302 || status == 303) &&
              loc.toLowerCase().contains('/login'))) {
        return const CommunityWriteResult(
          ok: false,
          needsWebLogin: true,
          error: '网页登录态已过期，请重新完成网页一键登录',
        );
      }

      // Some classic/proxy responses return JSON with the created topic id.
      Object? decoded;
      try {
        decoded = jsonDecode(body);
      } catch (_) {
        decoded = null;
      }
      if (decoded is Map) {
        final rawId = decoded['id'] ??
            (decoded['topic'] is Map ? (decoded['topic'] as Map)['id'] : null);
        final createdId = rawId is num ? rawId.toInt() : int.tryParse('$rawId');
        if (createdId != null && createdId > 0 && status >= 200 && status < 300) {
          return CommunityWriteResult(ok: true, createdId: createdId);
        }
        final detail = decoded['error'] ?? decoded['message'];
        if (detail != null && detail.toString().trim().isNotEmpty) {
          return CommunityWriteResult(
            ok: false,
            error: '发帖失败：${detail.toString().trim()}',
          );
        }
      }

      final err = respPage.submissionError;
      if (err != null && err.isNotEmpty) {
        return CommunityWriteResult(ok: false, error: '发帖失败：$err');
      }

      // If Bangumi redirected to group page or returned 200 without an error
      // banner, verify via topic list read-back before reporting failure.
      if (status == 200 || status == 302 || status == 303) {
        final confirmedId = await _findRecentGroupTopicId(
          groupName: slug,
          title: title,
        );
        if (confirmedId != null) {
          return CommunityWriteResult(ok: true, createdId: confirmedId);
        }
      }

      return CommunityWriteResult(
        ok: false,
        error: '发帖未成功 (HTTP $status)，请确认已加入该小组且网页登录有效',
      );
    } catch (e) {
      return CommunityWriteResult(ok: false, error: '网页发帖失败：$e');
    }
  }

  /// Replies to a Group Topic, Subject Topic, or Episode Comment with Turnstile
  /// (and classic website `/group/topic/{id}/new_reply?ajax=1` fallback for private groups!).
  Future<CommunityWriteResult> replyToTopic({
    required int topicId,
    required String kind, // group | subject | episode
    required String content,
    required String turnstileToken,
    int? replyTo,
  }) async {
    if (!auth.isAuthenticated) {
      return const CommunityWriteResult(ok: false, error: '请先登录 Bangumi 账号');
    }
    final b = content.trim();
    if (b.isEmpty) {
      return const CommunityWriteResult(ok: false, error: '回复内容不能为空');
    }
    final path = switch (kind) {
      'subject' => '/subjects/-/topics/$topicId/replies',
      'episode' => '/episodes/$topicId/comments',
      _ => '/groups/-/topics/$topicId/replies',
    };
    try {
      final res = await _p1.post<Map<String, dynamic>>(
        path,
        data: {
          'content': b,
          'turnstileToken': turnstileToken.trim(),
          'replyTo': replyTo ?? 0,
        },
      );
      final id = (res.data?['id'] as num?)?.toInt();
      return CommunityWriteResult(ok: true, createdId: id);
    } on DioException catch (e) {
      if (_isTurnstileError(e)) {
        return const CommunityWriteResult(
          ok: false,
          needsTurnstile: true,
          error: '人机验证未通过或已过期，请重新完成验证',
        );
      }
      if (kind == 'group' && _isPrivateGroupError(e) && auth.hasPmCookie) {
        return _replyGroupTopicViaWebsite(
          topicId: topicId,
          content: b,
          replyTo: replyTo,
        );
      }
      if (_isPrivateGroupError(e)) {
        return const CommunityWriteResult(
          ok: false,
          needsWebLogin: true,
          error: '无权直接回复该私密小组话题，请完成「网页一键登录」并加入小组后重试',
        );
      }
      return CommunityWriteResult(
        ok: false,
        error: _extractDioError(e, '回复失败'),
      );
    } catch (e) {
      return CommunityWriteResult(ok: false, error: '回复失败：$e');
    }
  }

  Future<CommunityWriteResult> _replyGroupTopicViaWebsite({
    required int topicId,
    required String content,
    int? replyTo,
  }) async {
    try {
      final topicPath = '/group/topic/$topicId';
      final hashResult = await _loadWebFormhash(topicPath);
      if (hashResult.error != null) return hashResult.error!;
      final formhash = hashResult.formhash!;

      final postRes = await _web.post<String>(
        '$topicPath/new_reply?ajax=1',
        data: {
          'lastview': '',
          'formhash': formhash,
          'content': content,
          'submit': 'submit',
          if (replyTo != null && replyTo > 0) ...{
            'topic_id': '$topicId',
            'related': '$replyTo',
          },
        },
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          followRedirects: false,
          headers: {
            'Referer': 'https://bgm.tv$topicPath',
            'Origin': 'https://bgm.tv',
            'X-Requested-With': 'XMLHttpRequest',
          },
        ),
      );
      await _absorb(postRes);
      final status = postRes.statusCode ?? 0;
      final body = postRes.data ?? '';
      final respPage = BgmHtmlPage(body);
      if (respPage.isCloudflareChallenge(
        cfMitigated: postRes.headers.value('cf-mitigated'),
      )) {
        return const CommunityWriteResult(
          ok: false,
          needsChallenge: true,
          error: '触发网页安全核验，请完成验证后重试',
        );
      }
      final loc = (postRes.headers.value('location') ?? '').toLowerCase();
      if (status == 401 ||
          respPage.looksLikeLoginPage ||
          ((status == 302 || status == 303) && loc.contains('/login'))) {
        return const CommunityWriteResult(
          ok: false,
          needsWebLogin: true,
          error: '网页会话已过期，请重新完成网页一键登录',
        );
      }
      if (status >= 500 || status == 429) {
        return CommunityWriteResult(
          ok: false,
          error: '网站暂时无法响应 (HTTP $status)，请刷新确认回复结果',
        );
      }
      // Classic `?ajax=1` replies return JSON `{"posts": ...}` or `{"status": "ok"}`.
      Object? decoded;
      try {
        decoded = jsonDecode(body);
      } catch (_) {
        decoded = null;
      }
      if (decoded is Map) {
        final detail = decoded['error'] ?? decoded['message'];
        if (detail != null && detail.toString().trim().isNotEmpty) {
          return CommunityWriteResult(
            ok: false,
            error: '回复失败：${detail.toString().trim()}',
          );
        }
        final posts = decoded['posts'];
        final hasPosts = switch (posts) {
          String v => v.trim().isNotEmpty,
          Map v => v.isNotEmpty,
          List v => v.isNotEmpty,
          _ => false,
        };
        if (status >= 200 &&
            status < 300 &&
            (hasPosts || decoded['status'] == 'ok')) {
          return const CommunityWriteResult(ok: true);
        }
      }
      final notice = respPage.submissionError;
      if (notice != null) {
        return CommunityWriteResult(ok: false, error: '回复失败：$notice');
      }
      if (status >= 400) {
        return CommunityWriteResult(ok: false, error: '回复未成功 (HTTP $status)');
      }
      return const CommunityWriteResult(
        ok: false,
        error: '回复结果未确认，请下拉刷新话题检查是否已发出',
      );
    } catch (e) {
      return CommunityWriteResult(ok: false, error: '网页回复失败：$e');
    }
  }

  /// Creates a new Subject Discussion Topic (`POST /p1/subjects/{subjectId}/topics`).
  Future<CommunityWriteResult> createSubjectTopic({
    required int subjectId,
    required String title,
    required String content,
    required String turnstileToken,
  }) async {
    if (!auth.isAuthenticated) {
      return const CommunityWriteResult(ok: false, error: '请先登录 Bangumi 账号');
    }
    try {
      final res = await _p1.post<Map<String, dynamic>>(
        '/subjects/$subjectId/topics',
        data: {
          'title': title.trim(),
          'content': content.trim(),
          'turnstileToken': turnstileToken.trim(),
        },
      );
      return CommunityWriteResult(
        ok: true,
        createdId: (res.data?['id'] as num?)?.toInt(),
      );
    } on DioException catch (e) {
      return CommunityWriteResult(
        ok: false,
        needsTurnstile: _isTurnstileError(e),
        error: _extractDioError(e, '发布条目讨论失败'),
      );
    } catch (e) {
      return CommunityWriteResult(ok: false, error: '发布条目讨论失败：$e');
    }
  }

  /// Publishes a new Timeline status / 吐槽 (`POST /p1/timeline`).
  Future<CommunityWriteResult> postTimelineStatus({
    required String content,
    required String turnstileToken,
  }) async {
    if (!auth.isAuthenticated) {
      return const CommunityWriteResult(ok: false, error: '请先登录 Bangumi 账号');
    }
    try {
      final res = await _p1.post<Map<String, dynamic>>(
        '/timeline',
        data: {
          'content': content.trim(),
          'turnstileToken': turnstileToken.trim(),
        },
      );
      _invalidatePrefix('timeline:');
      return CommunityWriteResult(
        ok: true,
        createdId: (res.data?['id'] as num?)?.toInt(),
      );
    } on DioException catch (e) {
      return CommunityWriteResult(
        ok: false,
        needsTurnstile: _isTurnstileError(e),
        error: _extractDioError(e, '发表吐槽失败'),
      );
    } catch (e) {
      return CommunityWriteResult(ok: false, error: '发表吐槽失败：$e');
    }
  }

  /// Replies to a Timeline item (`POST /p1/timeline/{id}/replies`).
  Future<CommunityWriteResult> replyToTimeline({
    required int timelineId,
    required String content,
    required String turnstileToken,
    int? replyTo,
  }) async {
    if (!auth.isAuthenticated) {
      return const CommunityWriteResult(ok: false, error: '请先登录 Bangumi 账号');
    }
    try {
      final res = await _p1.post<Map<String, dynamic>>(
        '/timeline/$timelineId/replies',
        data: {
          'content': content.trim(),
          'turnstileToken': turnstileToken.trim(),
          'replyTo': replyTo ?? 0,
        },
      );
      return CommunityWriteResult(
        ok: true,
        createdId: (res.data?['id'] as num?)?.toInt(),
      );
    } on DioException catch (e) {
      return CommunityWriteResult(
        ok: false,
        needsTurnstile: _isTurnstileError(e),
        error: _extractDioError(e, '回复动态失败'),
      );
    } catch (e) {
      return CommunityWriteResult(ok: false, error: '回复动态失败：$e');
    }
  }

  Future<void> deleteTimeline(int timelineId) async {
    if (!auth.isAuthenticated) return;
    _invalidatePrefix('timeline:');
    await _p1.delete<dynamic>('/timeline/$timelineId');
  }

  // ==================== FULL STATS PAGINATION HELPER ====================

  /// Fetches up to [maxItems] collections across pages (using limit=80) so
  /// user rating mean, standard deviation σ, histogram, and genre DNA reflect
  /// the user's real Bangumi library instead of a tiny 24-item slice.
  Future<List<BgmSubject>> getUserCollectionsForStats(
    String username, {
    bool isSelf = false,
    int maxItems = 240,
  }) async {
    final all = <BgmSubject>[];
    final seen = <int>{};
    const pageSize = 80;
    Future<List<BgmSubject>> fetchPage(int offset) => isSelf
        ? getMyCollections(limit: pageSize, offset: offset)
        : getUserCollections(username, limit: pageSize, offset: offset);

    final first = await fetchPage(0);
    for (final s in first) {
      if (seen.add(s.id)) all.add(s);
    }
    if (first.length < pageSize || maxItems <= pageSize) {
      return all;
    }

    final remainingOffsets = <int>[
      for (var offset = pageSize; offset < maxItems; offset += pageSize) offset,
    ];
    final rest = await Future.wait<List<BgmSubject>>(
      remainingOffsets.map(
        (offset) => fetchPage(offset).catchError((_) => <BgmSubject>[]),
      ),
    );
    for (final batch in rest) {
      for (final s in batch) {
        if (seen.add(s.id)) all.add(s);
      }
    }
    return all;
  }

  // ==================== WEB PM BRIDGE (DOM PARSER + CLOUDFLARE CHALLENGE DETECTION) ====================

  /// Fetches real Bangumi PM conversations from BOTH inbox & outbox with structured
  /// challenge/login diagnostics (modeled after battle-tested Bangumi PM V2 parsing).
  Future<PmFetchResult> fetchWebPmConversationsDetailed() async {
    if (!auth.hasPmCookie) {
      return const PmFetchResult(
        needsLogin: true,
        error: '未绑定 bgm.tv 主站网页登录 (chii_auth)',
      );
    }
    try {
      Future<({Response<String>? res, Object? error})> fetchBox(
        String path,
      ) async {
        try {
          final res = await _web.get<String>(path);
          return (res: res, error: null);
        } catch (e) {
          return (res: null, error: e);
        }
      }

      final results = await Future.wait([
        fetchBox('/pm/inbox.chii?page=1'),
        fetchBox('/pm/outbox.chii?page=1'),
      ]);

      final byId = <String, BgmChatConversation>{};
      bool sawChallenge = false;
      bool sawLogin = false;
      bool sawMailbox = false;
      String? fetchError;

      for (final entry in results) {
        if (entry.error != null) {
          fetchError ??= entry.error is DioException
              ? _extractDioError(entry.error as DioException, '网络请求失败')
              : entry.error.toString();
          continue;
        }
        final res = entry.res;
        if (res == null) continue;
        await _absorb(res);
        final status = res.statusCode ?? 0;
        final html = res.data ?? '';
        if (html.isNotEmpty) {
          final page = BgmHtmlPage(html);
          if (page.isCloudflareChallenge(
            cfMitigated: res.headers.value('cf-mitigated'),
          )) {
            sawChallenge = true;
            continue;
          }
          if (status == 401 || page.looksLikeLoginPage) {
            sawLogin = true;
            continue;
          }
          if (status < 200 || status >= 300) {
            fetchError ??= 'HTTP $status';
            continue;
          }
          if (page.hasMailboxLayout) sawMailbox = true;
          for (final conv in page.parsePmConversations()) {
            byId.putIfAbsent(conv.id, () => conv);
          }
        } else if (status < 200 || status >= 300) {
          fetchError ??= 'HTTP $status';
        }
      }

      if (byId.isEmpty && sawChallenge) {
        return const PmFetchResult(
          needsChallenge: true,
          error: 'Bangumi 私信触发了 Cloudflare 网页安全核验，请点「完成验证」通过后立即同步',
        );
      }
      if (byId.isEmpty && sawLogin) {
        return const PmFetchResult(
          needsLogin: true,
          error: '主站网页登录已过期，请重新完成网页一键登录',
        );
      }
      if (byId.isEmpty && fetchError != null) {
        return PmFetchResult(
          error: '同步私信失败：$fetchError',
        );
      }
      if (byId.isEmpty && !sawMailbox) {
        return const PmFetchResult(
          error: '暂时无法识别私信页面，请稍后重试或重新核验网页会话',
        );
      }

      final list = byId.values.toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return PmFetchResult(
        conversations: list,
        error: fetchError != null ? '部分信箱同步失败：$fetchError' : null,
      );
    } catch (e) {
      return PmFetchResult(error: '同步私信失败：$e');
    }
  }

  /// Convenience wrapper returning list directly.
  Future<List<BgmChatConversation>> fetchWebPmConversations() async {
    final res = await fetchWebPmConversationsDetailed();
    return res.conversations;
  }

  /// Fetches real messages inside a Bangumi PM V2 conversation (`/pm/conversation/{id}.chii`).
  Future<({List<BgmChatMessage> messages, BgmUser? peer, bool needsChallenge, bool needsLogin})>
      fetchPmConversationMessages(String rawConvId) async {
    if (!auth.hasPmCookie) {
      return (
        messages: <BgmChatMessage>[],
        peer: null,
        needsChallenge: false,
        needsLogin: true,
      );
    }
    final numericId = rawConvId.replaceFirst('pm_', '');
    if (int.tryParse(numericId) == null) {
      return (
        messages: <BgmChatMessage>[],
        peer: null,
        needsChallenge: false,
        needsLogin: false,
      );
    }
    try {
      final res = await _web.get<String>('/pm/conversation/$numericId.chii?page=1');
      await _absorb(res);
      final page = BgmHtmlPage(res.data ?? '');
      if (page.isCloudflareChallenge(
        cfMitigated: res.headers.value('cf-mitigated'),
      )) {
        return (
          messages: <BgmChatMessage>[],
          peer: null,
          needsChallenge: true,
          needsLogin: false,
        );
      }
      if (page.looksLikeLoginPage) {
        return (
          messages: <BgmChatMessage>[],
          peer: null,
          needsChallenge: false,
          needsLogin: true,
        );
      }

      final parsed = page.parsePmConversationDetail(
        numericId,
        myHandle: auth.user?.handle ?? 'me',
      );
      BgmUser? peer;
      if (parsed.peerHandle != null && parsed.peerHandle!.isNotEmpty) {
        try {
          peer = await getUserProfile(parsed.peerHandle!);
        } catch (_) {
          peer = BgmUser(
            id: 0,
            username: parsed.peerHandle!,
            nickname: parsed.peerName ?? parsed.peerHandle!,
          );
        }
      }
      return (
        messages: parsed.messages,
        peer: peer,
        needsChallenge: false,
        needsLogin: false,
      );
    } catch (_) {
      return (
        messages: <BgmChatMessage>[],
        peer: null,
        needsChallenge: false,
        needsLogin: false,
      );
    }
  }

  /// Sends a real Bangumi Private Message via `/pm/conversation/{id}.chii` (reply)
  /// or `/pm/compose/{uid}.chii` (new thread) -> `POST /pm/create.chii`, using
  /// DOM form extraction, exact UA matching, and Cloudflare challenge detection.
  Future<PmSendResult> sendWebPm({
    required BgmUser peer,
    required String message,
    String? conversationId,
    String? title,
  }) async {
    if (!auth.hasPmCookie) {
      return const PmSendResult(
        ok: false,
        needsLogin: true,
        error: '缺少主站登录凭证 (chii_auth)，请点「网页登录」完成 bgm.tv 登录',
      );
    }
    final text = message.trim();
    if (text.isEmpty) {
      return const PmSendResult(ok: false, error: '消息内容不能为空');
    }

    var postStarted = false;
    try {
      var uid = peer.id;
      var receiverHandle = peer.handle;
      if (uid <= 0 && receiverHandle.isNotEmpty) {
        try {
          final full = await getUserProfile(receiverHandle);
          uid = full.id;
          receiverHandle = full.handle;
        } catch (_) {}
      }

      BgmHtmlPage? formPage;
      String? formhash;
      String? msgReceivers;
      String? related;
      String? msgTitle;
      String? newTopic;

      final numericConvId = conversationId?.replaceFirst('pm_', '') ?? '';
      if (int.tryParse(numericConvId) != null) {
        final convRes =
            await _web.get<String>('/pm/conversation/$numericConvId.chii?page=1');
        await _absorb(convRes);
        final page = BgmHtmlPage(convRes.data ?? '');
        if (page.isCloudflareChallenge(
          cfMitigated: convRes.headers.value('cf-mitigated'),
        )) {
          return const PmSendResult(
            ok: false,
            needsChallenge: true,
            error: 'Bangumi 私信触发网页安全核验，请完成验证后重发',
          );
        }
        if (page.looksLikeLoginPage) {
          return const PmSendResult(
            ok: false,
            needsLogin: true,
            error: '主站网页登录已过期，请重新完成网页登录',
          );
        }
        final detail = page.parsePmConversationDetail(numericConvId);
        if (detail.formhash != null && detail.formhash!.isNotEmpty) {
          formPage = page;
          formhash = detail.formhash;
          msgReceivers = detail.msgReceivers;
          related = detail.related;
          msgTitle = detail.msgTitle;
          newTopic = detail.newTopic;
        }
      }

      if (formhash == null || formhash.isEmpty) {
        final target = uid > 0 ? '$uid' : receiverHandle;
        final composePath = target.isNotEmpty
            ? '/pm/compose/${Uri.encodeComponent(target)}.chii'
            : '/pm/compose.chii';
        final composeRes = await _web.get<String>(composePath);
        await _absorb(composeRes);
        final page = BgmHtmlPage(composeRes.data ?? '');
        if (page.isCloudflareChallenge(
          cfMitigated: composeRes.headers.value('cf-mitigated'),
        )) {
          return const PmSendResult(
            ok: false,
            needsChallenge: true,
            error: 'Bangumi 私信触发网页安全核验，请完成验证后重发',
          );
        }
        if (page.looksLikeLoginPage) {
          return const PmSendResult(
            ok: false,
            needsLogin: true,
            error: '主站网页登录已过期，请重新完成网页登录',
          );
        }
        formPage = page;
        formhash = page.formhash;
        msgReceivers = page.inputValue('msg_receivers');
      }

      if (formhash == null || formhash.isEmpty || formPage == null) {
        return const PmSendResult(
          ok: false,
          error: '未能获取 Bangumi 私信安全校验码，请确认对方用户存在且会话有效',
        );
      }

      final finalReceiver = (msgReceivers != null && msgReceivers.isNotEmpty)
          ? msgReceivers
          : (receiverHandle.isNotEmpty ? receiverHandle : '$uid');
      final isReply = related != null && related.isNotEmpty;
      final effectiveTitle = (title != null && title.trim().isNotEmpty)
          ? title.trim()
          : (msgTitle != null && msgTitle.isNotEmpty
              ? msgTitle
              : (isReply ? 'Re: 站内私信' : '来自 MuBangumi 的私信'));

      final form = <String, dynamic>{
        'formhash': formhash,
        'msg_receivers': finalReceiver,
        'msg_title': effectiveTitle,
        'msg_body': text,
        if (isReply) ...{
          'related': related,
          'current_msg_id': '',
          if (newTopic != null && newTopic.isNotEmpty) 'new_topic': newTopic,
          'chat': 'on',
          'submit': '回复',
        } else
          'submit': '发送',
      };

      postStarted = true;
      final postRes = await _web.post<String>(
        '/pm/create.chii',
        data: form,
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          followRedirects: false,
          headers: const {
            'Referer': 'https://bgm.tv/pm',
            'Origin': 'https://bgm.tv',
          },
        ),
      );
      await _absorb(postRes);

      final status = postRes.statusCode ?? 0;
      final respPage = BgmHtmlPage(postRes.data ?? '');
      if (respPage.isCloudflareChallenge(
        cfMitigated: postRes.headers.value('cf-mitigated'),
      )) {
        return PmSendResult(
          ok: false,
          needsChallenge: true,
          statusCode: status,
          error: 'Bangumi 私信触发了 Cloudflare 网页验证，请完成验证后重发',
        );
      }
      if (status == 401 ||
          respPage.looksLikeLoginPage ||
          (postRes.headers.value('location') ?? '').contains('/login')) {
        return PmSendResult(
          ok: false,
          needsLogin: true,
          statusCode: status,
          error: '网页登录已失效，请重新完成网页一键登录',
        );
      }
      final errNotice = respPage.submissionError;
      if (errNotice != null && errNotice.isNotEmpty) {
        return PmSendResult(ok: false, statusCode: status, error: errNotice);
      }
      if (status == 429) {
        return PmSendResult(
          ok: false,
          statusCode: status,
          error: '发送过于频繁，请稍等几秒再试',
        );
      }
      if (status >= 200 && status < 400) {
        return PmSendResult(ok: true, statusCode: status);
      }
      return PmSendResult(
        ok: false,
        statusCode: status,
        isAmbiguous: status >= 500,
        error: '私信发送失败 (HTTP $status)',
      );
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      final ambiguous = postStarted &&
          (e.type == DioExceptionType.connectionTimeout ||
              e.type == DioExceptionType.sendTimeout ||
              e.type == DioExceptionType.receiveTimeout ||
              e.type == DioExceptionType.connectionError ||
              e.type == DioExceptionType.unknown ||
              (code != null && code >= 500));
      return PmSendResult(
        ok: false,
        statusCode: code,
        isAmbiguous: ambiguous,
        error: _extractDioError(e, '发送失败'),
      );
    } catch (e) {
      return PmSendResult(
        ok: false,
        isAmbiguous: postStarted,
        error: '发送失败：$e',
      );
    }
  }

  // ==================== NOTIFY (电波提醒) ====================

  Future<({List<BgmNotice> items, int total})> getNotices({
    int limit = 30,
    bool? unread,
  }) async {
    if (!auth.isAuthenticated) return (items: const <BgmNotice>[], total: 0);
    final res = await _p1.get<Map<String, dynamic>>(
      '/notify',
      queryParameters: {
        'limit': limit.clamp(1, 40),
        'unread': ?unread,
      },
    );
    final data = res.data?['data'] as List? ?? const [];
    final total = (res.data?['total'] as num?)?.toInt() ?? data.length;
    final items = data
        .whereType<Map<String, dynamic>>()
        .map(BgmNotice.fromJson)
        .toList();
    return (items: items, total: total);
  }

  Future<void> clearNotices({List<int>? ids}) async {
    if (!auth.isAuthenticated) return;
    await _p1.post<dynamic>(
      '/clear-notify',
      data: ids != null && ids.isNotEmpty ? {'id': ids} : const <String, dynamic>{},
    );
  }

  // ==================== SUBJECT FRIENDS COLLECTS (好友也在看) ====================

  Future<List<BgmSubjectCollect>> getSubjectFriendCollects(
    int subjectId, {
    int limit = 20,
  }) async {
    if (!auth.isAuthenticated) return const [];
    try {
      final res = await _p1.get<Map<String, dynamic>>(
        '/subjects/$subjectId/collects',
        queryParameters: {'mode': 'friends', 'limit': limit},
      );
      final data = res.data?['data'] as List? ?? const [];
      return data
          .whereType<Map<String, dynamic>>()
          .map(BgmSubjectCollect.fromJson)
          .where((e) => e.user.id > 0 || e.user.username.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  // ==================== CHARACTERS & PERSONS (角色与人物详情/收藏/搜索) ====================

  Future<BgmCharacterDetail> getCharacterDetail(int characterId) async {
    final res = await _p1.get<Map<String, dynamic>>('/characters/$characterId');
    return BgmCharacterDetail.fromJson(res.data ?? {'id': characterId});
  }

  Future<List<BgmCharacterSubjectCast>> getCharacterCasts(
    int characterId, {
    int limit = 20,
  }) async {
    try {
      final res = await _p1.get<Map<String, dynamic>>(
        '/characters/$characterId/casts',
        queryParameters: {'limit': limit},
      );
      final data = res.data?['data'] as List? ?? const [];
      return data
          .whereType<Map<String, dynamic>>()
          .map(BgmCharacterSubjectCast.fromJson)
          .where((e) => e.subject.id > 0)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<BgmComment>> getCharacterComments(int characterId) async {
    try {
      final res = await _p1.get<dynamic>('/characters/$characterId/comments');
      final list = res.data is List
          ? res.data as List
          : (res.data is Map ? (res.data['data'] as List? ?? const []) : const []);
      return list
          .whereType<Map<String, dynamic>>()
          .map(BgmComment.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> toggleCollectCharacter(
    int characterId, {
    required bool collect,
  }) async {
    if (!auth.isAuthenticated) return;
    final path = '/collections/characters/$characterId';
    if (collect) {
      await _p1.put<dynamic>(path);
    } else {
      await _p1.delete<dynamic>(path);
    }
  }

  Future<BgmPersonDetail> getPersonDetail(int personId) async {
    final res = await _p1.get<Map<String, dynamic>>('/persons/$personId');
    return BgmPersonDetail.fromJson(res.data ?? {'id': personId});
  }

  Future<List<BgmPersonWork>> getPersonWorks(
    int personId, {
    int limit = 20,
  }) async {
    try {
      final res = await _p1.get<Map<String, dynamic>>(
        '/persons/$personId/works',
        queryParameters: {'limit': limit},
      );
      final data = res.data?['data'] as List? ?? const [];
      return data
          .whereType<Map<String, dynamic>>()
          .map(BgmPersonWork.fromJson)
          .where((e) => e.subject.id > 0)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<BgmPersonCharacter>> getPersonCharacters(
    int personId, {
    int limit = 20,
  }) async {
    try {
      final res = await _p1.get<Map<String, dynamic>>(
        '/persons/$personId/casts',
        queryParameters: {'limit': limit},
      );
      final data = res.data?['data'] as List? ?? const [];
      return data
          .whereType<Map<String, dynamic>>()
          .map(BgmPersonCharacter.fromJson)
          .where((e) => e.character.id > 0)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<BgmComment>> getPersonComments(int personId) async {
    try {
      final res = await _p1.get<dynamic>('/persons/$personId/comments');
      final list = res.data is List
          ? res.data as List
          : (res.data is Map ? (res.data['data'] as List? ?? const []) : const []);
      return list
          .whereType<Map<String, dynamic>>()
          .map(BgmComment.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> toggleCollectPerson(
    int personId, {
    required bool collect,
  }) async {
    if (!auth.isAuthenticated) return;
    final path = '/collections/persons/$personId';
    if (collect) {
      await _p1.put<dynamic>(path);
    } else {
      await _p1.delete<dynamic>(path);
    }
  }

  Future<List<BgmCharacter>> searchCharacters(
    String keyword, {
    int limit = 20,
    int offset = 0,
  }) async {
    if (keyword.trim().isEmpty) return const [];
    final res = await _p1.post<Map<String, dynamic>>(
      '/search/characters',
      queryParameters: {'limit': limit, 'offset': offset},
      data: {'keyword': keyword.trim()},
    );
    final data = res.data?['data'] as List? ?? const [];
    return data
        .whereType<Map<String, dynamic>>()
        .map(BgmCharacter.fromJson)
        .toList();
  }

  Future<List<BgmPerson>> searchPersons(
    String keyword, {
    int limit = 20,
    int offset = 0,
  }) async {
    if (keyword.trim().isEmpty) return const [];
    final res = await _p1.post<Map<String, dynamic>>(
      '/search/persons',
      queryParameters: {'limit': limit, 'offset': offset},
      data: {'keyword': keyword.trim()},
    );
    final data = res.data?['data'] as List? ?? const [];
    return data
        .whereType<Map<String, dynamic>>()
        .map(BgmPerson.fromJson)
        .toList();
  }

  // ==================== NETABA.RE SCORE HISTORY (历史评分趋势) ====================

  static final Map<int, NetabaSubjectHistory> _netabaCache = {};

  Future<NetabaSubjectHistory?> getNetabaHistory(int subjectId) async {
    if (_netabaCache.containsKey(subjectId)) {
      return _netabaCache[subjectId];
    }
    try {
      final dio = KomaHttpPool.createPooledDio(
        BaseOptions(
          baseUrl: 'https://api.netaba.re',
          connectTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 15),
          headers: const {
            'Accept': 'application/json',
            'User-Agent': 'MuBangumi/3.0 (Flutter Bangumi client; +https://netaba.re)',
          },
        ),
      );
      final res = await dio.get<Map<String, dynamic>>('/subject/$subjectId');
      if (res.data == null) return null;
      final parsed = NetabaSubjectHistory.fromJson(res.data!);
      if (_netabaCache.length >= 48) {
        _netabaCache.remove(_netabaCache.keys.first);
      }
      _netabaCache[subjectId] = parsed;
      return parsed;
    } catch (_) {
      return null;
    }
  }
}

final bangumiApiProvider = Provider<BangumiApiClient>((ref) {
  final auth = ref.watch(authProvider);
  final notifier = ref.read(authProvider.notifier);
  return BangumiApiClient(
    auth,
    onSetCookies: (cookies) => notifier.absorbSetCookies(
      cookies,
      expectedRevision: auth.accountRevision,
    ),
  );
});

class UnreadNotifyNotifier extends Notifier<int> {
  @override
  int build() => 0;

  Future<void> refresh() async {
    final auth = ref.read(authProvider);
    if (!auth.isAuthenticated) {
      state = 0;
      return;
    }
    final rev = auth.accountRevision;
    try {
      final api = ref.read(bangumiApiProvider);
      final res = await api.getNotices(limit: 40, unread: true);
      if (!ref.mounted || ref.read(authProvider).accountRevision != rev) {
        return;
      }
      state = res.total > 0 ? res.total : res.items.length;
    } catch (_) {}
  }

  void setCount(int count) => state = count < 0 ? 0 : count;
}

final unreadNotifyCountProvider =
    NotifierProvider<UnreadNotifyNotifier, int>(UnreadNotifyNotifier.new);
