import 'dart:async';
import 'dart:math' as math;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/api/bangumi_api.dart';
import '../../core/api/koma_image_cache.dart';
import '../../core/auth/auth_provider.dart';
import '../../core/models/bangumi_models.dart';
import '../../core/navigation/koma_navigator.dart';
import '../../core/storage/app_database.dart';
import '../../core/theme/koma_theme.dart';
import '../../core/widgets/bangumi_smiles.dart';
import '../../core/widgets/koma_brand.dart';
import '../../core/widgets/koma_ui.dart';
import '../../core/widgets/turnstile_page.dart';
import '../people/data/people_prefs_repository.dart';

class TimelineScreen extends ConsumerStatefulWidget {
  const TimelineScreen({super.key});

  @override
  ConsumerState<TimelineScreen> createState() => _TimelineScreenState();
}

class _TimelineScreenState extends ConsumerState<TimelineScreen> {
  static const String _kModePrefKey = 'koma_timeline_mode_v1';
  static const Set<String> _validModes = {'friends', 'all', 'mine'};

  static const List<({String key, String label})> _modes = [
    (key: 'friends', label: '好友圈'),
    (key: 'all', label: '全站广场'),
    (key: 'mine', label: '我的胶囊'),
  ];

  static const List<({int? cat, String label})> _categories = [
    (cat: null, label: '全部'),
    (cat: 5, label: '吐槽'),
    (cat: 3, label: '收藏'),
    (cat: 4, label: '点格'),
    (cat: 1, label: '日常'),
    (cat: 2, label: '维基'),
  ];

  final ScrollController _scrollController = ScrollController();

  String _mode = 'friends';
  int? _selectedCat;

  /// Persisted mode preference restored from SharedPreferences (`null` if never saved).
  String? _savedMode;
  bool _prefsLoaded = false;
  bool _userManuallySwitchedMode = false;
  bool _hasStartedFirstLoad = false;

  /// Per-(mode|category) in-memory feed cache for zero-jank instant tab switching.
  final Map<String, List<BgmTimelineItem>> _feedCache = {};

  /// Snapshot of outgoing cards shown softly blurred underneath shimmer cards
  /// when transitioning to an uncached tab.
  List<BgmTimelineItem> _outgoingItems = const [];

  List<BgmTimelineItem> _items = [];
  final List<BgmTimelineItem> _pendingItems = [];
  bool _isLoading = true;
  bool _isBackgroundRefreshing = false;
  bool _isLoadingMore = false;
  bool _hasMore = true;
  int? _mineUntilId;
  String? _error;

  /// Monotonic load sequence counter + active CancelTokens to guarantee stale
  /// responses NEVER overwrite a newer tab/category selection.
  int _loadSeq = 0;
  CancelToken? _fetchCancelToken;
  CancelToken? _loadMoreCancelToken;

  // Real-time SSE + smart 25s polling fallback
  CancelToken? _sseCancelToken;
  StreamSubscription<BgmTimelineItem>? _sseSub;
  Timer? _fallbackTimer;
  bool _sseConnected = false;

  // Track which reaction value the user selected on each timeline item
  final Map<int, int> _myReactionValues = {};
  final Set<int> _reactingItems = {};

  // Inline QQ Moments comments state per timeline item id
  final Set<int> _expandedComments = {};
  final Set<int> _loadingComments = {};
  final Set<int> _submittingReplies = {};
  final Set<int> _deletingItems = {};
  final Map<int, List<BgmComment>> _repliesCache = {};
  final Map<int, TextEditingController> _replyControllers = {};

  String _cacheKey([String? mode, int? cat]) =>
      '${mode ?? _mode}|${cat ?? 'all'}';

