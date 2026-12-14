import 'package:banjian_server/banjian_server.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/anime_icon.dart';
import '../../models/bangumi_models.dart';
import '../../state/session_controller.dart';
import '../../widgets/ascii_refresh.dart';
import 'room_feedback.dart';
import 'room_host.dart';

class RoomSubjectPicker extends ConsumerStatefulWidget {
  const RoomSubjectPicker({super.key});
  @override
  ConsumerState<RoomSubjectPicker> createState() => _RoomSubjectPickerState();
}

class _RoomSubjectPickerState extends ConsumerState<RoomSubjectPicker> {
  final _query = TextEditingController();
  final _searchAnimation = GlobalKey<AsciiRefreshState>();
  Future<void> _requestSearch() async {
    await _searchAnimation.currentState?.refresh();
  }

  List<Json> _results = [];
  final _selected = <String, Json>{};
  bool _local = false, _busy = false;
  String? _error;
  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await ref
          .read(roomHostProvider)
          .api!
          .request('search?q=${Uri.encodeQueryComponent(_query.text.trim())}');
      if (mounted) {
        setState(() => _results = (result['subjects'] as List).cast<Json>());
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    setState(() => _busy = true);
    final host = ref.read(roomHostProvider);
    try {
      for (final entry in _selected.entries.toList()) {
        Json subject = entry.value;
        if (!entry.key.startsWith('local:')) {
          subject = await host.api!.request('subject?id=${subject['id']}');
        }
        await host.command('add', {'subject': subject});
        _selected.remove(entry.key);
      }
      if (mounted) {
        roomMessage(context, '已加入番单，封面会在后台补齐');
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = '${e.toString()}；已添加的条目保留，可继续添加剩余条目');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final collections = ref.watch(sessionProvider.select((v) => v.collections));
    final items = _local
        ? collections
              .where(
                (v) =>
                    v.subject.type == SubjectType.anime &&
                    v.subject.displayName.toLowerCase().contains(
                      _query.text.toLowerCase(),
                    ),
              )
              .map(
                (v) => <String, dynamic>{
                  'id': v.subject.id,
                  'title': v.subject.displayName,
                  'summary': String.fromCharCodes(
                    v.subject.summary.runes.take(6000),
                  ),
                  'cover': '',
                  'coverSource': v.subject.imageUrl,
                },
              )
              .toList()
        : _results;
    return Scaffold(
      appBar: AppBar(title: const Text('添加番剧')),
      body: AsciiRefresh(
        key: _searchAnimation,
        initialRefresh: false,
        onRefresh: () async {
          if (!_local) {
            await _search();
            if (_error != null) throw StateError(_error!);
          }
        },
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(
                            value: false,
                            label: Text('Bangumi 搜索'),
                          ),
                          ButtonSegment(value: true, label: Text('本机收藏')),
                        ],
                        selected: {_local},
                        onSelectionChanged: _busy
                            ? null
                            : (v) => setState(() => _local = v.first),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _query,
                        onChanged: _local ? (_) => setState(() {}) : null,
                        onSubmitted: (_) => _local ? null : _requestSearch(),
                        decoration: InputDecoration(
                          hintText: _local ? '筛选本机收藏' : '番剧名称或条目 ID',
                          suffixIcon: IconButton(
                            onPressed: _busy ? null : _requestSearch,
                            icon: const AnimeIcon(Icons.search),
                          ),
                        ),
                      ),
                      if (_local)
                        const Padding(
                          padding: EdgeInsets.only(top: 8),
                          child: Text(
                            '只导入勾选的条目；封面自动缓存，未联网时先保存文字。',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                      if (_error != null)
                        Text(
                          _error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      for (final subject in items)
                        CheckboxListTile(
                          value: _selected.containsKey(
                            '${_local ? 'local' : 'search'}:${subject['id']}',
                          ),
                          title: Text(subject['title']),
                          subtitle: Text('Bangumi #${subject['id']}'),
                          onChanged: _busy
                              ? null
                              : (checked) => setState(() {
                                  final key =
                                      '${_local ? 'local' : 'search'}:${subject['id']}';
                                  if (checked == true) {
                                    _selected[key] = subject;
                                  } else {
                                    _selected.remove(key);
                                  }
                                }),
                        ),
                    ],
                  ),
                ),
                SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: FilledButton(
                      onPressed: _busy || _selected.isEmpty
                          ? null
                          : () => _searchAnimation.currentState?.refresh(
                              task: _add,
                            ),
                      child: Text('加入番单（${_selected.length}）'),
                    ),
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
