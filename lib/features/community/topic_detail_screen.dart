import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/bangumi_api.dart';
import '../../core/auth/auth_provider.dart';
import '../../core/models/bangumi_models.dart';
import '../../core/navigation/koma_navigator.dart';
import '../../core/theme/koma_theme.dart';
import '../../core/widgets/bangumi_smiles.dart';
import '../../core/widgets/koma_brand.dart';
import '../../core/widgets/koma_ui.dart';
import '../../core/widgets/turnstile_page.dart';
import 'data/draft_repository.dart';

/// Formats a Bangumi topic reply according to Bangumi's 2-level floor rules:
/// - Replying to a top-level floor (`#2`): sends `replyTo = parentPostId` with
///   the raw trimmed text.
/// - Replying to a nested sub-reply (`#2-1`, 盖楼): Bangumi only supports 2
///   levels, so `replyTo` MUST still be the top-level floor's `parentPostId`
///   (never the sub-reply's own ID!), while the text is prefixed with a
///   standard `[quote][b]Author[/b] 说: snippet[/quote]\n` block.
({int? replyTo, String content}) buildTopicReplyPayload({
  required String content,
  required int? parentPostId,
  bool isSubReply = false,
  String? quotedAuthor,
  String? quotedSnippet,
}) {
  final trimmed = content.trim();
  final resolvedReplyTo =
      (parentPostId != null && parentPostId > 0) ? parentPostId : null;
  if (!isSubReply || trimmed.isEmpty) {
    return (replyTo: resolvedReplyTo, content: trimmed);
  }
  final author = (quotedAuthor ?? '').trim();
  final snippet = (quotedSnippet ?? '')
      .replaceAll(RegExp(r'\[quote\].*?\[/quote\]', dotAll: true), '')
      .replaceAll(RegExp(r'\[[^\]]+\]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final clipped =
      snippet.length > 60 ? '${snippet.substring(0, 60)}…' : snippet;
  final quoteHeader = author.isNotEmpty ? '[b]$author[/b] 说: ' : '';
  final quoteBody = clipped.isNotEmpty ? clipped : '…';
  final formatted = '[quote]$quoteHeader$quoteBody[/quote]\n$trimmed';
  return (replyTo: resolvedReplyTo, content: formatted);
}

class TopicDetailScreen extends ConsumerStatefulWidget {
  final int topicId;
  final String kind;
  final String? initialTitle;

  const TopicDetailScreen({
    super.key,
    required this.topicId,
    required this.kind,
    this.initialTitle,
  });

  @override
  ConsumerState<TopicDetailScreen> createState() => _TopicDetailScreenState();
}

class _TopicDetailScreenState extends ConsumerState<TopicDetailScreen> {
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _replyController = TextEditingController();
  final FocusNode _replyFocus = FocusNode();

  BgmTopicDetail? _topic;
  List<BgmComment> _replies = [];
  bool _isLoading = true;
  String? _error;

  bool _reverseOrder = false;
  bool _onlyOp = false;

  // Optimistic reactions & liked tracking (per postId -> set of reaction values)
  final Map<int, Set<int>> _likedReactionsByPost = {};
  final Map<int, List<BgmReaction>> _reactionOverrides = {};

  // Quote target & composer state for sticky reply bar
  _QuoteTarget? _quoteTarget;
  int? _replyToPostId;
  bool _showSmilePicker = false;
  bool _isSending = false;
  Timer? _draftSaveTimer;
  bool _draftDirty = false;
  late final DraftRepository _draftRepo;
  String _cachedDraftAccountKey = '';
  String _cachedDraftKey = '';

  String get _draftAccountKey {
    final u = ref.read(authProvider).user;
    if (u == null) return 'guest';
    return u.handle.isNotEmpty ? u.handle : '${u.id}';
  }

  String get _draftKey => DraftRepository.communityKey(
        _draftAccountKey,
        ['topic_reply', widget.kind, widget.topicId],
      );

  @override
  void initState() {
    super.initState();
    _draftRepo = ref.read(draftRepositoryProvider);
    _cachedDraftAccountKey = _draftAccountKey;
    _cachedDraftKey = _draftKey;
    _load();
    _restoreDraft();
  }

  @override
  void dispose() {
    _draftSaveTimer?.cancel();
    if (_draftDirty && _cachedDraftKey.isNotEmpty) {
      final text = _replyController.text;
      unawaited(
        _draftRepo.save(
          draftKey: _cachedDraftKey,
          accountKey: _cachedDraftAccountKey,
          kind: 'topic_reply',
          body: text,
        ),
      );
    }
    _scrollController.dispose();
    _replyController.dispose();
    _replyFocus.dispose();
    super.dispose();
  }

  Future<void> _restoreDraft() async {
    try {
      final draft = await _draftRepo.load(_cachedDraftKey);
      if (!mounted || draft == null || draft.body.trim().isEmpty) return;
      if (_replyController.text.isEmpty) {
        _replyController.text = draft.body;
        setState(() {});
      }
    } catch (_) {}
  }

  void _scheduleDraftSave() {
    _draftDirty = true;
    _cachedDraftAccountKey = _draftAccountKey;
    _cachedDraftKey = _draftKey;
    _draftSaveTimer?.cancel();
    _draftSaveTimer = Timer(const Duration(milliseconds: 450), () {
      if (!mounted) return;
      _draftDirty = false;
      final text = _replyController.text;
      unawaited(
        _draftRepo.save(
          draftKey: _cachedDraftKey,
          accountKey: _cachedDraftAccountKey,
          kind: 'topic_reply',
          body: text,
        ),
      );
    });
  }

  Future<void> _load({bool refresh = false}) async {
    if (!refresh) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }
    try {
      final api = ref.read(bangumiApiProvider);
      if (widget.kind == 'episode') {
        final comments = await api.getEpisodeComments(widget.topicId);
        if (!mounted) return;
        setState(() {
          _topic = BgmTopicDetail(
            id: widget.topicId,
            kind: 'episode',
            title: widget.initialTitle ?? '章节讨论 #${widget.topicId}',
            sourceTitle: '章节吐槽箱',
            createdAt: comments.isNotEmpty ? comments.first.createdAt : 0,
            content: '',
            replies: comments,
          );
          _replies = comments;
          _isLoading = false;
          _error = null;
        });
      } else {
        final detail = await api.getTopicDetail(widget.topicId, widget.kind);
        if (!mounted) return;
        setState(() {
          _topic = detail;
          _replies = detail.replies;
          _isLoading = false;
          _error = null;
        });
      }
    } catch (_) {
      if (!mounted) return;
      if (!refresh) {
        setState(() {
          _isLoading = false;
          _error = '帖子内容加载失败，请轻触重试';
        });
      }
    }
  }

  Future<void> _likePost(BgmComment post, {int value = 79}) async {
    if (widget.kind == 'episode') {
      _showToast('章节吐槽暂不支持贴贴');
      return;
    }
    final auth = ref.read(authProvider);
    HapticFeedback.lightImpact();

    final prevOverride = _reactionOverrides[post.id];
    final prevList = List<BgmReaction>.from(prevOverride ?? post.reactions);
    final baseList = List<BgmReaction>.from(prevList);
    final likedSet = _likedReactionsByPost.putIfAbsent(post.id, () => <int>{});
    final alreadyLiked = likedSet.contains(value);
    final idx = baseList.indexWhere((r) => r.value == value);

    if (alreadyLiked) {
      likedSet.remove(value);
      if (idx >= 0) {
        final old = baseList[idx];
        if (old.count <= 1) {
          baseList.removeAt(idx);
        } else {
          baseList[idx] = BgmReaction(
            value: old.value,
            count: old.count - 1,
            usernames: old.usernames,
          );
        }
      }
    } else {
      likedSet.add(value);
      if (idx >= 0) {
        final old = baseList[idx];
        baseList[idx] = BgmReaction(
          value: old.value,
          count: old.count + 1,
          usernames: old.usernames,
        );
      } else {
        baseList.add(BgmReaction(value: value, count: 1));
      }
    }

    setState(() {
      _reactionOverrides[post.id] = baseList;
    });

    if (!auth.isAuthenticated) {
      _showToast('已贴贴 · 登录后同步至 Bangumi');
      return;
    }

    try {
      final api = ref.read(bangumiApiProvider);
      await api.likeTopicPost(post.id, widget.kind, value: value);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        if (prevOverride != null) {
          _reactionOverrides[post.id] = prevList;
        } else {
          _reactionOverrides.remove(post.id);
        }
        final curSet = _likedReactionsByPost.putIfAbsent(post.id, () => <int>{});
        if (alreadyLiked) {
          curSet.add(value);
        } else {
          curSet.remove(value);
        }
      });
      _showToast('贴贴同步失败，已恢复原状态');
    }
  }

  void _selectQuote({
    required String floorLabel,
    required BgmComment comment,
    required int parentIndex,
    int? parentPostId,
    bool isSubReply = false,
  }) {
    HapticFeedback.selectionClick();
    final name = comment.user?.nickname.isNotEmpty == true
        ? comment.user!.nickname
        : '班友';
    final snippet = comment.content
        .replaceAll(RegExp(r'\[quote\].*?\[/quote\]', dotAll: true), '')
        .replaceAll(RegExp(r'\[[^\]]+\]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    // Bangumi 2-level nesting: sub-replies MUST send the top-level parent floor ID
    // as `replyTo`, never the sub-reply's own ID.
    final effectiveParentId = parentPostId ?? comment.id;
    setState(() {
      _replyToPostId = effectiveParentId > 0 ? effectiveParentId : null;
      _quoteTarget = _QuoteTarget(
        floorLabel: floorLabel,
        authorName: name,
        snippet: snippet.length > 60 ? '${snippet.substring(0, 60)}…' : snippet,
        parentIndex: parentIndex,
        parentPostId: effectiveParentId,
        isSubReply: isSubReply,
      );
    });
    _replyFocus.requestFocus();
  }

  bool _isMyPost(BgmComment post) {
    if (widget.kind == 'episode' || post.id <= 0) return false;
    final me = ref.read(authProvider).user;
    final author = post.user;
    if (me == null || author == null) return false;
    if (me.id > 0 && author.id > 0 && me.id == author.id) return true;
    return me.handle.isNotEmpty &&
        author.handle.isNotEmpty &&
        me.handle.toLowerCase() == author.handle.toLowerCase();
  }

  Future<void> _editOwnPost(BgmComment post) async {
    final updated = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _EditPostSheet(initialContent: post.content),
    );
    if (updated == null || updated.isEmpty || updated == post.content.trim()) {
      return;
    }
    final res = await ref.read(bangumiApiProvider).editTopicPost(
          postId: post.id,
          kind: widget.kind,
          content: updated,
        );
    if (!mounted) return;
    if (res.ok) {
      _showToast('回复已更新');
      await _load(refresh: true);
    } else {
      _showToast(res.error ?? '编辑失败');
    }
  }

  Future<void> _deleteOwnPost(BgmComment post) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除这条回复？'),
        content: const Text('删除后该楼层内容将被清空，无法撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final res = await ref.read(bangumiApiProvider).deleteTopicPost(
          postId: post.id,
          kind: widget.kind,
        );
    if (!mounted) return;
    if (res.ok) {
      _showToast('回复已删除');
      await _load(refresh: true);
    } else {
      _showToast(res.error ?? '删除失败');
    }
  }

  void _insertSmile(String token) {
    final text = _replyController.text;
    final sel = _replyController.selection;
    final start = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
    final end = sel.isValid ? sel.end.clamp(0, text.length) : text.length;
    final next = text.replaceRange(start, end, token);
    _replyController.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + token.length),
    );
    setState(() {});
  }

  String get _classicTopicUrl => switch (widget.kind) {
        'subject' => 'https://bgm.tv/subject/topic/${widget.topicId}',
        'episode' => 'https://bgm.tv/ep/${widget.topicId}',
        _ => 'https://bgm.tv/group/topic/${widget.topicId}',
      };

  Future<void> _submitReply() async {
    if (_isSending) return;
    final text = _replyController.text.trim();
    if (text.isEmpty) return;

    final auth = ref.read(authProvider);
    HapticFeedback.lightImpact();

    if (!auth.isAuthenticated) {
      _showToast('登录后即可参与超展开讨论');
      await KomaNav.toAuth(context);
      return;
    }

    _replyFocus.unfocus();
    final token = await showKomaTurnstileVerification(
      context,
      actionLabel: '发送回复',
    );
    if (!mounted || token == null || token.trim().isEmpty) {
      // User cancelled Turnstile — keep typed draft & quote untouched.
      return;
    }

    final quote = _quoteTarget;
    final payload = buildTopicReplyPayload(
      content: text,
      parentPostId: quote?.parentPostId ?? _replyToPostId,
      isSubReply: quote?.isSubReply ?? false,
      quotedAuthor: quote?.authorName,
      quotedSnippet: quote?.snippet,
    );
    final replyToId = payload.replyTo;
    setState(() => _isSending = true);

    try {
      final api = ref.read(bangumiApiProvider);
      final res = await api.replyToTopic(
        topicId: widget.topicId,
        kind: widget.kind,
        content: payload.content,
        turnstileToken: token,
        replyTo: replyToId,
      );
      if (!mounted) return;

      if (res.ok) {
        _draftSaveTimer?.cancel();
        _draftDirty = false;
        unawaited(_draftRepo.delete(_cachedDraftKey));
        setState(() {
          _isSending = false;
          _replyController.clear();
          _quoteTarget = null;
          _replyToPostId = null;
          _showSmilePicker = false;
        });
        await _load(refresh: true);
        if (!mounted) return;
        _showToast('回复已发布');
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_scrollController.hasClients) return;
          if (replyToId == null) {
            final target = _reverseOrder
                ? 0.0
                : _scrollController.position.maxScrollExtent;
            _scrollController.animateTo(
              target,
              duration: const Duration(milliseconds: 420),
              curve: Curves.easeOutCubic,
            );
          }
        });
        return;
      }

      setState(() => _isSending = false);
      if (res.needsChallenge) {
        _showActionableToast(
          res.error ?? '触发网页安全核验，请完成验证后重试',
          actionLabel: '去验证',
          onAction: () => KomaNav.toWebVerify(
            context,
            initialUrl: _classicTopicUrl,
            title: '完成回复网页验证',
          ),
        );
      } else if (res.needsWebLogin) {
        _showActionableToast(
          res.error ?? '需要主站网页登录以回复该话题',
          actionLabel: '去登录',
          onAction: () => KomaNav.toWebVerify(
            context,
            initialUrl: 'https://bgm.tv/login',
            title: '登录主站解锁回复',
          ),
        );
      } else {
        _showToast(
          res.error ?? '回复发送失败，请稍后重试',
          duration: const Duration(milliseconds: 3200),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSending = false);
      _showToast(
        '回复请求异常：$e',
        duration: const Duration(milliseconds: 3200),
      );
    }
  }

  void _showToast(
    String msg, {
    Duration duration = const Duration(milliseconds: 2200),
  }) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          duration: duration,
        ),
      );
  }

  void _showActionableToast(
    String msg, {
    required String actionLabel,
    required Future<bool> Function() onAction,
  }) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          duration: const Duration(seconds: 6),
          action: SnackBarAction(
            label: actionLabel,
            onPressed: () async {
              final ok = await onAction();
              if (ok && mounted) {
                _showToast('验证已完成，草稿已保留，请再次点击发送');
              }
            },
          ),
        ),
      );
  }

  int get _totalReplyCount {
    var count = _replies.length;
    for (final r in _replies) {
      count += r.replies.length;
    }
    return count;
  }

  String get _kindBadgeLabel => switch (widget.kind) {
        'group' => '小组话题',
        'subject' => '条目讨论',
        'episode' => '章节吐槽',
        _ => '超展开',
      };

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final opHandle = _topic?.creator?.handle;

    final indexedReplies = <({int floorNumber, int rawIndex, BgmComment comment})>[
      for (var i = 0; i < _replies.length; i++)
        (floorNumber: i + 1, rawIndex: i, comment: _replies[i]),
    ];

    var displayed = indexedReplies;
    if (_onlyOp && opHandle != null && opHandle.isNotEmpty) {
      displayed = displayed
          .where((e) => e.comment.user?.handle == opHandle)
          .toList();
    }
    if (_reverseOrder) {
      displayed = displayed.reversed.toList();
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: KomaAmbientCanvas(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              _buildTopBar(c),
              Expanded(
                child: _buildBody(c, displayed, opHandle),
              ),
              _buildStickyReplyBar(c),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(KomaColors c) {
    final source = _topic?.sourceTitle.isNotEmpty == true
        ? _topic!.sourceTitle
        : _kindBadgeLabel;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 16, 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.border, width: 0.6)),
      ),
      child: Row(
        children: [
          KomaPressScale(
            onTap: () => Navigator.of(context).pop(),
            haptic: true,
            child: Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              child: Icon(
                Icons.arrow_back_ios_new_rounded,
                size: 19,
                color: c.ink,
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  source,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
                Text(
                  _kindBadgeLabel,
                  style: TextStyle(fontSize: 11, color: c.inkMuted),
                ),
              ],
            ),
          ),
          if (!_isLoading)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: c.surfaceSubtle,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: c.border, width: 0.7),
              ),
              child: Text(
                '$_totalReplyCount 条回复',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: c.inkSecondary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBody(
    KomaColors c,
    List<({int floorNumber, int rawIndex, BgmComment comment})> displayed,
    String? opHandle,
  ) {
    if (_isLoading) {
      return const MochiLoadingWidget(label: '正在展开楼层讨论...');
    }

    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.forum_outlined, size: 34, color: c.inkMuted),
            const SizedBox(height: 10),
            Text(_error!, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 12),
            KomaTagPill(label: '重试', color: c.accent, onTap: _load),
          ],
        ),
      );
    }

    final topic = _topic;
    return RefreshIndicator(
      color: c.accent,
      backgroundColor: c.surface,
      onRefresh: () => _load(refresh: true),
      child: ListView.builder(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
        itemCount: 2 + (displayed.isEmpty ? 1 : displayed.length),
        itemBuilder: (context, index) {
          if (index == 0) {
            return _buildOpCard(c, topic);
          }
          if (index == 1) {
            return _buildRepliesToolbar(c, opHandle != null);
          }
          if (displayed.isEmpty) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 42),
              child: Center(
                child: Text(
                  _onlyOp ? '楼主暂未在其他楼层发言' : '还没有回复，在下方写下第一条看法吧',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            );
          }

          final entry = displayed[index - 2];
          return KomaFadeSlideIn(
            key: ValueKey('floor_${entry.comment.id}_${entry.floorNumber}'),
            index: index < 10 ? index - 2 : 0,
            child: _buildFloorTile(
              c: c,
              comment: entry.comment,
              floorNumber: entry.floorNumber,
              rawIndex: entry.rawIndex,
              opHandle: opHandle,
              isLast: index - 2 == displayed.length - 1,
            ),
          );
        },
      ),
    );
  }

  Widget _buildOpCard(KomaColors c, BgmTopicDetail? topic) {
    final title = topic?.title.isNotEmpty == true
        ? topic!.title
        : (widget.initialTitle ?? '话题讨论');
    final creator = topic?.creator;
    final hasMask = (topic?.content ?? '').contains('[mask]');

    return KomaCard(
      padding: const EdgeInsets.all(18),
      radius: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  height: 1.35,
                  letterSpacing: -0.3,
                ),
          ),
          const SizedBox(height: 14),
          if (creator != null)
            Row(
              children: [
                KomaPressScale(
                  onTap: () => KomaNav.toUser(
                    context,
                    creator.handle,
                    initialUser: creator,
                  ),
                  child: KomaAvatar(
                    url: creator.avatar,
                    name: creator.nickname,
                    size: 36,
                    showBorder: true,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: GestureDetector(
                              onTap: () => KomaNav.toUser(
                                context,
                                creator.handle,
                                initialUser: creator,
                              ),
                              child: Text(
                                creator.nickname,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: c.ink,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          KomaTagPill(
                            label: '楼主',
                            color: c.accent,
                            compact: true,
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        formatRelativeTime(topic?.createdAt ?? 0),
                        style: TextStyle(
                          fontSize: 11,
                          color: c.inkMuted,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                if (topic?.sourceTitle.isNotEmpty == true)
                  KomaTagPill(
                    label: topic!.sourceTitle,
                    compact: true,
                  ),
              ],
            )
          else if (topic?.sourceTitle.isNotEmpty == true)
            Row(
              children: [
                KomaTagPill(
                  label: topic!.sourceTitle,
                  color: c.epBlue,
                  compact: true,
                ),
                const SizedBox(width: 8),
                Text(
                  '${_replies.length} 条讨论',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: c.inkMuted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          if (topic != null && topic.content.trim().isNotEmpty) ...[
            const SizedBox(height: 14),
            Divider(color: c.border, height: 1, thickness: 0.6),
            const SizedBox(height: 14),
            if (hasMask)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.visibility_off_outlined,
                      size: 13,
                      color: c.accentDeep,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '含防剧透遮罩 · 轻触黑色条显示内容',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: c.accentDeep,
                      ),
                    ),
                  ],
                ),
              ),
            BBCodeText(
              topic.content,
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    fontSize: 14.5,
                    height: 1.65,
                    color: c.ink,
                  ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRepliesToolbar(KomaColors c, bool hasOp) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 10),
      child: Row(
        children: [
          Text(
            '全部回复',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
          ),
          const SizedBox(width: 6),
          Text(
            '$_totalReplyCount',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: c.inkMuted,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const Spacer(),
          if (hasOp) ...[
            KomaTagPill(
              label: '只看楼主',
              color: _onlyOp ? c.accent : null,
              compact: true,
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _onlyOp = !_onlyOp);
              },
            ),
            const SizedBox(width: 7),
          ],
          KomaTagPill(
            label: _reverseOrder ? '倒序' : '顺序',
            color: _reverseOrder ? c.epBlue : null,
            compact: true,
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _reverseOrder = !_reverseOrder);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildFloorTile({
    required KomaColors c,
    required BgmComment comment,
    required int floorNumber,
    required int rawIndex,
    required String? opHandle,
    required bool isLast,
  }) {
    final user = comment.user;
    final name = user?.nickname.isNotEmpty == true ? user!.nickname : '班友';
    final isOp =
        opHandle != null && opHandle.isNotEmpty && user?.handle == opHandle;
    final reactions = _reactionOverrides[comment.id] ?? comment.reactions;
    final liked = _likedReactionsByPost[comment.id]?.isNotEmpty ?? false;
    final supportsReactions = widget.kind != 'episode';

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 4),
      decoration: BoxDecoration(
        border: isLast
            ? null
            : Border(bottom: BorderSide(color: c.border, width: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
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
                  name: name,
                  size: 32,
                ),
              ),
              const SizedBox(width: 10),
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
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: c.ink,
                              ),
                            ),
                          ),
                        ),
                        if (isOp) ...[
                          const SizedBox(width: 5),
                          KomaTagPill(
                            label: '楼主',
                            color: c.accent,
                            compact: true,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 1.5),
                    Text(
                      formatRelativeTime(comment.createdAt),
                      style: TextStyle(
                        fontSize: 10.5,
                        color: c.inkMuted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: c.surfaceSubtle,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '#$floorNumber',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: c.inkMuted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),

          // Floor body
          Padding(
            padding: const EdgeInsets.only(left: 42, top: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                BBCodeText(
                  comment.content,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontSize: 14,
                        height: 1.58,
                        color: c.ink,
                      ),
                ),
                const SizedBox(height: 9),

                // Reactions & Quote Reply Row
                Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final r in reactions)
                            KomaPressScale(
                              onTap: () => _likePost(comment, value: r.value),
                              scaleDown: 0.92,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7.5,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: c.surface,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: c.border,
                                    width: 0.65,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      r.emoji,
                                      style: const TextStyle(fontSize: 11.5),
                                    ),
                                    const SizedBox(width: 3),
                                    Text(
                                      '${r.count}',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                        color: c.inkSecondary,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (supportsReactions)
                      KomaPressScale(
                        onTap: () => _likePost(comment),
                        scaleDown: 0.88,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 4,
                          ),
                          child: Icon(
                            liked
                                ? Icons.favorite_rounded
                                : Icons.favorite_border_rounded,
                            size: 16,
                            color: liked ? c.accent : c.inkMuted,
                          ),
                        ),
                      ),
                    KomaPressScale(
                      onTap: () => _selectQuote(
                        floorLabel: '#$floorNumber',
                        comment: comment,
                        parentIndex: rawIndex,
                        parentPostId: comment.id,
                        isSubReply: false,
                      ),
                      scaleDown: 0.9,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.reply_rounded,
                              size: 15,
                              color: c.inkMuted,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              '回复',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: c.inkMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_isMyPost(comment))
                      PopupMenuButton<String>(
                        padding: EdgeInsets.zero,
                        icon: Icon(
                          Icons.more_horiz_rounded,
                          size: 16,
                          color: c.inkMuted,
                        ),
                        onSelected: (v) {
                          if (v == 'edit') _editOwnPost(comment);
                          if (v == 'delete') _deleteOwnPost(comment);
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'edit', child: Text('编辑回复')),
                          PopupMenuItem(value: 'delete', child: Text('删除回复')),
                        ],
                      ),
                  ],
                ),

                // Indented Sub-Replies (#2-1, #2-2...) with subtle left hairline rail
                if (comment.replies.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.only(left: 12),
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(
                          color: c.accent.withValues(alpha: 0.35),
                          width: 1.8,
                        ),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var s = 0; s < comment.replies.length; s++) ...[
                          _buildSubReplyTile(
                            c: c,
                            parentComment: comment,
                            sub: comment.replies[s],
                            subFloorLabel: '#$floorNumber-${s + 1}',
                            rawParentIndex: rawIndex,
                            opHandle: opHandle,
                          ),
                          if (s < comment.replies.length - 1)
                            const SizedBox(height: 10),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSubReplyTile({
    required KomaColors c,
    required BgmComment parentComment,
    required BgmComment sub,
    required String subFloorLabel,
    required int rawParentIndex,
    required String? opHandle,
  }) {
    final user = sub.user;
    final name = user?.nickname.isNotEmpty == true ? user!.nickname : '班友';
    final isOp =
        opHandle != null && opHandle.isNotEmpty && user?.handle == opHandle;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _selectQuote(
        floorLabel: subFloorLabel,
        comment: sub,
        parentIndex: rawParentIndex,
        parentPostId: parentComment.id,
        isSubReply: true,
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(11, 9, 11, 9),
        decoration: BoxDecoration(
          color: c.surfaceSubtle.withValues(alpha: c.isDark ? 0.85 : 0.72),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: c.border, width: 0.6),
        ),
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
                  child: KomaAvatar(
                    url: user?.avatar ?? '',
                    name: name,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                    ),
                  ),
                ),
                if (isOp) ...[
                  const SizedBox(width: 5),
                  KomaTagPill(label: '楼主', color: c.accent, compact: true),
                ],
                const Spacer(),
                Text(
                  subFloorLabel,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: c.inkMuted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  formatRelativeTime(sub.createdAt),
                  style: TextStyle(
                    fontSize: 10,
                    color: c.inkMuted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            BBCodeText(
              sub.content,
              style: TextStyle(
                fontSize: 13,
                height: 1.5,
                color: c.ink,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStickyReplyBar(KomaColors c) {
    final hasText = _replyController.text.trim().isNotEmpty;
    final canSend = hasText && !_isSending;
    final sigma = c.surfaceStyle.blurSigma;
    final animMs = (220 * c.motionLevel.scale).round().clamp(60, 260);

    final barContent = Container(
      decoration: BoxDecoration(
        color: sigma > 0 ? c.glassFill : c.surface,
        border: Border(top: BorderSide(color: c.border, width: 0.7)),
      ),
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedSize(
              duration: Duration(milliseconds: animMs),
              curve: Curves.easeOutCubic,
              alignment: Alignment.bottomCenter,
              child: _showSmilePicker
                  ? Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: BangumiSmilePickerBar(
                        onPick: _insertSmile,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            if (_quoteTarget != null) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
                decoration: BoxDecoration(
                  color: c.surfaceSubtle,
                  borderRadius: BorderRadius.circular(11),
                  border: Border(
                    left: BorderSide(color: c.accent, width: 2.5),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '回复 ${_quoteTarget!.floorLabel} ${_quoteTarget!.authorName}：${_quoteTarget!.snippet}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: c.inkSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    GestureDetector(
                      onTap: () => setState(() {
                        _quoteTarget = null;
                        _replyToPostId = null;
                      }),
                      child: Icon(
                        Icons.close_rounded,
                        size: 16,
                        color: c.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                KomaPressScale(
                  onTap: _isSending
                      ? null
                      : () {
                          HapticFeedback.selectionClick();
                          setState(() => _showSmilePicker = !_showSmilePicker);
                        },
                  scaleDown: 0.88,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color:
                          _showSmilePicker ? c.accentSoft : c.surfaceSubtle,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _showSmilePicker
                            ? c.accent.withValues(alpha: 0.35)
                            : c.border,
                        width: 0.7,
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.sentiment_satisfied_alt_rounded,
                      size: 19,
                      color: _showSmilePicker ? c.accentDeep : c.inkSecondary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Container(
                    constraints: const BoxConstraints(maxHeight: 96),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: c.surfaceSubtle,
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(color: c.border, width: 0.7),
                    ),
                    child: TextField(
                      controller: _replyController,
                      focusNode: _replyFocus,
                      enabled: !_isSending,
                      minLines: 1,
                      maxLines: 4,
                      onChanged: (_) {
                        _scheduleDraftSave();
                        setState(() {});
                      },
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _submitReply(),
                      style: TextStyle(fontSize: 14, color: c.ink),
                      decoration: InputDecoration(
                        isDense: true,
                        filled: false,
                        hintText: _quoteTarget != null
                            ? '回复 ${_quoteTarget!.floorLabel}...'
                            : '写下你的回应...',
                        hintStyle: TextStyle(
                          fontSize: 13.5,
                          color: c.inkMuted,
                        ),
                        border: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding:
                            const EdgeInsets.symmetric(vertical: 8.5),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                KomaPressScale(
                  onTap: canSend ? _submitReply : null,
                  scaleDown: 0.9,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: canSend || _isSending ? c.accent : c.surfaceSubtle,
                      shape: BoxShape.circle,
                      border: canSend || _isSending
                          ? null
                          : Border.all(color: c.border, width: 0.7),
                    ),
                    alignment: Alignment.center,
                    child: _isSending
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Icon(
                            Icons.arrow_upward_rounded,
                            size: 19,
                            color: canSend ? Colors.white : c.inkMuted,
                          ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    if (sigma <= 0) return barContent;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        child: barContent,
      ),
    );
  }
}

class _QuoteTarget {
  final String floorLabel;
  final String authorName;
  final String snippet;
  final int parentIndex;
  final int parentPostId;
  final bool isSubReply;

  const _QuoteTarget({
    required this.floorLabel,
    required this.authorName,
    required this.snippet,
    required this.parentIndex,
    required this.parentPostId,
    this.isSubReply = false,
  });
}

class _EditPostSheet extends StatefulWidget {
  final String initialContent;
  const _EditPostSheet({required this.initialContent});

  @override
  State<_EditPostSheet> createState() => _EditPostSheetState();
}

class _EditPostSheetState extends State<_EditPostSheet> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialContent);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 22),
        decoration: BoxDecoration(
          color: c.surfaceElevated,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '编辑回复',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: c.ink,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _ctrl,
              maxLines: 6,
              minLines: 3,
              autofocus: true,
              style: TextStyle(fontSize: 14, color: c.ink),
              decoration: InputDecoration(
                filled: true,
                fillColor: c.surfaceSubtle,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: c.border),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('取消'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
                  child: const Text('保存修改'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
