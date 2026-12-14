import 'dart:async';

import 'package:banjian_server/banjian_server.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/anime_icon.dart';
import '../../state/session_controller.dart';
import '../../widgets/app_ui.dart';
import '../../widgets/ascii_refresh.dart';
import 'participant_workspace.dart';
import 'room_connection.dart';
import 'room_danmaku.dart';
import 'room_feedback.dart';

Future<void> openRoomInvite(BuildContext context, RoomInvite invite) =>
    pushPage<void>(context, RoomParticipationPage(invite: invite));

class ParticipationReturnTile extends ConsumerWidget {
  const ParticipationReturnTile({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(participationProvider);
    if (!c.active) return const SizedBox.shrink();
    return Material(
      color: Theme.of(context).colorScheme.primaryContainer,
      child: ListTile(
        dense: true,
        leading: const AnimeIcon(Icons.movie_filter_outlined),
        title: Text(c.event?['title'] ?? '番键会进行中'),
        subtitle: Text(c.online ? '返回活动 · ${c.name}' : '连接中断 · 点击返回活动'),
        trailing: const AnimeIcon(Icons.chevron_right),
        onTap: () => openRoomInvite(context, c.invite!),
      ),
    );
  }
}

class RoomParticipationPage extends ConsumerStatefulWidget {
  const RoomParticipationPage({super.key, required this.invite});
  final RoomInvite invite;
  @override
  ConsumerState<RoomParticipationPage> createState() =>
      _RoomParticipationPageState();
}

class _RoomParticipationPageState extends ConsumerState<RoomParticipationPage> {
  final _name = TextEditingController(), _comment = TextEditingController();
  Json? _preview;
  String? _error, _editorRound;
  final _commentFocus = FocusNode();
  final _loadingIndicator = GlobalKey<AsciiRefreshState>();
  bool _loading = true, _submitting = false;
  int? _score;
  Timer? _draftTimer;
  @override
  void initState() {
    super.initState();
    _name.text = ref.read(sessionProvider).user?.displayName ?? '';
  }