  String get _currentCacheKey => _cacheKey(_mode, _selectedCat);

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    final auth = ref.read(authProvider);
    // Default to 'friends' when logged in OR restoring auth; 'all' for confirmed guests.
    _mode = (!auth.isLoading && !auth.isAuthenticated) ? 'all' : 'friends';
    _bootstrapModeAndLoad();
  }

  @override
  void dispose() {
    _cancelInFlightFetches();
    _teardownRealtime();
    _scrollController.dispose();
    for (final ctrl in _replyControllers.values) {
      ctrl.dispose();
    }
    super.dispose();
  }

  Future<void> _bootstrapModeAndLoad() async {
    String? persisted;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kModePrefKey);
      if (raw != null && _validModes.contains(raw)) {
        persisted = raw;
      }
    } catch (_) {}
    if (!mounted) return;

    final auth = ref.read(authProvider);
    _savedMode = persisted;
    _prefsLoaded = true;

    if (!_userManuallySwitchedMode) {
      final resolved = _resolveInitialMode(auth, persisted);
      if (resolved != _mode) {
        setState(() {
          _mode = resolved;
          _pendingItems.clear();
        });
      }
    }

    // If auth is still restoring session, stay smoothly in blur-loading state
    // and let ref.listen<AuthState>(authProvider, ...) trigger _loadInitial()
    // the instant auth.isLoading becomes false!
    if (auth.isLoading) {
      return;
    }

    if (!_hasStartedFirstLoad) {
      _hasStartedFirstLoad = true;
      await _loadInitial();
    }
  }

  String _resolveInitialMode(AuthState auth, String? persisted) {
    if (auth.isLoading) {
      return persisted ?? 'friends';
    }
    if (auth.isAuthenticated) {
      return persisted ?? 'friends';
    }
    // Confirmed guest on cold start: open 'all' so they see live content immediately.
    return 'all';
  }

  Future<void> _persistMode(String mode) async {
    if (!_validModes.contains(mode)) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kModePrefKey, mode);
    } catch (_) {}
  }

  void _cancelInFlightFetches() {
    if (_fetchCancelToken != null && !_fetchCancelToken!.isCancelled) {
      _fetchCancelToken!.cancel('timeline_superseded');
    }
    _fetchCancelToken = null;
    if (_loadMoreCancelToken != null && !_loadMoreCancelToken!.isCancelled) {
      _loadMoreCancelToken!.cancel('timeline_load_more_superseded');
    }
    _loadMoreCancelToken = null;
  }

  void _onScroll() {
    if (_isLoading || _isLoadingMore || !_hasMore) return;
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 320) {
      _loadMore();
    }
  }

  bool _requiresAuth(String mode) => mode == 'friends' || mode == 'mine';

  /// Hydrates `likedByMe` and `_myReactionValues` when the logged-in user's
  /// nickname or username already appears in server-returned reactions.
  List<BgmTimelineItem> _hydrateUserReactions(
    List<BgmTimelineItem> items,
    BgmUser? me,
  ) {
    if (me == null) return items;
    final myNick = me.nickname.trim();
    final myUser = me.username.trim();
    return items.map((item) {
      int? matchedValue;
      for (final r in item.reactions) {
        final matched = r.usernames.any(
          (u) =>
              (myNick.isNotEmpty && u == myNick) ||
              (myUser.isNotEmpty && u == myUser),
        );
        if (matched) {
          matchedValue = r.value;
          break;
        }
      }
      if (matchedValue != null) {
        _myReactionValues[item.id] = matchedValue;
        return item.copyWith(likedByMe: true);
      }
      if (_myReactionValues.containsKey(item.id)) {
        _myReactionValues.remove(item.id);
      }
      return item.likedByMe ? item.copyWith(likedByMe: false) : item;
    }).toList();
  }

  void _syncItemAcrossCaches(BgmTimelineItem updated) {
    for (final entry in _feedCache.entries) {
      final list = entry.value;
      final idx = list.indexWhere((e) => e.id == updated.id);
      if (idx >= 0) {
        final copy = List<BgmTimelineItem>.from(list);
        copy[idx] = updated;
        _feedCache[entry.key] = copy;
      }
    }
  }

  void _removeItemAcrossCaches(int itemId) {
    for (final key in _feedCache.keys.toList()) {
      final list = _feedCache[key];
      if (list != null && list.any((e) => e.id == itemId)) {
        _feedCache[key] = list.where((e) => e.id != itemId).toList();
      }
    }
  }

  Future<void> _loadInitial({bool silent = false}) async {
    _cancelInFlightFetches();
    final seq = ++_loadSeq;
    final targetMode = _mode;
    final targetCat = _selectedCat;
    final cacheKey = _cacheKey(targetMode, targetCat);

    final auth = ref.read(authProvider);

    // Never fire an unauthenticated request or flash guest prompt while auth is still restoring.
    if (auth.isLoading && _requiresAuth(targetMode)) {
      if (mounted) {
        setState(() {
          _isLoading = _items.isEmpty;
          _isBackgroundRefreshing = _items.isNotEmpty;
          _error = null;
        });
      }
      return;
    }

    if (_requiresAuth(targetMode) && !auth.isAuthenticated) {
      _teardownRealtime();
      if (mounted) {
        setState(() {
          _items = [];
          _outgoingItems = const [];
          _pendingItems.clear();
          _isLoading = false;
          _isBackgroundRefreshing = false;
          _isLoadingMore = false;
          _error = null;
          _hasMore = false;
        });
      }
      return;
    }

    final cancelToken = CancelToken();
    _fetchCancelToken = cancelToken;

    if (mounted) {
      setState(() {
        _error = null;
        _pendingItems.clear();
        _isLoadingMore = false;
        if (silent && _items.isNotEmpty) {
          _isLoading = false;
          _isBackgroundRefreshing = true;
        } else {
          _isLoading = true;
          _isBackgroundRefreshing = false;
        }
      });
    }

    final api = ref.read(bangumiApiProvider);
    final db = ref.read(appDatabaseProvider);
    if (_items.isEmpty && targetMode != 'mine') {
      api
          .readCachedTimelineSnapshot(db, mode: targetMode, cat: targetCat)
          .then((cached) {
        if (!mounted || seq != _loadSeq || cached == null) return;
        if (_items.isEmpty) {
          final hydratedCached = _hydrateUserReactions(cached, auth.user);
          setState(() {
            _items = hydratedCached;
            _isLoading = false;
            _isBackgroundRefreshing = true;
          });
        }
      });
    }

    try {
      final List<BgmTimelineItem> fetched;
      int rawBatchCount;
      int? nextMineUntilId;
      if (targetMode == 'mine') {
        final handle = auth.user?.handle;
        if (handle == null || handle.isEmpty) {
          if (!mounted || seq != _loadSeq) return;
          setState(() {
            _isLoading = false;
            _isBackgroundRefreshing = false;
            _hasMore = false;
            if (_items.isEmpty) {
              _error = '未能获取当前账号信息，轻触重试';
            }
          });
          return;
        }
        final allMine = await api.getUserTimeline(
          handle,
          limit: 25,
          fallbackUser: auth.user,
          cancelToken: cancelToken,
        );
        rawBatchCount = allMine.length;
        nextMineUntilId = allMine.isNotEmpty ? allMine.last.id : null;
        fetched = targetCat == null
            ? allMine
            : allMine.where((e) => e.cat == targetCat).toList();
      } else {
        fetched = await api.getTimeline(
          mode: targetMode,
          cat: targetCat,
          limit: 20,
          cancelToken: cancelToken,
          snapshotDb: db,
        );
        rawBatchCount = fetched.length;
        nextMineUntilId = null;
      }

      if (!mounted || seq != _loadSeq) return;
      if (_fetchCancelToken == cancelToken) {
        _fetchCancelToken = null;
      }

      final hydrated = _hydrateUserReactions(fetched, auth.user);
      _feedCache[cacheKey] = List<BgmTimelineItem>.from(hydrated);

      setState(() {
        _items = hydrated;
        _outgoingItems = const [];
        _isLoading = false;
        _isBackgroundRefreshing = false;
        _mineUntilId = nextMineUntilId;
        _hasMore = targetMode == 'mine'
            ? rawBatchCount >= 20
            : rawBatchCount >= 12;
        _error = null;
      });
      _startRealtime(seq);
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel || cancelToken.isCancelled) {
        return;
      }
      if (!mounted || seq != _loadSeq) return;
      if (_fetchCancelToken == cancelToken) {
        _fetchCancelToken = null;
      }
      setState(() {
        _isLoading = false;
        _isBackgroundRefreshing = false;
        if (_items.isEmpty) {
          _error = '时光机暂时连不上，轻触重试';
        }
      });
      if (_items.isNotEmpty) {
        _showToast('动态同步失败，已保留本地缓存');
      }
      _startFallbackPolling(seq);
    } catch (_) {
      if (!mounted || seq != _loadSeq) return;
      if (_fetchCancelToken == cancelToken) {
        _fetchCancelToken = null;
      }
      setState(() {
        _isLoading = false;
        _isBackgroundRefreshing = false;
        if (_items.isEmpty) {
          _error = '时光机暂时连不上，轻触重试';
        }
      });
      if (_items.isNotEmpty) {
        _showToast('动态同步失败，已保留本地缓存');
      }
      _startFallbackPolling(seq);
    }
  }

  Future<void> _loadMore() async {
    if (_items.isEmpty) return;
    final auth = ref.read(authProvider);
    final seq = _loadSeq;
    final targetMode = _mode;
    final targetCat = _selectedCat;
    final cacheKey = _cacheKey(targetMode, targetCat);
    if (_requiresAuth(targetMode) && !auth.isAuthenticated) return;

    if (_loadMoreCancelToken != null && !_loadMoreCancelToken!.isCancelled) {
      _loadMoreCancelToken!.cancel('load_more_restarted');
    }
    final cancelToken = CancelToken();
    _loadMoreCancelToken = cancelToken;

    setState(() => _isLoadingMore = true);
    try {
      final api = ref.read(bangumiApiProvider);
      final untilId = targetMode == 'mine'
          ? (_mineUntilId ?? _items.last.id)
          : _items.last.id;
      final List<BgmTimelineItem> older;
      int rawOlderCount;
      int? nextMineUntilId = _mineUntilId;
      if (targetMode == 'mine') {
        final handle = auth.user?.handle;
        if (handle == null || handle.isEmpty) {
          older = const [];
          rawOlderCount = 0;
        } else {
          final raw = await api.getUserTimeline(
            handle,
            limit: 20,
            until: untilId,
            fallbackUser: auth.user,
            cancelToken: cancelToken,
          );
          rawOlderCount = raw.length;
          if (raw.isNotEmpty) {
            nextMineUntilId = raw.last.id;
          }
          older = targetCat == null
              ? raw
              : raw.where((e) => e.cat == targetCat).toList();
        }
      } else {
        older = await api.getTimeline(
          mode: targetMode,
          cat: targetCat,
          until: untilId,
          limit: 20,
          cancelToken: cancelToken,
        );
        rawOlderCount = older.length;
      }

      if (!mounted || seq != _loadSeq) return;
      if (_loadMoreCancelToken == cancelToken) {
        _loadMoreCancelToken = null;
      }
      final hydratedOlder = _hydrateUserReactions(older, auth.user);
      final existingIds = _items.map((e) => e.id).toSet();
      final deduped =
          hydratedOlder.where((e) => !existingIds.contains(e.id)).toList();
      final merged = [..._items, ...deduped];
      _feedCache[cacheKey] = List<BgmTimelineItem>.from(merged);

      setState(() {
        _items = merged;
        _isLoadingMore = false;
        _mineUntilId = nextMineUntilId;
        _hasMore = targetMode == 'mine'
            ? rawOlderCount >= 15 && nextMineUntilId != untilId
            : rawOlderCount >= 10;
      });
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel || cancelToken.isCancelled) {
        return;
      }
      if (mounted && seq == _loadSeq) {
        setState(() => _isLoadingMore = false);
      }
    } catch (_) {
      if (mounted && seq == _loadSeq) {
        setState(() => _isLoadingMore = false);
      }
    }
  }

  void _teardownRealtime() {
    _sseSub?.cancel();
    _sseSub = null;
    if (_sseCancelToken != null && !_sseCancelToken!.isCancelled) {
      _sseCancelToken!.cancel('timeline_realtime_reset');
    }
    _sseCancelToken = null;
    _fallbackTimer?.cancel();
    _fallbackTimer = null;
    _sseConnected = false;
  }

  void _startRealtime(int seq) {
    _teardownRealtime();
    if (!mounted || seq != _loadSeq) return;
    final auth = ref.read(authProvider);
    if (_requiresAuth(_mode) && !auth.isAuthenticated) return;

    // Personal timeline endpoint doesn't provide SSE; use gentle 25s polling.
    if (_mode == 'mine') {
      _startFallbackPolling(seq);
      return;
    }

    final api = ref.read(bangumiApiProvider);
    final token = CancelToken();
    _sseCancelToken = token;

    // Optimistically mark stream connecting; turns live once subscription opens.
    if (mounted) setState(() => _sseConnected = true);

    final stream = api.connectTimelineSse(
      mode: _mode,
      cat: _selectedCat,
      cancelToken: token,
    );

    _sseSub = stream.listen(
      (incoming) {
        if (!mounted || seq != _loadSeq) return;
        if (!_sseConnected) {
          setState(() => _sseConnected = true);
        }
        _bufferIncomingItem(incoming);
      },
      onError: (_) {
        if (!mounted || token.isCancelled || seq != _loadSeq) return;
        setState(() => _sseConnected = false);
        _startFallbackPolling(seq);
      },
      onDone: () {
        if (!mounted || token.isCancelled || seq != _loadSeq) return;
        setState(() => _sseConnected = false);
        _startFallbackPolling(seq);
      },
      cancelOnError: true,
    );
  }

  void _startFallbackPolling(int seq) {
    _fallbackTimer?.cancel();
    _fallbackTimer = Timer.periodic(const Duration(seconds: 25), (_) {
      _pollForFreshItems(seq);
    });
  }

  Future<void> _pollForFreshItems(int seq) async {
    if (!mounted || seq != _loadSeq) return;
    final auth = ref.read(authProvider);
    final targetMode = _mode;
    final targetCat = _selectedCat;
    if (_requiresAuth(targetMode) && !auth.isAuthenticated) return;
    if (_items.isEmpty) return;

    try {
      final api = ref.read(bangumiApiProvider);
      final List<BgmTimelineItem> latest;
      if (targetMode == 'mine') {
        final handle = auth.user?.handle;
        if (handle == null || handle.isEmpty) return;
        final raw = await api.getUserTimeline(
          handle,
          limit: 10,
          fallbackUser: auth.user,
        );
        latest = targetCat == null
            ? raw
            : raw.where((e) => e.cat == targetCat).toList();
      } else {
        latest = await api.getTimeline(
          mode: targetMode,
          cat: targetCat,
          limit: 10,
        );
      }
      if (!mounted || seq != _loadSeq) return;
      for (final item in latest.reversed) {
        _bufferIncomingItem(item);
      }
    } catch (_) {}
  }

  void _bufferIncomingItem(BgmTimelineItem item) {
    final blockedHandle = item.user?.handle.trim().toLowerCase() ?? '';
    if (blockedHandle.isNotEmpty &&
        (ref.read(peoplePrefsProvider)[blockedHandle]?.blocked ?? false)) {
      return;
    }
    final knownIds = {
      ..._items.map((e) => e.id),
      ..._pendingItems.map((e) => e.id),
    };
    if (knownIds.contains(item.id)) return;
    if (_items.isNotEmpty && item.id <= _items.first.id) return;
    setState(() {
      _pendingItems.insert(0, item);
    });
  }

  void _applyPendingItems() {
    if (_pendingItems.isEmpty) return;
    HapticFeedback.lightImpact();
    final existingIds = _items.map((e) => e.id).toSet();
    final fresh = _pendingItems
        .where((e) => !existingIds.contains(e.id))
        .toList();
    final merged = [...fresh, ..._items];
    _feedCache[_currentCacheKey] = List<BgmTimelineItem>.from(merged);
    setState(() {
      _items = merged;
      _pendingItems.clear();
    });
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _transitionToFeed({required String newMode, required int? newCat}) {
    _cancelInFlightFetches();
    _teardownRealtime();

    final targetKey = _cacheKey(newMode, newCat);
    final cached = _feedCache[targetKey];
    final hasCached = cached != null && cached.isNotEmpty;
    final outgoingSnapshot = !hasCached && _items.isNotEmpty
        ? _items.take(3).toList()
        : const <BgmTimelineItem>[];

    setState(() {
      _mode = newMode;
      _selectedCat = newCat;
      _pendingItems.clear();
      _error = null;
      _isLoadingMore = false;
      if (hasCached) {
        _items = List<BgmTimelineItem>.from(cached);
        _outgoingItems = const [];
        _isLoading = false;
        _isBackgroundRefreshing = true;
        _hasMore = cached.length >= 12;
      } else {
        _items = [];
        _outgoingItems = outgoingSnapshot;
        _isLoading = true;
        _isBackgroundRefreshing = false;
        _hasMore = true;
      }
    });

    if (_scrollController.hasClients && _scrollController.offset > 0) {
      _scrollController.jumpTo(0);
    }

    _hasStartedFirstLoad = true;
    _loadInitial(silent: hasCached);
  }

  void _switchMode(String newMode) {
    if (_mode == newMode) return;
    HapticFeedback.selectionClick();
    _userManuallySwitchedMode = true;
    _savedMode = newMode;
    _persistMode(newMode);
    _transitionToFeed(newMode: newMode, newCat: _selectedCat);
  }

  void _switchCategory(int? cat) {
    if (_selectedCat == cat) return;
    HapticFeedback.selectionClick();
    _transitionToFeed(newMode: _mode, newCat: cat);
  }

  Future<void> _toggleLike(BgmTimelineItem item, {int? reactionValue}) async {
    if (!item.supportsReactions) return;
    if (_reactingItems.contains(item.id)) return;

    final auth = ref.read(authProvider);
    HapticFeedback.lightImpact();

    if (!auth.isAuthenticated) {
      _showToast('请先登录 Bangumi 账号后再贴贴');
      return;
    }

    final idx = _items.indexWhere((e) => e.id == item.id);
    if (idx < 0) return;

    final current = _items[idx];
    final prevVal = _myReactionValues[item.id];
    final myDisplayName = auth.user?.nickname.isNotEmpty == true
        ? auth.user!.nickname
        : (auth.user?.username ?? '');

    // Heart tap (reactionValue == null): unlike if already liked, else default 79 (bgm63).
    // Specific sticker tap: toggle off if same reaction, else switch/add to reactionValue.
    final bool isRemoving;
    final int targetValue;
    if (reactionValue == null) {
      isRemoving = current.likedByMe;
      targetValue = prevVal ?? 79;
    } else {
      isRemoving = current.likedByMe && prevVal == reactionValue;
      targetValue = reactionValue;
    }

    final updatedReactions = List<BgmReaction>.from(current.reactions);

    void adjustReaction(int val, int delta) {
      final rIdx = updatedReactions.indexWhere((r) => r.value == val);
      if (delta > 0) {
        if (rIdx >= 0) {
          final old = updatedReactions[rIdx];
          final nextUsers = List<String>.from(old.usernames);
          if (myDisplayName.isNotEmpty && !nextUsers.contains(myDisplayName)) {
            nextUsers.add(myDisplayName);
          }
          updatedReactions[rIdx] = BgmReaction(
            value: old.value,
            count: old.count + delta,
            usernames: nextUsers,
          );
        } else {
          updatedReactions.add(
            BgmReaction(
              value: val,
              count: delta,
              usernames: [
                if (myDisplayName.isNotEmpty) myDisplayName,
              ],
            ),
          );
        }
      } else if (rIdx >= 0) {
        final old = updatedReactions[rIdx];
        if (old.count + delta <= 0) {
          updatedReactions.removeAt(rIdx);
        } else {
          final nextUsers = old.usernames
              .where(
                (u) =>
                    u != myDisplayName &&
                    u != (auth.user?.username ?? ''),
              )
              .toList();
          updatedReactions[rIdx] = BgmReaction(
            value: old.value,
            count: old.count + delta,
            usernames: nextUsers,
          );
        }
      }
    }

    if (isRemoving) {
      adjustReaction(targetValue, -1);
      _myReactionValues.remove(item.id);
    } else {
      if (current.likedByMe && prevVal != null && prevVal != targetValue) {
        adjustReaction(prevVal, -1);
      }
      adjustReaction(targetValue, 1);
      _myReactionValues[item.id] = targetValue;
    }

    final nextLiked = !isRemoving;
    final optimisticItem = current.copyWith(
      likedByMe: nextLiked,
      reactions: updatedReactions,
    );

    _reactingItems.add(item.id);
    _syncItemAcrossCaches(optimisticItem);
    setState(() {
      _items[idx] = optimisticItem;
    });

    try {
      final api = ref.read(bangumiApiProvider);
      final res = await api.reactToTimelineItem(
        current,
        like: nextLiked,
        value: targetValue,
      );
      _reactingItems.remove(item.id);
      if (!mounted) return;

      if (!res.ok) {
        final rollbackIdx = _items.indexWhere((e) => e.id == item.id);
        _syncItemAcrossCaches(current);
        setState(() {
          if (rollbackIdx >= 0) {
            _items[rollbackIdx] = current;
          }
          if (prevVal != null) {
            _myReactionValues[item.id] = prevVal;
          } else {
            _myReactionValues.remove(item.id);
          }
        });
        _showToast(
          res.error ?? '贴贴同步失败',
          duration: const Duration(milliseconds: 3000),
        );
      }
    } catch (e) {
      _reactingItems.remove(item.id);
      if (!mounted) return;
      final rollbackIdx = _items.indexWhere((e) => e.id == item.id);
      _syncItemAcrossCaches(current);
      setState(() {
        if (rollbackIdx >= 0) {
          _items[rollbackIdx] = current;
        }
        if (prevVal != null) {
          _myReactionValues[item.id] = prevVal;
        } else {
          _myReactionValues.remove(item.id);
        }
      });
      _showToast(
        '贴贴同步异常：$e',
        duration: const Duration(milliseconds: 3000),
      );
    }
  }

  Future<void> _toggleCommentsTray(BgmTimelineItem item) async {
    HapticFeedback.selectionClick();
    final isOpen = _expandedComments.contains(item.id);
    if (isOpen) {
      setState(() => _expandedComments.remove(item.id));
      return;
    }

    setState(() {
      _expandedComments.add(item.id);
    });

    if (_repliesCache.containsKey(item.id)) return;
    setState(() => _loadingComments.add(item.id));
    try {
      final api = ref.read(bangumiApiProvider);
      final replies = await api.getTimelineReplies(item.id);
      if (!mounted) return;
      setState(() {
        _repliesCache[item.id] = replies;
        _loadingComments.remove(item.id);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _repliesCache[item.id] = const [];
        _loadingComments.remove(item.id);
      });
    }
  }

  TextEditingController _replyCtrlFor(int itemId) {
    return _replyControllers.putIfAbsent(itemId, TextEditingController.new);
  }

  Future<void> _submitInlineReply(BgmTimelineItem item) async {
    if (_submittingReplies.contains(item.id)) return;
    final ctrl = _replyCtrlFor(item.id);
    final text = ctrl.text.trim();
    if (text.isEmpty) return;

    final auth = ref.read(authProvider);
    HapticFeedback.lightImpact();

    if (!auth.isAuthenticated) {
      _showToast('登录后即可发送时光机回复');
      await KomaNav.toAuth(context);
      return;
    }

    FocusScope.of(context).unfocus();
    final token = await showKomaTurnstileVerification(
      context,
      actionLabel: '回复动态',
    );
    if (!mounted || token == null || token.trim().isEmpty) {
      // User cancelled Turnstile — keep inline draft untouched.
      return;
    }

    setState(() => _submittingReplies.add(item.id));
    try {
      final api = ref.read(bangumiApiProvider);
      final res = await api.replyToTimeline(
        timelineId: item.id,
        content: text,
        turnstileToken: token,
      );
      if (!mounted) return;

      if (res.ok) {
        if (identical(_replyControllers[item.id], ctrl)) {
          ctrl.clear();
        }
        final prevReplies = _repliesCache[item.id] ?? const <BgmComment>[];
        List<BgmComment> reloaded;
        try {
          reloaded = await api.getTimelineReplies(item.id);
        } catch (_) {
          reloaded = prevReplies;
        }
        if (!mounted) return;

        if (reloaded.length <= prevReplies.length) {
          final me = auth.user ??
              const BgmUser(id: 0, username: 'me', nickname: '我');
          reloaded = [
            ...reloaded,
            BgmComment(
              id: res.createdId ?? DateTime.now().millisecondsSinceEpoch,
              user: me,
              content: text,
              createdAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
            ),
          ];
        }

        final idx = _items.indexWhere((e) => e.id == item.id);
        BgmTimelineItem? updatedItem;
        if (idx >= 0) {
          updatedItem = _items[idx].copyWith(
            repliesCount: math.max(
              _items[idx].repliesCount + 1,
              reloaded.length,
            ),
          );
          _syncItemAcrossCaches(updatedItem);
        }
        setState(() {
          _submittingReplies.remove(item.id);
          _repliesCache[item.id] = reloaded;
          if (idx >= 0 && updatedItem != null) {
            _items[idx] = updatedItem;
          }
        });
        _showToast('回复已发布');
        return;
      }

      setState(() => _submittingReplies.remove(item.id));
      _showToast(
        res.error ?? '回复动态失败，请稍后重试',
        duration: const Duration(milliseconds: 3200),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _submittingReplies.remove(item.id));
      _showToast(
        '回复请求异常：$e',
        duration: const Duration(milliseconds: 3200),
      );
    }
  }

  Future<void> _confirmAndDeleteTimeline(BgmTimelineItem item) async {
    if (_deletingItems.contains(item.id)) return;
    HapticFeedback.lightImpact();

    final c = KomaColors.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: const Text('删除这条动态？'),
        content: Text(
          '删除后将从 Bangumi 时光机永久移除，无法恢复。',
          style: TextStyle(fontSize: 13.5, color: c.inkSecondary, height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dlgCtx).pop(false),
            child: Text('取消', style: TextStyle(color: c.inkSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.of(dlgCtx).pop(true),
            child: Text(
              '删除',
              style: TextStyle(color: c.danger, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _deletingItems.add(item.id));
    try {
      await ref.read(bangumiApiProvider).deleteTimeline(item.id);
      if (!mounted) return;
      final ctrl = _replyControllers.remove(item.id);
      _removeItemAcrossCaches(item.id);
      setState(() {
        _deletingItems.remove(item.id);
        _items = _items.where((e) => e.id != item.id).toList();
        _pendingItems.removeWhere((e) => e.id == item.id);
        _expandedComments.remove(item.id);
        _repliesCache.remove(item.id);
      });
      if (ctrl != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => ctrl.dispose());
      }
      _showToast('动态已删除');
    } catch (e) {
      if (!mounted) return;
      setState(() => _deletingItems.remove(item.id));
      _showToast(
        '删除动态失败，请稍后重试',
        duration: const Duration(milliseconds: 3000),
      );
    }
  }

  Future<void> _openComposerSheet() async {
    HapticFeedback.lightImpact();
    final published = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => _TsukkomiComposerSheet(
        onRequestAuth: () {
          Navigator.of(sheetCtx).pop();
          if (mounted) KomaNav.toAuth(context);
        },
      ),
    );
    if (published != true || !mounted) return;

    _showToast('吐槽已投递至时光机 ✨');
    await _loadInitial(silent: true);
    if (mounted && _scrollController.hasClients) {
      await _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _showToast(
    String message, {
    Duration duration = const Duration(milliseconds: 2200),
  }) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: duration,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final auth = ref.watch(authProvider);

    ref.listen<AuthState>(authProvider, (prev, next) {
      final finishedLoading = (prev?.isLoading ?? true) && !next.isLoading;
      final authChanged = prev?.isAuthenticated != next.isAuthenticated;
      final handleChanged = prev?.user?.handle != next.user?.handle;

      if (!finishedLoading && !authChanged && !handleChanged) return;
      if (next.isLoading) return;
      if (!_prefsLoaded) return;

      if (authChanged || handleChanged) {
        _teardownRealtime();
        _feedCache.clear();
        _myReactionValues.clear();
        _repliesCache.clear();
        _expandedComments.clear();
        _loadingComments.clear();
        _submittingReplies.clear();
        _deletingItems.clear();
        _pendingItems.clear();
        _outgoingItems = const [];
        _items = [];
        _mineUntilId = null;
        final oldCtrls = _replyControllers.values.toList();
        _replyControllers.clear();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          for (final ctrl in oldCtrls) {
            ctrl.dispose();
          }
        });
      }

      String targetMode = _mode;
      if (!_hasStartedFirstLoad) {
        if (!_userManuallySwitchedMode) {
          targetMode = _resolveInitialMode(next, _savedMode);
        }
      } else if (authChanged && next.isAuthenticated) {
        if (_savedMode != null && _validModes.contains(_savedMode)) {
          targetMode = _savedMode!;
        } else if (_mode == 'all') {
          targetMode = 'friends';
        }
      }

      final isSilentRefresh =
          _hasStartedFirstLoad &&
          !authChanged &&
          !handleChanged &&
          targetMode == _mode &&
          _items.isNotEmpty;

      _hasStartedFirstLoad = true;
      if (targetMode != _mode) {
        setState(() {
          _mode = targetMode;
          _pendingItems.clear();
          _items = [];
          _outgoingItems = const [];
          _isLoading = true;
          _isBackgroundRefreshing = false;
        });
      }
      _loadInitial(silent: isSilentRefresh);
    });

    // While auth is restoring on cold start, never flash guest prompt — keep blur loading.
    final needsAuth =
        !auth.isLoading && _requiresAuth(_mode) && !auth.isAuthenticated;

    // Track first occurrence of each subject id so Hero tags stay strictly unique.
    final seenHeroSubjects = <int>{};

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: KomaAmbientCanvas(
        child: SafeArea(
          bottom: false,
          child: Stack(
            children: [
              Column(
                children: [
                  _buildHeader(c),
                  const SizedBox(height: 10),
                  _buildModeSegmentedBar(c),
                  const SizedBox(height: 10),
                  _buildCategoryStrip(c),
                  const SizedBox(height: 6),
                  Expanded(
                    child: needsAuth
                        ? _buildGuestPrompt(c)
                        : _buildFeedBody(c, seenHeroSubjects),
                  ),
                ],
              ),

              // Delicate Floating Sakura Pill FAB ("写一条吐槽")
              Positioned(
                right: 18,
                bottom: 102,
                child: KomaPressScale(
                  onTap: _openComposerSheet,
                  haptic: true,
                  scaleDown: 0.93,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 15,
                      vertical: 10.5,
                    ),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [c.accent, c.accentDeep],
                      ),
                      borderRadius: BorderRadius.circular(999),
                      boxShadow: [
                        BoxShadow(
                          color: c.accent.withValues(alpha: c.isDark ? 0.32 : 0.36),
                          blurRadius: 18,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.edit_rounded,
                          size: 15,
                          color: Colors.white,
                        ),
                        SizedBox(width: 6),
                        Text(
                          '写一条吐槽',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                            letterSpacing: 0.1,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(KomaColors c) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 18, 0),
      child: Row(
        children: [
          Text(
            '时光机',
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  fontSize: 25,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                ),
          ),
          const Spacer(),
          _LiveSyncStatusPill(
            isLiveSse: _sseConnected,
            onTap: () {
              HapticFeedback.lightImpact();
              _loadInitial(silent: _items.isNotEmpty);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildModeSegmentedBar(KomaColors c) {
    final activeIdx = _modes.indexWhere((m) => m.key == _mode).clamp(0, 2);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        height: 40,
        padding: const EdgeInsets.all(3.5),
        decoration: BoxDecoration(
          color: c.surfaceSubtle,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: c.border, width: 0.7),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final segW = constraints.maxWidth / _modes.length;
            return Stack(
              children: [
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  left: activeIdx * segW,
                  top: 0,
                  bottom: 0,
                  width: segW,
                  child: Container(
                    decoration: BoxDecoration(
                      color: c.surface,
                      borderRadius: BorderRadius.circular(10.5),
                      border: Border.all(color: c.border, width: 0.6),
                      boxShadow: c.isDark
                          ? null
                          : [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.045),
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ],
                    ),
                  ),
                ),
                Row(
                  children: _modes.map((m) {
                    final selected = m.key == _mode;
                    return Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _switchMode(m.key),
                        child: Center(
                          child: AnimatedDefaultTextStyle(
                            duration: const Duration(milliseconds: 180),
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight:
                                  selected ? FontWeight.w700 : FontWeight.w500,
                              color: selected ? c.ink : c.inkSecondary,
                            ),
                            child: Text(m.label),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildCategoryStrip(KomaColors c) {
    return SizedBox(
      height: 34,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: _categories.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final entry = _categories[index];
          final selected = _selectedCat == entry.cat;
          return KomaPressScale(
            onTap: () => _switchCategory(entry.cat),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              padding: const EdgeInsets.symmetric(horizontal: 12.5, vertical: 6),
              decoration: BoxDecoration(
                color: selected ? c.accentSoft : Colors.transparent,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: selected
                      ? c.accent.withValues(alpha: 0.45)
                      : c.border,
                  width: 0.75,
                ),
              ),
              alignment: Alignment.center,
              child: Text(
                entry.label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? c.accentDeep : c.inkSecondary,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildGuestPrompt(KomaColors c) {
    final isFriends = _mode == 'friends';
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 0, 28, 100),
        child: KomaCard(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
          radius: 22,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: c.accentSoft,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Icon(
                  isFriends
                      ? Icons.people_outline_rounded
                      : Icons.hourglass_bottom_rounded,
                  size: 25,
                  color: c.accentDeep,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                isFriends ? '登录查看好友圈动态' : '登录开启你的时光胶囊',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 6),
              Text(
                isFriends
                    ? '绑定 Bangumi 账号后，实时接收班友的点格、短评与吐槽，支持 SSE 瞬时推送。'
                    : '回溯你的追番足迹、每一次点格与写下的吐槽回忆。',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      height: 1.5,
                    ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: KomaPressScale(
                      onTap: () => _switchMode('all'),
                      haptic: true,
                      child: Container(
                        height: 42,
                        decoration: BoxDecoration(
                          color: c.surfaceSubtle,
                          borderRadius: BorderRadius.circular(13),
                          border: Border.all(color: c.border, width: 0.7),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '先逛全站广场',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: c.inkSecondary,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: KomaPressScale(
                      onTap: () => KomaNav.toAuth(context),
                      haptic: true,
                      child: Container(
                        height: 42,
                        decoration: BoxDecoration(
                          color: c.accent,
                          borderRadius: BorderRadius.circular(13),
                        ),
                        alignment: Alignment.center,
                        child: const Text(
                          '登录 Bangumi',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFeedBody(KomaColors c, Set<int> seenHeroSubjects) {
    final showBlurLoading = _isLoading && _items.isEmpty;
    final showError = !showBlurLoading && _error != null && _items.isEmpty;
    final showEmpty = !showBlurLoading && !showError && _items.isEmpty;
    final showList = !showBlurLoading && !showError && !showEmpty;
    final showSyncPill =
        _isBackgroundRefreshing && _items.isNotEmpty && _pendingItems.isEmpty;
    final motionScale = c.motionLevel.scale;
    final fadeMs = (240 * motionScale).round().clamp(80, 320);

    return Stack(
      children: [
        if (showError)
          Center(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 90),
              child: KomaPressScale(
                onTap: _loadInitial,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.cloud_off_rounded, size: 34, color: c.inkMuted),
                    const SizedBox(height: 10),
                    Text(
                      _error!,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 12),
                    KomaTagPill(
                      label: '重新连接',
                      color: c.accent,
                      onTap: _loadInitial,
                    ),
                  ],
                ),
              ),
            ),
          )
        else if (showEmpty)
          RefreshIndicator(
            color: c.accent,
            backgroundColor: c.surface,
            onRefresh: () => _loadInitial(silent: false),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              padding: const EdgeInsets.fromLTRB(20, 80, 20, 110),
              children: [
                Center(
                  child: Text(
                    '这一刻的时光机静悄悄的',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          )
        else if (showList)
          Builder(
            builder: (context) {
              final peoplePrefs = ref.watch(peoplePrefsProvider);
              final visibleItems = _items.where((it) {
                final h = it.user?.handle.trim().toLowerCase() ?? '';
                return h.isEmpty || !(peoplePrefs[h]?.blocked ?? false);
              }).toList();
              return RefreshIndicator(
                color: c.accent,
                backgroundColor: c.surface,
                onRefresh: () => _loadInitial(silent: true),
                child: ListView.separated(
                  controller: _scrollController,
                  physics: const AlwaysScrollableScrollPhysics(
                    parent: BouncingScrollPhysics(),
                  ),
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
                  itemCount: visibleItems.length + (_hasMore ? 1 : 0),
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (context, index) {
                    if (index >= visibleItems.length) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        child: Center(
                          child: _isLoadingMore
                              ? const MochiLoadingWidget(
                                  size: 56,
                                  compact: true,
                                )
                              : Text(
                                  '已加载全部动态',
                                  style: Theme.of(context).textTheme.labelSmall,
                                ),
                        ),
                      );
                    }
                    final item = visibleItems[index];
                final auth = ref.read(authProvider);
                final myHandle = auth.user?.handle;
                final isMine = auth.isAuthenticated &&
                    myHandle != null &&
                    myHandle.isNotEmpty &&
                    item.user?.handle == myHandle;
                final canUseHero = item.subject != null &&
                    seenHeroSubjects.add(item.subject!.id);
                return KomaFadeSlideIn(
                  key: ValueKey('tl_${_mode}_${_selectedCat ?? 'all'}_${item.id}'),
                  index: index < 8 ? index : 0,
                  child: _TimelineMomentCard(
                    item: item,
                    myReactionValue: _myReactionValues[item.id],
                    useHero: canUseHero,
                    isDeleting: _deletingItems.contains(item.id),
                    commentsExpanded: _expandedComments.contains(item.id),
                    commentsLoading: _loadingComments.contains(item.id),
                    replySubmitting: _submittingReplies.contains(item.id),
                    replies: (_repliesCache[item.id] ?? const []).where((r) {
                      final rh = r.user?.handle.trim().toLowerCase() ?? '';
                      return rh.isEmpty || !(peoplePrefs[rh]?.blocked ?? false);
                    }).toList(),
                    replyController: _replyCtrlFor(item.id),
                    onToggleLike: () => _toggleLike(item),
                    onReactValue: (v) => _toggleLike(item, reactionValue: v),
                    onToggleComments: () => _toggleCommentsTray(item),
                    onSubmitReply: () => _submitInlineReply(item),
                    onDelete: isMine
                        ? () => _confirmAndDeleteTimeline(item)
                        : null,
                  ),
                );
              },
            ),
          );
            },
          ),

        // Smooth blur-dissolve dynamic skeleton overlay while loading uncached tabs
        Positioned.fill(
          child: IgnorePointer(
            ignoring: !showBlurLoading,
            child: AnimatedSwitcher(
              duration: Duration(milliseconds: fadeMs),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              child: showBlurLoading
                  ? _TimelineBlurLoadingView(
                      key: ValueKey('blur_${_mode}_${_selectedCat ?? 'all'}'),
                      mode: _mode,
                      outgoingItems: _outgoingItems,
                    )
                  : const SizedBox.shrink(key: ValueKey('blur_idle')),
            ),
          ),
        ),

        // Subtle frosted sync pill when showing cached tab & refreshing in background
        Positioned(
          top: 8,
          left: 0,
          right: 0,
          child: IgnorePointer(
            ignoring: true,
            child: Center(
              child: AnimatedSwitcher(
                duration: Duration(milliseconds: fadeMs),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, anim) => FadeTransition(
                  opacity: anim,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, -0.6),
                      end: Offset.zero,
                    ).animate(anim),
                    child: child,
                  ),
                ),
                child: showSyncPill
                    ? KomaGlass(
                        key: const ValueKey('sync_pill_on'),
                        radius: 999,
                        sigma: 12,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 13,
                          vertical: 6.5,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 12,
                              height: 12,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.8,
                                color: c.accent,
                              ),
                            ),
                            const SizedBox(width: 7),
                            Text(
                              '正在同步最新动态...',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: c.inkSecondary,
                                letterSpacing: 0.1,
                              ),
                            ),
                          ],
                        ),
                      )
                    : const SizedBox.shrink(key: ValueKey('sync_pill_off')),
              ),
            ),
          ),
        ),

        // Frosted Sakura Floating Pill when real-time SSE items arrive
        Positioned(
          top: 8,
          left: 0,
          right: 0,
          child: IgnorePointer(
            ignoring: _pendingItems.isEmpty,
            child: Center(
              child: AnimatedSwitcher(
                duration: Duration(milliseconds: fadeMs),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, anim) => FadeTransition(
                  opacity: anim,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, -0.6),
                      end: Offset.zero,
                    ).animate(anim),
                    child: child,
                  ),
                ),
                child: _pendingItems.isNotEmpty
                    ? KomaPressScale(
                        key: const ValueKey('pending_pill_on'),
                        onTap: _applyPendingItems,
                        haptic: true,
                        child: KomaGlass(
                          radius: 999,
                          sigma: 14,
                          tint: c.accent.withValues(
                            alpha: c.isDark ? 0.34 : 0.22,
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8.5,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '✨ 有 ${_pendingItems.length} 条新动态 · 点击置顶',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: c.isDark ? Colors.white : c.accentDeep,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(
                                Icons.arrow_upward_rounded,
                                size: 14,
                                color: c.isDark ? Colors.white : c.accentDeep,
                              ),
                            ],
                          ),
                        ),
                      )
                    : const SizedBox.shrink(key: ValueKey('pending_pill_off')),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _LiveSyncStatusPill extends StatefulWidget {
  final bool isLiveSse;
  final VoidCallback onTap;

  const _LiveSyncStatusPill({
    required this.isLiveSse,
    required this.onTap,
  });

  @override
  State<_LiveSyncStatusPill> createState() => _LiveSyncStatusPillState();
}

class _LiveSyncStatusPillState extends State<_LiveSyncStatusPill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseCtrl;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
    if (widget.isLiveSse) {
      _pulseCtrl.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(covariant _LiveSyncStatusPill oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isLiveSse != oldWidget.isLiveSse) {
      if (widget.isLiveSse) {
        _pulseCtrl.repeat(reverse: true);
      } else {
        _pulseCtrl.stop();
        _pulseCtrl.value = 0.0;
      }
    }
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final dotColor = widget.isLiveSse ? c.mint : c.inkMuted;
    return KomaPressScale(
      onTap: widget.onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 260),
        padding: const EdgeInsets.symmetric(horizontal: 10.5, vertical: 5.5),
        decoration: BoxDecoration(
          color: widget.isLiveSse ? c.mintSoft : c.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: widget.isLiveSse
                ? c.mint.withValues(alpha: 0.32)
                : c.border,
            width: 0.75,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            RepaintBoundary(
              child: AnimatedBuilder(
                animation: _pulseCtrl,
                builder: (context, _) {
                  final scale =
                      widget.isLiveSse ? (0.85 + _pulseCtrl.value * 0.35) : 1.0;
                  final haloAlpha = widget.isLiveSse
                      ? (0.45 * (1 - _pulseCtrl.value * 0.6))
                      : 0.0;
                  return SizedBox(
                    width: 11,
                    height: 11,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        if (widget.isLiveSse)
                          Transform.scale(
                            scale: scale * 1.45,
                            child: Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: dotColor.withValues(alpha: haloAlpha),
                              ),
                            ),
                          ),
                        Container(
                          width: 6.5,
                          height: 6.5,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: dotColor,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const SizedBox(width: 6),
            Text(
              widget.isLiveSse ? '实时推送 · SSE' : '自动刷新',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: widget.isLiveSse ? c.mint : c.inkSecondary,
                letterSpacing: 0.1,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TimelineMomentCard extends StatefulWidget {
  final BgmTimelineItem item;
  final int? myReactionValue;
  final bool useHero;
  final bool isDeleting;
  final bool commentsExpanded;
  final bool commentsLoading;
  final bool replySubmitting;
  final List<BgmComment> replies;
  final TextEditingController replyController;
  final VoidCallback onToggleLike;
  final ValueChanged<int> onReactValue;
  final VoidCallback onToggleComments;
  final VoidCallback onSubmitReply;
  final VoidCallback? onDelete;

  const _TimelineMomentCard({
    required this.item,
    this.myReactionValue,
    required this.useHero,
    required this.isDeleting,
    required this.commentsExpanded,
    required this.commentsLoading,
    required this.replySubmitting,
    required this.replies,
    required this.replyController,
    required this.onToggleLike,
    required this.onReactValue,
    required this.onToggleComments,
    required this.onSubmitReply,
    this.onDelete,
  });

  @override
  State<_TimelineMomentCard> createState() => _TimelineMomentCardState();
}

class _TimelineMomentCardState extends State<_TimelineMomentCard> {
  bool _showEmojiPicker = false;

  Color _actionTone(KomaColors c) {
    return switch (widget.item.cat) {
      4 => c.epBlue,
      3 => c.amber,
      5 => c.accentDeep,
      8 => c.accent,
      1 => c.mint,
      _ => c.inkSecondary,
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final item = widget.item;
    final canReact = item.supportsReactions;
    final user = item.user;
    final nickname =
        user?.nickname.isNotEmpty == true ? user!.nickname : '班友 #${item.uid}';
    final actionTone = _actionTone(c);
    final displayReplyCount = widget.replies.isNotEmpty
        ? widget.replies.length
        : item.repliesCount;

    return KomaCard(
      padding: const EdgeInsets.fromLTRB(15, 14, 15, 12),
      radius: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header: Avatar + Nickname + Delicate Action Pill + Tabular Time
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              KomaPressScale(
                onTap: user == null
                    ? null
                    : () => KomaNav.toUser(
                          context,
                          user.handle,
                          initialUser: user,
                        ),
                child: KomaAvatar(
                  url: user?.avatar ?? '',
                  name: nickname,
                  size: 40,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: GestureDetector(
                            onTap: user == null
                                ? null
                                : () => KomaNav.toUser(
                                      context,
                                      user.handle,
                                      initialUser: user,
                                    ),
                            child: Text(
                              nickname,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                                color: c.ink,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 7),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7.5,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: actionTone.withValues(
                              alpha: c.isDark ? 0.18 : 0.11,
                            ),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            item.actionText,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: actionTone,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2.5),
                    Row(
                      children: [
                        Text(
                          formatRelativeTime(item.createdAt),
                          style: TextStyle(
                            fontSize: 11,
                            color: c.inkMuted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (item.episode != null &&
                            item.episode!.displayName.isNotEmpty) ...[
                          Text(
                            ' · ',
                            style: TextStyle(fontSize: 11, color: c.inkMuted),
                          ),
                          Flexible(
                            child: Text(
                              item.episode!.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: c.inkSecondary,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              if (widget.onDelete != null) ...[
                const SizedBox(width: 4),
                if (widget.isDeleting)
                  Padding(
                    padding: const EdgeInsets.all(6),
                    child: SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: c.inkMuted,
                      ),
                    ),
                  )
                else
                  PopupMenuButton<String>(
                    tooltip: '更多操作',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 120),
                    icon: Icon(
                      Icons.more_horiz_rounded,
                      size: 19,
                      color: c.inkMuted,
                    ),
                    color: c.surfaceElevated,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: c.border, width: 0.7),
                    ),
                    onSelected: (val) {
                      if (val == 'delete') widget.onDelete?.call();
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem<String>(
                        value: 'delete',
                        height: 40,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.delete_outline_rounded,
                              size: 17,
                              color: c.danger,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '删除动态',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: c.danger,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
              ],
            ],
          ),

          // Body text (BBCode)
          if (item.bodyText.isNotEmpty) ...[
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.only(left: 2),
              child: BBCodeText(
                item.bodyText,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontSize: 14,
                      height: 1.54,
                      color: c.ink,
                    ),
              ),
            ),
          ],

          // Embedded Subject Mini-Card
          if (item.subject != null) ...[
            const SizedBox(height: 11),
            _EmbeddedSubjectMiniCard(
              subject: item.subject!,
              userRate: item.rate,
              useHero: widget.useHero,
            ),
          ] else if (item.extraImages.isNotEmpty) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 54,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                itemCount: item.extraImages.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, idx) => ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: BlurUpNetworkImage(
                    url: item.extraImages[idx],
                    width: 44,
                    height: 54,
                    fit: BoxFit.cover,
                    fallbackIcon: Icons.person_outline_rounded,
                  ),
                ),
              ),
            ),
          ],

          // Bottom Reactions & QQ Moments Action Row
          const SizedBox(height: 11),
          Row(
            children: [
              // Reaction pills (official Bangumi stickers with emoji fallback)
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final r in item.reactions)
                      Builder(
                        builder: (context) {
                          final isMineReaction =
                              item.likedByMe && widget.myReactionValue == r.value;
                          final pill = Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3.5,
                            ),
                            decoration: BoxDecoration(
                              color: isMineReaction
                                  ? c.accentSoft
                                  : c.surfaceSubtle,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: isMineReaction
                                    ? c.accent.withValues(alpha: 0.45)
                                    : c.border,
                                width: 0.7,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _BangumiReactionIcon(
                                  value: r.value,
                                  size: 16,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  '${r.count}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: isMineReaction
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                    color: isMineReaction
                                        ? c.accentDeep
                                        : c.inkSecondary,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                          if (!canReact) return pill;
                          return KomaPressScale(
                            onTap: () => widget.onReactValue(r.value),
                            scaleDown: 0.92,
                            child: pill,
                          );
                        },
                      ),
                  ],
                ),
              ),

              if (canReact) ...[
                // Quick official Bangumi reaction picker toggle
                KomaPressScale(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _showEmojiPicker = !_showEmojiPicker);
                  },
                  scaleDown: 0.9,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    child: Icon(
                      Icons.add_reaction_outlined,
                      size: 17,
                      color: _showEmojiPicker ? c.accentDeep : c.inkMuted,
                    ),
                  ),
                ),

                // Heart / Like button
                KomaPressScale(
                  onTap: widget.onToggleLike,
                  scaleDown: 0.88,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      transitionBuilder: (child, anim) =>
                          ScaleTransition(scale: anim, child: child),
                      child: Icon(
                        item.likedByMe
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        key: ValueKey(item.likedByMe),
                        size: 18,
                        color: item.likedByMe ? c.accent : c.inkMuted,
                      ),
                    ),
                  ),
                ),
              ],

              // Comment toggle button with tabular count
              KomaPressScale(
                onTap: widget.onToggleComments,
                scaleDown: 0.92,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: widget.commentsExpanded
                        ? c.accentSoft
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.chat_bubble_outline_rounded,
                        size: 16,
                        color: widget.commentsExpanded
                            ? c.accentDeep
                            : c.inkMuted,
                      ),
                      if (displayReplyCount > 0) ...[
                        const SizedBox(width: 4),
                        Text(
                          '$displayReplyCount',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: widget.commentsExpanded
                                ? c.accentDeep
                                : c.inkSecondary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),

          // Official Bangumi 贴贴 quick reaction bar (only on reaction-supported cards)
          if (canReact)
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              child: _showEmojiPicker
                  ? Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: c.surfaceSubtle,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: c.border, width: 0.65),
                        ),
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: bangumiOfficialReactions.map((def) {
                              final selected = item.likedByMe &&
                                  widget.myReactionValue == def.value;
                              return KomaPressScale(
                                onTap: () {
                                  setState(() => _showEmojiPicker = false);
                                  widget.onReactValue(def.value);
                                },
                                scaleDown: 0.85,
                                child: Container(
                                  margin:
                                      const EdgeInsets.symmetric(horizontal: 2),
                                  padding: const EdgeInsets.all(5),
                                  decoration: BoxDecoration(
                                    color: selected
                                        ? c.accentSoft
                                        : Colors.transparent,
                                    shape: BoxShape.circle,
                                    border: selected
                                        ? Border.all(
                                            color: c.accent
                                                .withValues(alpha: 0.45),
                                            width: 0.75,
                                          )
                                        : null,
                                  ),
                                  child: _BangumiReactionIcon(
                                    value: def.value,
                                    size: 20,
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),

          // Inline QQ Moments-style tinted Comment Tray
          AnimatedSize(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: widget.commentsExpanded
                ? _InlineMomentsCommentTray(
                    isLoading: widget.commentsLoading,
                    isSubmitting: widget.replySubmitting,
                    replies: widget.replies,
                    controller: widget.replyController,
                    onSubmit: widget.onSubmitReply,
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

class _EmbeddedSubjectMiniCard extends StatelessWidget {
  final BgmSubject subject;
  final int userRate;
  final bool useHero;

  const _EmbeddedSubjectMiniCard({
    required this.subject,
    required this.userRate,
    required this.useHero,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    Widget poster = BlurUpNetworkImage(
      url: subject.images.card,
      width: 46,
      height: 64,
      borderRadius: BorderRadius.circular(9),
    );
    if (useHero) {
      poster = Hero(
        tag: 'subject_cover_${subject.id}',
        child: poster,
      );
    }

    return KomaPressScale(
      onTap: () => KomaNav.toSubject(context, subject),
      haptic: true,
      child: Container(
        padding: const EdgeInsets.all(9),
        decoration: BoxDecoration(
          color: c.surfaceSubtle,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: c.border, width: 0.7),
        ),
        child: Row(
          children: [
            poster,
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    subject.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                    ),
                  ),
                  if (subject.subtitleName.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subject.subtitleName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: c.inkMuted,
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      if (userRate > 0)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: c.amberSoft,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.star_rounded,
                                size: 12,
                                color: c.amber,
                              ),
                              const SizedBox(width: 2.5),
                              Text(
                                '$userRate 分',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: c.amber,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        )
                      else if (subject.rating.score > 0)
                        KomaScoreBadge(
                          score: subject.rating.score,
                          compact: true,
                        )
                      else
                        KomaTagPill(
                          label: subject.subjectType.label,
                          compact: true,
                        ),
                    ],
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: c.inkMuted,
            ),
          ],
        ),
      ),
    );
  }
}

class _InlineMomentsCommentTray extends StatefulWidget {
  final bool isLoading;
  final bool isSubmitting;
  final List<BgmComment> replies;
  final TextEditingController controller;
  final VoidCallback onSubmit;

  const _InlineMomentsCommentTray({
    required this.isLoading,
    required this.isSubmitting,
    required this.replies,
    required this.controller,
    required this.onSubmit,
  });

  @override
  State<_InlineMomentsCommentTray> createState() =>
      _InlineMomentsCommentTrayState();
}

class _InlineMomentsCommentTrayState extends State<_InlineMomentsCommentTray> {
  bool _showSmiles = false;

  void _insertSmile(String token) {
    final ctrl = widget.controller;
    final text = ctrl.text;
    final sel = ctrl.selection;
    final start = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
    final end = sel.isValid ? sel.end.clamp(0, text.length) : text.length;
    final next = text.replaceRange(start, end, token);
    ctrl.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + token.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: c.surfaceSubtle,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.border, width: 0.65),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.isLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  KomaShimmerBox(width: 190, height: 12, radius: 6),
                  SizedBox(height: 6),
                  KomaShimmerBox(width: 130, height: 12, radius: 6),
                ],
              ),
            )
          else if (widget.replies.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '暂无评论，来抢第一个沙发吧',
                style: TextStyle(fontSize: 12, color: c.inkMuted),
              ),
            )
          else ...[
            for (var i = 0; i < widget.replies.length; i++) ...[
              _buildReplyRow(context, c, widget.replies[i]),
              if (i < widget.replies.length - 1) const SizedBox(height: 7),
            ],
            const SizedBox(height: 10),
          ],
          // Slim inline reply input
          Container(
            height: 36,
            padding: const EdgeInsets.only(left: 6, right: 4),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: c.border, width: 0.7),
            ),
            child: Row(
              children: [
                KomaPressScale(
                  onTap: widget.isSubmitting
                      ? null
                      : () {
                          HapticFeedback.selectionClick();
                          setState(() => _showSmiles = !_showSmiles);
                        },
                  scaleDown: 0.88,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    child: Icon(
                      Icons.sentiment_satisfied_alt_rounded,
                      size: 17,
                      color: _showSmiles ? c.accentDeep : c.inkMuted,
                    ),
                  ),
                ),
                Expanded(
                  child: TextField(
                    controller: widget.controller,
                    enabled: !widget.isSubmitting,
                    style: TextStyle(fontSize: 12.5, color: c.ink),
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) {
                      if (!widget.isSubmitting) widget.onSubmit();
                    },
                    decoration: InputDecoration(
                      isDense: true,
                      filled: false,
                      hintText: '写评论...',
                      hintStyle: TextStyle(fontSize: 12.5, color: c.inkMuted),
                      border: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ),
                KomaPressScale(
                  onTap: widget.isSubmitting ? null : widget.onSubmit,
                  scaleDown: 0.88,
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: c.accent,
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: widget.isSubmitting
                        ? const SizedBox(
                            width: 13,
                            height: 13,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.8,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(
                            Icons.arrow_upward_rounded,
                            size: 15,
                            color: Colors.white,
                          ),
                  ),
                ),
              ],
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            child: _showSmiles
                ? Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: BangumiSmilePickerBar(
                      height: 36,
                      onPick: _insertSmile,
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _buildReplyRow(
    BuildContext context,
    KomaColors c,
    BgmComment reply,
  ) {
    final user = reply.user;
    final name = user?.nickname.isNotEmpty == true ? user!.nickname : '班友';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  GestureDetector(
                    onTap: user == null
                        ? null
                        : () => KomaNav.toUser(
                              context,
                              user.handle,
                              initialUser: user,
                            ),
                    child: Text(
                      name,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: c.accentDeep,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    formatRelativeTime(reply.createdAt),
                    style: TextStyle(
                      fontSize: 10.5,
                      color: c.inkMuted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              BBCodeText(
                reply.content,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  color: c.ink,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TsukkomiComposerSheet extends ConsumerStatefulWidget {
  final VoidCallback onRequestAuth;

  const _TsukkomiComposerSheet({
    required this.onRequestAuth,
  });

  @override
  ConsumerState<_TsukkomiComposerSheet> createState() =>
      _TsukkomiComposerSheetState();
}

class _TsukkomiComposerSheetState
    extends ConsumerState<_TsukkomiComposerSheet> {
  final TextEditingController _ctrl = TextEditingController();
  static const _maxChars = 380;

  bool _isSubmitting = false;
  String? _errorMessage;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _insertSnippet(String snippet) {
    HapticFeedback.selectionClick();
    final text = _ctrl.text;
    final sel = _ctrl.selection;
    final start = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
    final end = sel.isValid ? sel.end.clamp(0, text.length) : text.length;
    final next = text.replaceRange(start, end, snippet);
    _ctrl.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + snippet.length),
    );
    setState(() {});
  }

  Future<void> _handleVerifyAndPost() async {
    if (_isSubmitting) return;
    final auth = ref.read(authProvider);
    if (!auth.isAuthenticated) {
      widget.onRequestAuth();
      return;
    }

    final text = _ctrl.text.trim();
    if (text.isEmpty || text.length > _maxChars) return;

    HapticFeedback.lightImpact();
    FocusScope.of(context).unfocus();

    final token = await showKomaTurnstileVerification(
      context,
      actionLabel: '发表吐槽',
    );
    if (!mounted || token == null || token.trim().isEmpty) {
      // User cancelled Turnstile — keep draft text intact.
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      final api = ref.read(bangumiApiProvider);
      final res = await api.postTimelineStatus(
        content: text,
        turnstileToken: token,
      );
      if (!mounted) return;

      if (res.ok) {
        Navigator.of(context).pop(true);
        return;
      }

      setState(() {
        _isSubmitting = false;
        _errorMessage = res.error ?? '发表吐槽失败，请稍后重试';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorMessage = '发布请求异常：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final auth = ref.watch(authProvider);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final canSend = !_isSubmitting &&
        _ctrl.text.trim().isNotEmpty &&
        _ctrl.text.length <= _maxChars;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          border: Border(top: BorderSide(color: c.border, width: 0.7)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: c.border,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Text(
                      '写一条吐槽',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const Spacer(),
                    if (auth.isAuthenticated)
                      Text(
                        '${_ctrl.text.length}/$_maxChars',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: _ctrl.text.length > _maxChars
                              ? c.danger
                              : c.inkMuted,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                if (!auth.isAuthenticated) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: c.accentSoft,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: c.accent.withValues(alpha: 0.25),
                        width: 0.7,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.auto_awesome_rounded,
                          size: 20,
                          color: c.accentDeep,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '登录后即可在 Bangumi 时光机发表实时吐槽、点格与回复班友。',
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.45,
                              color: c.ink,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  KomaPressScale(
                    onTap: widget.onRequestAuth,
                    haptic: true,
                    child: Container(
                      width: double.infinity,
                      height: 44,
                      decoration: BoxDecoration(
                        color: c.accent,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      alignment: Alignment.center,
                      child: const Text(
                        '前往登录 Bangumi',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ] else ...[
                  TextField(
                    controller: _ctrl,
                    autofocus: true,
                    enabled: !_isSubmitting,
                    maxLines: 5,
                    minLines: 3,
                    onChanged: (_) => setState(() {}),
                    style: TextStyle(fontSize: 14.5, height: 1.5, color: c.ink),
                    decoration: InputDecoration(
                      hintText: '此刻正在追哪部番，或者有什么想吐槽的？',
                      fillColor: c.surfaceSubtle,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  BangumiSmilePickerBar(
                    onPick: _insertSnippet,
                  ),
                  if (_errorMessage != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: c.danger.withValues(alpha: c.isDark ? 0.16 : 0.08),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: c.danger.withValues(alpha: 0.35),
                          width: 0.8,
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 1),
                            child: Icon(
                              Icons.error_outline_rounded,
                              size: 16,
                              color: c.danger,
                            ),
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              _errorMessage!,
                              style: TextStyle(
                                fontSize: 12.2,
                                height: 1.4,
                                fontWeight: FontWeight.w600,
                                color: c.danger,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      KomaTagPill(
                        label: '遮罩防剧透',
                        compact: true,
                        onTap: _isSubmitting
                            ? null
                            : () => _insertSnippet('[mask]剧透防雷[/mask]'),
                      ),
                      const Spacer(),
                      KomaPressScale(
                        onTap: canSend ? _handleVerifyAndPost : null,
                        haptic: true,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 9.5,
                          ),
                          decoration: BoxDecoration(
                            color: canSend || _isSubmitting
                                ? c.accent
                                : c.surfaceSubtle,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_isSubmitting) ...[
                                const SizedBox(
                                  width: 13,
                                  height: 13,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                const Text(
                                  '发布中...',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                              ] else ...[
                                Icon(
                                  Icons.verified_user_outlined,
                                  size: 14,
                                  color: canSend ? Colors.white : c.inkMuted,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  '验证并发布',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: canSend ? Colors.white : c.inkMuted,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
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

/// Renders an official Bangumi `(bgmNN)` 贴贴 sticker icon with clean emoji fallback.
class _BangumiReactionIcon extends StatelessWidget {
  final int value;
  final double size;

  const _BangumiReactionIcon({
    required this.value,
    this.size = 18,
  });

  static final Map<int, BangumiReactionDef> _officialByValue = {
    for (final def in bangumiOfficialReactions) def.value: def,
  };

  @override
  Widget build(BuildContext context) {
    final fallbackEmoji = BgmReaction(value: value, count: 0).emoji;
    final def = _officialByValue[value];
    if (def == null) {
      return SizedBox(
        width: size,
        height: size,
        child: Center(
          child: Text(
            fallbackEmoji,
            style: TextStyle(fontSize: size * 0.78, height: 1.0),
          ),
        ),
      );
    }

    Widget emojiFallback() => SizedBox(
          width: size,
          height: size,
          child: Center(
            child: Text(
              fallbackEmoji,
              style: TextStyle(fontSize: size * 0.76, height: 1.0),
            ),
          ),
        );

    return CachedNetworkImage(
      cacheManager: KomaImageCacheManager.instance,
      imageUrl: def.imageUrl,
      width: size,
      height: size,
      memCacheWidth: 96,
      memCacheHeight: 96,
      fit: BoxFit.contain,
      fadeInDuration: const Duration(milliseconds: 90),
      httpHeaders: const {
        'User-Agent': komaUserAgent,
        'Referer': 'https://bgm.tv/',
      },
      placeholder: (_, _) => emojiFallback(),
      errorWidget: (_, _, _) => emojiFallback(),
    );
  }
}

/// Silky animated blur-dissolve + pulsing QQ-Moments skeleton shimmer view so
/// cold starts and uncached tab switches feel fluid and alive with zero frozen lag.
class _TimelineBlurLoadingView extends StatefulWidget {
  final String mode;
  final List<BgmTimelineItem> outgoingItems;

  const _TimelineBlurLoadingView({
    super.key,
    required this.mode,
    this.outgoingItems = const [],
  });

  @override
  State<_TimelineBlurLoadingView> createState() =>
      _TimelineBlurLoadingViewState();
}

class _TimelineBlurLoadingViewState extends State<_TimelineBlurLoadingView>
    with TickerProviderStateMixin {
  late final AnimationController _pulseCtrl;
  late final AnimationController _dissolveCtrl;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1700),
    )..repeat(reverse: true);
    _dissolveCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
    )..forward();
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    _dissolveCtrl.dispose();
    super.dispose();
  }

  String get _loadingCaption => switch (widget.mode) {
        'friends' => '团雀正在衔来好友圈动态...',
        'mine' => '团雀正在开启你的时光胶囊...',
        _ => '团雀正在衔来全站最新动态...',
      };

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final allowBlur = c.surfaceStyle != KomaSurfaceStyle.solid;
    final reducedMotion = c.motionLevel == KomaMotionLevel.reduced;

    return Stack(
      children: [
        // Optional soft blur-dissolve ghost layer of outgoing cards during tab switch
        if (widget.outgoingItems.isNotEmpty)
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _dissolveCtrl,
                builder: (context, child) {
                  final t = Curves.easeOutCubic.transform(_dissolveCtrl.value);
                  final opacity = (0.42 * (1.0 - t * 0.78)).clamp(0.08, 0.42);
                  return Opacity(opacity: opacity, child: child);
                },
                child: ListView.separated(
                  physics: const NeverScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
                  itemCount: widget.outgoingItems.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (_, idx) =>
                      _OutgoingGhostCard(item: widget.outgoingItems[idx]),
                ),
              ),
            ),
          ),

        // Foreground pulsing frosted QQ-Moments skeleton list + flying Mochi header
        ListView(
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
          children: [
            KomaGlass(
              radius: 18,
              sigma: 14,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                children: [
                  const MochiLoadingWidget(size: 44, compact: true),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _loadingCaption,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: c.ink,
                          ),
                        ),
                        const SizedBox(height: 2.5),
                        Text(
                          '时光流同步中 · 马上就好',
                          style: TextStyle(
                            fontSize: 11,
                            color: c.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            AnimatedBuilder(
              animation: _pulseCtrl,
              builder: (context, _) {
                final phase = reducedMotion ? 0.5 : _pulseCtrl.value;
                return Column(
                  children: [
                    for (var i = 0; i < 4; i++) ...[
                      _TimelineBlurSkeletonCard(
                        index: i,
                        pulsePhase: phase,
                        showEmbeddedPoster: i == 0 || i == 2,
                        bodyLines: i == 1 ? 3 : 2,
                        allowBlur: allowBlur && !reducedMotion,
                      ),
                      if (i < 3) const SizedBox(height: 12),
                    ],
                  ],
                );
              },
            ),
          ],
        ),
      ],
    );
  }
}

class _TimelineBlurSkeletonCard extends StatelessWidget {
  final int index;
  final double pulsePhase;
  final bool showEmbeddedPoster;
  final int bodyLines;
  final bool allowBlur;

  const _TimelineBlurSkeletonCard({
    required this.index,
    required this.pulsePhase,
    required this.showEmbeddedPoster,
    required this.bodyLines,
    required this.allowBlur,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    // Gentle staggered breathing wave across cards so the feed feels softly alive
    final wave = 0.5 + 0.5 * math.sin((pulsePhase * math.pi) + index * 0.7);
    final cardAlpha = c.surfaceStyle == KomaSurfaceStyle.solid
        ? 1.0
        : (c.isDark ? 0.72 + wave * 0.14 : 0.76 + wave * 0.14);
    final contentOpacity = 0.72 + wave * 0.26;

    Widget skeletonInner = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Header: Avatar + Nickname + Action pill + Time
        Row(
          children: [
            const KomaShimmerBox(width: 40, height: 40, radius: 20),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      KomaShimmerBox(
                        width: index.isEven ? 92 : 114,
                        height: 13.5,
                        radius: 6,
                      ),
                      const SizedBox(width: 8),
                      Container(
                        width: 52,
                        height: 16,
                        decoration: BoxDecoration(
                          color: c.accentSoft,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const KomaShimmerBox(width: 64, height: 10, radius: 5),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        // Body shimmer lines
        const FractionallySizedBox(
          widthFactor: 0.94,
          child: KomaShimmerBox(width: double.infinity, height: 12, radius: 6),
        ),
        const SizedBox(height: 7),
        FractionallySizedBox(
          widthFactor: bodyLines == 3 ? 0.84 : 0.66,
          child: const KomaShimmerBox(
            width: double.infinity,
            height: 12,
            radius: 6,
          ),
        ),
        if (bodyLines >= 3) ...[
          const SizedBox(height: 7),
          const FractionallySizedBox(
            widthFactor: 0.52,
            child: KomaShimmerBox(
              width: double.infinity,
              height: 12,
              radius: 6,
            ),
          ),
        ],
        // Optional embedded subject mini-card skeleton
        if (showEmbeddedPoster) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: c.surfaceSubtle.withValues(alpha: 0.8),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: c.border, width: 0.65),
            ),
            child: const Row(
              children: [
                KomaShimmerBox(width: 46, height: 64, radius: 9),
                SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      FractionallySizedBox(
                        widthFactor: 0.78,
                        child: KomaShimmerBox(
                          width: double.infinity,
                          height: 13,
                          radius: 6,
                        ),
                      ),
                      SizedBox(height: 6),
                      FractionallySizedBox(
                        widthFactor: 0.52,
                        child: KomaShimmerBox(
                          width: double.infinity,
                          height: 10.5,
                          radius: 5,
                        ),
                      ),
                      SizedBox(height: 8),
                      KomaShimmerBox(width: 54, height: 16, radius: 999),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
        // Bottom reactions & action row shimmers
        const SizedBox(height: 12),
        const Row(
          children: [
            KomaShimmerBox(width: 44, height: 22, radius: 999),
            SizedBox(width: 6),
            KomaShimmerBox(width: 38, height: 22, radius: 999),
            Spacer(),
            KomaShimmerBox(width: 18, height: 18, radius: 9),
            SizedBox(width: 14),
            KomaShimmerBox(width: 24, height: 18, radius: 9),
          ],
        ),
      ],
    );

    return Opacity(
      opacity: contentOpacity,
      child: Container(
        padding: const EdgeInsets.fromLTRB(15, 14, 15, 12),
        decoration: BoxDecoration(
          color: c.surface.withValues(alpha: cardAlpha),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: c.border.withValues(alpha: 0.8),
            width: 0.75,
          ),
        ),
        child: skeletonInner,
      ),
    );
  }
}

/// Non-interactive lightweight card silhouette used only inside the blur-dissolve
/// backdrop when transitioning between uncached timeline tabs (never uses Hero).
class _OutgoingGhostCard extends StatelessWidget {
  final BgmTimelineItem item;

  const _OutgoingGhostCard({required this.item});

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final nickname = item.user?.nickname.isNotEmpty == true
        ? item.user!.nickname
        : '班友 #${item.uid}';
    return Container(
      padding: const EdgeInsets.fromLTRB(15, 14, 15, 12),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: c.border, width: 0.7),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              KomaAvatar(
                url: item.user?.avatar ?? '',
                name: nickname,
                size: 40,
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      nickname,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: c.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      item.actionText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: c.inkMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (item.bodyText.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              item.bodyText,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13.5, height: 1.5, color: c.ink),
            ),
          ],
          if (item.subject != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: c.surfaceSubtle,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  BlurUpNetworkImage(
                    url: item.subject!.images.card,
                    width: 46,
                    height: 64,
                    borderRadius: BorderRadius.circular(9),
                    blurTransition: false,
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Text(
                      item.subject!.displayName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: c.ink,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
