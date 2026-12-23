import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/koma_theme.dart';
import '../../../core/widgets/koma_ui.dart';
import '../../schedule/state/schedule_controller.dart';
import '../state/rss_controller.dart';

/// Unified RSS updates, subject keyword rules, and feed source manager.
class RssCenterScreen extends ConsumerStatefulWidget {
  const RssCenterScreen({super.key});

  @override
  ConsumerState<RssCenterScreen> createState() => _RssCenterScreenState();
}

class _RssCenterScreenState extends ConsumerState<RssCenterScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _addSourceDialog() async {
    final nameCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('添加 RSS 订阅源'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(
                labelText: '名称（如 Mikan 蜜柑）',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: urlCtrl,
              decoration: const InputDecoration(
                labelText: 'RSS / Atom 订阅链接',
                hintText: 'https://mikanani.me/RSS/Classic',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () async {
              final url = urlCtrl.text.trim();
              final name = nameCtrl.text.trim();
              if (url.isEmpty || name.isEmpty) return;
              final parsed = Uri.tryParse(url);
              final scheme = parsed?.scheme.toLowerCase();
              if (parsed == null ||
                  (scheme != 'http' && scheme != 'https') ||
                  parsed.host.isEmpty) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  const SnackBar(content: Text('请输入有效的 http:// 或 https:// 订阅链接')),
                );
                return;
              }
              await ref
                  .read(rssProvider.notifier)
                  .saveSource(name: name, url: url);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
    nameCtrl.dispose();
    urlCtrl.dispose();
  }

  Future<void> _addBindingDialog() async {
    final rss = ref.read(rssProvider);
    final schedule = ref.read(scheduleProvider);
    if (rss.sources.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先在「订阅源」添加至少一个 RSS 源')),
      );
      return;
    }

    int selectedSourceId = rss.sources.first.id;
    int subjectId = schedule.items.isNotEmpty ? schedule.items.first.subjectId : 0;
    final subjectNameCtrl = TextEditingController(
      text: schedule.items.isNotEmpty ? schedule.items.first.displayName : '',
    );
    final matchCtrl = TextEditingController(text: subjectNameCtrl.text);
    final excludeCtrl = TextEditingController(
      text: '合集,NC-OP,NC-ED,NCOP,NCED,SP,特典',
    );

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          title: const Text('添加番剧匹配规则'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<int>(
                  initialValue: selectedSourceId,
                  decoration: const InputDecoration(labelText: '订阅源'),
                  items: [
                    for (final s in rss.sources)
                      DropdownMenuItem(value: s.id, child: Text(s.name)),
                  ],
                  onChanged: (v) {
                    if (v != null) setModalState(() => selectedSourceId = v);
                  },
                ),
                const SizedBox(height: 10),
                if (schedule.items.isNotEmpty)
                  DropdownButtonFormField<int>(
                    initialValue: subjectId,
                    decoration: const InputDecoration(labelText: '关联新番表作品'),
                    items: [
                      for (final item in schedule.items)
                        DropdownMenuItem(
                          value: item.subjectId,
                          child: Text(
                            item.displayName,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      final found =
                          schedule.items.firstWhere((e) => e.subjectId == v);
                      setModalState(() {
                        subjectId = v;
                        subjectNameCtrl.text = found.displayName;
                        matchCtrl.text = found.displayName;
                      });
                    },
                  )
                else
                  TextField(
                    controller: subjectNameCtrl,
                    decoration: const InputDecoration(labelText: '番剧名称'),
                  ),
                const SizedBox(height: 10),
                TextField(
                  controller: matchCtrl,
                  decoration: const InputDecoration(
                    labelText: '包含关键词（空格/逗号分隔，全部命中）',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: excludeCtrl,
                  decoration: const InputDecoration(
                    labelText: '排除关键词（命中任意则过滤）',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () async {
                final name = subjectNameCtrl.text.trim();
                if (name.isEmpty) return;
                await ref.read(rssProvider.notifier).saveBinding(
                      sourceId: selectedSourceId,
                      subjectId: subjectId > 0
                          ? subjectId
                          : -(DateTime.now().millisecondsSinceEpoch % 1000000000 +
                              1),
                      subjectName: name,
                      seasonKey: schedule.season.id,
                      matchKeywords: matchCtrl.text.trim(),
                      excludeKeywords: excludeCtrl.text.trim(),
                    );
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('保存规则'),
            ),
          ],
        ),
      ),
    );
    subjectNameCtrl.dispose();
    matchCtrl.dispose();
    excludeCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final rss = ref.watch(rssProvider);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        backgroundColor: c.bg,
        surfaceTintColor: Colors.transparent,
        title: const Text('RSS 追番订阅'),
        actions: [
          if (rss.totalUnread > 0)
            TextButton(
              onPressed: () => ref.read(rssProvider.notifier).markAllRead(),
              child: const Text('全部已读'),
            ),
          IconButton(
            tooltip: '立即刷新全部订阅源',
            icon: rss.isRefreshing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
            onPressed: rss.isRefreshing
                ? null
                : () async {
                    await ref.read(rssProvider.notifier).refreshAll();
                    final msg = ref.read(rssProvider).lastStatusMessage;
                    if (context.mounted && msg != null) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(msg)),
                      );
                    }
                  },
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          tabs: [
            Tab(text: rss.totalUnread > 0 ? '更新 (${rss.totalUnread})' : '更新'),
            Tab(text: '规则 (${rss.bindings.length})'),
            Tab(text: '订阅源 (${rss.sources.length})'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: [
          // Tab 1: Matched Updates
          rss.items.isEmpty
              ? Center(
                  child: Text(
                    '暂无匹配的 RSS 更新，添加订阅源与番剧规则后点右上角刷新',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: c.inkMuted, fontSize: 13),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(14),
                  itemCount: rss.items.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, idx) {
                    final item = rss.items[idx];
                    return KomaCard(
                      padding: const EdgeInsets.all(12),
                      onTap: () async {
                        if (!item.isRead) {
                          await ref.read(rssProvider.notifier).markRead(item.id);
                        }
                        if (item.link.isNotEmpty) {
                          final uri = Uri.tryParse(item.link);
                          final scheme = uri?.scheme.toLowerCase();
                          const allowed = {'http', 'https', 'magnet'};
                          if (uri != null &&
                              scheme != null &&
                              allowed.contains(scheme)) {
                            try {
                              final launched = await launchUrl(
                                uri,
                                mode: LaunchMode.externalApplication,
                              );
                              if (!launched && context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('没有可打开该链接的应用，可点右侧复制'),
                                  ),
                                );
                              }
                            } catch (_) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('无法打开该链接，可点右侧复制'),
                                  ),
                                );
                              }
                            }
                          }
                        }
                      },
                      child: Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: item.isRead ? c.border : c.accent,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: item.isRead
                                        ? FontWeight.w400
                                        : FontWeight.w700,
                                    color: item.isRead ? c.inkMuted : c.ink,
                                  ),
                                ),
                                if (item.publishedAt != null) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    item.publishedAt!
                                        .toLocal()
                                        .toString()
                                        .substring(0, 16),
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: c.inkMuted,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: '复制链接',
                            icon: Icon(
                              Icons.copy_rounded,
                              size: 18,
                              color: c.inkMuted,
                            ),
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: item.link));
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('已复制 RSS 条目链接')),
                              );
                            },
                          ),
                        ],
                      ),
                    );
                  },
                ),

          // Tab 2: Bindings
          Scaffold(
            backgroundColor: Colors.transparent,
            floatingActionButton: FloatingActionButton.extended(
              onPressed: _addBindingDialog,
              backgroundColor: c.accent,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add_rounded),
              label: const Text('新增规则'),
            ),
            body: rss.bindings.isEmpty
                ? Center(
                    child: Text(
                      '还没有番剧匹配规则',
                      style: TextStyle(color: c.inkMuted),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 90),
                    itemCount: rss.bindings.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, idx) {
                      final b = rss.bindings[idx];
                      return KomaCard(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    b.subjectName,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      color: c.ink,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '包含：${b.matchTokens.join(" + ")}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: c.epBlue,
                                    ),
                                  ),
                                  if (b.excludeTokens.isNotEmpty)
                                    Text(
                                      '排除：${b.excludeTokens.join(", ")}',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: c.inkMuted,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            IconButton(
                              icon: Icon(
                                Icons.delete_outline,
                                color: c.danger,
                              ),
                              onPressed: () => ref
                                  .read(rssProvider.notifier)
                                  .deleteBinding(b.id),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),

          // Tab 3: Sources
          Scaffold(
            backgroundColor: Colors.transparent,
            floatingActionButton: FloatingActionButton.extended(
              onPressed: _addSourceDialog,
              backgroundColor: c.accent,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add_link_rounded),
              label: const Text('添加源'),
            ),
            body: rss.sources.isEmpty
                ? Center(
                    child: Text(
                      '暂无 RSS 订阅源（支持 Mikan / 动漫花园等标准 RSS / Atom）',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: c.inkMuted, fontSize: 13),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 90),
                    itemCount: rss.sources.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, idx) {
                      final s = rss.sources[idx];
                      return KomaCard(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    s.name,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      color: c.ink,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    s.url,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: c.inkMuted,
                                    ),
                                  ),
                                  if (s.lastError.isNotEmpty) ...[
                                    const SizedBox(height: 3),
                                    Text(
                                      '最近错误：${s.lastError}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: c.danger,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            IconButton(
                              icon: Icon(
                                Icons.delete_outline,
                                color: c.danger,
                              ),
                              onPressed: () => ref
                                  .read(rssProvider.notifier)
                                  .deleteSource(s.id),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