  /// Signed-in users enter with their Bangumi avatar on the member list.
  String? get _avatar {
    final url = ref.read(sessionProvider).user?.avatarUrl ?? '';
    return roomAvatarUri(url) == null ? null : url;
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
        _preview = null;
      });
    }
    try {
      final data = await ref.read(participationProvider).preview(widget.invite);
      if (mounted) setState(() => _preview = data);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    // The captured draft text still saves if this page closes during debounce.
    _name.dispose();
    _comment.dispose();
    _commentFocus.dispose();
    super.dispose();
  }

  Future<void> _action(Future<void> Function() action) async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      await action();
    } catch (e) {
      if (mounted) roomMessage(context, e);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Widget _card(List<Widget> children) => Card(
    margin: const EdgeInsets.only(bottom: 16),
    child: Padding(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );
  @override
  Widget build(BuildContext context) {
    final c = ref.watch(participationProvider);
    final joined = c.active && widget.invite.sameRoom(c.invite);
    Json? r = joined ? c.current : null;
    if (r != null && _editorRound != r['id']) {
      final previous = _editorRound;
      if (previous != null) {
        _draftTimer?.cancel();
        unawaited(
          c.saveDraft(previous, text: _comment.text, score: _score).catchError((
            Object error,
          ) {
            if (context.mounted) roomMessage(context, error);
          }),
        );
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _commentFocus.unfocus();
            roomMessage(this.context, '已切换轮次，上一轮草稿已保留');
          }
        });
      }
      _editorRound = r['id'];
      _comment.text = c.drafts[r['id']]?['text'] ?? '';
      _score = c.drafts[r['id']]?['score'] ?? r['myScore'];
    }
    final round = r;
    final rejected = c.rejectedComment;
    if (round != null && rejected?['round'] == round['id']) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _editorRound != rejected?['round']) return;
        if (_comment.text.isEmpty) {
          _comment.text = rejected?['text'] as String? ?? '';
          _comment.selection = TextSelection.collapsed(
            offset: _comment.text.length,
          );
        }
        unawaited(c.acknowledgeRejectedComment(rejected!['op'] as String));
      });
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(
          joined ? (c.event?['title'] ?? '番键会') : '番键会',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (joined)
            IconButton(
              tooltip: '刷新活动',
              onPressed: () => _loadingIndicator.currentState?.refresh(),
              icon: const AnimeIcon(Icons.refresh),
            ),
          if (joined)
            TextButton(
              onPressed: () => _action(() async {
                final yes = await showConfirmDialog(
                  context,
                  title: '退出番键会？',
                  content: '已提交的评分保留，临时入口会隐藏。下次使用此设备可以恢复身份。',
                  confirmLabel: '退出',
                );
                if (yes) {
                  await c.leave();
                  if (context.mounted) Navigator.pop(context);
                }
              }),
              child: const Text('退出活动'),
            ),
        ],
      ),
      body: AsciiRefresh(
        key: _loadingIndicator,
        onRefresh: () async {
          if (joined) {
            await c.refresh();
            if (!c.online) throw StateError(c.message ?? '连接失败');
          } else {
            await _load();
            if (_error != null) throw StateError(_error!);
          }
        },
        child: joined
            ? RoomDanmaku(
                event: c.event,
                child: ParticipantWorkspace(
                  controller: c,
                  comment: _comment,
                  focus: _commentFocus,
                  score: _score,
                  busy: _submitting,
                  keyboardVisible: MediaQuery.viewInsetsOf(context).bottom > 0,
                  onScore: (value) => setState(() {
                    _score = value;
                    unawaited(
                      c.saveDraft(round!['id'], score: value).catchError((
                        Object e,
                      ) {
                        if (context.mounted) roomMessage(context, e);
                      }),
                    );
                  }),
                  onDraft: (text) {
                    _draftTimer?.cancel();
                    final id = round!['id'] as String;
                    _draftTimer = Timer(
                      const Duration(milliseconds: 300),
                      () => unawaited(
                        c.saveDraft(id, text: text).catchError((Object e) {
                          if (context.mounted) roomMessage(context, e);
                        }),
                      ),
                    );
                  },
                  onSubmitScore: () => _action(
                    () =>
                        c.submit('score', score: _score, roundId: round!['id']),
                  ),
                  onSubmitComment: () => _action(() async {
                    final text = _comment.text.trim();
                    if (text.isEmpty) return;
                    final id = round!['id'] as String;
                    _draftTimer?.cancel();
                    await c.saveDraft(id, text: text);
                    await c.submit('comment', text: text, roundId: id);
                    if (mounted &&
                        _editorRound == id &&
                        _comment.text.trim() == text) {
                      _comment.clear();
                    }
                  }),
                ),
              )
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 600),
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(20),
                    children: [
                      const SizedBox(height: 28),
                      AnimeIcon(
                        Icons.movie_filter_rounded,
                        size: 56,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(height: 24),
                      Text(
                        _preview?['title'] ?? '加入番键会',
                        style: Theme.of(context).textTheme.headlineMedium,
                      ),
                      const SizedBox(height: 12),
                      const Text('同一场鉴赏，不同的感受。'),
                      const SizedBox(height: 28),
                      if (_loading) const Text('正在自动寻找这场番键会…'),
                        if (_error != null) ...[
                          Text(_error!),
                          TextButton(
                            onPressed: () {
                              setState(() {
                                _error = null;
                                _loading = true;
                              });
                              _loadingIndicator.currentState?.refresh();
                            },
                            child: const Text('重新连接'),
                          ),
                        ],
                        if (_preview?['ended'] == true)
                          _card([
                            const Text(
                              '这张二维码对应的活动已结束',
                              style: TextStyle(fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 8),
                            const Text('请扫描主持人正在进行的活动的新二维码。启动服务不会重新开放已结束的活动。'),
                          ]),
                        TextField(
                          controller: _name,
                          maxLength: 40,
                          decoration: const InputDecoration(
                            labelText: '活动显示名',
                            helperText: '默认使用你的 Bangumi 昵称，可在入场前确认',
                          ),
                        ),
                        const SizedBox(height: 18),
                        _card([
                          const Text(
                            '有名入场，匿名评分',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            '主持人会看到你的名字${_avatar == null ? '' : '、Bangumi 头像'}和是否提交。普通管理页面、导出记录不展示姓名与分数或评论的对应关系。',
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _preview != null
                                ? '已找到活动，确认昵称即可加入。'
                                : '局域网参与请先连接主持人的 Wi-Fi / 热点。',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ]),
                        FilledButton(
                          onPressed:
                              _preview == null ||
                                  (_preview?['ended'] == true &&
                                      !c.hasIdentity(widget.invite)) ||
                                  _submitting
                              ? null
                              : () => _action(() async {
                                  if (c.active && !joined) {
                                    await c.leave();
                                  }
                                  try {
                                    await c.join(
                                      widget.invite,
                                      _name.text,
                                      avatar: _avatar,
                                    );
                                  } catch (_) {
                                    // A route may change after preview; retry should discover again.
                                    if (mounted) unawaited(_load());
                                    rethrow;
                                  }
                                }),
                          child: Text(
                            _submitting
                                ? '正在加入…'
                                : _preview?['ended'] == true
                                ? (c.hasIdentity(widget.invite)
                                      ? '返回活动记录'
                                      : '活动已结束')
                                : '加入番键会 →',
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
