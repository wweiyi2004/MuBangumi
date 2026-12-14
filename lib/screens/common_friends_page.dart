import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/json_parse.dart';
import '../core/social/common_friends.dart';
import '../core/theme/anime_icon.dart';
import '../models/bangumi_models.dart';
import '../navigation/app_destination.dart';
import '../state/service_providers.dart';
import '../state/session_controller.dart';
import '../widgets/app_ui.dart';
import '../widgets/subject_widgets.dart';
import 'friends_page.dart';

class CommonFriendsPage extends ConsumerStatefulWidget {
  const CommonFriendsPage({
    super.key,
    required this.targetUsername,
    required this.targetDisplayName,
  });

  final String targetUsername;
  final String targetDisplayName;

  @override
  ConsumerState<CommonFriendsPage> createState() => _CommonFriendsPageState();
}

class _CommonFriendsPageState extends ConsumerState<CommonFriendsPage> {
  late final _community = communityServiceFor(context);
  final _queryController = TextEditingController();
  List<BangumiUser> _friends = const [];
  bool _loading = true;
  String? _error;
  String _query = '';
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    ref.listenManual(
      sessionProvider.select((state) => (state.user?.id, state.user?.username)),
      (_, _) => _resetAccount(),
    );
    Future.microtask(_load);
  }

  @override
  void didUpdateWidget(covariant CommonFriendsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.targetUsername != widget.targetUsername) _resetAccount();
  }

  void _resetAccount() {
    _requestId++;
    _queryController.clear();
    setState(() {
      _friends = const [];
      _loading = true;
      _error = null;
      _query = '';
    });
    Future.microtask(() => _load(refresh: true));
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  Future<void> _load({bool refresh = false}) async {
    if (!mounted) return;
    final requestId = ++_requestId;
    final me = ref.read(sessionProvider).user?.username.trim() ?? '';
    final target = widget.targetUsername.trim();
    if (me.isEmpty || target.isEmpty) {
      setState(() {
        _loading = false;
        _friends = const [];
        _error = '请先登录后查看共同好友';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final pages = await Future.wait([
        _community.loadAllFriends(me, refresh: refresh),
        _community.loadAllFriends(target, refresh: refresh),
      ]);
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _friends = findCommonFriends(pages[0], pages[1]);
        _loading = false;
      });
    } catch (error) {
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _loading = false;
        _error = cleanErrorMessage(error);
      });
    }
  }

  List<BangumiUser> get _filtered {
    final keyword = _query.trim().toLowerCase();
    if (keyword.isEmpty) return _friends;
    return _friends
        .where(
          (user) =>
              user.nickname.toLowerCase().contains(keyword) ||
              user.username.toLowerCase().contains(keyword) ||
              user.sign.toLowerCase().contains(keyword),
        )
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final items = _filtered;
    return Scaffold(
      appBar: AppBar(title: const Text('共同好友')),
      body: RefreshIndicator(
        onRefresh: () => _load(refresh: true),
        child: _loading && _friends.isEmpty
            ? const ScrollableLoadingView(topSpacing: 180)
            : _error != null && _friends.isEmpty
            ? ScrollableErrorView(
                title: '加载失败',
                message: _error!,
                onRetry: () => _load(refresh: true),
              )
            : ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
                itemCount: items.length + 2,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Card(
                            child: ListTile(
                              leading: const AnimeIcon(
                                Icons.people_alt_rounded,
                              ),
                              title: Text(
                                '你和 ${widget.targetDisplayName} 的共同好友',
                              ),
                              subtitle: Text('共 ${_friends.length} 位'),
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _queryController,
                            onChanged: (value) =>
                                setState(() => _query = value),
                            decoration: const InputDecoration(
                              hintText: '搜索昵称、用户名或签名',
                              prefixIcon: AnimeIcon(Icons.search_rounded),
                            ),
                          ),
                        ],
                      ),
                    );
                  }
                  if (index == items.length + 1) {
                    if (items.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 40),
                        child: EmptyState(
                          icon: Icons.people_outline_rounded,
                          title: _friends.isEmpty ? '暂时没有共同好友' : '没有匹配的共同好友',
                          message: _friends.isEmpty
                              ? '当你们都添加同一位用户后，他会出现在这里。'
                              : '换个关键词试试。',
                        ),
                      );
                    }
                    return const SizedBox.shrink();
                  }
                  final friend = items[index - 1];
                  return FriendTile(
                    user: friend,
                    onTap: () => openUserProfileFromBangumi(context, friend),
                  );
                },
              ),
      ),
    );
  }
}
