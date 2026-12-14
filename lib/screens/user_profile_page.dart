import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/external_link.dart';
import '../core/json_parse.dart';
import '../core/theme/anime_icon.dart';
import '../core/theme/app_tokens.dart';
import '../models/bangumi_models.dart';
import '../models/community_models.dart';
import '../navigation/app_destination.dart';
import '../state/service_providers.dart';
import '../state/session_controller.dart';
import '../state/user_preferences_controller.dart';
import '../widgets/app_ui.dart';
import '../widgets/community_widgets.dart';
import '../widgets/friend_qr_actions.dart';
import '../widgets/profile_home_layout.dart';
import '../widgets/subject_widgets.dart';
import '../widgets/user_biography.dart';
import 'collection_comparison_page.dart';
import 'community_target_navigation.dart';
import '../features/pm/presentation/pm_page.dart';

export '../navigation/app_destination.dart'
    show
        openUserProfile,
        openUserProfileFromCommunity,
        openUserProfileFromBangumi;

class UserProfilePage extends ConsumerStatefulWidget {
  const UserProfilePage({super.key, required this.username, this.seed});

  final String username;
  final BangumiUser? seed;

  @override
  ConsumerState<UserProfilePage> createState() => _UserProfilePageState();
}

class _UserProfilePageState extends ConsumerState<UserProfilePage> {
  late final _community = communityServiceFor(context);
  BangumiUser? _user;
  SubjectType _subjectType = SubjectType.anime;
  CollectionType? _statusFilter = CollectionType.doing;
  Map<CollectionType, int> _counts = const {};
  List<UserCollection> _items = const [];
  List<CommunityTimelineItem> _timeline = const [];
  bool _loadingProfile = true;
  bool _loadingCollections = true;
  bool _loadingTimeline = true;
  String? _timelineNotice;
  String? _timelineError;
  bool _friendBusy = false;
  bool? _isFriend;
  String? _error;
  int _requestId = 0;

  bool get _isSelf {
    final me = ref.read(sessionProvider).user?.username.toLowerCase();
    if (me == null) return false;
    if (me == widget.username.toLowerCase()) return true;
    final loaded = _user?.username.toLowerCase();
    return loaded != null && loaded == me;
  }

  String get _friendUsername {
    final loaded = _user?.username.trim() ?? '';
    return loaded.isNotEmpty ? loaded : widget.username.trim();
  }

  @override
  void initState() {
    super.initState();
    _user = widget.seed;
    Future.microtask(_loadAll);
  }

  Future<void> _loadAll() async {
    await Future.wait([_loadProfile(), _loadCollections(), _loadTimeline()]);
  }

  Future<void> _loadTimeline() async {
    setState(() {
      _loadingTimeline = true;
      _timelineError = null;
    });
    try {
      // P1 user timelines can lag days behind the website.
      final page = await _community.loadFreshTimelinePage(
        CommunityTimelineMode.all,
        username: widget.username,
        refresh: true,
      );
      if (!mounted) return;
      final nickname = _user?.nickname ?? widget.seed?.nickname ?? '';
      final avatarUrl = _user?.avatarUrl ?? widget.seed?.avatarUrl ?? '';
      final owner = widget.username.trim().toLowerCase();
      final items = [
        for (final item in page.items.take(8))
          if (item.user.username.toLowerCase() == owner)
            // Profile timeline rows carry neither nickname nor avatar.
            item.copyWith(
              user: CommunityUser(
                id: item.user.id,
                username: item.user.username,
                nickname: nickname.isNotEmpty ? nickname : item.user.nickname,
                avatarUrl: item.user.avatarUrl.isNotEmpty
                    ? item.user.avatarUrl
                    : avatarUrl,
                joinedAt: item.user.joinedAt,
              ),
            )
          else
            item,
      ];
      setState(() {
        _timeline = items;
        _timelineNotice = page.notice;
        _loadingTimeline = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _timelineError = '动态加载失败，请重试';
        _loadingTimeline = false;
      });
    }
  }

  Future<void> _loadFriendship() async {
    if (_isSelf || !_community.isAuthenticated) {
      if (mounted) setState(() => _isFriend = null);
      return;
    }
    try {
      final isFriend = await _community.isFriend(_friendUsername);
      if (!mounted) return;
      setState(() => _isFriend = isFriend);
    } catch (_) {
      if (!mounted) return;
      setState(() => _isFriend = null);
    }
  }

