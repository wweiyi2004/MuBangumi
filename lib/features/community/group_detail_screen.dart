import 'dart:async';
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
import 'topic_detail_screen.dart';

class GroupDetailScreen extends ConsumerStatefulWidget {
  final String groupName;
  final BgmGroup? initialGroup;

  const GroupDetailScreen({
    super.key,
    required this.groupName,
    this.initialGroup,
  });

  @override
  ConsumerState<GroupDetailScreen> createState() => _GroupDetailScreenState();
}

class _GroupDetailScreenState extends ConsumerState<GroupDetailScreen> {
  final ScrollController _scrollController = ScrollController();

  BgmGroup? _group;
  List<BgmRakuenTopic> _topics = [];
  bool _isLoading = true;
  bool _isLoadingMore = false;
  bool _hasMore = true;
  bool _descExpanded = false;
  bool _togglingMembership = false;
  String? _topicsError;
  String? _error;
  int _topicsRequestSeq = 0;

  @override
  void initState() {
    super.initState();
    _group = widget.initialGroup;
    _scrollController.addListener(_onScroll);
    _loadData();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_isLoading || _isLoadingMore || !_hasMore) return;
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 280) {
      _loadMoreTopics();
    }
  }

  Future<void> _loadData() async {
    final seq = ++_topicsRequestSeq;
    setState(() {
      _isLoading = true;
      _isLoadingMore = false;
      _error = null;
      _topicsError = null;
    });
    final api = ref.read(bangumiApiProvider);
    BgmGroup? loadedGroup = _group;
    String? groupErr;
    List<BgmRakuenTopic> loadedTopics = const [];
    String? topicsErr;

    await Future.wait([
      api.getGroupDetail(widget.groupName).then((g) {
        loadedGroup = g;
      }).catchError((_) {
        groupErr = '小组信息加载失败，请轻触重试';
      }),
      api.getGroupTopics(widget.groupName, limit: 25, offset: 0).then((list) {
        loadedTopics = list;
      }).catchError((_) {
        topicsErr = '话题列表暂不可访问（可能为私密小组，需先加入或网页登录）';
      }),
    ]);

    if (!mounted || seq != _topicsRequestSeq) return;
    setState(() {
      _group = loadedGroup;
      _topics = loadedTopics;
      _hasMore = loadedTopics.length >= 20;
      _topicsError = loadedTopics.isEmpty ? topicsErr : null;
      _error = loadedGroup == null ? groupErr : null;
      _isLoading = false;
    });
  }

  Future<void> _toggleMembership() async {
    final group = _group;
    if (group == null || _togglingMembership) return;
    final auth = ref.read(authProvider);
    if (!auth.isAuthenticated) {
      await KomaNav.toAuth(context);
      return;
    }
    final targetJoin = !group.joined;
    HapticFeedback.lightImpact();
    setState(() => _togglingMembership = true);
    final res = await ref.read(bangumiApiProvider).joinOrLeaveGroup(
          group.name.isNotEmpty ? group.name : widget.groupName,
          join: targetJoin,
        );
    if (!mounted) return;
    setState(() => _togglingMembership = false);
    if (res.ok) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(targetJoin ? '已加入小组' : '已退出小组')),
        );
      await _loadData();
      return;
    }
    if (res.needsWebLogin || res.needsChallenge) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(res.error ?? '需要主站网页验证'),
            action: SnackBarAction(
              label: res.needsChallenge ? '去验证' : '网页登录',
              onPressed: () async {
                final ok = await KomaNav.toWebVerify(
                  context,
                  initialUrl: res.needsChallenge
                      ? 'https://bgm.tv/group/${widget.groupName}'
                      : 'https://bgm.tv/login',
                  title: res.needsChallenge ? '小组网页验证' : '登录主站',
                );
                if (ok && mounted) unawaited(_toggleMembership());
              },
            ),
          ),
        );
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(res.error ?? '操作失败')));
  }

  Future<void> _loadMoreTopics() async {
    if (_isLoading || _isLoadingMore || !_hasMore) return;
    final seq = _topicsRequestSeq;
    setState(() => _isLoadingMore = true);
    try {
      final api = ref.read(bangumiApiProvider);
      final more = await api.getGroupTopics(
        widget.groupName,
        limit: 25,
        offset: _topics.length,
      );
      if (!mounted || seq != _topicsRequestSeq) return;
      final existing = _topics.map((e) => e.id).toSet();
      final deduped = more.where((e) => !existing.contains(e.id)).toList();
      setState(() {
        _topics = [..._topics, ...deduped];
        _hasMore = more.length >= 20;
        _isLoadingMore = false;
      });
    } catch (_) {
      if (mounted && seq == _topicsRequestSeq) {
        setState(() => _isLoadingMore = false);
      }
    }
  }

  void _openTopic(BgmRakuenTopic topic) {
    HapticFeedback.selectionClick();
    _openTopicById(topic.id, topic.title);
  }

  Future<void> _openTopicById(int topicId, String title) {
    if (KomaNav.openTopic != null) {
      return KomaNav.toTopic(context, topicId, 'group', title: title);
    }
    return Navigator.of(context).push(
      komaRoute(
        TopicDetailScreen(
          topicId: topicId,
          kind: 'group',
          initialTitle: title,
        ),
      ),
    );
  }

  Future<void> _openNewTopicSheet() async {
    HapticFeedback.lightImpact();
    final published = await showModalBottomSheet<({int? createdId, String title})>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => _NewGroupTopicSheet(
        groupName: widget.groupName,
        groupTitle: _group?.title.isNotEmpty == true
            ? _group!.title
            : widget.groupName,
        onRequestAuth: () {
          Navigator.of(sheetCtx).pop();
          if (mounted) KomaNav.toAuth(context);
        },
      ),
    );
    if (published == null || !mounted) return;

    unawaited(_loadData());
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('新话题已发布至小组'),
          duration: Duration(milliseconds: 2400),
        ),
      );
    if (published.createdId != null) {
      await _openTopicById(published.createdId!, published.title);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final group = _group;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: KomaAmbientCanvas(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              _buildTopBar(c, group),
              Expanded(child: _buildBody(c, group)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(KomaColors c, BgmGroup? group) {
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
            child: Text(
              group?.title.isNotEmpty == true ? group!.title : widget.groupName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: c.ink,
              ),
            ),
          ),
          const SizedBox(width: 8),
          KomaPressScale(
            onTap: _openNewTopicSheet,
            haptic: true,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6.5),
              decoration: BoxDecoration(
                color: c.accentSoft,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: c.accent.withValues(alpha: 0.3),
                  width: 0.7,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.edit_rounded, size: 13.5, color: c.accentDeep),
                  const SizedBox(width: 4.5),
                  Text(
                    '发新帖',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: c.accentDeep,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(KomaColors c, BgmGroup? group) {
    if (_isLoading && group == null) {
      return const MochiLoadingWidget(label: '正在进入小组...');
    }

    if (_error != null && group == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.groups_outlined, size: 36, color: c.inkMuted),
            const SizedBox(height: 10),
            Text(_error!, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 12),
            KomaTagPill(label: '重新加载', color: c.accent, onTap: _loadData),
          ],
        ),
      );
    }

    return RefreshIndicator(
      color: c.accent,
      backgroundColor: c.surface,
      onRefresh: _loadData,
      child: ListView(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 36),
        children: [
          if (group != null) _buildGroupHeaderCard(c, group),
          const SizedBox(height: 18),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                Text(
                  '小组讨论',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(width: 6),
                if (group != null && group.topicsCount > 0)
                  Text(
                    formatCount(group.topicsCount),
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: c.inkMuted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          if (_isLoading && _topics.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 36),
              child: MochiLoadingWidget(size: 70, compact: true),
            )
          else if (_topics.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 12),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _topicsError ?? '小组里还没有讨论话题',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (_topicsError != null) ...[
                      const SizedBox(height: 10),
                      KomaTagPill(
                        label: '重试加载',
                        color: c.accent,
                        onTap: _loadData,
                      ),
                    ],
                  ],
                ),
              ),
            )
          else
            Container(
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: c.border, width: 0.75),
              ),
              child: Column(
                children: [
                  for (var i = 0; i < _topics.length; i++)
                    KomaFadeSlideIn(
                      key: ValueKey('grp_topic_${_topics[i].id}'),
                      index: i < 8 ? i : 0,
                      child: _buildTopicRow(
                        c,
                        _topics[i],
                        isLast: i == _topics.length - 1,
                      ),
                    ),
                ],
              ),
            ),
          if (_isLoadingMore)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 18),
              child: MochiLoadingWidget(size: 56, compact: true),
            ),
        ],
      ),
    );
  }

  Widget _buildGroupHeaderCard(KomaColors c, BgmGroup group) {
    final hasDesc = group.description.trim().isNotEmpty;
    final longDesc = group.description.trim().length > 120;

    return KomaCard(
      padding: const EdgeInsets.all(16),
      radius: 22,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              BlurUpNetworkImage(
                url: group.icon,
                width: 58,
                height: 58,
                borderRadius: BorderRadius.circular(16),
                fallbackIcon: Icons.groups_rounded,
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      group.title.isNotEmpty ? group.title : group.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontSize: 17.5,
                            fontWeight: FontWeight.w800,
                          ),
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        Text(
                          '@${group.name}',
                          style: TextStyle(
                            fontSize: 12,
                            color: c.inkMuted,
                          ),
                        ),
                        const SizedBox(width: 8),
                        KomaTagPill(
                          label: _togglingMembership
                              ? '处理中...'
                              : (group.joined ? '已加入 · 退出' : '+ 加入小组'),
                          color: group.joined ? c.mint : c.accent,
                          filled: !group.joined,
                          compact: true,
                          onTap: _togglingMembership ? null : _toggleMembership,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 15),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              color: c.surfaceSubtle,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: c.border, width: 0.65),
            ),
            child: Row(
              children: [
                _buildStatCell(c, '成员', group.members),
                Container(width: 0.7, height: 24, color: c.border),
                _buildStatCell(c, '话题', group.topicsCount),
                Container(width: 0.7, height: 24, color: c.border),
                _buildStatCell(c, '回复', group.postsCount),
              ],
            ),
          ),
          if (hasDesc) ...[
            const SizedBox(height: 14),
            BBCodeText(
              group.description,
              maxLines: _descExpanded ? null : 4,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontSize: 13.5,
                    height: 1.55,
                    color: c.inkSecondary,
                  ),
            ),
            if (longDesc) ...[
              const SizedBox(height: 6),
              GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _descExpanded = !_descExpanded);
                },
                child: Text(
                  _descExpanded ? '收起简介' : '展开全部简介',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: c.accentDeep,
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildStatCell(KomaColors c, String label, int count) {
    return Expanded(
      child: Column(
        children: [
          Text(
            formatCount(count),
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w800,
              color: c.ink,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              color: c.inkMuted,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopicRow(
    KomaColors c,
    BgmRakuenTopic topic, {
    required bool isLast,
  }) {
    final creator = topic.creator;
    final creatorName =
        creator?.nickname.isNotEmpty == true ? creator!.nickname : '班友';
    return InkWell(
      onTap: () => _openTopic(topic),
      borderRadius: BorderRadius.vertical(
        top: Radius.zero,
        bottom: isLast ? const Radius.circular(20) : Radius.zero,
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: BoxDecoration(
          border: isLast
              ? null
              : Border(bottom: BorderSide(color: c.border, width: 0.6)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              onTap: creator == null
                  ? null
                  : () => KomaNav.toUser(
                        context,
                        creator.handle,
                        initialUser: creator,
                      ),
              child: KomaAvatar(
                url: topic.avatar,
                name: creatorName,
                size: 34,
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    topic.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.2,
                      fontWeight: FontWeight.w600,
                      height: 1.35,
                      color: c.ink,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          creatorName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: c.inkSecondary,
                          ),
                        ),
                      ),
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
                color: topic.replyCount > 0 ? c.accentSoft : c.surfaceSubtle,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '${topic.replyCount}',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: topic.replyCount > 0 ? c.accentDeep : c.inkMuted,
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

class _NewGroupTopicSheet extends ConsumerStatefulWidget {
  final String groupName;
  final String groupTitle;
  final VoidCallback onRequestAuth;

  const _NewGroupTopicSheet({
    required this.groupName,
    required this.groupTitle,
    required this.onRequestAuth,
  });

  @override
  ConsumerState<_NewGroupTopicSheet> createState() =>
      _NewGroupTopicSheetState();
}

class _NewGroupTopicSheetState extends ConsumerState<_NewGroupTopicSheet> {
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _bodyCtrl = TextEditingController();

  bool _showSmilePicker = false;
  bool _isSubmitting = false;
  String? _errorMessage;
  String? _infoMessage;
  bool _needsChallenge = false;
  bool _needsWebLogin = false;

  @override
  void dispose() {
    _titleCtrl.dispose();
    _bodyCtrl.dispose();
    super.dispose();
  }

  void _insertIntoBody(String snippet) {
    HapticFeedback.selectionClick();
    final text = _bodyCtrl.text;
    final sel = _bodyCtrl.selection;
    final start = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
    final end = sel.isValid ? sel.end.clamp(0, text.length) : text.length;
    final next = text.replaceRange(start, end, snippet);
    _bodyCtrl.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + snippet.length),
    );
    setState(() {});
  }

  Future<void> _openWebRecovery({
    required String url,
    required String title,
    required String successHint,
  }) async {
    HapticFeedback.lightImpact();
    FocusScope.of(context).unfocus();
    final verified = await KomaNav.toWebVerify(
      context,
      initialUrl: url,
      title: title,
    );
    if (!mounted) return;
    if (verified) {
      setState(() {
        _errorMessage = null;
        _needsChallenge = false;
        _needsWebLogin = false;
        _infoMessage = successHint;
      });
    }
  }

  Future<void> _handleVerifyAndPublish() async {
    if (_isSubmitting) return;
    final auth = ref.read(authProvider);
    if (!auth.isAuthenticated) {
      await KomaNav.toAuth(context);
      return;
    }

    final title = _titleCtrl.text.trim();
    final content = _bodyCtrl.text.trim();
    if (title.isEmpty || content.isEmpty) {
      setState(() {
        _errorMessage = '请填写完整的话题标题与正文内容';
        _needsChallenge = false;
        _needsWebLogin = false;
      });
      return;
    }

    HapticFeedback.lightImpact();
    FocusScope.of(context).unfocus();

    final token = await showKomaTurnstileVerification(
      context,
      actionLabel: '发布新帖',
    );
    if (!mounted || token == null || token.trim().isEmpty) {
      // User cancelled verification — preserve draft untouched.
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
      _infoMessage = null;
      _needsChallenge = false;
      _needsWebLogin = false;
    });

    try {
      final api = ref.read(bangumiApiProvider);
      final res = await api.createGroupTopic(
        groupName: widget.groupName,
        title: title,
        content: content,
        turnstileToken: token,
      );
      if (!mounted) return;

      if (res.ok) {
        Navigator.of(context).pop((createdId: res.createdId, title: title));
        return;
      }

      setState(() {
        _isSubmitting = false;
        _errorMessage = res.error ?? '发帖失败，请稍后重试';
        _needsChallenge = res.needsChallenge;
        _needsWebLogin = res.needsWebLogin;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorMessage = '发帖请求异常：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final auth = ref.watch(authProvider);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final canPost = !_isSubmitting &&
        _titleCtrl.text.trim().isNotEmpty &&
        _bodyCtrl.text.trim().isNotEmpty;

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
                Text(
                  '在「${widget.groupTitle}」发新帖',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 14),
                if (!auth.isAuthenticated) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: c.accentSoft,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(
                      '登录 Bangumi 账号后即可在小组发起新话题、参与讨论与贴贴互动。',
                      style: TextStyle(fontSize: 13, height: 1.48, color: c.ink),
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
                    controller: _titleCtrl,
                    autofocus: true,
                    enabled: !_isSubmitting,
                    onChanged: (_) => setState(() {}),
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: c.ink,
                    ),
                    decoration: const InputDecoration(
                      hintText: '话题标题...',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _bodyCtrl,
                    enabled: !_isSubmitting,
                    minLines: 4,
                    maxLines: 7,
                    onChanged: (_) => setState(() {}),
                    style: TextStyle(fontSize: 14, height: 1.5, color: c.ink),
                    decoration: const InputDecoration(
                      hintText: '写下你想讨论的内容，支持 [mask]遮罩[/mask] 与 (bgm38)...',
                    ),
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    child: _showSmilePicker
                        ? Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: BangumiSmilePickerBar(
                              onPick: _insertIntoBody,
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  if (_infoMessage != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: c.mintSoft,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: c.mint.withValues(alpha: 0.35),
                          width: 0.7,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.check_circle_outline_rounded,
                            size: 16,
                            color: c.mint,
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              _infoMessage!,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: c.mint,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (_errorMessage != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                      decoration: BoxDecoration(
                        color: c.danger.withValues(alpha: c.isDark ? 0.16 : 0.08),
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(
                          color: c.danger.withValues(alpha: 0.35),
                          width: 0.8,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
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
                          if (_needsChallenge || _needsWebLogin) ...[
                            const SizedBox(height: 8),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                if (_needsChallenge)
                                  KomaTagPill(
                                    label: '去网页验证',
                                    color: c.accentDeep,
                                    filled: true,
                                    onTap: () => _openWebRecovery(
                                      url:
                                          'https://bgm.tv/group/${widget.groupName}/new_topic',
                                      title: '完成小组发帖验证',
                                      successHint:
                                          '网页验证已完成，草稿已保留，点击「验证并发布」继续发送',
                                    ),
                                  ),
                                if (_needsWebLogin)
                                  KomaTagPill(
                                    label: '去网页登录',
                                    color: c.accentDeep,
                                    filled: true,
                                    onTap: () => _openWebRecovery(
                                      url: 'https://bgm.tv/login',
                                      title: '登录主站解锁小组发帖',
                                      successHint:
                                          '主站登录已完成，草稿已保留，点击「验证并发布」继续发送',
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      KomaPressScale(
                        onTap: _isSubmitting
                            ? null
                            : () {
                                HapticFeedback.selectionClick();
                                setState(
                                  () => _showSmilePicker = !_showSmilePicker,
                                );
                              },
                        haptic: true,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: _showSmilePicker
                                ? c.accentSoft
                                : c.surfaceSubtle,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: _showSmilePicker
                                  ? c.accent.withValues(alpha: 0.35)
                                  : c.border,
                              width: 0.7,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.sentiment_satisfied_alt_rounded,
                                size: 15,
                                color: _showSmilePicker
                                    ? c.accentDeep
                                    : c.inkSecondary,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                '表情',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: _showSmilePicker
                                      ? c.accentDeep
                                      : c.inkSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      KomaTagPill(
                        label: '插入遮罩',
                        compact: true,
                        onTap: _isSubmitting
                            ? null
                            : () => _insertIntoBody('[mask]剧透内容[/mask]'),
                      ),
                      const Spacer(),
                      KomaPressScale(
                        onTap: canPost ? _handleVerifyAndPublish : null,
                        haptic: true,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 9.5,
                          ),
                          decoration: BoxDecoration(
                            color: canPost || _isSubmitting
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
                                  color: canPost ? Colors.white : c.inkMuted,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  '验证并发布',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: canPost ? Colors.white : c.inkMuted,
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
