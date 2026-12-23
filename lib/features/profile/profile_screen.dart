import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../../core/api/bangumi_api.dart';
import '../../core/auth/auth_provider.dart';
import '../../core/models/bangumi_models.dart';
import '../../core/navigation/koma_navigator.dart';
import '../../core/theme/koma_theme.dart';
import '../../core/theme/settings_provider.dart';
import '../../core/widgets/koma_brand.dart';
import '../../core/widgets/koma_ui.dart';
import 'programmer_stats_widgets.dart';

enum _ProfileShowcaseTab {
  recent('近期收藏'),
  timeline('最近动态'),
  friends('我的好友'),
  categories('分类概览');

  final String label;
  const _ProfileShowcaseTab(this.label);
}

enum _RecentCollectionFilter {
  all(0, '全部'),
  doing(3, '在看'),
  done(2, '看过'),
  wish(1, '想看');

  final int collectionCode;
  final String label;
  const _RecentCollectionFilter(this.collectionCode, this.label);
}

/// Harmoniously weighted 3-zone Bento profile:
/// Airy Identity Header + Signature Strip (Top) · Programmer Stats Heatmap (Middle) ·
/// Dense 2-Column Collections / Friends / Category Breakdown Showcase (Bottom).
class ProfileScreen extends ConsumerStatefulWidget {
  final String? username;
  final BgmUser? initialUser;
  final bool isRootTab;
  final bool promptAddFriend;

  const ProfileScreen({
    super.key,
    this.username,
    this.initialUser,
    this.isRootTab = false,
    this.promptAddFriend = false,
  });

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  BgmUser? _profile;
  bool _isFriend = false;
  bool _togglingFriend = false;
  bool _dismissedAddFriendBanner = false;

  _ProfileShowcaseTab _activeTab = _ProfileShowcaseTab.recent;
  _RecentCollectionFilter _recentFilter = _RecentCollectionFilter.all;
  final Map<int, List<BgmSubject>> _collectionsByType = {};
  List<BgmSubject> _statsCollections = const [];
  List<BgmSubject> _guestTrending = const [];
  List<BgmTimelineItem> _timeline = const [];
  List<BgmUser> _friends = const [];

  bool _loadingCore = false;
  bool _loadingTab = false;
  String? _loadedKey;
  int _loadSeq = 0;

  String? _profileError;
  String? _collectionsError;
  String? _timelineError;
  String? _friendsError;

  void _resetCachedProfileState() {
    _profile = widget.initialUser;
    _isFriend = widget.initialUser?.isFriend ?? false;
    _collectionsByType.clear();
    _statsCollections = const [];
    _guestTrending = const [];
    _timeline = const [];
    _friends = const [];
    _profileError = null;
    _collectionsError = null;
    _timelineError = null;
    _friendsError = null;
  }

  bool get _isViewingSelf {
    final auth = ref.read(authProvider);
    if (widget.isRootTab && widget.username == null) return true;
    if (widget.username == null) return true;
    final myHandle = auth.user?.handle;
    if (myHandle == null || myHandle.isEmpty) return false;
    return myHandle.toLowerCase() == widget.username!.toLowerCase();
  }

  BgmUser _effectiveUser(AuthState auth) {
    if (_profile != null) return _profile!;
    if (widget.initialUser != null) return widget.initialUser!;
    if (_isViewingSelf && auth.user != null) return auth.user!;
    final uname = widget.username ?? 'guest';
    return BgmUser(
      id: 0,
      username: uname,
      nickname: _isViewingSelf ? '沐番旅人' : uname,
      sign: _isViewingSelf ? '登录 Bangumi 账号，同步点格子进度与班友圈' : '',
    );
  }

  /// Combines the full 240-item stats collection batch with any tab-loaded
  /// collections so mean score, σ, histogram, and genre DNA are truly accurate.
  List<BgmSubject> get _allLoadedCollections {
    final byId = <int, BgmSubject>{};
    void addAll(Iterable<BgmSubject> items) {
      for (final s in items) {
        final existing = byId[s.id];
        if (existing == null ||
            (existing.interest == null && s.interest != null) ||
            ((existing.interest?.rate ?? 0) == 0 &&
                (s.interest?.rate ?? 0) > 0)) {
          byId[s.id] = s;
        }
      }
    }

    addAll(_statsCollections);
    for (final list in _collectionsByType.values) {
      addAll(list);
    }
    if (byId.isEmpty) return _guestTrending;
    return byId.values.toList();
  }