  Future<void> _toggleFriend() async {
    if (_friendBusy || _isSelf) return;
    if (!_community.isAuthenticated) {
      showAppMessage(context, '请先登录后再加好友');
      return;
    }
    final currentlyFriend = _isFriend == true;
    final confirmed = currentlyFriend
        ? await showConfirmDialog(
            context,
            title: '解除好友',
            content: '确定与 @$_friendUsername 解除好友关系？',
            confirmLabel: '解除',
          )
        : true;
    if (!confirmed || !mounted) return;
    setState(() => _friendBusy = true);
    try {
      final username = _friendUsername;
      if (currentlyFriend) {
        await _community.removeFriend(username);
      } else {
        await _community.addFriend(username);
      }
      if (!mounted) return;
      setState(() {
        _isFriend = !currentlyFriend;
        _friendBusy = false;
      });
      showAppMessage(context, currentlyFriend ? '已解除好友' : '已发送 / 添加好友');
    } catch (error) {
      if (!mounted) return;
      setState(() => _friendBusy = false);
      showAppMessage(context, cleanErrorMessage(error));
    }
  }

  Future<void> _loadProfile() async {
    try {
      final user = await ref.read(bangumiApiProvider).getUser(widget.username);
      if (!mounted) return;
      setState(() {
        _user = user;
        _loadingProfile = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingProfile = false);
      // Keep seed profile if network profile fetch fails.
    }
    // Single friendship lookup, regardless of whether the profile fetch
    // succeeded (previously _loadAll ran a duplicate isFriend request).
    await _loadFriendship();
  }

  Future<void> _loadCollections() async {
    final requestId = ++_requestId;
    final subjectType = _subjectType;
    final status = _statusFilter;
    setState(() {
      _loadingCollections = true;
      _error = null;
    });
    try {
      final api = ref.read(bangumiApiProvider);
      final countsFuture = api.getUserCollectionCounts(
        widget.username,
        subjectType: subjectType,
      );
      final itemsFuture = api.getUserCollections(
        widget.username,
        subjectType: subjectType,
        collectionType: status,
        // Doing lists stay moderate; full browse caps for responsiveness.
        maxItems: status == null ? 80 : 60,
      );
      final results = await Future.wait<Object>([countsFuture, itemsFuture]);
      final counts = results[0] as Map<CollectionType, int>;
      final items = results[1] as List<UserCollection>;
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _counts = counts;
        _items = items;
        _loadingCollections = false;
      });
    } catch (error) {
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _loadingCollections = false;
        _error = cleanErrorMessage(error);
      });
    }
  }

  int get _totalCount =>
      _counts.values.fold<int>(0, (sum, value) => sum + value);

  void _openComparison() {
    if (ref.read(sessionProvider).user == null) {
      showAppMessage(context, '请先登录后再进行收藏对比');
      return;
    }
    pushPage<void>(
      context,
      CollectionComparisonPage(
        targetUsername: widget.username,
        targetDisplayName: _user?.displayName ?? widget.username,
      ),
    );
  }

  void _openCommonFriends() {
    if (ref.read(sessionProvider).user == null) {
      showAppMessage(context, '请先登录后查看共同好友');
      return;
    }
    pushPage<void>(
      context,
      CommonFriendsRoute(
        targetUsername: widget.username,
        targetDisplayName: _user?.displayName ?? widget.username,
      ),
    );
  }

  Future<void> _editLocalNote(String currentNote) async {
    final note = await showTextInputDialog(
      context,
      title: '给 @${widget.username} 添加本地备注',
      initialValue: currentNote,
      hintText: '例如：口味相近、线下活动认识……',
      helperText: '备注只保存在本机，不会上传到 Bangumi',
      confirmLabel: '保存',
      minLines: 2,
      maxLines: 5,
      maxLength: 200,
      trim: false,
      border: const OutlineInputBorder(),
    );
    if (note == null || !mounted) return;
    try {
      await ref
          .read(userPreferencesProvider.notifier)
          .setNote(widget.username, note);
      if (mounted) showAppMessage(context, '本地备注已保存');
    } catch (_) {
      if (mounted) showAppMessage(context, '备注保存失败，请稍后重试');
    }
  }

  Future<void> _toggleLocalBlock(bool blocked) async {
    if (!blocked) {
      final confirmed = await showConfirmDialog(
        context,
        title: '屏蔽 @${widget.username}？',
        content: '该用户在时间线和讨论中的内容将默认折叠。你仍可临时展开查看。',
        confirmLabel: '屏蔽',
      );
      if (!confirmed || !mounted) return;
    }
    try {
      await ref
          .read(userPreferencesProvider.notifier)
          .setBlocked(widget.username, !blocked);
      if (mounted) showAppMessage(context, blocked ? '已取消屏蔽' : '已在本机屏蔽');
    } catch (_) {
      if (mounted) showAppMessage(context, '本地设置保存失败，请稍后重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = _user;
    final scheme = Theme.of(context).colorScheme;
    final preference = ref
        .watch(userPreferencesProvider)
        .preferenceFor(widget.username);
    return Scaffold(
      appBar: AppBar(
        title: Text(_isSelf ? '我的空间' : '好友空间'),
        actions: [
          if (!_isSelf)
            IconButton(
              tooltip: _isFriend == true ? '解除好友' : '加为好友',
              onPressed: (_friendBusy || _loadingProfile)
                  ? null
                  : _toggleFriend,
              icon: _friendBusy
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : AnimeIcon(
                      _isFriend == true
                          ? Icons.person_remove_alt_1_outlined
                          : Icons.person_add_alt_1_outlined,
                    ),
            ),
          IconButton(
            tooltip: _isSelf ? '我的二维码' : '好友二维码',
            onPressed: user == null
                ? null
                : () => _isSelf
                      ? showMyFriendQr(context, user)
                      : showFriendQr(context, user),
            icon: const AnimeIcon(Icons.qr_code_2_rounded),
          ),
          IconButton(
            tooltip: '发短信',
            onPressed: () => openPmPage(context, composeTo: widget.username),
            icon: const AnimeIcon(Icons.mail_outline_rounded),
          ),
          IconButton(
            tooltip: '在 Bangumi 打开',
            onPressed: () => launchExternalLink(
              Uri.parse(
                'https://bgm.tv/user/${Uri.encodeComponent(widget.username)}',
              ),
            ),
            icon: const AnimeIcon(Icons.open_in_new_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadAll,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    PublicSpaceHeader(
                      nickname: user?.displayName ?? widget.username,
                      username: user?.username ?? widget.username,
                      avatarUrl: user?.avatarUrl ?? '',
                      sign: user?.sign ?? '',
                      biography: UserBiography(
                        username: user?.username ?? widget.username,
                      ),
                      loading: _loadingProfile,
                      footer: Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () => pushPage<void>(
                            context,
                            IndexListRoute(
                              username: user?.username ?? widget.username,
                            ),
                          ),
                          icon: const AnimeIcon(Icons.list_alt_rounded),
                          label: const Text('TA 的番剧单'),
                        ),
                      ),
                    ),
                    if (!_isSelf) ...[
                      const SizedBox(height: 10),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (preference.note.isNotEmpty) ...[
                                ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  leading: const AnimeIcon(
                                    Icons.sticky_note_2_outlined,
                                  ),
                                  title: const Text('本地备注'),
                                  subtitle: Text(preference.note),
                                ),
                                const SizedBox(height: 4),
                              ],
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  FilledButton.tonalIcon(
                                    onPressed: _openComparison,
                                    icon: const AnimeIcon(
                                      Icons.compare_arrows_rounded,
                                    ),
                                    label: const Text('口味对比'),
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: _openCommonFriends,
                                    icon: const AnimeIcon(
                                      Icons.people_alt_outlined,
                                    ),
                                    label: const Text('共同好友'),
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: () => pushPage<void>(
                                      context,
                                      BlogListRoute(username: _friendUsername),
                                    ),
                                    icon: const AnimeIcon(
                                      Icons.article_outlined,
                                    ),
                                    label: const Text('日志'),
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: () =>
                                        _editLocalNote(preference.note),
                                    icon: const AnimeIcon(
                                      Icons.edit_note_rounded,
                                    ),
                                    label: Text(
                                      preference.note.isEmpty ? '添加备注' : '修改备注',
                                    ),
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: () =>
                                        _toggleLocalBlock(preference.blocked),
                                    icon: AnimeIcon(
                                      preference.blocked
                                          ? Icons.visibility_outlined
                                          : Icons.block_rounded,
                                    ),
                                    label: Text(
                                      preference.blocked ? '取消屏蔽' : '屏蔽内容',
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    if (_loadingTimeline ||
                        _timeline.isNotEmpty ||
                        _timelineError != null ||
                        _timelineNotice != null) ...[
                      const SizedBox(height: 14),
                      Text(
                        '最近动态',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 8),
                      if (_timelineNotice != null) Text(_timelineNotice!),
                      if (_timelineError != null)
                        Row(
                          children: [
                            Expanded(child: Text(_timelineError!)),
                            TextButton(
                              onPressed: _loadTimeline,
                              child: const Text('重试'),
                            ),
                          ],
                        ),
                      if (_loadingTimeline)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Center(
                            child: SizedBox.square(
                              dimension: 22,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          ),
                        )
                      else
                        for (final item in _timeline.take(6))
                          CommunityTimelineCard(
                            item: item,
                            onOpenTarget: (target) =>
                                openCommunityTimelineTarget(context, target),
                            onOpenSubject: item.progress == null
                                ? null
                                : () => pushPage<void>(
                                    context,
                                    SubjectRoute(
                                      subject: item.progress!.toSubject(),
                                    ),
                                  ),
                          ),
                    ],
                    const SizedBox(height: 14),
                    Text(
                      '${_subjectType.label}收藏概况',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 10),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final type in SubjectType.values) ...[
                            ChoiceChip(
                              avatar: AnimeIcon(
                                subjectTypeIcon(type),
                                size: 16,
                              ),
                              label: Text(type.label),
                              selected: _subjectType == type,
                              onSelected: (_) {
                                if (_subjectType == type) return;
                                setState(() {
                                  _subjectType = type;
                                  _statusFilter = CollectionType.doing;
                                });
                                _loadCollections();
                              },
                            ),
                            const SizedBox(width: 8),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final width = (constraints.maxWidth - 20) / 3;
                        return Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            for (final type in const [
                              CollectionType.doing,
                              CollectionType.done,
                              CollectionType.wish,
                              CollectionType.onHold,
                              CollectionType.dropped,
                            ])
                              _StatCard(
                                width: width,
                                value: _counts[type] ?? 0,
                                label: type.labelFor(_subjectType),
                                selected: _statusFilter == type,
                                onTap: () => _selectStatus(type),
                              ),
                            _StatCard(
                              width: width,
                              value: _totalCount,
                              label: '全部',
                              selected: _statusFilter == null,
                              onTap: () => _selectStatus(null),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _statusFilter == null
                                ? '收藏列表'
                                : _statusFilter!.labelFor(_subjectType),
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                        ),
                        Text(
                          _loadingCollections
                              ? '加载中…'
                              : '${_items.length} 部'
                                    '${_statusFilter != null && (_counts[_statusFilter] ?? 0) > _items.length ? '（预览）' : ''}',
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
                ),
              ),
            ),
            if (_loadingCollections && _items.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null && _items.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: EmptyState(
                    icon: Icons.cloud_off_outlined,
                    title: '收藏加载失败',
                    message: _error!,
                    action: FilledButton.tonalIcon(
                      onPressed: _loadCollections,
                      icon: const AnimeIcon(Icons.refresh_rounded),
                      label: const Text('重试'),
                    ),
                  ),
                ),
              )
            else if (_items.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: EmptyState(
                    icon: Icons.inbox_outlined,
                    title: '这里还是空的',
                    message: '该用户可能没有公开此状态的收藏，或尚未添加作品。',
                  ),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
                sliver: SliverLayoutBuilder(
                  builder: (context, constraints) {
                    final columns = constraints.crossAxisExtent >= 1050
                        ? 3
                        : constraints.crossAxisExtent >= 640
                        ? 2
                        : 1;
                    return SliverGrid(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        mainAxisExtent: subjectTileHeight(context),
                        mainAxisSpacing: 12,
                        crossAxisSpacing: 12,
                      ),
                      delegate: SliverChildBuilderDelegate((context, index) {
                        final collection = _items[index];
                        return SubjectTile(
                          subject: collection.subject,
                          collection: collection,
                          showTypeBadge: false,
                          onTap: () => pushPage<void>(
                            context,
                            SubjectRoute(subject: collection.subject),
                          ),
                        );
                      }, childCount: _items.length),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _selectStatus(CollectionType? type) {
    if (_statusFilter == type) return;
    setState(() => _statusFilter = type);
    _loadCollections();
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.width,
    required this.value,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final double width;
  final int value;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: width,
      child: Material(
        color: selected
            ? scheme.primaryContainer.withValues(alpha: .75)
            : scheme.surfaceContainerHighest,
        borderRadius: AppRadius.medium,
        child: InkWell(
          borderRadius: AppRadius.medium,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
            child: Column(
              children: [
                Text(
                  '$value',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: selected ? scheme.onPrimaryContainer : null,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: selected
                        ? scheme.onPrimaryContainer
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
