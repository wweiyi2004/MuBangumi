import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/bangumi_api.dart';
import '../../core/auth/auth_provider.dart';
import '../../core/models/bangumi_models.dart';
import '../../core/navigation/koma_navigator.dart';
import '../../core/theme/koma_theme.dart';
import '../../core/widgets/koma_brand.dart';
import '../../core/widgets/koma_ui.dart';

/// Native Bangumi 电波提醒 (`/p1/notify` & `/p1/clear-notify`).
class NotifyScreen extends ConsumerStatefulWidget {
  const NotifyScreen({super.key});

  @override
  ConsumerState<NotifyScreen> createState() => _NotifyScreenState();
}

class _NotifyScreenState extends ConsumerState<NotifyScreen> {
  List<BgmNotice> _items = const [];
  bool _loading = true;
  bool _unreadOnly = false;
  bool _clearingAll = false;
  String? _error;
  int _serverUnreadTotal = 0;
  final Set<int> _acceptingIds = {};
  final Set<int> _acceptedIds = {};

  @override
  void initState() {
    super.initState();
    _serverUnreadTotal = ref.read(unreadNotifyCountProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final auth = ref.read(authProvider);
    if (!auth.isAuthenticated) {
      if (mounted) {
        setState(() {
          _items = const [];
          _loading = false;
          _error = null;
        });
      }
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = ref.read(bangumiApiProvider);
      final res = await api.getNotices(
        limit: 40,
        unread: _unreadOnly ? true : null,
      );
      if (!mounted) return;
      setState(() {
        _items = res.items;
        _loading = false;
      });
      final pageUnread = res.items.where((e) => e.unread).length;
      final int unreadCount;
      if (_unreadOnly) {
        unreadCount = res.total > 0 ? res.total : res.items.length;
      } else if (res.total <= res.items.length) {
        unreadCount = pageUnread;
      } else {
        // Page is capped at 40 items; don't shrink a larger server unread total.
        unreadCount =
            pageUnread > _serverUnreadTotal ? pageUnread : _serverUnreadTotal;
      }
      _serverUnreadTotal = unreadCount;
      ref.read(unreadNotifyCountProvider.notifier).setCount(unreadCount);
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '电波信号暂时受阻，请下拉重试';
        });
      }
    }
  }

  Future<void> _markAllRead() async {
    if (_clearingAll) return;
    HapticFeedback.lightImpact();
    setState(() => _clearingAll = true);
    try {
      await ref.read(bangumiApiProvider).clearNotices();
      if (!mounted) return;
      setState(() {
        _clearingAll = false;
        _items = _unreadOnly
            ? const []
            : _items.map((e) => e.copyWith(unread: false)).toList();
      });
      _serverUnreadTotal = 0;
      ref.read(unreadNotifyCountProvider.notifier).setCount(0);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('已将全部电波提醒标记为已读'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _clearingAll = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('操作失败：$e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _markOneRead(BgmNotice notice) async {
    if (!notice.unread) return;
    setState(() {
      _items = _items
          .map((e) => e.id == notice.id ? e.copyWith(unread: false) : e)
          .where((e) => !_unreadOnly || e.unread)
          .toList();
    });
    final pageUnread = _items.where((e) => e.unread).length;
    final decremented = _serverUnreadTotal > 0 ? _serverUnreadTotal - 1 : 0;
    final left = decremented > pageUnread ? decremented : pageUnread;
    _serverUnreadTotal = left;
    ref.read(unreadNotifyCountProvider.notifier).setCount(left);
    try {
      await ref.read(bangumiApiProvider).clearNotices(ids: [notice.id]);
    } catch (_) {}
  }

  Future<void> _acceptFriend(BgmNotice notice) async {
    final sender = notice.sender;
    if (sender == null || _acceptingIds.contains(notice.id)) return;
    HapticFeedback.mediumImpact();
    setState(() => _acceptingIds.add(notice.id));
    try {
      await ref
          .read(bangumiApiProvider)
          .toggleFriend(sender.handle, add: true);
      await _markOneRead(notice);
      if (!mounted) return;
      setState(() {
        _acceptingIds.remove(notice.id);
        _acceptedIds.add(notice.id);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已与 ${sender.nickname} 成为 Bangumi 好友'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _acceptingIds.remove(notice.id));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('添加好友失败：$e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _openNotice(BgmNotice notice) async {
    HapticFeedback.selectionClick();
    _markOneRead(notice);
    switch (notice.targetKind) {
      case BgmNoticeTargetKind.groupTopic:
        if (notice.mainId > 0) {
          await KomaNav.toTopic(
            context,
            notice.mainId,
            'group',
            title: notice.title,
          );
        }
      case BgmNoticeTargetKind.subjectTopic:
        if (notice.mainId > 0) {
          await KomaNav.toTopic(
            context,
            notice.mainId,
            'subject',
            title: notice.title,
          );
        }
      case BgmNoticeTargetKind.character:
        if (notice.mainId > 0) {
          await KomaNav.toCharacter(context, notice.mainId);
        }
      case BgmNoticeTargetKind.person:
        if (notice.mainId > 0) {
          await KomaNav.toPerson(context, notice.mainId);
        }
      case BgmNoticeTargetKind.user:
      case BgmNoticeTargetKind.timeline:
      case BgmNoticeTargetKind.none:
        final sender = notice.sender;
        if (sender != null && sender.handle.isNotEmpty) {
          await KomaNav.toUser(context, sender.handle, initialUser: sender);
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final auth = ref.watch(authProvider);
    final hasUnread = _items.any((e) => e.unread);

    return Scaffold(
      backgroundColor: c.bg,
      body: KomaAmbientCanvas(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              // Clean Header
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                child: Row(
                  children: [
                    KomaIconPill(
                      icon: Icons.arrow_back_ios_new_rounded,
                      tooltip: '返回',
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '电波提醒',
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800,
                                ),
                          ),
                          Text(
                            '回复、提及与好友动态通知',
                            style: TextStyle(fontSize: 11, color: c.inkMuted),
                          ),
                        ],
                      ),
                    ),
                    if (auth.isAuthenticated && hasUnread)
                      KomaTagPill(
                        label: _clearingAll ? '处理中...' : '全部已读',
                        color: c.accentDeep,
                        onTap: _clearingAll ? null : _markAllRead,
                      ),
                  ],
                ),
              ),

              // Filter Strip: 全部 / 仅看未读
              if (auth.isAuthenticated)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
                  child: Row(
                    children: [
                      _FilterChip(
                        label: '全部提醒',
                        active: !_unreadOnly,
                        onTap: () {
                          if (!_unreadOnly) return;
                          HapticFeedback.selectionClick();
                          setState(() => _unreadOnly = false);
                          _load();
                        },
                      ),
                      const SizedBox(width: 8),
                      _FilterChip(
                        label: '仅看未读',
                        active: _unreadOnly,
                        onTap: () {
                          if (_unreadOnly) return;
                          HapticFeedback.selectionClick();
                          setState(() => _unreadOnly = true);
                          _load();
                        },
                      ),
                    ],
                  ),
                ),

              Divider(height: 0.7, thickness: 0.7, color: c.border),

              Expanded(
                child: !auth.isAuthenticated
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.notifications_none_rounded,
                              size: 42,
                              color: c.inkMuted.withValues(alpha: 0.6),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              '登录 Bangumi 后即可接收实时电波提醒',
                              style: TextStyle(
                                fontSize: 13.5,
                                color: c.inkSecondary,
                              ),
                            ),
                            const SizedBox(height: 14),
                            KomaTagPill(
                              label: '立即登录',
                              color: c.accent,
                              filled: true,
                              onTap: () => KomaNav.toAuth(context),
                            ),
                          ],
                        ),
                      )
                    : _loading
                        ? const Center(
                            child: MochiLoadingWidget(label: '正在接收电波信号...'),
                          )
                        : _error != null
                            ? Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      _error!,
                                      style: TextStyle(color: c.inkSecondary),
                                    ),
                                    const SizedBox(height: 12),
                                    KomaTagPill(
                                      label: '重试',
                                      color: c.accent,
                                      filled: true,
                                      onTap: _load,
                                    ),
                                  ],
                                ),
                              )
                            : _items.isEmpty
                                ? RefreshIndicator(
                                    color: c.accent,
                                    onRefresh: _load,
                                    child: ListView(
                                      physics:
                                          const AlwaysScrollableScrollPhysics(),
                                      children: [
                                        SizedBox(
                                          height: MediaQuery.sizeOf(context)
                                                  .height *
                                              0.55,
                                          child: Center(
                                            child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  Icons
                                                      .notifications_paused_outlined,
                                                  size: 40,
                                                  color: c.inkMuted
                                                      .withValues(alpha: 0.55),
                                                ),
                                                const SizedBox(height: 10),
                                                Text(
                                                  _unreadOnly
                                                      ? '太清爽了，暂无未读提醒'
                                                      : '近期还没有新的电波提醒',
                                                  style: TextStyle(
                                                    fontSize: 13.5,
                                                    color: c.inkSecondary,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  )
                                : RefreshIndicator(
                                    color: c.accent,
                                    onRefresh: _load,
                                    child: ListView.separated(
                                      physics: const BouncingScrollPhysics(
                                        parent: AlwaysScrollableScrollPhysics(),
                                      ),
                                      padding: const EdgeInsets.fromLTRB(
                                        16,
                                        12,
                                        16,
                                        32,
                                      ),
                                      itemCount: _items.length,
                                      separatorBuilder: (_, _) =>
                                          const SizedBox(height: 9),
                                      itemBuilder: (context, idx) {
                                        final n = _items[idx];
                                        final sender = n.sender;
                                        final accepted =
                                            _acceptedIds.contains(n.id);
                                        final accepting =
                                            _acceptingIds.contains(n.id);
                                        return KomaCard(
                                          onTap: () => _openNotice(n),
                                          padding: const EdgeInsets.all(12),
                                          radius: 16,
                                          child: Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Stack(
                                                clipBehavior: Clip.none,
                                                children: [
                                                  GestureDetector(
                                                    onTap: sender != null
                                                        ? () => KomaNav.toUser(
                                                              context,
                                                              sender.handle,
                                                              initialUser:
                                                                  sender,
                                                            )
                                                        : null,
                                                    child: KomaAvatar(
                                                      url: sender?.avatar ?? '',
                                                      name: sender?.nickname ??
                                                          'BGM',
                                                      size: 40,
                                                      showBorder: true,
                                                    ),
                                                  ),
                                                  if (n.unread)
                                                    Positioned(
                                                      right: -1,
                                                      top: -1,
                                                      child: Container(
                                                        width: 10,
                                                        height: 10,
                                                        decoration:
                                                            BoxDecoration(
                                                          color: c.accent,
                                                          shape:
                                                              BoxShape.circle,
                                                          border: Border.all(
                                                            color: c.surface,
                                                            width: 1.5,
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                ],
                                              ),
                                              const SizedBox(width: 11),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Row(
                                                      children: [
                                                        Expanded(
                                                          child: Text(
                                                            sender?.nickname ??
                                                                'Bangumi',
                                                            maxLines: 1,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                            style: TextStyle(
                                                              fontSize: 13.4,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w700,
                                                              color: c.ink,
                                                            ),
                                                          ),
                                                        ),
                                                        Text(
                                                          formatRelativeTime(
                                                            n.createdAt,
                                                          ),
                                                          style: TextStyle(
                                                            fontSize: 10.5,
                                                            color: c.inkMuted,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                    const SizedBox(height: 3),
                                                    Text(
                                                      n.actionLabel,
                                                      style: TextStyle(
                                                        fontSize: 12.2,
                                                        color: c.inkSecondary,
                                                        height: 1.35,
                                                      ),
                                                    ),
                                                    if (n.showsTitle) ...[
                                                      const SizedBox(height: 6),
                                                      Container(
                                                        width: double.infinity,
                                                        padding:
                                                            const EdgeInsets
                                                                .symmetric(
                                                          horizontal: 9,
                                                          vertical: 6,
                                                        ),
                                                        decoration:
                                                            BoxDecoration(
                                                          color:
                                                              c.surfaceSubtle,
                                                          borderRadius:
                                                              BorderRadius
                                                                  .circular(9),
                                                          border: Border.all(
                                                            color: c.border,
                                                            width: 0.6,
                                                          ),
                                                        ),
                                                        child: Text(
                                                          n.title,
                                                          maxLines: 2,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: TextStyle(
                                                            fontSize: 11.8,
                                                            fontWeight:
                                                                FontWeight.w600,
                                                            color: c.ink,
                                                            height: 1.35,
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                    if (n.isFriendRequest) ...[
                                                      const SizedBox(height: 8),
                                                      Row(
                                                        children: [
                                                          KomaTagPill(
                                                            label: accepted
                                                                ? '已通过 ✓'
                                                                : (accepting
                                                                    ? '处理中...'
                                                                    : '通过好友请求'),
                                                            color: accepted
                                                                ? c.mint
                                                                : c.accent,
                                                            filled: !accepted,
                                                            onTap: (accepted ||
                                                                    accepting)
                                                                ? null
                                                                : () =>
                                                                    _acceptFriend(
                                                                      n,
                                                                    ),
                                                          ),
                                                        ],
                                                      ),
                                                    ],
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                        );
                                      },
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

class _FilterChip extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _FilterChip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return KomaPressScale(
      scaleDown: 0.94,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5.5),
        decoration: BoxDecoration(
          color: active ? c.accent : c.surfaceSubtle,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: active ? Colors.transparent : c.border,
            width: 0.75,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: active ? FontWeight.w700 : FontWeight.w600,
            color: active ? Colors.white : c.inkSecondary,
          ),
        ),
      ),
    );
  }
}