  @override
  void initState() {
    super.initState();
    _profile = widget.initialUser;
    _isFriend = widget.initialUser?.isFriend ?? false;
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadAll());
  }

  Future<void> _loadFullStatsCollections(
    BangumiApiClient api,
    String targetHandle, {
    required bool isSelf,
    required int seq,
  }) async {
    try {
      final full = await api.getUserCollectionsForStats(
        targetHandle,
        isSelf: isSelf,
        maxItems: 240,
      );
      if (!mounted || seq != _loadSeq) return;
      setState(() => _statsCollections = full);
    } catch (_) {
      // Non-blocking background enhancement: keep tab collections if stats batch fails.
    }
  }

  Future<void> _loadAll({bool force = false}) async {
    final auth = ref.read(authProvider);
    final api = ref.read(bangumiApiProvider);
    final isSelf = _isViewingSelf;
    final targetHandle = isSelf
        ? (auth.user?.handle ?? '')
        : (widget.username ?? widget.initialUser?.handle ?? '');
    final key = '${targetHandle}_${auth.isAuthenticated}';
    if (!force && _loadedKey == key) return;
    final accountChanged = _loadedKey != null && _loadedKey != key;
    _loadedKey = key;
    final seq = ++_loadSeq;

    setState(() {
      if (accountChanged) {
        _resetCachedProfileState();
      }
      _loadingCore = true;
      _profileError = null;
      _collectionsError = null;
      _timelineError = null;
      _friendsError = null;
    });

    if (isSelf && !auth.isAuthenticated) {
      // Guest mode: fetch live trending anime as an inviting showcase preview.
      _statsCollections = const [];
      try {
        final trending = await api.getTrendingSubjects(type: 2, limit: 12);
        if (mounted && seq == _loadSeq) {
          setState(() {
            _guestTrending = trending;
            _loadingCore = false;
          });
        }
      } catch (_) {
        if (mounted && seq == _loadSeq) {
          setState(() {
            _collectionsError = '预览加载失败，请稍后重试';
            _loadingCore = false;
          });
        }
      }
      return;
    }

    if (targetHandle.isEmpty) {
      if (mounted) setState(() => _loadingCore = false);
      return;
    }

    // Kick off up-to-240 full collection stats fetch in parallel (non-blocking)
    unawaited(
      _loadFullStatsCollections(
        api,
        targetHandle,
        isSelf: isSelf,
        seq: seq,
      ),
    );

    String? profileErr;
    String? collectionsErr;
    String? timelineErr;
    String? friendsErr;

    try {
      final results = await Future.wait<dynamic>([
        api.getUserProfile(targetHandle).catchError((Object e) {
          profileErr = '用户资料加载失败';
          return _effectiveUser(auth);
        }),
        (isSelf
                ? api.getMyCollections(collectionType: 3, limit: 24)
                : api.getUserCollections(
                    targetHandle,
                    collectionType: 3,
                    limit: 24,
                  ))
            .catchError((Object e) {
          collectionsErr = '收藏列表加载失败，请重试';
          return <BgmSubject>[];
        }),
        (isSelf
                ? api.getMyCollections(collectionType: 2, limit: 24)
                : api.getUserCollections(
                    targetHandle,
                    collectionType: 2,
                    limit: 24,
                  ))
            .catchError((Object e) {
          collectionsErr = '收藏列表加载失败，请重试';
          return <BgmSubject>[];
        }),
        api
            .getUserTimeline(
              targetHandle,
              limit: 40,
              fallbackUser: isSelf ? auth.user : (_profile ?? widget.initialUser),
            )
            .catchError((Object e) {
          timelineErr = '动态加载失败，请重试';
          return <BgmTimelineItem>[];
        }),
        (isSelf
                ? api.getMyFriends(limit: 40)
                : api.getUserFriends(targetHandle, limit: 40))
            .catchError((Object e) {
          friendsErr = '好友列表加载失败，请重试';
          return <BgmUser>[];
        }),
      ]);

      if (!mounted || seq != _loadSeq) return;
      final fetchedUser = results[0] as BgmUser;
      final doing = results[1] as List<BgmSubject>;
      final done = results[2] as List<BgmSubject>;
      final rawTl = results[3] as List<BgmTimelineItem>;
      final tl = rawTl
          .map((e) => e.user == null ? e.copyWith(user: fetchedUser) : e)
          .toList();
      final friends = results[4] as List<BgmUser>;

      setState(() {
        _profile = fetchedUser;
        _isFriend = fetchedUser.isFriend;
        if (collectionsErr == null || doing.isNotEmpty) {
          _collectionsByType[3] = doing;
        }
        if (collectionsErr == null || done.isNotEmpty) {
          _collectionsByType[2] = done;
        }
        if (timelineErr == null || tl.isNotEmpty) {
          _timeline = tl;
        }
        if (friendsErr == null || friends.isNotEmpty) {
          _friends = friends;
        }
        _profileError = profileErr;
        _collectionsError =
            (doing.isEmpty && done.isEmpty) ? collectionsErr : null;
        _timelineError = tl.isEmpty ? timelineErr : null;
        _friendsError = friends.isEmpty ? friendsErr : null;
        _loadingCore = false;
      });
    } catch (_) {
      if (mounted && seq == _loadSeq) {
        setState(() {
          _profileError = '资料加载失败，请重试';
          _collectionsError = '收藏列表加载失败，请重试';
          _timelineError = '动态加载失败，请重试';
          _friendsError = '好友列表加载失败，请重试';
          _loadingCore = false;
        });
      }
    }
  }

  void _onSelectTab(_ProfileShowcaseTab tab) {
    if (tab == _activeTab) return;
    HapticFeedback.selectionClick();
    setState(() => _activeTab = tab);
  }

  Future<void> _onSelectRecentFilter(_RecentCollectionFilter filter) async {
    if (filter == _recentFilter) return;
    HapticFeedback.selectionClick();
    setState(() => _recentFilter = filter);

    if (filter == _RecentCollectionFilter.all) return;
    final auth = ref.read(authProvider);
    final isSelf = _isViewingSelf;
    if (isSelf && !auth.isAuthenticated) return;

    final targetHandle = isSelf
        ? (auth.user?.handle ?? '')
        : (widget.username ?? _profile?.handle ?? '');
    if (targetHandle.isEmpty) return;

    final code = filter.collectionCode;
    if (!_collectionsByType.containsKey(code)) {
      final seq = _loadSeq;
      setState(() {
        _loadingTab = true;
        _collectionsError = null;
      });
      try {
        final api = ref.read(bangumiApiProvider);
        final list = isSelf
            ? await api.getMyCollections(collectionType: code, limit: 24)
            : await api.getUserCollections(
                targetHandle,
                collectionType: code,
                limit: 24,
              );
        if (mounted && seq == _loadSeq) {
          setState(() {
            _collectionsByType[code] = list;
            _collectionsError = null;
            _loadingTab = false;
          });
        }
      } catch (_) {
        if (mounted && seq == _loadSeq) {
          setState(() {
            _collectionsError = '「${filter.label}」加载失败，请重试';
            _loadingTab = false;
          });
        }
      }
    }
  }

  List<({BgmSubject subject, int statusCode})> _recentCollectionEntries({
    required bool isGuestSelf,
  }) {
    if (isGuestSelf) {
      return _guestTrending
          .map((s) => (subject: s, statusCode: 0))
          .toList(growable: false);
    }

    if (_recentFilter != _RecentCollectionFilter.all) {
      final code = _recentFilter.collectionCode;
      final list = _collectionsByType[code] ?? const <BgmSubject>[];
      return list
          .map(
            (s) => (
              subject: s,
              statusCode: (s.interest?.type ?? 0) > 0 ? s.interest!.type : code,
            ),
          )
          .toList(growable: false);
    }

    // Merge recent 在看 (3) + 看过 (2) cleanly, deduplicating by subject ID.
    final byId = <int, ({BgmSubject subject, int statusCode})>{};
    void addBucket(List<BgmSubject>? items, int fallbackCode) {
      if (items == null) return;
      for (final s in items) {
        final code =
            (s.interest?.type ?? 0) > 0 ? s.interest!.type : fallbackCode;
        final existing = byId[s.id];
        if (existing == null ||
            (existing.subject.interest == null && s.interest != null) ||
            ((existing.subject.interest?.rate ?? 0) == 0 &&
                (s.interest?.rate ?? 0) > 0)) {
          byId[s.id] = (subject: s, statusCode: code);
        }
      }
    }

    addBucket(_collectionsByType[3], 3);
    addBucket(_collectionsByType[2], 2);
    if (byId.isEmpty) {
      addBucket(_collectionsByType[1], 1);
      addBucket(_statsCollections, 2);
    }

    final merged = byId.values.toList();
    merged.sort((a, b) {
      final ua = a.subject.interest?.updatedAt ?? 0;
      final ub = b.subject.interest?.updatedAt ?? 0;
      if (ub != ua) return ub.compareTo(ua);
      // Tie-breaker: prioritize active 在看 items ahead of 看过
      final pa = a.statusCode == 3 ? 0 : 1;
      final pb = b.statusCode == 3 ? 0 : 1;
      return pa.compareTo(pb);
    });
    return merged;
  }

  Future<void> _toggleFriend(BgmUser user) async {
    final auth = ref.read(authProvider);
    if (!auth.isAuthenticated) {
      await KomaNav.toAuth(context);
      return;
    }
    if (_togglingFriend) return;
    HapticFeedback.lightImpact();
    final next = !_isFriend;
    setState(() {
      _togglingFriend = true;
      _isFriend = next;
    });
    try {
      await ref
          .read(bangumiApiProvider)
          .toggleFriend(user.handle, add: next);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            next ? '已将 ${user.nickname} 添加为班友' : '已取消与 ${user.nickname} 的好友关系',
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(() => _isFriend = !next);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('操作失败，请确认已登录并稍后再试')),
        );
      }
    } finally {
      if (mounted) setState(() => _togglingFriend = false);
    }
  }

  void _openAllCollections(BgmUser user) {
    HapticFeedback.lightImpact();
    Navigator.of(context).push(
      komaRoute(
        MyCollectionsScreen(
          username: user.handle,
          nickname: user.nickname,
        ),
      ),
    );
  }

  void _openFriendProfile(BgmUser friend) {
    HapticFeedback.lightImpact();
    if (KomaNav.openUser != null) {
      KomaNav.toUser(context, friend.handle, initialUser: friend);
    } else {
      Navigator.of(context).push(
        komaRoute(
          ProfileScreen(
            username: friend.handle,
            initialUser: friend,
          ),
        ),
      );
    }
  }

  static String _plainPreview(String raw) {
    return raw
        .replaceAll(RegExp(r'\[img\].*?\[/img\]', dotAll: true), ' [图片] ')
        .replaceAllMapped(
          RegExp(r'\[url=[^\]]+\](.*?)\[/url\]', dotAll: true),
          (m) => m.group(1) ?? '',
        )
        .replaceAll(RegExp(r'\[/?[^\]]+\]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  String? _formatJoinedDate(BgmUser user) {
    if (user.joinedAt <= 0) return null;
    final dt = DateTime.fromMillisecondsSinceEpoch(user.joinedAt * 1000);
    return '${dt.year}年${dt.month}月${dt.day}日加入';
  }

  Future<void> _pickProfileBanner(BuildContext context) async {
    HapticFeedback.lightImpact();
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 2048,
        imageQuality: 90,
      );
      if (picked == null) return;
      final ok = await ref
          .read(settingsProvider.notifier)
          .setProfileBanner(picked.path);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ok ? '已更新个人主页顶部背景图' : '图片读取失败，请重新选择'),
        ),
      );
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('无法打开相册，请检查相册权限后重试')),
      );
    }
  }

  Future<void> _showProfileCustomizeSheet(
    BuildContext context,
    BgmUser user,
  ) {
    HapticFeedback.lightImpact();
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Consumer(
          builder: (ctx, sheetRef, _) {
            final c = KomaColors.of(ctx);
            final settings = sheetRef.watch(settingsProvider);
            final cardCfg = settings.profileCard;
            final hasBanner = cardCfg.hasProfileBanner;

            final sheetContainer = Container(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.72,
              ),
              decoration: BoxDecoration(
                color: c.surface.withValues(alpha: c.isDark ? 0.96 : 0.98),
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(26)),
                border: Border(top: BorderSide(color: c.border, width: 0.8)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: c.border,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 16, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '个性化主页与名片',
                                style: Theme.of(ctx)
                                    .textTheme
                                    .titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w800),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '自由搭配主页氛围背景、名片画布与界面材质',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: c.inkMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        KomaIconPill(
                          icon: Icons.close_rounded,
                          onTap: () => Navigator.of(ctx).pop(),
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 0.7, color: c.border),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(18, 14, 18, 22),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // 1. Profile Top Banner Picker
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: c.surfaceSubtle,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: c.border, width: 0.75),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      width: 44,
                                      height: 44,
                                      decoration: BoxDecoration(
                                        color: c.accentSoft,
                                        borderRadius: BorderRadius.circular(11),
                                        border: Border.all(
                                          color: hasBanner
                                              ? c.accent.withValues(alpha: 0.45)
                                              : c.border,
                                          width: 0.8,
                                        ),
                                      ),
                                      clipBehavior: Clip.antiAlias,
                                      child: hasBanner && !kIsWeb
                                          ? Image.file(
                                              File(cardCfg.profileBannerPath!),
                                              fit: BoxFit.cover,
                                              errorBuilder: (_, _, _) => Icon(
                                                Icons.wallpaper_rounded,
                                                size: 19,
                                                color: c.accentDeep,
                                              ),
                                            )
                                          : Icon(
                                              Icons.wallpaper_rounded,
                                              size: 19,
                                              color: c.accentDeep,
                                            ),
                                    ),
                                    const SizedBox(width: 11),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '个人主页顶部背景图',
                                            style: TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w700,
                                              color: c.ink,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            hasBanner
                                                ? '已启用相册壁纸 · 柔焦融入顶部区域'
                                                : '选择一张图片作为主页顶部柔焦背景',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: c.inkSecondary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(
                                      child: KomaPressScale(
                                        haptic: true,
                                        scaleDown: 0.97,
                                        onTap: () =>
                                            _pickProfileBanner(context),
                                        child: Container(
                                          height: 36,
                                          decoration: BoxDecoration(
                                            color: c.accentSoft,
                                            borderRadius:
                                                BorderRadius.circular(999),
                                            border: Border.all(
                                              color: c.accent
                                                  .withValues(alpha: 0.34),
                                              width: 0.8,
                                            ),
                                          ),
                                          alignment: Alignment.center,
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Icons.photo_library_outlined,
                                                size: 14.5,
                                                color: c.accentDeep,
                                              ),
                                              const SizedBox(width: 5),
                                              Text(
                                                hasBanner ? '更换背景图' : '从相册选择',
                                                style: TextStyle(
                                                  fontSize: 12.2,
                                                  fontWeight: FontWeight.w700,
                                                  color: c.accentDeep,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (hasBanner) ...[
                                      const SizedBox(width: 8),
                                      KomaPressScale(
                                        haptic: true,
                                        scaleDown: 0.96,
                                        onTap: () async {
                                          await sheetRef
                                              .read(settingsProvider.notifier)
                                              .clearProfileBanner();
                                          if (!context.mounted) return;
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(
                                            const SnackBar(
                                              content: Text('已恢复默认主页背景'),
                                            ),
                                          );
                                        },
                                        child: Container(
                                          height: 36,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 14,
                                          ),
                                          decoration: BoxDecoration(
                                            color: c.surface,
                                            borderRadius:
                                                BorderRadius.circular(999),
                                            border: Border.all(
                                              color: c.border,
                                              width: 0.8,
                                            ),
                                          ),
                                          alignment: Alignment.center,
                                          child: Text(
                                            '恢复默认',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              color: c.inkSecondary,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),

                          // 2. Open Profile Card Studio
                          KomaPressScale(
                            haptic: true,
                            scaleDown: 0.97,
                            onTap: () {
                              Navigator.of(ctx).pop();
                              KomaNav.toUserQr(context, user);
                            },
                            child: Container(
                              height: 44,
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [c.accent, c.accentDeep],
                                ),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              alignment: Alignment.center,
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.auto_fix_high_rounded,
                                    size: 16,
                                    color: Colors.white,
                                  ),
                                  SizedBox(width: 6),
                                  Text(
                                    '打开个人名片工作室',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 9),

                          // 3. Jump to full Appearance & Material Settings
                          KomaPressScale(
                            haptic: true,
                            scaleDown: 0.97,
                            onTap: () {
                              Navigator.of(ctx).pop();
                              KomaNav.toSettings(context);
                            },
                            child: Container(
                              height: 42,
                              decoration: BoxDecoration(
                                color: c.surfaceSubtle,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(color: c.border, width: 0.8),
                              ),
                              alignment: Alignment.center,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.tune_rounded,
                                    size: 15,
                                    color: c.inkSecondary,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    '更多界面材质与外观设置',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: c.ink,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );

            return ClipRRect(
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(26)),
              child: c.surfaceStyle == KomaSurfaceStyle.solid
                  ? sheetContainer
                  : BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                      child: sheetContainer,
                    ),
            );
          },
        );
      },
    );
  }

  Future<void> _showFullBioSheet(
    BuildContext context,
    BgmUser user, {
    required bool isSelf,
  }) {
    HapticFeedback.lightImpact();
    final c = KomaColors.of(context);
    final sign = user.sign.trim();
    final bio = user.bio.trim();
    final joinedFull = _formatJoinedDate(user);
    final hasAnyBioInfo = sign.isNotEmpty ||
        bio.isNotEmpty ||
        user.location.trim().isNotEmpty ||
        user.site.trim().isNotEmpty ||
        joinedFull != null;

    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final content = Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.78,
          ),
          decoration: BoxDecoration(
            color: c.surface.withValues(alpha: c.isDark ? 0.96 : 0.97),
            borderRadius:
                const BorderRadius.vertical(top: Radius.circular(26)),
            border: Border(top: BorderSide(color: c.border, width: 0.8)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: c.border,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 16, 12),
                child: Row(
                  children: [
                    KomaAvatar(
                      url: user.avatar,
                      name: user.nickname,
                      size: 42,
                      showBorder: true,
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            user.nickname,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(ctx)
                                .textTheme
                                .titleMedium
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            joinedFull != null
                                ? '@${user.handle} · $joinedFull'
                                : '@${user.handle}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: c.inkMuted,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    KomaIconPill(
                      icon: Icons.close_rounded,
                      onTap: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
              ),
              Divider(height: 0.7, color: c.border),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!hasAnyBioInfo) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: c.surfaceSubtle,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: c.border, width: 0.7),
                          ),
                          child: Text(
                            '暂未设置 Bangumi 个性签名或个人简介，你也可以直接自定义主页背景与名片样式。',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: c.inkSecondary,
                              height: 1.5,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (sign.isNotEmpty) ...[
                        Text(
                          '个性签名',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: c.inkMuted,
                          ),
                        ),
                        const SizedBox(height: 7),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 13,
                            vertical: 11,
                          ),
                          decoration: BoxDecoration(
                            color: c.accentSoft,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: c.accent.withValues(alpha: 0.25),
                              width: 0.7,
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '“',
                                style: TextStyle(
                                  fontSize: 20,
                                  height: 1.0,
                                  fontWeight: FontWeight.w800,
                                  color: c.accentDeep,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: SelectableText(
                                  sign,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                    color: c.ink,
                                    height: 1.5,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (bio.isNotEmpty) ...[
                        Text(
                          '个人简介',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: c.inkMuted,
                          ),
                        ),
                        const SizedBox(height: 7),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: c.surfaceSubtle,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: c.border, width: 0.7),
                          ),
                          child: BBCodeText(
                            bio,
                            style: TextStyle(
                              fontSize: 13.2,
                              color: c.inkSecondary,
                              height: 1.6,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (user.location.trim().isNotEmpty ||
                          user.site.trim().isNotEmpty ||
                          joinedFull != null) ...[
                        Text(
                          '档案信息',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: c.inkMuted,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (user.location.trim().isNotEmpty)
                              _BioMetaChip(
                                icon: Icons.location_on_outlined,
                                label: user.location.trim(),
                              ),
                            if (joinedFull != null)
                              _BioMetaChip(
                                icon: Icons.calendar_today_rounded,
                                label: joinedFull,
                              ),
                            if (user.site.trim().isNotEmpty)
                              _BioMetaChip(
                                icon: Icons.link_rounded,
                                label: user.site.trim(),
                                onTap: () {
                                  HapticFeedback.lightImpact();
                                  Clipboard.setData(
                                    ClipboardData(text: user.site.trim()),
                                  );
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        '已复制个人站点：${user.site.trim()}',
                                      ),
                                    ),
                                  );
                                },
                              ),
                          ],
                        ),
                        const SizedBox(height: 18),
                      ],
                      KomaPressScale(
                        haptic: true,
                        onTap: () {
                          Navigator.of(ctx).pop();
                          KomaNav.toUserQr(context, user);
                        },
                        child: Container(
                          height: 44,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [c.accent, c.accentDeep],
                            ),
                            borderRadius: BorderRadius.circular(999),
                            boxShadow: [
                              BoxShadow(
                                color: c.accent.withValues(alpha: 0.28),
                                blurRadius: 14,
                                offset: const Offset(0, 5),
                              ),
                            ],
                          ),
                          alignment: Alignment.center,
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.qr_code_2_rounded,
                                size: 16,
                                color: Colors.white,
                              ),
                              SizedBox(width: 6),
                              Text(
                                '查看并分享二维码名片',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (isSelf) ...[
                        const SizedBox(height: 10),
                        KomaPressScale(
                          haptic: true,
                          onTap: () {
                            Navigator.of(ctx).pop();
                            _showProfileCustomizeSheet(context, user);
                          },
                          child: Container(
                            height: 44,
                            decoration: BoxDecoration(
                              color: c.surfaceSubtle,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: c.accent.withValues(alpha: 0.34),
                                width: 0.9,
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.wallpaper_rounded,
                                  size: 16,
                                  color: c.accentDeep,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '自定义主页背景 / 名片样式',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: c.accentDeep,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        );

        return ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          child: c.surfaceStyle == KomaSurfaceStyle.solid
              ? content
              : BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                  child: content,
                ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final profileCard = ref.watch(
      settingsProvider.select((s) => s.profileCard),
    );
    final c = KomaColors.of(context);

    // Reload smoothly if auth session transitions while viewing own profile
    if (_isViewingSelf) {
      final expectedKey =
          '${auth.user?.handle ?? ''}_${auth.isAuthenticated}';
      if (_loadedKey != expectedKey) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _loadAll();
        });
      }
    }

    final user = _effectiveUser(auth);
    final isSelf = _isViewingSelf;
    final isGuestSelf = isSelf && !auth.isAuthenticated;
    final showScannedBanner = !isSelf &&
        widget.promptAddFriend &&
        !_isFriend &&
        !_dismissedAddFriendBanner;
    final showCustomBanner =
        isSelf && profileCard.hasProfileBanner && !kIsWeb;
    final topInset = MediaQuery.paddingOf(context).top;

    // Reserve clean clearance for floating root tab dock when embedded as root tab
    final bottomReserve = widget.isRootTab ? 88.0 : 12.0;

    return Scaffold(
      backgroundColor: c.bg,
      body: KomaAmbientCanvas(
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (showCustomBanner)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: topInset + 168,
                child: _ProfileAmbientBanner(
                  imagePath: profileCard.profileBannerPath!,
                  colors: c,
                ),
              ),
            SafeArea(
              bottom: !widget.isRootTab,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final usableHeight = constraints.maxHeight - bottomReserve;
                  final isNarrow = constraints.maxWidth < 385;
                  final needsScroll = usableHeight < 500.0;

                  final headerWidget = _buildIdentityHeader(
                    context,
                    c: c,
                    user: user,
                    isSelf: isSelf,
                    isGuestSelf: isGuestSelf,
                    isNarrow: isNarrow,
                  );

                  final scannedBannerWidget = AnimatedSize(
                    duration: const Duration(milliseconds: 240),
                    curve: Curves.easeOutCubic,
                    child: showScannedBanner
                        ? Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: _buildScannedAddFriendBanner(
                              context,
                              c: c,
                              user: user,
                            ),
                          )
                        : const SizedBox.shrink(),
                  );

                  final bioStripWidget = _buildSignatureBioStrip(
                    context,
                    c: c,
                    user: user,
                    isSelf: isSelf,
                    isGuestSelf: isGuestSelf,
                  );

                  final profileErrorWidget = _profileError != null
                      ? Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: KomaCard(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 7,
                            ),
                            radius: 12,
                            child: Row(
                              children: [
                                Icon(
                                  Icons.cloud_off_rounded,
                                  size: 14,
                                  color: c.danger,
                                ),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: Text(
                                    _profileError!,
                                    style: TextStyle(
                                      fontSize: 11.2,
                                      color: c.danger,
                                    ),
                                  ),
                                ),
                                KomaTagPill(
                                  label: '重试',
                                  color: c.accentDeep,
                                  compact: true,
                                  onTap: () => _loadAll(force: true),
                                ),
                              ],
                            ),
                          ),
                        )
                      : const SizedBox.shrink();

                  final statsWidget = ContributionHeatmapCard(
                    user: user,
                    collections: _allLoadedCollections,
                    timeline: _timeline,
                    compact: true,
                  );

                  final showcaseWidget = _buildShowcaseCard(
                    context,
                    c: c,
                    user: user,
                    isSelf: isSelf,
                    isGuestSelf: isGuestSelf,
                  );

                  if (needsScroll) {
                    return RefreshIndicator(
                      color: c.accent,
                      onRefresh: () => _loadAll(force: true),
                      child: SingleChildScrollView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(14, 10, 14, bottomReserve),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            headerWidget,
                            scannedBannerWidget,
                            profileErrorWidget,
                            const SizedBox(height: 12),
                            bioStripWidget,
                            const SizedBox(height: 12),
                            statsWidget,
                            const SizedBox(height: 12),
                            SizedBox(height: 304, child: showcaseWidget),
                          ],
                        ),
                      ),
                    );
                  }

                  // Harmoniously weighted 3-zone Bento fitting cleanly in 1 viewport
                  return Padding(
                    padding: EdgeInsets.fromLTRB(14, 10, 14, bottomReserve),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        headerWidget,
                        scannedBannerWidget,
                        profileErrorWidget,
                        const SizedBox(height: 12),
                        bioStripWidget,
                        const SizedBox(height: 12),
                        statsWidget,
                        const SizedBox(height: 12),
                        Expanded(child: showcaseWidget),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScannedAddFriendBanner(
    BuildContext context, {
    required KomaColors c,
    required BgmUser user,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            c.accentSoft,
            c.accent.withValues(alpha: c.isDark ? 0.08 : 0.06),
          ],
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: c.accent.withValues(alpha: 0.36),
          width: 0.8,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: c.accent.withValues(alpha: 0.16),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.qr_code_scanner_rounded,
              size: 13.5,
              color: c.accentDeep,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '扫码识别到班友 · 点击一键加为好友',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: c.accentDeep,
              ),
            ),
          ),
          const SizedBox(width: 6),
          KomaPressScale(
            haptic: true,
            scaleDown: 0.94,
            onTap: () => _toggleFriend(user),
            child: Container(
              height: 28,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: [c.accent, c.accentDeep]),
                borderRadius: BorderRadius.circular(999),
              ),
              alignment: Alignment.center,
              child: _togglingFriend
                  ? const SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: Colors.white,
                      ),
                    )
                  : const Text(
                      '加为好友',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
            ),
          ),
          const SizedBox(width: 4),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _dismissedAddFriendBanner = true);
            },
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(
                Icons.close_rounded,
                size: 15,
                color: c.accentDeep.withValues(alpha: 0.72),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildIdentityHeader(
    BuildContext context, {
    required KomaColors c,
    required BgmUser user,
    required bool isSelf,
    required bool isGuestSelf,
    required bool isNarrow,
  }) {
    final joinYear = user.joinedYear;

    if (!isSelf) {
      // Friend profile: ultra-clean 2-tier layout so Nickname gets 100% full width
      // and [名片] + [发私信] + [加好友/已好友] never crowd on 360px screens.
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              _CompactIconCircle(
                icon: Icons.arrow_back_ios_new_rounded,
                tooltip: '返回',
                onTap: () => Navigator.of(context).maybePop(),
              ),
              const Spacer(),
              _FrostedActionPill(
                icon: Icons.compare_arrows_rounded,
                label: '口味',
                onTap: () => _showTasteCompareSheet(context, user),
              ),
              const SizedBox(width: 5),
              _FrostedActionPill(
                icon: Icons.qr_code_2_rounded,
                label: '名片',
                highlighted: true,
                onTap: () => KomaNav.toUserQr(context, user),
              ),
              const SizedBox(width: 5),
              _FrostedActionPill(
                icon: Icons.chat_bubble_outline_rounded,
                label: isNarrow ? '私信' : '发私信',
                onTap: () => KomaNav.toChatWithUser(context, user),
              ),
              const SizedBox(width: 5),
              KomaPressScale(
                haptic: true,
                scaleDown: 0.94,
                onTap: () => _toggleFriend(user),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: _isFriend ? c.surfaceSubtle : c.accent,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: _isFriend ? c.border : c.accent,
                      width: 0.8,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _isFriend
                            ? Icons.check_rounded
                            : Icons.person_add_alt_1_rounded,
                        size: 13.5,
                        color: _isFriend ? c.inkSecondary : Colors.white,
                      ),
                      const SizedBox(width: 3.5),
                      Text(
                        _isFriend ? '已好友' : '加好友',
                        style: TextStyle(
                          fontSize: 11.2,
                          fontWeight: FontWeight.w700,
                          color: _isFriend ? c.inkSecondary : Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              KomaPressScale(
                haptic: true,
                onTap: () => KomaNav.toUserQr(context, user),
                child: KomaAvatar(
                  url: user.avatar,
                  name: user.nickname,
                  size: 52,
                  showBorder: true,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            user.nickname,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(
                                  fontSize: 17.2,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.35,
                                  height: 1.15,
                                ),
                          ),
                        ),
                        if (joinYear != null) ...[
                          const SizedBox(width: 6),
                          _JoinYearPill(year: joinYear),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      user.location.trim().isNotEmpty
                          ? '@${user.handle} · ${user.location.trim()}'
                          : '@${user.handle}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.4,
                        fontWeight: FontWeight.w500,
                        color: c.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      );
    }

    // Own Profile: calm airy identity & action row
    return Row(
      children: [
        if (!widget.isRootTab) ...[
          _CompactIconCircle(
            icon: Icons.arrow_back_ios_new_rounded,
            tooltip: '返回',
            onTap: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(width: 7),
        ],
        KomaPressScale(
          haptic: true,
          onTap: isGuestSelf
              ? () => KomaNav.toAuth(context)
              : () => KomaNav.toUserQr(context, user),
          child: KomaAvatar(
            url: user.avatar,
            name: user.nickname,
            size: 52,
            showBorder: true,
          ),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                user.nickname,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.35,
                      height: 1.15,
                    ),
              ),
              const SizedBox(height: 4),
              if (isGuestSelf)
                KomaTagPill(
                  label: '登录同步',
                  color: c.accentDeep,
                  compact: true,
                  onTap: () => KomaNav.toAuth(context),
                )
              else
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        '@${user.handle}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.4,
                          fontWeight: FontWeight.w500,
                          color: c.inkMuted,
                        ),
                      ),
                    ),
                    if (joinYear != null) ...[
                      const SizedBox(width: 6),
                      _JoinYearPill(year: joinYear),
                    ],
                  ],
                ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        _FrostedActionPill(
          icon: Icons.qr_code_2_rounded,
          label: isNarrow ? '名片' : '二维码名片',
          highlighted: true,
          onTap: () => KomaNav.toUserQr(context, user),
        ),
        const SizedBox(width: 5),
        _CompactIconCircle(
          icon: Icons.qr_code_scanner_rounded,
          tooltip: '扫一扫',
          onTap: () => KomaNav.toQrScanner(context),
        ),
        const SizedBox(width: 5),
        _CompactIconCircle(
          icon: Icons.tune_rounded,
          tooltip: '设置',
          onTap: () => KomaNav.toSettings(context),
        ),
      ],
    );
  }

  Widget _buildSignatureBioStrip(
    BuildContext context, {
    required KomaColors c,
    required BgmUser user,
    required bool isSelf,
    required bool isGuestSelf,
  }) {
    final signText = user.sign.trim();
    final bioPlain = _plainPreview(user.bio);
    final hasDistinctBio = bioPlain.isNotEmpty && bioPlain != signText;
    final primaryLine = signText.isNotEmpty
        ? signText
        : (bioPlain.isNotEmpty
            ? bioPlain
            : (isGuestSelf
                ? '登录 Bangumi 账号，同步点格子进度与班友圈'
                : '沐光追番 · Bangumi.tv'));
    final canOpenSheet = isSelf ||
        signText.isNotEmpty ||
        bioPlain.isNotEmpty ||
        user.location.trim().isNotEmpty ||
        user.site.trim().isNotEmpty ||
        user.joinedYear != null;

    final latestActivity = (!isSelf && _timeline.isNotEmpty)
        ? _timeline.first
        : null;

    return KomaCard(
      padding: EdgeInsets.fromLTRB(
        12,
        9.5,
        12,
        latestActivity != null ? 8 : 9.5,
      ),
      radius: 15,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          KomaPressScale(
            haptic: canOpenSheet,
            scaleDown: 0.985,
            onTap: canOpenSheet
                ? () => _showFullBioSheet(context, user, isSelf: isSelf)
                : (isGuestSelf ? () => KomaNav.toAuth(context) : null),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 2.5,
                  height: hasDistinctBio ? 30 : 18,
                  decoration: BoxDecoration(
                    color: c.accent.withValues(alpha: 0.78),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                const SizedBox(width: 9),
                Text(
                  '“',
                  style: TextStyle(
                    fontSize: 16.5,
                    height: 1.0,
                    fontWeight: FontWeight.w800,
                    color: c.accentDeep.withValues(alpha: 0.8),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        primaryLine,
                        maxLines: (hasDistinctBio || latestActivity != null)
                            ? 1
                            : 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: signText.isNotEmpty
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: signText.isNotEmpty ? c.ink : c.inkSecondary,
                          height: 1.3,
                        ),
                      ),
                      if (hasDistinctBio) ...[
                        const SizedBox(height: 2),
                        Text(
                          bioPlain,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.8,
                            color: c.inkMuted,
                            height: 1.24,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (canOpenSheet) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6.5,
                      vertical: 2.5,
                    ),
                    decoration: BoxDecoration(
                      color: c.surfaceSubtle,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: c.border, width: 0.6),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          hasDistinctBio ? '全文' : '简介',
                          style: TextStyle(
                            fontSize: 9.8,
                            fontWeight: FontWeight.w600,
                            color: c.inkSecondary,
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 12,
                          color: c.inkMuted,
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (latestActivity != null) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6.5),
              child: Divider(
                height: 0.6,
                thickness: 0.6,
                color: c.border.withValues(alpha: 0.8),
              ),
            ),
            KomaPressScale(
              haptic: true,
              scaleDown: 0.985,
              onTap: () => _onSelectTab(_ProfileShowcaseTab.timeline),
              child: Row(
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: _timelineCategoryColor(c, latestActivity.cat),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    formatRelativeTime(latestActivity.createdAt),
                    style: TextStyle(
                      fontSize: 10.2,
                      fontWeight: FontWeight.w700,
                      color: c.accentDeep,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      _timelineSummary(latestActivity),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: c.inkSecondary,
                        height: 1.2,
                      ),
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    '看动态 ›',
                    style: TextStyle(
                      fontSize: 10.2,
                      fontWeight: FontWeight.w600,
                      color: c.accentDeep,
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

  static const _orderedCategories = [
    BgmSubjectType.anime,
    BgmSubjectType.book,
    BgmSubjectType.music,
    BgmSubjectType.game,
    BgmSubjectType.real,
  ];

  Color _categoryColor(KomaColors c, BgmSubjectType t) {
    return switch (t) {
      BgmSubjectType.anime => c.accent,
      BgmSubjectType.book => c.epBlue,
      BgmSubjectType.music => c.mint,
      BgmSubjectType.game => c.amber,
      BgmSubjectType.real => const Color(0xFF9C84DE),
    };
  }

  ({String label, Color fg, Color bg}) _statusBadgeMeta(
    KomaColors c,
    int statusCode,
    int subjectType,
    bool isGuestSelf,
  ) {
    if (isGuestSelf || statusCode == 0) {
      return (label: '热门', fg: c.accentDeep, bg: c.accentSoft);
    }
    final label = BgmCollectionType.fromCode(statusCode).labelFor(subjectType);
    return switch (statusCode) {
      3 => (label: label, fg: c.epBlue, bg: c.epBlueSoft),
      2 => (label: label, fg: c.accentDeep, bg: c.accentSoft),
      1 => (label: label, fg: c.amber, bg: c.amberSoft),
      4 => (label: label, fg: c.inkSecondary, bg: c.surface),
      5 => (
          label: label,
          fg: c.danger,
          bg: c.danger.withValues(alpha: c.isDark ? 0.2 : 0.12),
        ),
      _ => (label: label, fg: c.inkSecondary, bg: c.surface),
    };
  }

  int _filterCount(_RecentCollectionFilter filter, BgmUser user) {
    return switch (filter) {
      _RecentCollectionFilter.all => 0,
      _RecentCollectionFilter.doing =>
        user.stats.doingCount > 0
            ? user.stats.doingCount
            : (_collectionsByType[3]?.length ?? 0),
      _RecentCollectionFilter.done =>
        user.stats.collectCount > 0
            ? user.stats.collectCount
            : (_collectionsByType[2]?.length ?? 0),
      _RecentCollectionFilter.wish =>
        user.stats.wishCount > 0
            ? user.stats.wishCount
            : (_collectionsByType[1]?.length ?? 0),
    };
  }

  Widget _buildShowcaseCard(
    BuildContext context, {
    required KomaColors c,
    required BgmUser user,
    required bool isSelf,
    required bool isGuestSelf,
  }) {
    final animMs = (210 * c.motionLevel.scale).round().clamp(60, 240);
    final friendCount = user.stats.friendsCount > 0
        ? user.stats.friendsCount
        : _friends.length;

    return KomaCard(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      radius: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header: 4 evenly-spaced showcase tabs visible at once with zero jitter
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: _ProfileShowcaseTab.values.map((tab) {
                final selected = tab == _activeTab;
                final isLast = tab == _ProfileShowcaseTab.values.last;
                final label = tab == _ProfileShowcaseTab.friends && !isSelf
                    ? 'TA的好友'
                    : tab.label;
                final showFriendCount =
                    tab == _ProfileShowcaseTab.friends && friendCount > 0;
                final showTimelineDot =
                    tab == _ProfileShowcaseTab.timeline &&
                        !selected &&
                        _timeline.isNotEmpty;
                return Padding(
                  padding: EdgeInsets.only(right: isLast ? 0 : 4.5),
                  child: KomaPressScale(
                    scaleDown: 0.94,
                    onTap: () => _onSelectTab(tab),
                    child: AnimatedContainer(
                      duration: Duration(milliseconds: animMs),
                      curve: Curves.easeOutCubic,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4.5,
                      ),
                      decoration: BoxDecoration(
                        color: selected ? c.accentSoft : c.surfaceSubtle,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: selected
                              ? c.accent.withValues(alpha: 0.36)
                              : Colors.transparent,
                          width: 0.8,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (showTimelineDot) ...[
                            Container(
                              width: 5,
                              height: 5,
                              decoration: BoxDecoration(
                                color: c.accent,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 3.5),
                          ],
                          Text(
                            label,
                            style: TextStyle(
                              fontSize: 11.2,
                              fontWeight:
                                  selected ? FontWeight.w700 : FontWeight.w500,
                              color: selected ? c.accentDeep : c.inkSecondary,
                            ),
                          ),
                          if (showFriendCount) ...[
                            const SizedBox(width: 3),
                            Text(
                              formatCount(friendCount),
                              style: TextStyle(
                                fontSize: 9.4,
                                fontWeight: FontWeight.w600,
                                color: selected
                                    ? c.accentDeep.withValues(alpha: 0.8)
                                    : c.inkMuted,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),

          const SizedBox(height: 7),

          Expanded(
            child: AnimatedSwitcher(
              duration: Duration(milliseconds: animMs),
              switchInCurve: Curves.easeOutCubic,
              child: switch (_activeTab) {
                _ProfileShowcaseTab.recent => _buildRecentCollectionsTab(
                    context,
                    c: c,
                    user: user,
                    isGuestSelf: isGuestSelf,
                  ),
                _ProfileShowcaseTab.timeline => _buildTimelineTab(
                    context,
                    c: c,
                    user: user,
                    isSelf: isSelf,
                    isGuestSelf: isGuestSelf,
                  ),
                _ProfileShowcaseTab.friends => _buildFriendsGrid(
                    context,
                    c: c,
                    isGuestSelf: isGuestSelf,
                  ),
                _ProfileShowcaseTab.categories => _buildCategoryOverviewTab(
                    context,
                    c: c,
                    user: user,
                  ),
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRecentCollectionsTab(
    BuildContext context, {
    required KomaColors c,
    required BgmUser user,
    required bool isGuestSelf,
  }) {
    final entries = _recentCollectionEntries(isGuestSelf: isGuestSelf);
    final animMs = (180 * c.motionLevel.scale).round().clamp(50, 220);

    return Column(
      key: const ValueKey('tab_recent'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (isGuestSelf) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: c.accentSoft,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.auto_awesome_rounded,
                  size: 12.5,
                  color: c.accentDeep,
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    '访客热门番剧预览 · 登录即可同步个人收藏',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: c.accentDeep,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                KomaPressScale(
                  haptic: true,
                  onTap: () => KomaNav.toAuth(context),
                  child: Text(
                    '去登录 →',
                    style: TextStyle(
                      fontSize: 10.6,
                      fontWeight: FontWeight.w700,
                      color: c.accentDeep,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
        ],

        // Micro Status Filter & Count Strip (全部 / 在看 / 看过 / 想看) + 全部收藏 →
        Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: _RecentCollectionFilter.values.map((filter) {
                    final selected = filter == _recentFilter;
                    final count = _filterCount(filter, user);
                    final activeBg =
                        c.isDark ? c.epBlue : const Color(0xFF2B85B8);
                    final activeFg =
                        c.isDark ? const Color(0xFF0E141B) : Colors.white;
                    return Padding(
                      padding: const EdgeInsets.only(right: 5.5),
                      child: KomaPressScale(
                        scaleDown: 0.95,
                        onTap: () => _onSelectRecentFilter(filter),
                        child: AnimatedContainer(
                          duration: Duration(milliseconds: animMs),
                          curve: Curves.easeOutCubic,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8.5,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: selected ? activeBg : c.surfaceSubtle,
                            borderRadius: BorderRadius.circular(8.5),
                            border: Border.all(
                              color: selected ? Colors.transparent : c.border,
                              width: 0.8,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                filter.label,
                                style: TextStyle(
                                  fontSize: 10.8,
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                  color: selected ? activeFg : c.inkSecondary,
                                  height: 1.1,
                                ),
                              ),
                              if (count > 0) ...[
                                const SizedBox(width: 3.5),
                                Text(
                                  formatCount(count),
                                  style: TextStyle(
                                    fontSize: 9.8,
                                    fontWeight: FontWeight.w700,
                                    color: selected
                                        ? activeFg.withValues(alpha: 0.86)
                                        : c.inkMuted,
                                    height: 1.1,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
            const SizedBox(width: 4),
            KomaPressScale(
              haptic: true,
              scaleDown: 0.95,
              onTap: () => _openAllCollections(user),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '全部收藏',
                      style: TextStyle(
                        fontSize: 10.6,
                        fontWeight: FontWeight.w600,
                        color: c.inkSecondary,
                      ),
                    ),
                    const SizedBox(width: 1.5),
                    Icon(
                      Icons.arrow_forward_rounded,
                      size: 12,
                      color: c.inkMuted,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),

        const SizedBox(height: 8),

        // Responsive 2-column Bento grid (4-card balanced layout, smoothly scrollable)
        Expanded(
          child: _loadingCore || _loadingTab
              ? _buildBentoShimmerGrid(c)
              : entries.isEmpty
                  ? _buildEmptyCollectionsBox(
                      context,
                      c: c,
                      user: user,
                      isGuestSelf: isGuestSelf,
                    )
                  : LayoutBuilder(
                      key: ValueKey(
                        'bento_${_recentFilter.name}_${entries.length}',
                      ),
                      builder: (context, constraints) {
                        final textScale = MediaQuery.textScalerOf(context)
                            .scale(1.0)
                            .clamp(1.0, 1.35);
                        final minTileH = (84.0 * textScale).ceilToDouble();
                        final twoRowIdeal = (constraints.maxHeight - 8) / 2;
                        final maxTileH = entries.length <= 4 ? 112.0 : 98.0;
                        final tileH = twoRowIdeal.clamp(
                          minTileH,
                          maxTileH > minTileH ? maxTileH : minTileH,
                        );

                        return GridView.builder(
                          padding: EdgeInsets.zero,
                          physics: const BouncingScrollPhysics(),
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            mainAxisSpacing: 8,
                            crossAxisSpacing: 8,
                            mainAxisExtent: tileH,
                          ),
                          itemCount: entries.length,
                          itemBuilder: (context, idx) {
                            final entry = entries[idx];
                            final badge = _statusBadgeMeta(
                              c,
                              entry.statusCode,
                              entry.subject.type,
                              isGuestSelf,
                            );
                            return _CollectionBentoTile(
                              subject: entry.subject,
                              statusLabel: badge.label,
                              statusFg: badge.fg,
                              statusBg: badge.bg,
                              onTap: () =>
                                  KomaNav.toSubject(context, entry.subject),
                            );
                          },
                        );
                      },
                    ),
        ),
      ],
    );
  }

  Widget _buildBentoShimmerGrid(KomaColors c) {
    return LayoutBuilder(
      key: const ValueKey('loading_bento'),
      builder: (context, constraints) {
        final tileH = ((constraints.maxHeight - 8) / 2).clamp(84.0, 98.0);
        return GridView.builder(
          padding: EdgeInsets.zero,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            mainAxisExtent: tileH,
          ),
          itemCount: 4,
          itemBuilder: (_, _) => Container(
            padding: const EdgeInsets.all(7.5),
            decoration: BoxDecoration(
              color: c.surfaceSubtle,
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: c.border, width: 0.7),
            ),
            child: const Row(
              children: [
                KomaShimmerBox(width: 44, height: 62, radius: 8),
                SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          KomaShimmerBox(
                            width: double.infinity,
                            height: 11,
                            radius: 5,
                          ),
                          SizedBox(height: 5),
                          KomaShimmerBox(width: 56, height: 10, radius: 5),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          KomaShimmerBox(width: 48, height: 14, radius: 5),
                          SizedBox(height: 4),
                          KomaShimmerBox(width: 38, height: 9, radius: 4),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildEmptyCollectionsBox(
    BuildContext context, {
    required KomaColors c,
    required BgmUser user,
    required bool isGuestSelf,
  }) {
    return LayoutBuilder(
      key: ValueKey('empty_${_recentFilter.name}'),
      builder: (context, constraints) {
        return SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _collectionsError != null
                          ? Icons.cloud_off_rounded
                          : Icons.grid_view_rounded,
                      size: 26,
                      color: _collectionsError != null
                          ? c.danger
                          : c.inkMuted.withValues(alpha: 0.6),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _collectionsError ??
                          (isGuestSelf
                              ? '登录 Bangumi 同步你的追番与点格子进度'
                              : '「${_recentFilter.label}」暂无收藏条目'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        color: _collectionsError != null
                            ? c.danger
                            : c.inkSecondary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 9),
                    KomaTagPill(
                      label: _collectionsError != null
                          ? '重新加载'
                          : (isGuestSelf ? '立即登录同步' : '查看全部收藏'),
                      color: c.accentDeep,
                      filled: isGuestSelf && _collectionsError == null,
                      onTap: _collectionsError != null
                          ? () {
                              if (_recentFilter == _RecentCollectionFilter.all) {
                                _loadAll(force: true);
                              } else {
                                _collectionsByType
                                    .remove(_recentFilter.collectionCode);
                                final f = _recentFilter;
                                _recentFilter = _RecentCollectionFilter.all;
                                _onSelectRecentFilter(f);
                              }
                            }
                          : (isGuestSelf
                              ? () => KomaNav.toAuth(context)
                              : () => _openAllCollections(user)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildFriendsGrid(
    BuildContext context, {
    required KomaColors c,
    required bool isGuestSelf,
  }) {
    if (_loadingCore) {
      return LayoutBuilder(
        key: const ValueKey('loading_friends'),
        builder: (context, constraints) {
          final tileH = ((constraints.maxHeight - 8) / 2).clamp(72.0, 86.0);
          return GridView.builder(
            padding: EdgeInsets.zero,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              mainAxisExtent: tileH,
            ),
            itemCount: 4,
            itemBuilder: (_, _) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
              decoration: BoxDecoration(
                color: c.surfaceSubtle,
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: c.border, width: 0.7),
              ),
              child: const Row(
                children: [
                  KomaShimmerBox(width: 36, height: 36, radius: 18),
                  SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        KomaShimmerBox(width: 64, height: 11, radius: 5),
                        SizedBox(height: 5),
                        KomaShimmerBox(width: 46, height: 9, radius: 4),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    }

    if (_friends.isEmpty) {
      return LayoutBuilder(
        key: const ValueKey('empty_friends'),
        builder: (context, constraints) {
          return SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _friendsError != null
                            ? Icons.cloud_off_rounded
                            : Icons.people_outline_rounded,
                        size: 26,
                        color: _friendsError != null
                            ? c.danger
                            : c.inkMuted.withValues(alpha: 0.65),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _friendsError ??
                            (isGuestSelf ? '登录或扫码即可连接你的 Bangumi 班友' : '暂无公开好友列表'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          color: _friendsError != null
                              ? c.danger
                              : c.inkSecondary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        alignment: WrapAlignment.center,
                        children: [
                          if (_friendsError != null)
                            KomaTagPill(
                              label: '重新加载',
                              color: c.accentDeep,
                              filled: true,
                              onTap: () => _loadAll(force: true),
                            )
                          else ...[
                            KomaTagPill(
                              label: '扫一扫加班友',
                              color: c.accentDeep,
                              onTap: () => KomaNav.toQrScanner(context),
                            ),
                            if (isGuestSelf)
                              KomaTagPill(
                                label: '登录同步',
                                color: c.epBlue,
                                filled: true,
                                onTap: () => KomaNav.toAuth(context),
                              ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
    }

    return LayoutBuilder(
      key: ValueKey('friends_${_friends.length}'),
      builder: (context, constraints) {
        final textScale =
            MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.35);
        final minTileH = (74.0 * textScale).ceilToDouble();
        final twoRowIdeal = (constraints.maxHeight - 8) / 2;
        final maxTileH = _friends.length <= 4 ? 98.0 : 84.0;
        final tileH = twoRowIdeal.clamp(
          minTileH,
          maxTileH > minTileH ? maxTileH : minTileH,
        );

        return GridView.builder(
          padding: EdgeInsets.zero,
          physics: const BouncingScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            mainAxisExtent: tileH,
          ),
          itemCount: _friends.length,
          itemBuilder: (context, idx) {
            final friend = _friends[idx];
            final signPreview = _plainPreview(friend.bestBio);
            return KomaPressScale(
              haptic: true,
              scaleDown: 0.96,
              onTap: () => _openFriendProfile(friend),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 9,
                  vertical: 7.5,
                ),
                decoration: BoxDecoration(
                  color: c.surfaceSubtle,
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: c.border, width: 0.7),
                ),
                child: Row(
                  children: [
                    KomaAvatar(
                      url: friend.avatar,
                      name: friend.nickname,
                      size: 36,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            friend.nickname,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: c.ink,
                              height: 1.15,
                            ),
                          ),
                          const SizedBox(height: 1.5),
                          Text(
                            '@${friend.handle}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 9.8,
                              color: c.inkMuted,
                              height: 1.15,
                            ),
                          ),
                          if (signPreview.isNotEmpty) ...[
                            const SizedBox(height: 2.5),
                            Text(
                              signPreview,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 9.6,
                                color: c.inkSecondary,
                                height: 1.15,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Color _timelineCategoryColor(KomaColors c, int cat) {
    return switch (cat) {
      5 => c.accent, // 吐槽 / 状态
      4 => c.epBlue, // 点格子进度
      3 => c.mint, // 收藏条目
      1 => c.amber, // 好友 / 小组日常
      6 || 7 => const Color(0xFF9C84DE), // 日志 / 目录
      _ => c.inkMuted,
    };
  }

  String _timelineSummary(BgmTimelineItem item) {
    final subj = item.subject;
    final cleanBody = _plainPreview(item.bodyText);
    if (subj != null) {
      final base = '${item.actionText}《${subj.displayName}》';
      return cleanBody.isNotEmpty ? '$base · $cleanBody' : base;
    }
    if (cleanBody.isNotEmpty) {
      return '${item.actionText}：$cleanBody';
    }
    return item.actionText;
  }

  Widget _buildTimelineTab(
    BuildContext context, {
    required KomaColors c,
    required BgmUser user,
    required bool isSelf,
    required bool isGuestSelf,
  }) {
    if (_loadingCore) {
      return ListView.separated(
        key: const ValueKey('loading_timeline'),
        padding: EdgeInsets.zero,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: 3,
        separatorBuilder: (_, _) => const SizedBox(height: 7),
        itemBuilder: (_, _) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: c.surfaceSubtle,
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: c.border, width: 0.7),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  KomaShimmerBox(width: 58, height: 11, radius: 5),
                  Spacer(),
                  KomaShimmerBox(width: 34, height: 10, radius: 4),
                ],
              ),
              SizedBox(height: 7),
              KomaShimmerBox(width: double.infinity, height: 12, radius: 5),
              SizedBox(height: 5),
              KomaShimmerBox(width: 120, height: 10, radius: 4),
            ],
          ),
        ),
      );
    }

    if (_timeline.isEmpty) {
      return LayoutBuilder(
        key: const ValueKey('empty_timeline'),
        builder: (context, constraints) {
          return SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _timelineError != null
                            ? Icons.cloud_off_rounded
                            : Icons.auto_awesome_outlined,
                        size: 25,
                        color: _timelineError != null
                            ? c.danger
                            : c.inkMuted.withValues(alpha: 0.65),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _timelineError ??
                            (isGuestSelf
                                ? '登录 Bangumi 查看你的时间胶囊动态'
                                : (isSelf
                                    ? '还没有近期公开动态'
                                    : 'TA 最近比较安静，暂时没有公开动态')),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          color: _timelineError != null
                              ? c.danger
                              : c.inkSecondary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (_timelineError != null)
                        KomaTagPill(
                          label: '重新加载',
                          color: c.accentDeep,
                          filled: true,
                          onTap: () => _loadAll(force: true),
                        )
                      else if (isGuestSelf)
                        KomaTagPill(
                          label: '立即登录同步',
                          color: c.accentDeep,
                          filled: true,
                          onTap: () => KomaNav.toAuth(context),
                        )
                      else if (!isSelf)
                        KomaTagPill(
                          label: '发私信打个招呼',
                          color: c.accentDeep,
                          onTap: () => KomaNav.toChatWithUser(context, user),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
    }

    return ListView.separated(
      key: ValueKey('timeline_${user.handle}_${_timeline.length}'),
      padding: EdgeInsets.zero,
      physics: const BouncingScrollPhysics(),
      itemCount: _timeline.length,
      separatorBuilder: (_, _) => const SizedBox(height: 7),
      itemBuilder: (context, idx) {
        final item = _timeline[idx];
        final tone = _timelineCategoryColor(c, item.cat);
        return _ProfileTimelineTile(
          item: item,
          tone: tone,
          onTap: () {
            if (item.subject != null) {
              KomaNav.toSubject(context, item.subject!);
            } else {
              _showTimelineItemSheet(context, item: item, user: user);
            }
          },
          onOpenDetail: () =>
              _showTimelineItemSheet(context, item: item, user: user),
        );
      },
    );
  }

  void _showTasteCompareSheet(BuildContext context, BgmUser friend) {
    final auth = ref.read(authProvider);
    if (!auth.isAuthenticated || auth.user == null) {
      KomaNav.toAuth(context);
      return;
    }
    HapticFeedback.lightImpact();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _FriendTasteCompareSheet(
        me: auth.user!,
        friend: friend,
        friendCollections: _allLoadedCollections,
        friendFriends: _friends,
      ),
    );
  }

  void _showTimelineItemSheet(
    BuildContext context, {
    required BgmTimelineItem item,
    required BgmUser user,
  }) {
    HapticFeedback.lightImpact();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _ProfileTimelineDetailSheet(
        item: item,
        user: user,
        tone: _timelineCategoryColor(KomaColors.of(ctx), item.cat),
      ),
    );
  }

  Future<void> _openUserGroupsSheet(BgmUser user) async {
    HapticFeedback.selectionClick();
    final isSelf = _isViewingSelf;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _ProfileGroupsSheet(
        isSelf: isSelf,
        user: user,
      ),
    );
  }

  Widget _buildCategoryOverviewTab(
    BuildContext context, {
    required KomaColors c,
    required BgmUser user,
  }) {
    final hasExact = user.stats.hasCategoryBreakdown;
    final counts = <BgmSubjectType, int>{};

    if (hasExact) {
      for (final t in _orderedCategories) {
        counts[t] = user.stats.totalForType(t.code);
      }
    } else {
      for (final t in _orderedCategories) {
        counts[t] = 0;
      }
      for (final s in _allLoadedCollections) {
        counts[s.subjectType] = (counts[s.subjectType] ?? 0) + 1;
      }
      if (counts.values.every((v) => v == 0) && user.stats.totalSubjects > 0) {
        counts[BgmSubjectType.anime] = user.stats.totalSubjects;
      }
    }

    final totalTyped = counts.values.fold<int>(0, (a, b) => a + b);

    Widget buildBody({required bool tight}) {
      final rowGap = tight ? 3.0 : 4.2;
      final dividerPad = tight ? 4.0 : 5.5;
      final ctaHeight = tight ? 26.0 : 28.0;

      return Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Text(
                    '全站 5 大品类分布',
                    style: TextStyle(
                      fontSize: 10.6,
                      fontWeight: FontWeight.w700,
                      color: c.inkSecondary,
                      height: 1.1,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    hasExact
                        ? '精确共 ${formatCount(totalTyped)} 项'
                        : '共 ${formatCount(totalTyped)} 项',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: c.inkMuted,
                      height: 1.1,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              SizedBox(height: tight ? 4 : 5),
              // Stacked multi-category Bangumi accent ribbon
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: SizedBox(
                  height: 5.5,
                  child: totalTyped > 0
                      ? Row(
                          children: _orderedCategories.map((t) {
                            final cnt = counts[t] ?? 0;
                            if (cnt <= 0) return const SizedBox.shrink();
                            return Expanded(
                              flex: cnt,
                              child: ColoredBox(
                                color: _categoryColor(c, t),
                              ),
                            );
                          }).toList(),
                        )
                      : ColoredBox(color: c.surfaceSubtle),
                ),
              ),
              SizedBox(height: tight ? 5.5 : 7),
              // 5 compact horizontal breakdown bars
              for (var i = 0; i < _orderedCategories.length; i++)
                Builder(
                  builder: (context) {
                    final t = _orderedCategories[i];
                    final cnt = counts[t] ?? 0;
                    final ratio = totalTyped > 0 ? cnt / totalTyped : 0.0;
                    final pct = (ratio * 100).round();
                    final tone = _categoryColor(c, t);
                    return Padding(
                      padding: EdgeInsets.only(
                        bottom: i < _orderedCategories.length - 1 ? rowGap : 0,
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 6.5,
                            height: 6.5,
                            decoration: BoxDecoration(
                              color: tone,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                          const SizedBox(width: 6.5),
                          SizedBox(
                            width: 38,
                            child: Text(
                              t.label,
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: 10.8,
                                fontWeight: FontWeight.w600,
                                color: c.ink,
                                height: 1.15,
                              ),
                            ),
                          ),
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(999),
                              child: LinearProgressIndicator(
                                value:
                                    cnt > 0 ? ratio.clamp(0.03, 1.0) : 0.0,
                                minHeight: 4.8,
                                backgroundColor: c.surfaceSubtle,
                                valueColor: AlwaysStoppedAnimation(tone),
                              ),
                            ),
                          ),
                          const SizedBox(width: 7),
                          SizedBox(
                            width: 64,
                            child: Text(
                              totalTyped > 0 ? '$cnt · $pct%' : '$cnt',
                              textAlign: TextAlign.right,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: cnt > 0 ? c.inkSecondary : c.inkMuted,
                                height: 1.15,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: EdgeInsets.symmetric(vertical: dividerPad),
                child: Divider(
                  height: 0.65,
                  thickness: 0.65,
                  color: c.border,
                ),
              ),
              // Compact micro-row: 角色收藏 / 人物收藏 / 小组 / 日志
              Row(
                children: [
                  Expanded(
                    child: _MicroArchiveStat(
                      label: '角色收藏',
                      value: user.stats.monoCharacterCount,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: _MicroArchiveStat(
                      label: '人物收藏',
                      value: user.stats.monoPersonCount,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: _MicroArchiveStat(
                      label: '小组',
                      value: user.stats.groupsCount,
                      onTap: () => _openUserGroupsSheet(user),
                    ),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: _MicroArchiveStat(
                      label: '日志',
                      value: user.stats.blogCount,
                    ),
                  ),
                ],
              ),
              SizedBox(height: tight ? 5 : 6),
              // 1-tap Full Analytics CTA fitting cleanly in one viewport
              KomaPressScale(
                haptic: true,
                scaleDown: 0.97,
                onTap: () => showProgrammerAnalyticsSheet(
                  context,
                  user: user,
                  collections: _allLoadedCollections,
                  timeline: _timeline,
                ),
                child: Container(
                  height: ctaHeight,
                  decoration: BoxDecoration(
                    color: c.accentSoft,
                    borderRadius: BorderRadius.circular(9.5),
                    border: Border.all(
                      color: c.accent.withValues(alpha: 0.34),
                      width: 0.75,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.insights_rounded,
                        size: 13,
                        color: c.accentDeep,
                      ),
                      const SizedBox(width: 4.5),
                      Text(
                        '完整数据洞察 →',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: c.accentDeep,
                          height: 1.05,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      );
    }

    return LayoutBuilder(
      key: const ValueKey('tab_categories'),
      builder: (context, constraints) {
        final textScale = MediaQuery.textScalerOf(context).scale(1.0);
        final minUnscrolledH = 186.0 * textScale.clamp(1.0, 1.4);
        if (constraints.maxHeight >= minUnscrolledH) {
          // Fits completely on a single screen with ZERO scroll tendency
          return buildBody(tight: constraints.maxHeight < 215.0);
        }
        // Safety fallback only for abnormally short viewports / large font scales
        return SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          child: buildBody(tight: true),
        );
      },
    );
  }
}

/// Crisp compact 2-column Bento collection card:
/// 44×62 blur-up cover on the left + CN title (max 2 lines) + status badge +
/// personal star rating pill + global Bangumi score & progress on the right.
class _CollectionBentoTile extends StatelessWidget {
  final BgmSubject subject;
  final String statusLabel;
  final Color statusFg;
  final Color statusBg;
  final VoidCallback onTap;

  const _CollectionBentoTile({
    required this.subject,
    required this.statusLabel,
    required this.statusFg,
    required this.statusBg,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final personalRate = subject.interest?.rate ?? 0;
    final epStatus = subject.interest?.epStatus ?? 0;
    final totalEps = subject.eps;
    final globalScore = subject.rating.score;

    final progressText = epStatus > 0
        ? (totalEps > 0 ? '$epStatus/$totalEps' : 'EP$epStatus')
        : (totalEps > 0
            ? '$totalEps${subject.subjectType.epUnit}'
            : subject.subjectType.label);

    return KomaPressScale(
      haptic: true,
      scaleDown: 0.96,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(7.5),
        decoration: BoxDecoration(
          color: c.surfaceSubtle,
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: c.border, width: 0.7),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Hero(
              tag: 'subject_cover_${subject.id}',
              child: Container(
                width: 44,
                height: 62,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: c.border, width: 0.6),
                ),
                clipBehavior: Clip.antiAlias,
                child: BlurUpNetworkImage(
                  url: subject.images.card,
                  width: 44,
                  height: 62,
                  fit: BoxFit.cover,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    subject.displayName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.4,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                      height: 1.2,
                    ),
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Status badge + personal star rating pill (★9)
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4.5,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: statusBg,
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              statusLabel,
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: 9.2,
                                fontWeight: FontWeight.w700,
                                color: statusFg,
                                height: 1.15,
                              ),
                            ),
                          ),
                          if (personalRate > 0) ...[
                            const SizedBox(width: 4),
                            Flexible(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4.5,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: c.accentSoft,
                                  borderRadius: BorderRadius.circular(5),
                                  border: Border.all(
                                    color: c.accent.withValues(alpha: 0.28),
                                    width: 0.55,
                                  ),
                                ),
                                child: Text(
                                  '★$personalRate',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 9.2,
                                    fontWeight: FontWeight.w700,
                                    color: c.accentDeep,
                                    height: 1.15,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3.5),
                      // Global score + compact episode/unit readout
                      Row(
                        children: [
                          if (globalScore > 0) ...[
                            Icon(
                              Icons.star_rounded,
                              size: 10.5,
                              color: c.amber,
                            ),
                            const SizedBox(width: 2),
                            Text(
                              globalScore.toStringAsFixed(1),
                              style: TextStyle(
                                fontSize: 9.8,
                                fontWeight: FontWeight.w700,
                                color: c.inkSecondary,
                                height: 1.1,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ] else
                            Text(
                              '—',
                              style: TextStyle(
                                fontSize: 9.6,
                                color: c.inkMuted,
                                height: 1.1,
                              ),
                            ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              progressText,
                              maxLines: 1,
                              textAlign: TextAlign.right,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 9.2,
                                fontWeight: epStatus > 0
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: epStatus > 0 ? c.epBlue : c.inkMuted,
                                height: 1.1,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MicroArchiveStat extends StatelessWidget {
  final String label;
  final int value;
  final VoidCallback? onTap;

  const _MicroArchiveStat({
    required this.label,
    required this.value,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final box = Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3.5),
      decoration: BoxDecoration(
        color: c.surfaceSubtle,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(
          color: onTap != null ? c.accent.withValues(alpha: 0.28) : c.border,
          width: 0.6,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            formatCount(value),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.2,
              fontWeight: FontWeight.w800,
              color: onTap != null ? c.accentDeep : c.ink,
              height: 1.08,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 1.5),
          Text(
            onTap != null ? '$label ↗' : label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 8.8,
              fontWeight: FontWeight.w600,
              color: c.inkMuted,
              height: 1.08,
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return box;
    return KomaPressScale(haptic: true, scaleDown: 0.94, onTap: onTap, child: box);
  }
}

class _ProfileGroupsSheet extends ConsumerStatefulWidget {
  final bool isSelf;
  final BgmUser user;

  const _ProfileGroupsSheet({required this.isSelf, required this.user});

  @override
  ConsumerState<_ProfileGroupsSheet> createState() => _ProfileGroupsSheetState();
}

class _ProfileGroupsSheetState extends ConsumerState<_ProfileGroupsSheet> {
  List<BgmGroup> _groups = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = ref.read(bangumiApiProvider);
      final list = await api.getGroups(
        mode: widget.isSelf ? 'joined' : 'all',
        sort: 'updated',
        limit: 20,
      );
      if (!mounted) return;
      setState(() {
        _groups = list;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '小组列表加载失败，请重试';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.72,
      ),
      decoration: BoxDecoration(
        color: c.surfaceElevated,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: c.border,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.isSelf
                          ? '我加入的小组'
                          : '${widget.user.nickname} · 热门小组',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: c.ink,
                      ),
                    ),
                  ),
                  KomaTagPill(
                    label: '刷新',
                    color: c.accent,
                    compact: true,
                    onTap: _load,
                  ),
                ],
              ),
            ),
            Divider(height: 0.7, thickness: 0.7, color: c.border),
            Flexible(
              child: _loading
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 36),
                      child: MochiLoadingWidget(size: 56, compact: true),
                    )
                  : _error != null
                      ? Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_error!, style: TextStyle(color: c.inkMuted)),
                              const SizedBox(height: 10),
                              KomaTagPill(
                                label: '重新加载',
                                color: c.accent,
                                onTap: _load,
                              ),
                            ],
                          ),
                        )
                      : _groups.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.all(28),
                              child: Text(
                                '还没有加入小组，去社区逛逛吧',
                                style: TextStyle(color: c.inkMuted),
                              ),
                            )
                          : ListView.separated(
                              shrinkWrap: true,
                              padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
                              itemCount: _groups.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (ctx, idx) {
                                final g = _groups[idx];
                                return KomaCard(
                                  padding: const EdgeInsets.all(10),
                                  radius: 14,
                                  onTap: () {
                                    Navigator.of(context).pop();
                                    KomaNav.toGroup(
                                      context,
                                      g.name,
                                      initialGroup: g,
                                    );
                                  },
                                  child: Row(
                                    children: [
                                      BlurUpNetworkImage(
                                        url: g.icon,
                                        width: 40,
                                        height: 40,
                                        borderRadius: BorderRadius.circular(10),
                                        fallbackIcon: Icons.groups_rounded,
                                      ),
                                      const SizedBox(width: 11),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              g.title.isNotEmpty
                                                  ? g.title
                                                  : g.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w700,
                                                color: c.ink,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              '${formatCount(g.members)} 成员 · ${formatCount(g.topicsCount)} 话题',
                                              style: TextStyle(
                                                fontSize: 11,
                                                color: c.inkMuted,
                                              ),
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
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Whisper-soft blurred top backdrop for own profile when user sets a custom
/// gallery banner, fading seamlessly into `colors.bg` so typography stays crisp.
class _ProfileAmbientBanner extends StatelessWidget {
  final String imagePath;
  final KomaColors colors;

  const _ProfileAmbientBanner({
    required this.imagePath,
    required this.colors,
  });

  @override
  Widget build(BuildContext context) {
    final blurSigma = colors.surfaceStyle == KomaSurfaceStyle.solid ? 6.0 : 10.0;
    return RepaintBoundary(
      child: IgnorePointer(
        child: ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: [
              ImageFiltered(
                imageFilter: ImageFilter.blur(
                  sigmaX: blurSigma,
                  sigmaY: blurSigma,
                  tileMode: TileMode.mirror,
                ),
                child: Image.file(
                  File(imagePath),
                  cacheWidth: 640,
                  fit: BoxFit.cover,
                  alignment: Alignment.center,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    colors.bg.withValues(alpha: colors.isDark ? 0.48 : 0.54),
                    colors.bg.withValues(alpha: colors.isDark ? 0.72 : 0.78),
                    colors.bg.withValues(alpha: 0.95),
                    colors.bg,
                  ],
                  stops: const [0.0, 0.48, 0.84, 1.0],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
    );
  }
}

class _JoinYearPill extends StatelessWidget {
  final int year;
  const _JoinYearPill({required this.year});

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: c.surfaceSubtle,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: c.border, width: 0.6),
      ),
      child: Text(
        '$year年加入',
        style: TextStyle(
          fontSize: 9.6,
          fontWeight: FontWeight.w600,
          color: c.inkMuted,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _CompactIconCircle extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _CompactIconCircle({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return Tooltip(
      message: tooltip,
      child: KomaPressScale(
        haptic: true,
        scaleDown: 0.92,
        onTap: onTap,
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: c.surface,
            shape: BoxShape.circle,
            border: Border.all(color: c.border, width: 0.8),
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: 16.5, color: c.ink),
        ),
      ),
    );
  }
}

class _FrostedActionPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool highlighted;
  final VoidCallback onTap;

  const _FrostedActionPill({
    required this.icon,
    required this.label,
    required this.onTap,
    this.highlighted = false,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return KomaPressScale(
      haptic: true,
      scaleDown: 0.94,
      onTap: onTap,
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(
          color: highlighted ? c.accentSoft : c.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: highlighted
                ? c.accent.withValues(alpha: 0.34)
                : c.border,
            width: 0.8,
          ),
        ),
        alignment: Alignment.center,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 13.5,
              color: highlighted ? c.accentDeep : c.ink,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: highlighted ? c.accentDeep : c.ink,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BioMetaChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  const _BioMetaChip({
    required this.icon,
    required this.label,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: c.surfaceSubtle,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.border, width: 0.7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13.5, color: onTap != null ? c.accentDeep : c.inkMuted),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.8,
                fontWeight: FontWeight.w500,
                color: onTap != null ? c.accentDeep : c.inkSecondary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return pill;
    return KomaPressScale(haptic: true, onTap: onTap, child: pill);
  }
}

enum _CollectionSort {
  updated('更新时间'),
  personalRate('个人评分'),
  globalScore('全站评分');

  final String label;
  const _CollectionSort(this.label);
}

/// Full Bilibili-style filterable & searchable collections browser.
class MyCollectionsScreen extends ConsumerStatefulWidget {
  final String username;
  final String? nickname;

  const MyCollectionsScreen({
    super.key,
    required this.username,
    this.nickname,
  });

  @override
  ConsumerState<MyCollectionsScreen> createState() =>
      _MyCollectionsScreenState();
}

class _MyCollectionsScreenState extends ConsumerState<MyCollectionsScreen> {
  static const _pageSize = 30;

  int? _subjectType; // null => 全部
  int _collectionType = 3; // 默认 在看
  _CollectionSort _sort = _CollectionSort.updated;
  bool _isGrid = true;
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';

  List<BgmSubject> _items = const [];
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _fetchSeq = 0;

  @override
  void initState() {
    super.initState();
    _fetch(reset: true);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetch({bool reset = false}) async {
    int seq;
    if (reset) {
      seq = ++_fetchSeq;
      setState(() {
        _loading = true;
        _loadingMore = false;
        _hasMore = true;
      });
    } else {
      if (_loadingMore || !_hasMore) return;
      seq = _fetchSeq;
      setState(() => _loadingMore = true);
    }

    try {
      final api = ref.read(bangumiApiProvider);
      final auth = ref.read(authProvider);
      final offset = reset ? 0 : _items.length;
      final isSelf = auth.isAuthenticated &&
          auth.user?.handle.toLowerCase() == widget.username.toLowerCase();

      List<BgmSubject> batch;
      if (widget.username == 'guest' && !auth.isAuthenticated) {
        batch = await api.getTrendingSubjects(
          type: _subjectType ?? 2,
          limit: _pageSize,
          offset: offset,
        );
      } else if (isSelf) {
        batch = await api.getMyCollections(
          subjectType: _subjectType,
          collectionType: _collectionType,
          limit: _pageSize,
          offset: offset,
        );
      } else {
        batch = await api.getUserCollections(
          widget.username,
          subjectType: _subjectType,
          collectionType: _collectionType,
          limit: _pageSize,
          offset: offset,
        );
      }

      if (!mounted || seq != _fetchSeq) return;
      setState(() {
        _items = reset ? batch : [..._items, ...batch];
        _hasMore = batch.length >= _pageSize;
        _loading = false;
        _loadingMore = false;
      });
    } catch (_) {
      if (!mounted || seq != _fetchSeq) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _hasMore = false;
      });
    }
  }

  List<BgmSubject> get _filteredAndSorted {
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? List<BgmSubject>.from(_items)
        : _items.where((s) {
            return s.displayName.toLowerCase().contains(q) ||
                s.name.toLowerCase().contains(q) ||
                (s.interest?.comment.toLowerCase().contains(q) ?? false) ||
                (s.interest?.tags.any((t) => t.toLowerCase().contains(q)) ??
                    false);
          }).toList();

    switch (_sort) {
      case _CollectionSort.updated:
        filtered.sort(
          (a, b) =>
              (b.interest?.updatedAt ?? 0).compareTo(a.interest?.updatedAt ?? 0),
        );
      case _CollectionSort.personalRate:
        filtered.sort(
          (a, b) => (b.interest?.rate ?? 0).compareTo(a.interest?.rate ?? 0),
        );
      case _CollectionSort.globalScore:
        filtered.sort((a, b) => b.rating.score.compareTo(a.rating.score));
    }
    return filtered;
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final displayList = _filteredAndSorted;
    final titleName =
        (widget.nickname != null && widget.nickname!.isNotEmpty)
            ? widget.nickname!
            : widget.username;

    return Scaffold(
      backgroundColor: c.bg,
      body: KomaAmbientCanvas(
        child: SafeArea(
          child: Column(
            children: [
              // Top bar
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                child: Row(
                  children: [
                    KomaIconPill(
                      icon: Icons.arrow_back_ios_new_rounded,
                      onTap: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$titleName 的收藏',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          Text(
                            '共 ${displayList.length} 项匹配',
                            style: TextStyle(
                              fontSize: 11,
                              color: c.inkMuted,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    KomaIconPill(
                      icon: _isGrid
                          ? Icons.view_agenda_outlined
                          : Icons.grid_view_rounded,
                      tooltip: _isGrid ? '切换列表视图' : '切换海报网格',
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() => _isGrid = !_isGrid);
                      },
                    ),
                  ],
                ),
              ),

              // Inline search box
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                child: SizedBox(
                  height: 40,
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (v) => setState(() => _query = v),
                    style: TextStyle(fontSize: 13.5, color: c.ink),
                    decoration: InputDecoration(
                      hintText: '筛选番名、原名、标签或短评...',
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        size: 18,
                        color: c.inkMuted,
                      ),
                      suffixIcon: _query.isNotEmpty
                          ? IconButton(
                              icon: Icon(
                                Icons.close_rounded,
                                size: 16,
                                color: c.inkMuted,
                              ),
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() => _query = '');
                              },
                            )
                          : null,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 0,
                      ),
                    ),
                  ),
                ),
              ),

              // Subject Type Filter Pills (全部 / 动画 / 书籍 / 音乐 / 游戏 / 三次元)
              SizedBox(
                height: 32,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  children: [
                    _filterChip(
                      c,
                      label: '全部',
                      selected: _subjectType == null,
                      onTap: () {
                        setState(() => _subjectType = null);
                        _fetch(reset: true);
                      },
                    ),
                    ...BgmSubjectType.values.map(
                      (t) => _filterChip(
                        c,
                        label: t.label,
                        selected: _subjectType == t.code,
                        onTap: () {
                          setState(() => _subjectType = t.code);
                          _fetch(reset: true);
                        },
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),

              // Status tabs (在看/看过/想看/搁置/抛弃) + Sort pills
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            BgmCollectionType.doing,
                            BgmCollectionType.done,
                            BgmCollectionType.wish,
                            BgmCollectionType.onHold,
                            BgmCollectionType.dropped,
                          ].map((st) {
                            final selected = _collectionType == st.code;
                            return Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: KomaPressScale(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  setState(() => _collectionType = st.code);
                                  _fetch(reset: true);
                                },
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 180),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: selected
                                        ? c.accent
                                        : c.surface,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: selected ? c.accent : c.border,
                                      width: 0.7,
                                    ),
                                  ),
                                  child: Text(
                                    st.labelFor(_subjectType ?? 2),
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: selected
                                          ? Colors.white
                                          : c.inkSecondary,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    PopupMenuButton<_CollectionSort>(
                      initialValue: _sort,
                      onSelected: (v) {
                        HapticFeedback.selectionClick();
                        setState(() => _sort = v);
                      },
                      color: c.surfaceElevated,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      itemBuilder: (_) => _CollectionSort.values
                          .map(
                            (s) => PopupMenuItem(
                              value: s,
                              child: Text(
                                s.label,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: s == _sort
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: s == _sort ? c.accentDeep : c.ink,
                                ),
                              ),
                            ),
                          )
                          .toList(),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: c.surface,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: c.border, width: 0.7),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.sort_rounded,
                              size: 14,
                              color: c.inkSecondary,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              _sort.label,
                              style: TextStyle(
                                fontSize: 11.2,
                                fontWeight: FontWeight.w600,
                                color: c.inkSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 10),

              // Main content
              Expanded(
                child: _loading
                    ? const MochiLoadingWidget(label: '正在整理收藏...')
                    : displayList.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.collections_bookmark_outlined,
                                  size: 38,
                                  color: c.inkMuted.withValues(alpha: 0.6),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  '没有找到符合条件的收藏条目',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                          )
                        : RefreshIndicator(
                            color: c.accent,
                            onRefresh: () => _fetch(reset: true),
                            child: _isGrid
                                ? _buildGrid(c, displayList)
                                : _buildList(c, displayList),
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _filterChip(
    KomaColors c, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: KomaTagPill(
        label: label,
        color: selected ? c.accentDeep : null,
        filled: selected,
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
      ),
    );
  }

  Widget _buildGrid(KomaColors c, List<BgmSubject> items) {
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(14, 2, 14, 14),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 12,
              crossAxisSpacing: 10,
              childAspectRatio: 0.57,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, idx) {
                final s = items[idx];
                final rate = s.interest?.rate ?? 0;
                final ep = s.interest?.epStatus ?? 0;
                return KomaPressScale(
                  haptic: true,
                  onTap: () => KomaNav.toSubject(context, s),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: c.border, width: 0.6),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: BlurUpNetworkImage(
                                url: s.images.card,
                                fit: BoxFit.cover,
                              ),
                            ),
                            if (rate > 0 || s.rating.score > 0)
                              Positioned(
                                top: 6,
                                right: 6,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.68),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    rate > 0
                                        ? '★ $rate'
                                        : '★ ${s.rating.score.toStringAsFixed(1)}',
                                    style: TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w700,
                                      color: rate > 0 ? c.accent : c.amber,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            if (ep > 0)
                              Positioned(
                                left: 6,
                                bottom: 6,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: c.epBlue.withValues(alpha: 0.92),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    s.eps > 0 ? '$ep/${s.eps}' : 'EP $ep',
                                    style: const TextStyle(
                                      fontSize: 9.2,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        s.displayName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.8,
                          fontWeight: FontWeight.w600,
                          color: c.ink,
                          height: 1.25,
                        ),
                      ),
                    ],
                  ),
                );
              },
              childCount: items.length,
            ),
          ),
        ),
        if (_hasMore)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 24),
              child: Center(
                child: _loadingMore
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : KomaTagPill(
                        label: '加载更多收藏',
                        color: c.accentDeep,
                        onTap: () => _fetch(reset: false),
                      ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildList(KomaColors c, List<BgmSubject> items) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(14, 2, 14, 24),
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      itemCount: items.length + (_hasMore ? 1 : 0),
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, idx) {
        if (idx >= items.length) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: _loadingMore
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : KomaTagPill(
                      label: '加载更多收藏',
                      color: c.accentDeep,
                      onTap: () => _fetch(reset: false),
                    ),
            ),
          );
        }
        final s = items[idx];
        final rate = s.interest?.rate ?? 0;
        final ep = s.interest?.epStatus ?? 0;
        final comment = s.interest?.comment ?? '';
        final progress = s.eps > 0 ? (ep / s.eps).clamp(0.0, 1.0) : 0.0;

        return KomaCard(
          padding: const EdgeInsets.all(11),
          radius: 16,
          onTap: () => KomaNav.toSubject(context, s),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 68,
                height: 94,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: c.border, width: 0.6),
                ),
                clipBehavior: Clip.antiAlias,
                child: BlurUpNetworkImage(
                  url: s.images.card,
                  width: 68,
                  height: 94,
                  fit: BoxFit.cover,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            s.displayName,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: c.ink,
                              height: 1.25,
                            ),
                          ),
                        ),
                        if (rate > 0) ...[
                          const SizedBox(width: 6),
                          KomaTagPill(
                            label: '★ $rate',
                            color: c.accentDeep,
                            compact: true,
                          ),
                        ],
                      ],
                    ),
                    if (s.subtitleName.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        s.subtitleName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: c.inkMuted),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        KomaScoreBadge(
                          score: s.rating.score,
                          rank: s.rating.rank,
                          compact: true,
                        ),
                        const Spacer(),
                        if (s.interest != null && s.interest!.updatedAt > 0)
                          Text(
                            formatRelativeTime(s.interest!.updatedAt),
                            style: TextStyle(fontSize: 10.5, color: c.inkMuted),
                          ),
                      ],
                    ),
                    if (s.eps > 0) ...[
                      const SizedBox(height: 7),
                      Row(
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(999),
                              child: LinearProgressIndicator(
                                value: progress,
                                minHeight: 4.5,
                                backgroundColor: c.surfaceSubtle,
                                valueColor: AlwaysStoppedAnimation(c.epBlue),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '$ep/${s.eps}${s.subjectType.epUnit}',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: c.epBlue,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (comment.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        '「$comment」',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: c.inkSecondary,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Compact, warm timeline activity tile inside a user's/friend's profile.
class _ProfileTimelineTile extends StatelessWidget {
  final BgmTimelineItem item;
  final Color tone;
  final VoidCallback onTap;
  final VoidCallback onOpenDetail;

  const _ProfileTimelineTile({
    required this.item,
    required this.tone,
    required this.onTap,
    required this.onOpenDetail,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final subject = item.subject;
    final body = item.bodyText.trim();
    final hasMeta = item.reactions.isNotEmpty || item.repliesCount > 0;

    return KomaPressScale(
      haptic: true,
      scaleDown: 0.97,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8.5),
        decoration: BoxDecoration(
          color: c.surfaceSubtle,
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: c.border, width: 0.7),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Top bar: category dot + action + rating + relative time
            Row(
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: tone,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 5.5),
                Flexible(
                  child: Text(
                    item.actionText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.6,
                      fontWeight: FontWeight.w700,
                      color: tone,
                      height: 1.15,
                    ),
                  ),
                ),
                if (item.rate > 0) ...[
                  const SizedBox(width: 5),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1.2,
                    ),
                    decoration: BoxDecoration(
                      color: c.amberSoft,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      '★ ${item.rate}',
                      style: TextStyle(
                        fontSize: 9.2,
                        fontWeight: FontWeight.w800,
                        color: c.amber,
                        height: 1.1,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
                const Spacer(),
                Text(
                  formatRelativeTime(item.createdAt),
                  style: TextStyle(
                    fontSize: 9.8,
                    fontWeight: FontWeight.w500,
                    color: c.inkMuted,
                    height: 1.1,
                  ),
                ),
              ],
            ),

            if (subject != null) ...[
              const SizedBox(height: 6),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: BlurUpNetworkImage(
                      url: subject.images.thumb,
                      width: 30,
                      height: 41,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          subject.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: c.ink,
                            height: 1.2,
                          ),
                        ),
                        if (body.isNotEmpty) ...[
                          const SizedBox(height: 2.5),
                          BBCodeText(
                            body,
                            maxLines: 2,
                            style: TextStyle(
                              fontSize: 10.8,
                              color: c.inkSecondary,
                              height: 1.3,
                            ),
                          ),
                        ] else if (item.episode != null &&
                            item.episode!.displayName.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            item.episode!.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.4,
                              color: c.inkMuted,
                              height: 1.2,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ] else if (body.isNotEmpty || item.extraImages.isNotEmpty) ...[
              const SizedBox(height: 5),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (item.extraImages.isNotEmpty) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: BlurUpNetworkImage(
                        url: item.extraImages.first,
                        width: 30,
                        height: 36,
                        fit: BoxFit.cover,
                        fallbackIcon: Icons.person_outline_rounded,
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  if (body.isNotEmpty)
                    Expanded(
                      child: BBCodeText(
                        body,
                        maxLines: 3,
                        style: TextStyle(
                          fontSize: 11.8,
                          color: c.ink,
                          height: 1.38,
                        ),
                      ),
                    ),
                ],
              ),
            ],

            if (hasMeta) ...[
              const SizedBox(height: 5.5),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onOpenDetail,
                child: Row(
                  children: [
                    if (item.reactions.isNotEmpty)
                      ...item.reactions.take(3).map(
                            (r) => Padding(
                              padding: const EdgeInsets.only(right: 4.5),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5.5,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: c.surface,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: c.border,
                                    width: 0.6,
                                  ),
                                ),
                                child: Text(
                                  '${r.emoji} ${r.count}',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w600,
                                    color: c.inkSecondary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                    const Spacer(),
                    if (item.repliesCount > 0)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.chat_bubble_outline_rounded,
                            size: 11,
                            color: c.inkMuted,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            '${item.repliesCount}',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: c.inkMuted,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Sleek detail sheet for viewing a friend's status/timeline item, its replies,
/// and sending a quick reaction (`贴贴`).
class _ProfileTimelineDetailSheet extends ConsumerStatefulWidget {
  final BgmTimelineItem item;
  final BgmUser user;
  final Color tone;

  const _ProfileTimelineDetailSheet({
    required this.item,
    required this.user,
    required this.tone,
  });

  @override
  ConsumerState<_ProfileTimelineDetailSheet> createState() =>
      _ProfileTimelineDetailSheetState();
}

class _ProfileTimelineDetailSheetState
    extends ConsumerState<_ProfileTimelineDetailSheet> {
  List<BgmComment> _replies = const [];
  bool _loadingReplies = true;
  bool _liking = false;
  bool _liked = false;

  @override
  void initState() {
    super.initState();
    _liked = widget.item.likedByMe;
    _fetchReplies();
  }

  Future<void> _fetchReplies() async {
    try {
      final api = ref.read(bangumiApiProvider);
      final list = await api.getTimelineReplies(widget.item.id);
      if (mounted) {
        setState(() {
          _replies = list;
          _loadingReplies = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingReplies = false);
    }
  }

  Future<void> _quickLike() async {
    final auth = ref.read(authProvider);
    if (!auth.isAuthenticated) {
      KomaNav.toAuth(context);
      return;
    }
    if (_liking || !widget.item.supportsReactions) return;
    HapticFeedback.lightImpact();
    setState(() => _liking = true);
    final api = ref.read(bangumiApiProvider);
    final res = await api.reactToTimelineItem(
      widget.item,
      like: !_liked,
      value: 0,
    );
    if (!mounted) return;
    setState(() {
      _liking = false;
      if (res.ok) _liked = !_liked;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          res.ok
              ? (_liked ? '已给 TA 贴贴 👍' : '已取消贴贴')
              : (res.error ?? '贴贴失败，请稍后再试'),
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final item = widget.item;
    final user = widget.user;

    final panel = Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.72,
      ),
      decoration: BoxDecoration(
        color: c.surfaceStyle == KomaSurfaceStyle.solid
            ? c.surface
            : c.surface.withValues(alpha: c.isDark ? 0.94 : 0.97),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: c.border, width: 0.7)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 10),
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
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
              child: Row(
                children: [
                  KomaAvatar(
                    url: user.avatar,
                    name: user.nickname,
                    size: 36,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          user.nickname,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: c.ink,
                          ),
                        ),
                        Text(
                          '${item.actionText} · ${formatRelativeTime(item.createdAt)}',
                          style: TextStyle(
                            fontSize: 11.2,
                            color: c.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (item.supportsReactions)
                    KomaPressScale(
                      haptic: true,
                      scaleDown: 0.94,
                      onTap: _quickLike,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: _liked ? c.accent : c.accentSoft,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          _liking
                              ? '...'
                              : (_liked ? '👍 已贴贴' : '👍 贴贴'),
                          style: TextStyle(
                            fontSize: 11.2,
                            fontWeight: FontWeight.w700,
                            color: _liked ? Colors.white : c.accentDeep,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Divider(height: 0.7, thickness: 0.7, color: c.border),
            Flexible(
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (item.bodyText.trim().isNotEmpty)
                      BBCodeText(
                        item.bodyText.trim(),
                        style: TextStyle(
                          fontSize: 14,
                          color: c.ink,
                          height: 1.55,
                        ),
                      )
                    else
                      Text(
                        item.actionText,
                        style: TextStyle(fontSize: 13.5, color: c.inkSecondary),
                      ),
                    if (item.subject != null) ...[
                      const SizedBox(height: 12),
                      KomaCard(
                        onTap: () {
                          Navigator.of(context).pop();
                          KomaNav.toSubject(context, item.subject!);
                        },
                        padding: const EdgeInsets.all(10),
                        radius: 14,
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: BlurUpNetworkImage(
                                url: item.subject!.images.thumb,
                                width: 40,
                                height: 54,
                                fit: BoxFit.cover,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.subject!.displayName,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: c.ink,
                                    ),
                                  ),
                                  if (item.rate > 0) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      'TA 给了 ★ ${item.rate} 分',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: c.amber,
                                      ),
                                    ),
                                  ],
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
                    ],
                    const SizedBox(height: 14),
                    Text(
                      '动态回复${_replies.isNotEmpty ? ' (${_replies.length})' : ''}',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: c.inkMuted,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (_loadingReplies)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 10),
                        child: KomaShimmerBox(
                          width: double.infinity,
                          height: 42,
                          radius: 10,
                        ),
                      )
                    else if (_replies.isEmpty)
                      Text(
                        '暂时还没有回复',
                        style: TextStyle(fontSize: 12, color: c.inkMuted),
                      )
                    else
                      ..._replies.map(
                        (r) => Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: c.surfaceSubtle,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: c.border, width: 0.6),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                KomaAvatar(
                                  url: r.user?.avatar ?? '',
                                  name: r.user?.nickname ?? '班友',
                                  size: 26,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              r.user?.nickname ?? '班友',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w700,
                                                color: c.ink,
                                              ),
                                            ),
                                          ),
                                          Text(
                                            formatRelativeTime(r.createdAt),
                                            style: TextStyle(
                                              fontSize: 10,
                                              color: c.inkMuted,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 3),
                                      BBCodeText(
                                        r.content,
                                        style: TextStyle(
                                          fontSize: 12.2,
                                          color: c.inkSecondary,
                                          height: 1.4,
                                        ),
                                      ),
                                    ],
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
          ],
        ),
      ),
    );

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      child: c.surfaceStyle == KomaSurfaceStyle.solid
          ? panel
          : BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
              child: panel,
            ),
    );
  }
}

/// Interactive Taste Compatibility & Mutual Friends sheet (`口味对比 · 共同好友`).
class _FriendTasteCompareSheet extends ConsumerStatefulWidget {
  final BgmUser me;
  final BgmUser friend;
  final List<BgmSubject> friendCollections;
  final List<BgmUser> friendFriends;

  const _FriendTasteCompareSheet({
    required this.me,
    required this.friend,
    required this.friendCollections,
    required this.friendFriends,
  });

  @override
  ConsumerState<_FriendTasteCompareSheet> createState() =>
      _FriendTasteCompareSheetState();
}

class _SharedRatedItem {
  final BgmSubject subject;
  final int myRate;
  final int theirRate;
  const _SharedRatedItem({
    required this.subject,
    required this.myRate,
    required this.theirRate,
  });
  int get diff => (myRate - theirRate).abs();
  int get sum => myRate + theirRate;
}

class _FriendTasteCompareSheetState
    extends ConsumerState<_FriendTasteCompareSheet> {
  bool _loading = true;
  List<BgmUser> _mutualFriends = const [];
  List<BgmSubject> _sharedSubjects = const [];
  List<_SharedRatedItem> _bothLoved = const [];
  List<_SharedRatedItem> _biggestGaps = const [];
  int? _compatibilityPct;
  double _avgDiff = 0.0;

  @override
  void initState() {
    super.initState();
    _compute();
  }

  Future<void> _compute() async {
    final api = ref.read(bangumiApiProvider);
    try {
      final results = await Future.wait<dynamic>([
        api.getUserCollectionsForStats(
          widget.me.handle,
          isSelf: true,
          maxItems: 240,
        ),
        api.getMyFriends(limit: 100),
        widget.friendCollections.length >= 20
            ? Future.value(widget.friendCollections)
            : api.getUserCollectionsForStats(
                widget.friend.handle,
                isSelf: false,
                maxItems: 240,
              ),
        widget.friendFriends.isNotEmpty
            ? Future.value(widget.friendFriends)
            : api.getUserFriends(widget.friend.handle, limit: 100),
      ]);

      final myCols = results[0] as List<BgmSubject>;
      final myFriends = results[1] as List<BgmUser>;
      final theirCols = results[2] as List<BgmSubject>;
      final theirFriends = results[3] as List<BgmUser>;

      // 1. Mutual friends
      final myFriendKeys = <String>{
        for (final f in myFriends) f.handle.toLowerCase(),
      };
      final mutual = theirFriends
          .where(
            (f) =>
                myFriendKeys.contains(f.handle.toLowerCase()) &&
                f.handle.toLowerCase() != widget.me.handle.toLowerCase() &&
                f.handle.toLowerCase() != widget.friend.handle.toLowerCase(),
          )
          .toList();

      // 2. Shared subjects & rating compatibility
      final myById = <int, BgmSubject>{for (final s in myCols) s.id: s};
      final shared = <BgmSubject>[];
      final bothRated = <_SharedRatedItem>[];

      for (final ts in theirCols) {
        final ms = myById[ts.id];
        if (ms == null) continue;
        shared.add(ms);
        final mr = ms.interest?.rate ?? 0;
        final tr = ts.interest?.rate ?? 0;
        if (mr > 0 && tr > 0) {
          bothRated.add(
            _SharedRatedItem(subject: ms, myRate: mr, theirRate: tr),
          );
        }
      }

      int? compat;
      double avgDiff = 0;
      if (bothRated.isNotEmpty) {
        final totalDiff = bothRated.fold<int>(0, (a, e) => a + e.diff);
        avgDiff = totalDiff / bothRated.length;
        compat = (100 - avgDiff * 16.5).round().clamp(18, 99);
      }

      final loved = bothRated
          .where((e) => e.myRate >= 8 && e.theirRate >= 8)
          .toList()
        ..sort((a, b) => b.sum.compareTo(a.sum));

      final gaps = bothRated.where((e) => e.diff >= 2).toList()
        ..sort((a, b) => b.diff.compareTo(a.diff));

      if (!mounted) return;
      setState(() {
        _mutualFriends = mutual;
        _sharedSubjects = shared;
        _bothLoved = loved.take(6).toList();
        _biggestGaps = gaps.take(5).toList();
        _compatibilityPct = compat;
        _avgDiff = avgDiff;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _compatBadge(int pct) {
    if (pct >= 88) return '灵魂同频';
    if (pct >= 76) return '默契班友';
    if (pct >= 62) return '和而不同';
    return '视角互补';
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final panel = Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.82,
      ),
      decoration: BoxDecoration(
        color: c.surfaceStyle == KomaSurfaceStyle.solid
            ? c.surface
            : c.surface.withValues(alpha: c.isDark ? 0.94 : 0.97),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        border: Border(top: BorderSide(color: c.border, width: 0.7)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 10),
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
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
              child: Row(
                children: [
                  KomaAvatar(
                    url: widget.me.avatar,
                    name: widget.me.nickname,
                    size: 32,
                    showBorder: true,
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Icon(
                      Icons.compare_arrows_rounded,
                      size: 16,
                      color: c.accentDeep,
                    ),
                  ),
                  KomaAvatar(
                    url: widget.friend.avatar,
                    name: widget.friend.nickname,
                    size: 32,
                    showBorder: true,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '口味契合 · 共同好友',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: c.ink,
                          ),
                        ),
                        Text(
                          '你与 ${widget.friend.nickname} 的番组共鸣',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: c.inkMuted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 0.7, thickness: 0.7, color: c.border),
            Flexible(
              child: _loading
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 42),
                      child: MochiLoadingWidget(label: '正在比对双方收藏与评分...'),
                    )
                  : SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(18, 14, 18, 22),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Hero Compatibility Score Card
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: c.accentSoft,
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: c.accent.withValues(alpha: 0.28),
                                width: 0.8,
                              ),
                            ),
                            child: Row(
                              children: [
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _compatibilityPct != null
                                          ? '$_compatibilityPct%'
                                          : '—',
                                      style: TextStyle(
                                        fontSize: 30,
                                        fontWeight: FontWeight.w900,
                                        color: c.accentDeep,
                                        height: 1.0,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      _compatibilityPct != null
                                          ? _compatBadge(_compatibilityPct!)
                                          : '共同评分较少',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: c.accentDeep,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '共同收藏 ${_sharedSubjects.length} 部 · 共同好友 ${_mutualFriends.length} 位',
                                        style: TextStyle(
                                          fontSize: 12.2,
                                          fontWeight: FontWeight.w700,
                                          color: c.ink,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        _compatibilityPct != null
                                            ? '双方共同打分条目平均分差 ${_avgDiff.toStringAsFixed(2)} 分'
                                            : '基于近期最多 240 条收藏抽样对比',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: c.inkSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // Mutual Friends
                          if (_mutualFriends.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            Text(
                              '共同好友 (${_mutualFriends.length})',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: c.ink,
                              ),
                            ),
                            const SizedBox(height: 8),
                            SizedBox(
                              height: 66,
                              child: ListView.separated(
                                scrollDirection: Axis.horizontal,
                                physics: const BouncingScrollPhysics(),
                                itemCount: _mutualFriends.length,
                                separatorBuilder: (_, _) =>
                                    const SizedBox(width: 10),
                                itemBuilder: (context, idx) {
                                  final mf = _mutualFriends[idx];
                                  return KomaPressScale(
                                    haptic: true,
                                    onTap: () {
                                      Navigator.of(context).pop();
                                      KomaNav.toUser(
                                        context,
                                        mf.handle,
                                        initialUser: mf,
                                      );
                                    },
                                    child: SizedBox(
                                      width: 54,
                                      child: Column(
                                        children: [
                                          KomaAvatar(
                                            url: mf.avatar,
                                            name: mf.nickname,
                                            size: 40,
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            mf.nickname,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 10.2,
                                              fontWeight: FontWeight.w600,
                                              color: c.inkSecondary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ],

                          // Both Loved
                          if (_bothLoved.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            Text(
                              '共同高分挚爱',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: c.ink,
                              ),
                            ),
                            const SizedBox(height: 8),
                            ..._bothLoved.map(
                              (e) => _buildCompareRow(context, c, e,
                                  highlightGap: false),
                            ),
                          ],

                          // Biggest Rating Gaps
                          if (_biggestGaps.isNotEmpty) ...[
                            const SizedBox(height: 14),
                            Text(
                              '最大评分分歧',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: c.ink,
                              ),
                            ),
                            const SizedBox(height: 8),
                            ..._biggestGaps.map(
                              (e) => _buildCompareRow(context, c, e,
                                  highlightGap: true),
                            ),
                          ],

                          if (_bothLoved.isEmpty &&
                              _biggestGaps.isEmpty &&
                              _sharedSubjects.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            Text(
                              '共同收藏条目 (${_sharedSubjects.length})',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: c.ink,
                              ),
                            ),
                            const SizedBox(height: 8),
                            ..._sharedSubjects.take(8).map(
                                  (s) => Padding(
                                    padding: const EdgeInsets.only(bottom: 7),
                                    child: KomaCard(
                                      onTap: () {
                                        Navigator.of(context).pop();
                                        KomaNav.toSubject(context, s);
                                      },
                                      padding: const EdgeInsets.all(9),
                                      radius: 13,
                                      child: Row(
                                        children: [
                                          ClipRRect(
                                            borderRadius:
                                                BorderRadius.circular(6),
                                            child: BlurUpNetworkImage(
                                              url: s.images.thumb,
                                              width: 32,
                                              height: 44,
                                              fit: BoxFit.cover,
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Text(
                                              s.displayName,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 12.6,
                                                fontWeight: FontWeight.w700,
                                                color: c.ink,
                                              ),
                                            ),
                                          ),
                                          Icon(
                                            Icons.chevron_right_rounded,
                                            size: 16,
                                            color: c.inkMuted,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                          ],
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
      child: c.surfaceStyle == KomaSurfaceStyle.solid
          ? panel
          : BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
              child: panel,
            ),
    );
  }

  Widget _buildCompareRow(
    BuildContext context,
    KomaColors c,
    _SharedRatedItem item, {
    required bool highlightGap,
  }) {
    final s = item.subject;
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: KomaCard(
        onTap: () {
          Navigator.of(context).pop();
          KomaNav.toSubject(context, s);
        },
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        radius: 13,
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: BlurUpNetworkImage(
                url: s.images.thumb,
                width: 30,
                height: 42,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                s.displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.6,
                  fontWeight: FontWeight.w700,
                  color: c.ink,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: highlightGap
                    ? c.danger.withValues(alpha: c.isDark ? 0.18 : 0.1)
                    : c.amberSoft,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '你 ${item.myRate}★ · TA ${item.theirRate}★',
                style: TextStyle(
                  fontSize: 10.4,
                  fontWeight: FontWeight.w800,
                  color: highlightGap ? c.danger : c.amber,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
