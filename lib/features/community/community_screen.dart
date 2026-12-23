import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/bangumi_api.dart';
import '../../core/auth/auth_provider.dart';
import '../../core/models/bangumi_models.dart';
import '../../core/navigation/koma_navigator.dart';
import '../../core/storage/app_database.dart';
import '../../core/theme/koma_theme.dart';
import '../../core/widgets/koma_ui.dart';
import 'chat_room_screen.dart';
import 'group_detail_screen.dart';
import 'topic_detail_screen.dart';

class CommunityScreen extends ConsumerStatefulWidget {
  const CommunityScreen({super.key});

  @override
  ConsumerState<CommunityScreen> createState() => _CommunityScreenState();
}

class _CommunityScreenState extends ConsumerState<CommunityScreen>
    with SingleTickerProviderStateMixin {
  static const List<({String type, String label})> _rakuenFilters = [
    (type: 'all', label: '全部'),
    (type: 'group', label: '小组'),
    (type: 'subject', label: '条目'),
    (type: 'episode', label: '章节'),
    (type: 'character', label: '角色'),
    (type: 'person', label: '人物'),
  ];

  static const List<({String key, String label})> _groupFilters = [
    (key: 'updated', label: '最新讨论'),
    (key: 'members', label: '人气成员'),
    (key: 'topics', label: '最多话题'),
    (key: 'joined', label: '我加入的'),
    (key: 'managed', label: '我管理的'),
  ];

  int _tabIndex = 0; // 0=超展开, 1=小组, 2=私信
  late final AnimationController _tabTransitionCtrl;

  // Tab 1: Rakuen state
  String _rakuenType = 'all';
  List<BgmRakuenTopic> _rakuenTopics = [];
  bool _rakuenLoading = true;
  String? _rakuenError;
  int _rakuenRequestId = 0;

  // Tab 2: Groups state
  final ScrollController _groupsScrollCtrl = ScrollController();
  String _groupFilter = 'updated';
  List<BgmGroup> _groups = [];
  bool _groupsLoading = false;
  bool _groupsLoadingMore = false;
  bool _groupsHasMore = true;
  bool _groupsLoadedOnce = false;
  String? _groupsError;
  int _groupsRequestId = 0;

  // Tab 3: Chat state
  final TextEditingController _chatSearchCtrl = TextEditingController();
  String _chatQuery = '';
  bool _chatSyncedOnce = false;
  bool _chatSyncing = false;

  @override
  void initState() {
    super.initState();
    _tabTransitionCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      value: 1.0,
    );
    _groupsScrollCtrl.addListener(_onGroupsScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _loadRakuen();
      _syncChatsIfNeeded();
    });
  }

  @override
  void dispose() {
    _groupsScrollCtrl.dispose();
    _tabTransitionCtrl.dispose();
    _chatSearchCtrl.dispose();
    super.dispose();
  }

  void _onGroupsScroll() {
    if (_groupsLoading || _groupsLoadingMore || !_groupsHasMore) return;
    if (!_groupsScrollCtrl.hasClients) return;
    if (_groupsScrollCtrl.position.pixels >=
        _groupsScrollCtrl.position.maxScrollExtent - 280) {
      _loadMoreGroups();
    }
  }

  Future<void> _loadRakuen() async {
    final reqId = ++_rakuenRequestId;
    final targetType = _rakuenType;
    final api = ref.read(bangumiApiProvider);
    final db = ref.read(appDatabaseProvider);
    final hasMemoryItems = _rakuenTopics.isNotEmpty;
    setState(() {
      _rakuenLoading = !hasMemoryItems;
      _rakuenError = null;
    });
    if (!hasMemoryItems) {
      api.readCachedRakuenSnapshot(db, type: targetType).then((cached) {
        if (!mounted || reqId != _rakuenRequestId || cached == null) return;
        if (_rakuenTopics.isEmpty) {
          setState(() {
            _rakuenTopics = cached;
            _rakuenLoading = false;
          });
        }
      });
    }
    try {
      final topics = await api.getRakuenTopics(
        type: targetType,
        limit: 40,
        snapshotDb: db,
      );
      if (!mounted || reqId != _rakuenRequestId) return;
      setState(() {
        _rakuenTopics = topics;
        _rakuenLoading = false;
      });
    } catch (_) {
      if (!mounted || reqId != _rakuenRequestId) return;
      setState(() {
        _rakuenLoading = false;
        if (_rakuenTopics.isEmpty) {
          _rakuenError = '超展开暂时连不上，请轻触重试';
        }
      });
    }
  }

  Future<void> _loadGroups() async {
    final reqId = ++_groupsRequestId;
    final auth = ref.read(authProvider);
    final isPersonal = _groupFilter == 'joined' || _groupFilter == 'managed';
    if (isPersonal && !auth.isAuthenticated) {
      setState(() {
        _groups = [];
        _groupsLoading = false;
        _groupsHasMore = false;
        _groupsLoadedOnce = true;
        _groupsError = null;
      });
      return;
    }

    setState(() {
      _groupsLoading = true;
      _groupsHasMore = true;
      _groupsError = null;
    });
    try {
      final api = ref.read(bangumiApiProvider);
      final list = await api.getGroups(
        mode: isPersonal ? _groupFilter : 'all',
        sort: isPersonal ? 'updated' : _groupFilter,
        limit: 20,
        offset: 0,
      );
      if (!mounted || reqId != _groupsRequestId) return;
      setState(() {
        _groups = list;
        _groupsLoading = false;
        _groupsHasMore = list.length >= 20;
        _groupsLoadedOnce = true;
      });
    } catch (_) {
      if (!mounted || reqId != _groupsRequestId) return;
      setState(() {
        _groupsLoading = false;
        _groupsLoadedOnce = true;
        _groupsError = '小组列表加载失败，请轻触重试';
      });
    }
  }

  Future<void> _loadMoreGroups() async {
    if (_groupsLoading || _groupsLoadingMore || !_groupsHasMore) return;
    final reqId = _groupsRequestId;
    final isPersonal = _groupFilter == 'joined' || _groupFilter == 'managed';
    setState(() => _groupsLoadingMore = true);
    try {
      final api = ref.read(bangumiApiProvider);
      final more = await api.getGroups(
        mode: isPersonal ? _groupFilter : 'all',
        sort: isPersonal ? 'updated' : _groupFilter,
        limit: 20,
        offset: _groups.length,
      );
      if (!mounted || reqId != _groupsRequestId) return;
      final existing = _groups.map((g) => g.name).toSet();
      final deduped = more.where((g) => !existing.contains(g.name)).toList();
      setState(() {
        _groups = [..._groups, ...deduped];
        _groupsHasMore = more.length >= 20;
        _groupsLoadingMore = false;
      });
    } catch (_) {
      if (mounted && reqId == _groupsRequestId) {
        setState(() => _groupsLoadingMore = false);
      }
    }
  }

  Future<void> _syncChatsIfNeeded({bool force = false}) async {
    if (_chatSyncedOnce && !force) return;
    final auth = ref.read(authProvider);
    if (!auth.isAuthenticated && !auth.hasPmCookie && !auth.hasWebSession) {
      return;
    }
    _chatSyncedOnce = true;
    if (mounted) setState(() => _chatSyncing = true);
    try {
      final api = ref.read(bangumiApiProvider);
      await ref.read(chatConversationsProvider.notifier).syncFromServer(api);
    } finally {
      if (mounted) setState(() => _chatSyncing = false);
    }
  }

  Future<void> _openChallengeVerifyForPm() async {
    HapticFeedback.lightImpact();
    final ok = await KomaNav.toWebVerify(
      context,
      initialUrl: 'https://bgm.tv/pm',
      title: '完成私信安全验证',
    );
    if (!mounted || !ok) return;
    await _syncChatsIfNeeded(force: true);
  }

  Future<void> _openWebLoginForPm() async {
    HapticFeedback.lightImpact();
    final ok = await KomaNav.toWebVerify(
      context,
      initialUrl: 'https://bgm.tv/login',
      title: '登录主站解锁私信',
    );
    if (!mounted || !ok) return;
    await _syncChatsIfNeeded(force: true);
  }

  void _switchTab(int index) {
    if (_tabIndex == index) return;
    HapticFeedback.selectionClick();
    final motion = KomaColors.of(context).motionLevel;
    setState(() => _tabIndex = index);
    if (motion == KomaMotionLevel.reduced) {
      _tabTransitionCtrl.value = 1.0;
    } else {
      final ms = (220 * motion.scale).round().clamp(90, 240);
      _tabTransitionCtrl.duration = Duration(milliseconds: ms);
      _tabTransitionCtrl.forward(from: 0.0);
    }
    if (index == 1 && !_groupsLoadedOnce) {
      _loadGroups();
    } else if (index == 2) {
      _syncChatsIfNeeded();
    }
  }

  void _openRakuenTopic(BgmRakuenTopic topic) {
    HapticFeedback.selectionClick();
    if (topic.kind == 'group' ||
        topic.kind == 'subject' ||
        topic.kind == 'episode') {
      Navigator.of(context).push(
        komaRoute(
          TopicDetailScreen(
            topicId: topic.id,
            kind: topic.kind,
            initialTitle: topic.title,
          ),
        ),
      );
      return;
    }
    if (topic.kind == 'character' && topic.id > 0) {
      KomaNav.toCharacter(context, topic.id);
      return;
    }
    if (topic.kind == 'person' && topic.id > 0) {
      KomaNav.toPerson(context, topic.id);
      return;
    }
    KomaNav.toSearch(context, initialQuery: topic.title);
  }

  void _openGroup(BgmGroup group) {
    HapticFeedback.selectionClick();
    Navigator.of(context).push(
      komaRoute(
        GroupDetailScreen(
          groupName: group.name,
          initialGroup: group,
        ),
      ),
    );
  }

  void _openChatRoom(BgmChatConversation conv) {
    HapticFeedback.selectionClick();
    ref.read(chatConversationsProvider.notifier).markRead(conv.id);
    Navigator.of(context).push(
      komaRoute(
        ChatRoomScreen(
          peer: conv.peer,
          conversationId: conv.id,
        ),
      ),
    );
  }

  void _openNewChatSheet() {
    HapticFeedback.lightImpact();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _FriendsNewChatSheet(
        onSelectUser: (user) {
          Navigator.of(ctx).pop();
          final conv = ref
              .read(chatConversationsProvider.notifier)
              .openOrCreateConversation(user);
          Navigator.of(context).push(
            komaRoute(
              ChatRoomScreen(
                peer: user,
                conversationId: conv.id,
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildAnimatedTabViewport(KomaColors c, Widget child) {
    return AnimatedBuilder(
      animation: _tabTransitionCtrl,
      builder: (context, inner) {
        if (_tabTransitionCtrl.value >= 0.999) {
          return inner!;
        }
        final t = Curves.easeOutCubic.transform(_tabTransitionCtrl.value);
        final opacity = (0.72 + 0.28 * t).clamp(0.0, 1.0);
        final offsetY =
            c.motionLevel == KomaMotionLevel.reduced ? 0.0 : 5.0 * (1.0 - t);
        return Opacity(
          opacity: opacity,
          child: Transform.translate(
            offset: Offset(0, offsetY),
            child: inner,
          ),
        );
      },
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final auth = ref.watch(authProvider);
    final conversations = ref.watch(chatConversationsProvider);
    final pmSyncStatus = ref.watch(pmSyncStatusProvider);
    final totalUnread =
        conversations.fold<int>(0, (sum, conv) => sum + conv.unreadCount);
    final notifyUnread = ref.watch(unreadNotifyCountProvider);

    ref.listen<AuthState>(authProvider, (prev, next) {
      final pmChanged = prev?.hasPmCookie != next.hasPmCookie;
      final uaChanged = prev?.webUserAgent != next.webUserAgent;
      final handleChanged = prev?.user?.handle != next.user?.handle;
      if (pmChanged ||
          uaChanged ||
          handleChanged ||
          prev?.isAuthenticated != next.isAuthenticated ||
          prev?.hasWebSession != next.hasWebSession) {
        _chatSyncedOnce = false;
        if (!next.hasPmCookie && !next.isAuthenticated) {
          ref.read(pmSyncStatusProvider.notifier).reset();
        } else {
          _syncChatsIfNeeded(force: true);
        }
        if (_groupFilter == 'joined' || _groupFilter == 'managed') {
          _groupsRequestId++;
          _groupsLoadedOnce = false;
          _groups = [];
          _groupsHasMore = true;
          _groupsError = null;
          if (_tabIndex == 1) {
            _loadGroups();
          }
        }
      }
    });

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: KomaAmbientCanvas(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              _buildTopSwitcherBar(c, totalUnread, notifyUnread),
              Expanded(
                child: _buildAnimatedTabViewport(
                  c,
                  IndexedStack(
                    index: _tabIndex,
                    children: [
                      _buildRakuenTab(c),
                      _buildGroupsTab(c, auth),
                      _buildChatListTab(c, auth, conversations, pmSyncStatus),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopSwitcherBar(
    KomaColors c,
    int totalUnread,
    int notifyUnread,
  ) {
    const labels = ['超展开', '小组', '私信'];
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 10),
      child: Row(
        children: [
          Expanded(
            child: KomaGlass(
              radius: 16,
              sigma: 18,
              padding: const EdgeInsets.all(3.5),
              child: SizedBox(
                height: 36,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final segW = constraints.maxWidth / labels.length;
                    return Stack(
                      children: [
                        AnimatedPositioned(
                          duration: const Duration(milliseconds: 240),
                          curve: Curves.easeOutCubic,
                          left: _tabIndex * segW,
                          top: 0,
                          bottom: 0,
                          width: segW,
                          child: Container(
                            decoration: BoxDecoration(
                              color: c.surface,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: c.border, width: 0.65),
                              boxShadow: c.isDark
                                  ? null
                                  : [
                                      BoxShadow(
                                        color:
                                            Colors.black.withValues(alpha: 0.04),
                                        blurRadius: 8,
                                        offset: const Offset(0, 2),
                                      ),
                                    ],
                            ),
                          ),
                        ),
                        Row(
                          children: [
                            for (var i = 0; i < labels.length; i++)
                              Expanded(
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => _switchTab(i),
                                  child: Center(
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        AnimatedDefaultTextStyle(
                                          duration:
                                              const Duration(milliseconds: 180),
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: _tabIndex == i
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                            color: _tabIndex == i
                                                ? c.ink
                                                : c.inkSecondary,
                                          ),
                                          child: Text(labels[i]),
                                        ),
                                        if (i == 2 && totalUnread > 0) ...[
                                          const SizedBox(width: 4.5),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 5,
                                              vertical: 1,
                                            ),
                                            decoration: BoxDecoration(
                                              color: c.accent,
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                            ),
                                            child: Text(
                                              totalUnread > 99
                                                  ? '99+'
                                                  : '$totalUnread',
                                              style: const TextStyle(
                                                fontSize: 9.5,
                                                fontWeight: FontWeight.w700,
                                                color: Colors.white,
                                                fontFeatures: [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Stack(
            clipBehavior: Clip.none,
            children: [
              KomaIconPill(
                icon: notifyUnread > 0
                    ? Icons.notifications_active_rounded
                    : Icons.notifications_none_rounded,
                tooltip: '电波提醒',
                highlighted: notifyUnread > 0,
                onTap: () => KomaNav.toNotify(context),
              ),
              if (notifyUnread > 0)
                Positioned(
                  right: -2,
                  top: -2,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4.5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: c.accent,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: c.bg, width: 1.2),
                    ),
                    child: Text(
                      notifyUnread > 99 ? '99+' : '$notifyUnread',
                      style: const TextStyle(
                        fontSize: 8.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 6),
          if (_tabIndex == 2)
            KomaIconPill(
              icon: Icons.maps_ugc_outlined,
              tooltip: '好友列表 / 新建聊天',
              highlighted: true,
              onTap: _openNewChatSheet,
            )
          else
            KomaIconPill(
              icon: Icons.refresh_rounded,
              tooltip: '刷新',
              onTap: _tabIndex == 0 ? _loadRakuen : _loadGroups,
            ),
        ],
      ),
    );
  }

  // ==================== TAB 1: 超展开 (RAKUEN) ====================

  Widget _buildRakuenTab(KomaColors c) {
    return Column(
      children: [
        SizedBox(
          height: 34,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            itemCount: _rakuenFilters.length,
            separatorBuilder: (_, _) => const SizedBox(width: 7),
            itemBuilder: (context, index) {
              final f = _rakuenFilters[index];
              final selected = _rakuenType == f.type;
              return KomaPressScale(
                onTap: () {
                  if (selected) return;
                  HapticFeedback.selectionClick();
                  setState(() => _rakuenType = f.type);
                  _loadRakuen();
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12.5,
                    vertical: 6,
                  ),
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
                    f.label,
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
        ),
        const SizedBox(height: 8),
        Expanded(child: _buildRakuenList(c)),
      ],
    );
  }

  Widget _buildRakuenList(KomaColors c) {
    if (_rakuenLoading && _rakuenTopics.isEmpty) {
      return const _RakuenSkeletonList();
    }

    if (_rakuenError != null && _rakuenTopics.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 90),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.forum_outlined, size: 34, color: c.inkMuted),
              const SizedBox(height: 10),
              Text(_rakuenError!, style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 12),
              KomaTagPill(label: '重试', color: c.accent, onTap: _loadRakuen),
            ],
          ),
        ),
      );
    }

    return _KomaRefreshBlurOverlay(
      isLoading: _rakuenLoading,
      label: '正在刷新超展开...',
      child: RefreshIndicator(
        color: c.accent,
        backgroundColor: c.surface,
        onRefresh: _loadRakuen,
        child: ListView.separated(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          padding: const EdgeInsets.fromLTRB(0, 2, 0, 110),
          itemCount: _rakuenTopics.length,
          separatorBuilder: (_, _) => Divider(
            height: 0.6,
            thickness: 0.6,
            indent: 70,
            endIndent: 18,
            color: c.border,
          ),
          itemBuilder: (context, index) {
            final topic = _rakuenTopics[index];
            return KomaFadeSlideIn(
              key: ValueKey('rk_${topic.kind}_${topic.id}'),
              index: index < 10 ? index : 0,
              child: _RakuenTopicRow(
                topic: topic,
                onTap: () => _openRakuenTopic(topic),
                onTapSource: () {
                  if (topic.kind == 'group' && topic.sourceSlug.isNotEmpty) {
                    Navigator.of(context).push(
                      komaRoute(GroupDetailScreen(groupName: topic.sourceSlug)),
                    );
                  } else if ((topic.kind == 'subject' ||
                          topic.kind == 'episode') &&
                      topic.sourceId > 0) {
                    KomaNav.toSubjectById(context, topic.sourceId);
                  } else {
                    _openRakuenTopic(topic);
                  }
                },
              ),
            );
          },
        ),
      ),
    );
  }

  // ==================== TAB 2: 小组 (GROUPS) ====================

  Widget _buildGroupsTab(KomaColors c, AuthState auth) {
    final needsLogin = (_groupFilter == 'joined' || _groupFilter == 'managed') &&
        !auth.isAuthenticated;

    return Column(
      children: [
        SizedBox(
          height: 34,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            itemCount: _groupFilters.length,
            separatorBuilder: (_, _) => const SizedBox(width: 7),
            itemBuilder: (context, index) {
              final f = _groupFilters[index];
              final selected = _groupFilter == f.key;
              return KomaPressScale(
                onTap: () {
                  if (selected) return;
                  HapticFeedback.selectionClick();
                  setState(() => _groupFilter = f.key);
                  _loadGroups();
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12.5,
                    vertical: 6,
                  ),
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
                    f.label,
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
        ),
        const SizedBox(height: 10),
        Expanded(
          child: needsLogin
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(28, 0, 28, 100),
                    child: KomaCard(
                      padding: const EdgeInsets.all(22),
                      radius: 20,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.groups_2_outlined,
                            size: 32,
                            color: c.accentDeep,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            '登录后查看我加入的小组',
                            style: Theme.of(context)
                                .textTheme
                                .titleSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '同步你在 Bangumi 加入的全部兴趣小组与讨论动态。',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 16),
                          KomaTagPill(
                            label: '登录 Bangumi',
                            color: c.accent,
                            filled: true,
                            onTap: () => KomaNav.toAuth(context),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              : _buildGroupsGrid(c),
        ),
      ],
    );
  }

  Widget _buildGroupsGrid(KomaColors c) {
    if (_groupsLoading && _groups.isEmpty) {
      return const _GroupsSkeletonGrid();
    }

    if (_groupsError != null && _groups.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 90),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_groupsError!, style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 12),
              KomaTagPill(label: '重试', color: c.accent, onTap: _loadGroups),
            ],
          ),
        ),
      );
    }

    if (_groups.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 90),
          child: Text(
            '暂无小组数据',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      );
    }

    return _KomaRefreshBlurOverlay(
      isLoading: _groupsLoading,
      label: '正在加载小组...',
      child: RefreshIndicator(
        color: c.accent,
        backgroundColor: c.surface,
        onRefresh: _loadGroups,
        child: GridView.builder(
          controller: _groupsScrollCtrl,
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 110),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 11,
            crossAxisSpacing: 11,
            mainAxisExtent: 152,
          ),
          itemCount: _groups.length + (_groupsLoadingMore ? 2 : 0),
          itemBuilder: (context, index) {
            if (index >= _groups.length) {
              return const Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              );
            }
            final group = _groups[index];
            return KomaFadeSlideIn(
              key: ValueKey('grp_${group.id}_${group.name}'),
              index: index < 8 ? index : 0,
              child: _GroupGridCard(
                group: group,
                onTap: () => _openGroup(group),
              ),
            );
          },
        ),
      ),
    );
  }

  // ==================== TAB 3: 私信聊天 (WECHAT / TELEGRAM MINIMALIST) ====================

  Widget _buildChatListTab(
    KomaColors c,
    AuthState auth,
    List<BgmChatConversation> conversations,
    PmFetchResult? pmSyncStatus,
  ) {
    final query = _chatQuery.trim().toLowerCase();
    final filtered = query.isEmpty
        ? conversations
        : conversations.where((conv) {
            return conv.peer.nickname.toLowerCase().contains(query) ||
                conv.peer.handle.toLowerCase().contains(query) ||
                conv.lastMessage.toLowerCase().contains(query);
          }).toList();

    final showInitialShimmer = _chatSyncing &&
        conversations.isEmpty &&
        query.isEmpty &&
        (auth.hasPmCookie || auth.hasWebSession);
    final showSearchAndBanner = conversations.isNotEmpty || query.isNotEmpty;

    return _KomaRefreshBlurOverlay(
      isLoading: _chatSyncing && conversations.isNotEmpty,
      label: '正在同步私信...',
      child: RefreshIndicator(
        color: c.accent,
        backgroundColor: c.surface,
        onRefresh: () => _syncChatsIfNeeded(force: true),
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: [
            if (showSearchAndBanner) ...[
              // Clean minimalist pill search bar
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 2, 18, 10),
                  child: Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 13),
                    decoration: BoxDecoration(
                      color: c.surfaceSubtle,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: c.border, width: 0.7),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.search_rounded, size: 17, color: c.inkMuted),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _chatSearchCtrl,
                            onChanged: (v) => setState(() => _chatQuery = v),
                            style: TextStyle(fontSize: 13.5, color: c.ink),
                            decoration: InputDecoration(
                              isDense: true,
                              filled: false,
                              hintText: '搜索好友或聊天记录',
                              hintStyle: TextStyle(
                                fontSize: 13,
                                color: c.inkMuted,
                              ),
                              border: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              contentPadding: EdgeInsets.zero,
                            ),
                          ),
                        ),
                        if (_chatQuery.isNotEmpty)
                          GestureDetector(
                            onTap: () {
                              _chatSearchCtrl.clear();
                              setState(() => _chatQuery = '');
                            },
                            child: Icon(
                              Icons.cancel_rounded,
                              size: 16,
                              color: c.inkMuted,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),

              // Live Bangumi PM sync & verification status strip
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
                  child: _buildPmStatusBanner(c, auth, pmSyncStatus),
                ),
              ),
            ],

            if (showInitialShimmer)
              const SliverToBoxAdapter(
                child: _ChatListSkeleton(itemCount: 6),
              )
            else if (filtered.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _buildChatEmptyState(c, auth, pmSyncStatus, query),
              )
            else
              SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final conv = filtered[index];
                    final isLast = index == filtered.length - 1;
                    return Column(
                      children: [
                        _MinimalistChatRow(
                          conversation: conv,
                          onTap: () => _openChatRoom(conv),
                        ),
                        if (!isLast)
                          Divider(
                            height: 0.6,
                            thickness: 0.6,
                            indent: 78,
                            endIndent: 18,
                            color: c.border,
                          ),
                      ],
                    );
                  },
                  childCount: filtered.length,
                ),
              ),

            const SliverToBoxAdapter(child: SizedBox(height: 110)),
          ],
        ),
      ),
    );
  }

  Widget _buildChatEmptyState(
    KomaColors c,
    AuthState auth,
    PmFetchResult? pmSyncStatus,
    String query,
  ) {
    if (query.isNotEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 12, 28, 100),
          child: KomaCard(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
            radius: 22,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: c.surfaceSubtle,
                    shape: BoxShape.circle,
                    border: Border.all(color: c.border, width: 0.7),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.search_off_rounded,
                    size: 22,
                    color: c.inkMuted,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  '未找到匹配的聊天记录',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 6),
                Text(
                  '换个昵称、用户名或关键词试试',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 16),
                _EmptyActionPill(
                  label: '清除搜索',
                  icon: Icons.close_rounded,
                  onTap: () {
                    _chatSearchCtrl.clear();
                    setState(() => _chatQuery = '');
                  },
                ),
              ],
            ),
          ),
        ),
      );
    }

    final isGuest = !auth.isAuthenticated && !auth.hasPmCookie;
    final needsChallenge =
        auth.hasPmCookie && (pmSyncStatus?.needsChallenge ?? false);
    final sessionExpired =
        auth.hasPmCookie && (pmSyncStatus?.needsLogin ?? false);
    final needsPmWebBind = !isGuest && (!auth.hasPmCookie || sessionExpired);
    final syncError = pmSyncStatus?.error;
    final hasSyncError = !isGuest &&
        !needsPmWebBind &&
        !needsChallenge &&
        syncError != null &&
        syncError.isNotEmpty;

    final IconData icon;
    final Color badgeBg;
    final Color badgeFg;
    final String title;
    final String subtitle;
    final List<Widget> actions;

    if (isGuest) {
      icon = Icons.mark_chat_unread_outlined;
      badgeBg = c.accentSoft;
      badgeFg = c.accentDeep;
      title = '登录 Bangumi 账号后即可与班友互发私信';
      subtitle = '支持官方网页一键登录或 Access Token，随时同步收件箱并分享条目。';
      actions = [
        _EmptyActionPill(
          label: '立即登录',
          icon: Icons.login_rounded,
          filled: true,
          onTap: () => KomaNav.toAuth(context),
        ),
      ];
    } else if (needsPmWebBind) {
      icon = Icons.language_rounded;
      badgeBg = c.accentSoft;
      badgeFg = c.accentDeep;
      title = '绑定 bgm.tv 主站网页登录即可同步真实私信';
      subtitle = sessionExpired
          ? '主站网页登录态已过期，重新完成一次官方网页登录即可继续同步与收发私信。'
          : '完成一次官方网页登录授权，即可自动拉取站内收件箱并与班友收发私信。';
      actions = [
        _EmptyActionPill(
          label: '网页一键登录',
          icon: Icons.open_in_browser_rounded,
          filled: true,
          onTap: _openWebLoginForPm,
        ),
        _EmptyActionPill(
          label: '查看好友列表',
          icon: Icons.people_outline_rounded,
          onTap: _openNewChatSheet,
        ),
      ];
    } else if (needsChallenge) {
      icon = Icons.verified_user_outlined;
      badgeBg = c.amberSoft;
      badgeFg = c.amber;
      title = '完成一次网页安全核验即可同步私信';
      subtitle = 'Bangumi 主站触发了网页安全检查，验证通过后将自动加载你的站内私信。';
      actions = [
        _EmptyActionPill(
          label: '立即验证',
          icon: Icons.shield_outlined,
          filled: true,
          tone: c.amber,
          onTap: _openChallengeVerifyForPm,
        ),
        _EmptyActionPill(
          label: '刷新收件箱',
          icon: Icons.refresh_rounded,
          onTap: _chatSyncing ? null : () => _syncChatsIfNeeded(force: true),
        ),
      ];
    } else {
      icon = Icons.chat_bubble_outline_rounded;
      badgeBg = c.accentSoft;
      badgeFg = c.accentDeep;
      title = '暂无站内私信记录';
      subtitle = hasSyncError
          ? syncError
          : '与班友的站内私信会在这里自动同步，现在就可以挑选好友开启对话。';
      actions = [
        _EmptyActionPill(
          label: '向好友发私信',
          icon: Icons.maps_ugc_outlined,
          filled: true,
          onTap: _openNewChatSheet,
        ),
        _EmptyActionPill(
          label: _chatSyncing ? '刷新中...' : '刷新收件箱',
          icon: Icons.refresh_rounded,
          isLoading: _chatSyncing,
          onTap: _chatSyncing ? null : () => _syncChatsIfNeeded(force: true),
        ),
      ];
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 100),
        child: KomaCard(
          padding: const EdgeInsets.fromLTRB(24, 26, 24, 24),
          radius: 22,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: badgeBg,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: badgeFg.withValues(alpha: 0.22),
                    width: 0.8,
                  ),
                ),
                alignment: Alignment.center,
                child: Icon(icon, size: 24, color: badgeFg),
              ),
              const SizedBox(height: 14),
              Text(
                title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      height: 1.35,
                    ),
              ),
              const SizedBox(height: 7),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      height: 1.48,
                      color: hasSyncError ? c.amber : c.inkSecondary,
                    ),
              ),
              if (!isGuest && !needsPmWebBind && !needsChallenge && !hasSyncError) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3.5,
                  ),
                  decoration: BoxDecoration(
                    color: c.mintSoft,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: c.mint.withValues(alpha: 0.3),
                      width: 0.65,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.check_circle_outline_rounded,
                          size: 12.5, color: c.mint),
                      const SizedBox(width: 4.5),
                      Text(
                        '已连接 bgm.tv 主站私信',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: c.isDark
                              ? const Color(0xFF9DF0D7)
                              : const Color(0xFF1F745C),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 18),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: actions,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPmStatusBanner(
    KomaColors c,
    AuthState auth,
    PmFetchResult? status,
  ) {
    final needsChallenge = auth.hasPmCookie && (status?.needsChallenge ?? false);
    final needsLogin = !auth.hasPmCookie || (status?.needsLogin ?? false);

    if (needsChallenge) {
      return KomaPressScale(
        scaleDown: 0.99,
        onTap: _openChallengeVerifyForPm,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 8.5, 10, 8.5),
          decoration: BoxDecoration(
            color: c.amberSoft,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: c.amber.withValues(alpha: 0.38),
              width: 0.75,
            ),
          ),
          child: Row(
            children: [
              Icon(
                Icons.verified_user_outlined,
                size: 15.5,
                color: c.amber,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '私信需要完成一次网页安全核验',
                  style: TextStyle(
                    fontSize: 11.8,
                    fontWeight: FontWeight.w700,
                    height: 1.35,
                    color: c.ink,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              KomaTagPill(
                label: '立即验证',
                color: c.amber,
                filled: true,
                compact: true,
                onTap: _openChallengeVerifyForPm,
              ),
            ],
          ),
        ),
      );
    }

    if (needsLogin) {
      return KomaPressScale(
        scaleDown: 0.99,
        onTap: _openWebLoginForPm,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 8.5, 10, 8.5),
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: c.border, width: 0.7),
          ),
          child: Row(
            children: [
              Icon(
                Icons.mark_chat_unread_outlined,
                size: 15.5,
                color: c.accentDeep,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  auth.hasPmCookie && (status?.needsLogin ?? false)
                      ? '主站网页登录态已过期 · 重新登录即可收发真实私信'
                      : '绑定 bgm.tv 主站网页登录即可收发真实私信',
                  style: TextStyle(
                    fontSize: 11.6,
                    height: 1.35,
                    color: c.inkSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              KomaTagPill(
                label: '一键登录',
                color: c.accent,
                filled: true,
                compact: true,
                onTap: _openWebLoginForPm,
              ),
            ],
          ),
        ),
      );
    }

    final hasSyncError = status?.error != null &&
        status!.error!.isNotEmpty &&
        status.conversations.isEmpty;

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 7.5, 8, 7.5),
      decoration: BoxDecoration(
        color: hasSyncError ? c.amberSoft : c.mintSoft,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(
          color: (hasSyncError ? c.amber : c.mint).withValues(alpha: 0.35),
          width: 0.7,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              _chatSyncing
                  ? '正在同步 Bangumi 主站私信...'
                  : (hasSyncError
                      ? status.error!
                      : '✓ 已同步 Bangumi 主站私信'),
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                height: 1.32,
                color: hasSyncError
                    ? c.ink
                    : (c.isDark
                        ? const Color(0xFF9DF0D7)
                        : const Color(0xFF1F745C)),
              ),
            ),
          ),
          const SizedBox(width: 6),
          KomaPressScale(
            haptic: true,
            scaleDown: 0.9,
            onTap: _chatSyncing ? null : () => _syncChatsIfNeeded(force: true),
            child: Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: (hasSyncError ? c.amber : c.mint).withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(9),
              ),
              alignment: Alignment.center,
              child: _chatSyncing
                  ? SizedBox(
                      width: 13,
                      height: 13,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.7,
                        color: hasSyncError ? c.amber : c.mint,
                      ),
                    )
                  : Icon(
                      Icons.refresh_rounded,
                      size: 15.5,
                      color: hasSyncError ? c.amber : c.mint,
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RakuenTopicRow extends StatelessWidget {
  final BgmRakuenTopic topic;
  final VoidCallback onTap;
  final VoidCallback onTapSource;

  const _RakuenTopicRow({
    required this.topic,
    required this.onTap,
    required this.onTapSource,
  });

  Color _kindColor(KomaColors c) {
    return switch (topic.kind) {
      'group' => c.accentDeep,
      'subject' => c.epBlue,
      'episode' => c.mint,
      'character' => c.amber,
      _ => c.inkSecondary,
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final tone = _kindColor(c);
    final isPoster = topic.kind == 'episode' || topic.kind == 'subject';

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12.5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (isPoster && topic.avatar.isNotEmpty)
              BlurUpNetworkImage(
                url: topic.avatar,
                width: 40,
                height: 40,
                borderRadius: BorderRadius.circular(11),
              )
            else
              KomaAvatar(
                url: topic.avatar,
                name: topic.creator?.nickname ?? topic.title,
                size: 40,
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    topic.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.3,
                      fontWeight: FontWeight.w600,
                      height: 1.34,
                      color: c.ink,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: tone.withValues(alpha: c.isDark ? 0.18 : 0.11),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          topic.kindLabel,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: tone,
                          ),
                        ),
                      ),
                      if (topic.sourceTitle.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Flexible(
                          child: GestureDetector(
                            onTap: onTapSource,
                            child: Text(
                              topic.sourceTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: c.inkSecondary,
                              ),
                            ),
                          ),
                        ),
                      ],
                      Text(
                        ' · ',
                        style: TextStyle(fontSize: 11, color: c.inkMuted),
                      ),
                      Text(
                        formatRelativeTime(topic.updatedAt),
                        style: TextStyle(
                          fontSize: 11,
                          color: c.inkMuted,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: topic.replyCount > 0 ? c.surfaceSubtle : Colors.transparent,
                borderRadius: BorderRadius.circular(999),
                border: topic.replyCount > 0
                    ? Border.all(color: c.border, width: 0.65)
                    : null,
              ),
              child: Text(
                '${topic.replyCount}',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: topic.replyCount >= 30 ? c.accentDeep : c.inkSecondary,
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

class _GroupGridCard extends StatelessWidget {
  final BgmGroup group;
  final VoidCallback onTap;

  const _GroupGridCard({required this.group, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final descClean = group.description
        .replaceAll(RegExp(r'\[[^\]]+\]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    return KomaCard(
      onTap: onTap,
      padding: const EdgeInsets.all(13),
      radius: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              BlurUpNetworkImage(
                url: group.icon,
                width: 42,
                height: 42,
                borderRadius: BorderRadius.circular(12),
                fallbackIcon: Icons.groups_rounded,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      group.title.isNotEmpty ? group.title : group.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        height: 1.24,
                        color: c.ink,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Expanded(
            child: Text(
              descClean.isNotEmpty ? descClean : '@${group.name}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.4,
                color: c.inkSecondary,
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Icon(Icons.people_outline_rounded, size: 12.5, color: c.inkMuted),
              const SizedBox(width: 3),
              Text(
                formatCount(group.members),
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: c.inkMuted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 10),
              Icon(
                Icons.chat_bubble_outline_rounded,
                size: 11.5,
                color: c.inkMuted,
              ),
              const SizedBox(width: 3),
              Text(
                formatCount(group.topicsCount),
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: c.inkMuted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const Spacer(),
              if (group.joined)
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: c.mint,
                    shape: BoxShape.circle,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Ultra-clean WeChat / Telegram minimalist conversation row.
class _MinimalistChatRow extends StatelessWidget {
  final BgmChatConversation conversation;
  final VoidCallback onTap;

  const _MinimalistChatRow({
    required this.conversation,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final peer = conversation.peer;
    final hasUnread = conversation.unreadCount > 0;

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11.5),
        child: Row(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                KomaAvatar(
                  url: peer.avatar,
                  name: peer.nickname,
                  size: 48,
                ),
                if (conversation.isOnline)
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: c.mint,
                        shape: BoxShape.circle,
                        border: Border.all(color: c.bg, width: 2),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          peer.nickname.isNotEmpty ? peer.nickname : peer.handle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600,
                            color: c.ink,
                          ),
                        ),
                      ),
                      if (conversation.isSyncedFromPm) ...[
                        const SizedBox(width: 5),
                        Icon(
                          Icons.verified_rounded,
                          size: 13.5,
                          color: c.mint,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3.5),
                  Text(
                    conversation.lastMessage,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: hasUnread ? c.ink : c.inkSecondary,
                      fontWeight:
                          hasUnread ? FontWeight.w500 : FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  formatRelativeTime(conversation.updatedAt),
                  style: TextStyle(
                    fontSize: 11.5,
                    color: hasUnread ? c.accentDeep : c.inkMuted,
                    fontWeight: hasUnread ? FontWeight.w600 : FontWeight.w400,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 5),
                if (hasUnread)
                  Container(
                    constraints: const BoxConstraints(minWidth: 19),
                    height: 19,
                    padding: const EdgeInsets.symmetric(horizontal: 5.5),
                    decoration: BoxDecoration(
                      color: c.accent,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      conversation.unreadCount > 99
                          ? '99+'
                          : '${conversation.unreadCount}',
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  )
                else
                  const SizedBox(height: 19),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _FriendsNewChatSheet extends ConsumerStatefulWidget {
  final ValueChanged<BgmUser> onSelectUser;

  const _FriendsNewChatSheet({required this.onSelectUser});

  @override
  ConsumerState<_FriendsNewChatSheet> createState() =>
      _FriendsNewChatSheetState();
}

class _FriendsNewChatSheetState extends ConsumerState<_FriendsNewChatSheet> {
  final TextEditingController _usernameCtrl = TextEditingController();
  List<BgmUser> _friends = [];
  bool _loadingFriends = true;
  String? _friendsError;
  bool _lookingUp = false;
  BgmUser? _lookedUpUser;
  String? _lookupError;

  @override
  void initState() {
    super.initState();
    _loadFriends();
  }

  @override
  void dispose() {
    _usernameCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadFriends() async {
    final auth = ref.read(authProvider);
    if (!auth.isAuthenticated) {
      setState(() {
        _loadingFriends = false;
        _friendsError = null;
      });
      return;
    }
    setState(() {
      _loadingFriends = true;
      _friendsError = null;
    });
    try {
      final api = ref.read(bangumiApiProvider);
      final list = await api.getMyFriends(limit: 50);
      if (!mounted) return;
      setState(() {
        _friends = list;
        _loadingFriends = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loadingFriends = false;
          _friendsError = '好友列表暂时加载失败，请轻触重试';
        });
      }
    }
  }

  Future<void> _lookupUser() async {
    final handle = _usernameCtrl.text.trim();
    if (handle.isEmpty) return;
    HapticFeedback.lightImpact();
    setState(() {
      _lookingUp = true;
      _lookupError = null;
      _lookedUpUser = null;
    });
    try {
      final api = ref.read(bangumiApiProvider);
      final user = await api.getUserProfile(handle);
      if (!mounted) return;
      setState(() {
        _lookedUpUser = user;
        _lookingUp = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _lookingUp = false;
        _lookupError = '未找到用户 @$handle，请检查用户名或 UID';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final auth = ref.watch(authProvider);
    final h = MediaQuery.of(context).size.height * 0.68;

    return Container(
      height: h,
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        border: Border(top: BorderSide(color: c.border, width: 0.7)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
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
              child: Text(
                '好友列表 / 新建聊天',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      height: 38,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: c.surfaceSubtle,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: c.border, width: 0.7),
                      ),
                      child: TextField(
                        controller: _usernameCtrl,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _lookupUser(),
                        style: TextStyle(fontSize: 13.5, color: c.ink),
                        decoration: InputDecoration(
                          isDense: true,
                          filled: false,
                          hintText: '输入 Bangumi 用户名或 UID...',
                          hintStyle: TextStyle(
                            fontSize: 13,
                            color: c.inkMuted,
                          ),
                          border: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding:
                              const EdgeInsets.symmetric(vertical: 9),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  KomaTagPill(
                    label: _lookingUp ? '查找中' : '查找',
                    color: c.accent,
                    filled: true,
                    onTap: _lookingUp ? null : _lookupUser,
                  ),
                ],
              ),
            ),
            if (_lookupError != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                child: Text(
                  _lookupError!,
                  style: TextStyle(fontSize: 12, color: c.danger),
                ),
              ),
            if (_lookedUpUser != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 2),
                child: KomaCard(
                  onTap: () => widget.onSelectUser(_lookedUpUser!),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  radius: 16,
                  child: Row(
                    children: [
                      KomaAvatar(
                        url: _lookedUpUser!.avatar,
                        name: _lookedUpUser!.nickname,
                        size: 38,
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _lookedUpUser!.nickname,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: c.ink,
                              ),
                            ),
                            Text(
                              '@${_lookedUpUser!.handle}',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: c.inkMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      KomaTagPill(
                        label: '发私信',
                        color: c.accent,
                        compact: true,
                      ),
                    ],
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 6),
              child: Text(
                '我的 Bangumi 好友',
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
            Expanded(
              child: !auth.isAuthenticated
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '登录后即可加载你的全部 Bangumi 好友',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 10),
                          KomaTagPill(
                            label: '登录 Bangumi',
                            color: c.accent,
                            onTap: () {
                              Navigator.of(context).pop();
                              KomaNav.toAuth(context);
                            },
                          ),
                        ],
                      ),
                    )
                  : _loadingFriends
                      ? const _ChatListSkeleton(itemCount: 4, compact: true)
                      : _friendsError != null && _friends.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    _friendsError!,
                                    style: Theme.of(context).textTheme.bodySmall,
                                  ),
                                  const SizedBox(height: 10),
                                  KomaTagPill(
                                    label: '重新加载',
                                    color: c.accent,
                                    onTap: _loadFriends,
                                  ),
                                ],
                              ),
                            )
                          : _friends.isEmpty
                          ? Center(
                              child: Text(
                                '好友列表为空，可在上方直接输入用户名发起聊天',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            )
                          : ListView.separated(
                              physics: const BouncingScrollPhysics(),
                              padding: const EdgeInsets.fromLTRB(18, 2, 18, 18),
                              itemCount: _friends.length,
                              separatorBuilder: (_, _) => Divider(
                                height: 0.6,
                                thickness: 0.6,
                                indent: 52,
                                color: c.border,
                              ),
                              itemBuilder: (context, index) {
                                final f = _friends[index];
                                return InkWell(
                                  onTap: () => widget.onSelectUser(f),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 9.5,
                                    ),
                                    child: Row(
                                      children: [
                                        KomaAvatar(
                                          url: f.avatar,
                                          name: f.nickname,
                                          size: 38,
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                f.nickname,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 14,
                                                  fontWeight: FontWeight.w600,
                                                  color: c.ink,
                                                ),
                                              ),
                                              Text(
                                                f.sign.isNotEmpty
                                                    ? f.sign
                                                    : '@${f.handle}',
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
                                        Icon(
                                          Icons.chat_bubble_outline_rounded,
                                          size: 16,
                                          color: c.inkMuted,
                                        ),
                                      ],
                                    ),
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

class _EmptyActionPill extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final bool filled;
  final bool isLoading;
  final Color? tone;

  const _EmptyActionPill({
    required this.label,
    required this.icon,
    this.onTap,
    this.filled = false,
    this.isLoading = false,
    this.tone,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final accent = tone ?? c.accent;
    final bg = filled ? accent : c.surfaceSubtle;
    final fg = filled ? Colors.white : c.inkSecondary;

    return KomaPressScale(
      onTap: onTap,
      haptic: true,
      scaleDown: 0.95,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
          border: filled
              ? null
              : Border.all(color: c.border, width: 0.75),
          boxShadow: filled && !c.isDark
              ? [
                  BoxShadow(
                    color: accent.withValues(alpha: 0.24),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isLoading)
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 1.7,
                  color: fg,
                ),
              )
            else
              Icon(icon, size: 16, color: fg),
            const SizedBox(width: 6.5),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: filled ? FontWeight.w700 : FontWeight.w600,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Smooth blur + shimmer progress veil while switching filters or refreshing
/// populated community tabs, honoring `KomaSurfaceStyle` & `KomaMotionLevel`.
class _KomaRefreshBlurOverlay extends StatelessWidget {
  final bool isLoading;
  final String label;
  final Widget child;

  const _KomaRefreshBlurOverlay({
    required this.isLoading,
    required this.label,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final ms = (200 * c.motionLevel.scale).round().clamp(60, 220);

    return Stack(
      children: [
        TweenAnimationBuilder<double>(
          tween: Tween<double>(end: isLoading ? 1.0 : 0.0),
          duration: Duration(milliseconds: ms),
          curve: Curves.easeOutCubic,
          builder: (context, t, inner) {
            if (t <= 0.01) return inner!;
            final opacity = (1.0 - 0.30 * t).clamp(0.62, 1.0);
            return Opacity(opacity: opacity, child: inner);
          },
          child: child,
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: AnimatedSwitcher(
              duration: Duration(milliseconds: ms),
              child: isLoading
                  ? Column(
                      key: const ValueKey('refresh_veil_on'),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        LinearProgressIndicator(
                          minHeight: 2,
                          color: c.accent,
                          backgroundColor: c.accentSoft,
                        ),
                        const SizedBox(height: 10),
                        KomaGlass(
                          radius: 999,
                          sigma: 14,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 12,
                                height: 12,
                                child: CircularProgressIndicator(
                                  strokeWidth: 1.7,
                                  color: c.accent,
                                ),
                              ),
                              const SizedBox(width: 7),
                              Text(
                                label,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: c.inkSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    )
                  : const SizedBox.shrink(key: ValueKey('refresh_veil_off')),
            ),
          ),
        ),
      ],
    );
  }
}

class _RakuenSkeletonList extends StatelessWidget {
  const _RakuenSkeletonList();

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return ListView.separated(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(0, 2, 0, 110),
      itemCount: 7,
      separatorBuilder: (_, _) => Divider(
        height: 0.6,
        thickness: 0.6,
        indent: 70,
        endIndent: 18,
        color: c.border,
      ),
      itemBuilder: (context, index) {
        final primaryFactor = index.isEven ? 0.92 : 0.76;
        final secondaryFactor = index.isEven ? 0.62 : 0.52;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const KomaShimmerBox(width: 40, height: 40, radius: 12),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FractionallySizedBox(
                      widthFactor: primaryFactor,
                      child: const KomaShimmerBox(
                        width: double.infinity,
                        height: 14,
                        radius: 6,
                      ),
                    ),
                    const SizedBox(height: 7),
                    FractionallySizedBox(
                      widthFactor: secondaryFactor,
                      child: const KomaShimmerBox(
                        width: double.infinity,
                        height: 12,
                        radius: 6,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Row(
                      children: [
                        KomaShimmerBox(width: 34, height: 16, radius: 6),
                        SizedBox(width: 8),
                        KomaShimmerBox(width: 72, height: 11, radius: 5),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              const KomaShimmerBox(width: 30, height: 22, radius: 999),
            ],
          ),
        );
      },
    );
  }
}

class _GroupsSkeletonGrid extends StatelessWidget {
  const _GroupsSkeletonGrid();

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 110),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 11,
        crossAxisSpacing: 11,
        mainAxisExtent: 152,
      ),
      itemCount: 6,
      itemBuilder: (context, index) {
        return const KomaCard(
          padding: EdgeInsets.all(13),
          radius: 18,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  KomaShimmerBox(width: 42, height: 42, radius: 12),
                  SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FractionallySizedBox(
                          widthFactor: 0.9,
                          child: KomaShimmerBox(
                            width: double.infinity,
                            height: 13,
                            radius: 5,
                          ),
                        ),
                        SizedBox(height: 6),
                        FractionallySizedBox(
                          widthFactor: 0.62,
                          child: KomaShimmerBox(
                            width: double.infinity,
                            height: 11,
                            radius: 5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              SizedBox(height: 11),
              KomaShimmerBox(width: double.infinity, height: 11, radius: 5),
              SizedBox(height: 6),
              FractionallySizedBox(
                widthFactor: 0.68,
                child: KomaShimmerBox(
                  width: double.infinity,
                  height: 11,
                  radius: 5,
                ),
              ),
              Spacer(),
              Row(
                children: [
                  KomaShimmerBox(width: 38, height: 11, radius: 5),
                  SizedBox(width: 10),
                  KomaShimmerBox(width: 34, height: 11, radius: 5),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ChatListSkeleton extends StatelessWidget {
  final int itemCount;
  final bool compact;

  const _ChatListSkeleton({
    this.itemCount = 5,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final avatarSize = compact ? 38.0 : 48.0;
    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        compact ? 18 : 0,
        compact ? 4 : 6,
        compact ? 18 : 0,
        compact ? 16 : 24,
      ),
      itemCount: itemCount,
      separatorBuilder: (_, _) => Divider(
        height: 0.6,
        thickness: 0.6,
        indent: compact ? 52 : 78,
        endIndent: compact ? 0 : 18,
        color: c.border,
      ),
      itemBuilder: (context, index) {
        return Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 0 : 18,
            vertical: compact ? 10 : 12,
          ),
          child: Row(
            children: [
              KomaShimmerBox(
                width: avatarSize,
                height: avatarSize,
                radius: avatarSize / 2,
              ),
              SizedBox(width: compact ? 12 : 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FractionallySizedBox(
                      widthFactor: index.isEven ? 0.52 : 0.42,
                      child: const KomaShimmerBox(
                        width: double.infinity,
                        height: 14,
                        radius: 6,
                      ),
                    ),
                    const SizedBox(height: 7),
                    FractionallySizedBox(
                      widthFactor: index.isEven ? 0.88 : 0.72,
                      child: const KomaShimmerBox(
                        width: double.infinity,
                        height: 11.5,
                        radius: 5,
                      ),
                    ),
                  ],
                ),
              ),
              if (!compact) ...[
                const SizedBox(width: 12),
                const KomaShimmerBox(width: 36, height: 11, radius: 5),
              ],
            ],
          ),
        );
      },
    );
  }
}
