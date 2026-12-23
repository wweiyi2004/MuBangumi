import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../schedule/data/home_widget_bridge.dart';
import '../../schedule/data/schedule_repository.dart';
import '../data/rss_fetcher.dart';
import '../data/rss_models.dart';
import '../data/rss_repository.dart';

class RssState {
  const RssState({
    this.sources = const [],
    this.bindings = const [],
    this.items = const [],
    this.unreadBySubject = const {},
    this.isLoading = false,
    this.isRefreshing = false,
    this.lastStatusMessage,
  });

  final List<RssSource> sources;
  final List<RssBinding> bindings;
  final List<RssItem> items;
  final Map<int, int> unreadBySubject;
  final bool isLoading;
  final bool isRefreshing;
  final String? lastStatusMessage;

  int get totalUnread =>
      unreadBySubject.values.fold<int>(0, (sum, count) => sum + count);

  RssState copyWith({
    List<RssSource>? sources,
    List<RssBinding>? bindings,
    List<RssItem>? items,
    Map<int, int>? unreadBySubject,
    bool? isLoading,
    bool? isRefreshing,
    String? lastStatusMessage,
    bool clearMessage = false,
  }) =>
      RssState(
        sources: sources ?? this.sources,
        bindings: bindings ?? this.bindings,
        items: items ?? this.items,
        unreadBySubject: unreadBySubject ?? this.unreadBySubject,
        isLoading: isLoading ?? this.isLoading,
        isRefreshing: isRefreshing ?? this.isRefreshing,
        lastStatusMessage:
            clearMessage ? null : (lastStatusMessage ?? this.lastStatusMessage),
      );
}

class RssNotifier extends Notifier<RssState> {
  final RssFetcher _fetcher = RssFetcher();

  @override
  RssState build() {
    Future.microtask(reload);
    return const RssState(isLoading: true);
  }

  Future<void> reload() async {
    try {
      final repo = ref.read(rssRepositoryProvider);
      final sources = await repo.listSources();
      final bindings = await repo.listBindings();
      final items = await repo.listItems();
      final unread = await repo.unreadCountBySubject();
      if (!ref.mounted) return;
      state = state.copyWith(
        sources: sources,
        bindings: bindings,
        items: items,
        unreadBySubject: unread,
        isLoading: false,
      );
    } catch (_) {
      if (!ref.mounted) return;
      state = state.copyWith(isLoading: false);
    }
  }

  Future<RssSource> saveSource({
    int id = 0,
    required String name,
    required String url,
    bool enabled = true,
  }) async {
    final repo = ref.read(rssRepositoryProvider);
    final existing = id > 0
        ? state.sources.where((s) => s.id == id).firstOrNull
        : null;
    final payload = existing != null
        ? existing.copyWith(
            name: name.trim(),
            url: url.trim(),
            enabled: enabled,
          )
        : RssSource(
            id: id,
            name: name.trim(),
            url: url.trim(),
            enabled: enabled,
            position: state.sources.length,
          );
    final saved = await repo.upsertSource(payload);
    await reload();
    return saved;
  }

  Future<void> deleteSource(int sourceId) async {
    await ref.read(rssRepositoryProvider).deleteSource(sourceId);
    await reload();
    unawaited(_syncHomeWidget());
  }

  Future<RssBinding> saveBinding({
    int id = 0,
    required int sourceId,
    required int subjectId,
    required String subjectName,
    String seasonKey = '',
    String matchKeywords = '',
    String excludeKeywords = '合集,NC-OP,NC-ED,NCOP,NCED,SP,特典',
    bool enabled = true,
  }) async {
    final repo = ref.read(rssRepositoryProvider);
    final existing = id > 0
        ? state.bindings.where((b) => b.id == id).firstOrNull
        : null;
    final payload = existing != null
        ? existing.copyWith(
            sourceId: sourceId,
            subjectId: subjectId,
            subjectName: subjectName.trim(),
            seasonKey: seasonKey,
            matchKeywords: matchKeywords.trim(),
            excludeKeywords: excludeKeywords.trim(),
            enabled: enabled,
          )
        : RssBinding(
            id: id,
            sourceId: sourceId,
            subjectId: subjectId,
            subjectName: subjectName.trim(),
            seasonKey: seasonKey,
            matchKeywords: matchKeywords.trim(),
            excludeKeywords: excludeKeywords.trim(),
            enabled: enabled,
            position: state.bindings.length,
          );
    final saved = await repo.upsertBinding(payload);
    await reload();
    return saved;
  }

  Future<void> deleteBinding(int bindingId) async {
    await ref.read(rssRepositoryProvider).deleteBinding(bindingId);
    await reload();
    unawaited(_syncHomeWidget());
  }

  /// Refreshes all enabled RSS sources with active bindings, respecting ETag /
  /// Last-Modified caching and syncing the Android Home Widget badge on completion.
  Future<int> refreshAll() async {
    if (state.isRefreshing) return 0;
    state = state.copyWith(isRefreshing: true, clearMessage: true);
    final repo = ref.read(rssRepositoryProvider);
    var totalNew = 0;
    var failedCount = 0;

    try {
      final sources = await repo.listSources();
      final allBindings = await repo.listBindings();
      for (final src in sources) {
        if (!src.enabled) continue;
        final activeBindings = allBindings
            .where((b) => b.sourceId == src.id && b.enabled)
            .toList();
        if (activeBindings.isEmpty) continue;
        try {
          final res = await _fetcher.fetch(
            src.url,
            etag: src.etag,
            lastModified: src.lastModified,
          );
          if (!res.notModified) {
            for (final binding in activeBindings) {
              totalNew += await repo.saveMatchedItems(
                sourceId: src.id,
                binding: binding,
                entries: res.entries,
              );
            }
          }
          await repo.recordFetchSuccess(
            sourceId: src.id,
            expectedEtag: src.etag,
            expectedLastModified: src.lastModified,
            newEtag: res.etag,
            newLastModified: res.lastModified,
            fetchedAt: DateTime.now(),
          );
        } catch (e) {
          failedCount++;
          await repo.upsertSource(
            src.copyWith(
              lastFetchAt: DateTime.now(),
              lastError: e.toString(),
            ),
          );
        }
      }
      await reload();
      unawaited(_syncHomeWidget());
      final msg = failedCount > 0
          ? '刷新完成：新增 $totalNew 条（$failedCount 个源失败）'
          : totalNew > 0
              ? '发现 $totalNew 条新更新'
              : '已是最新，暂无新番资源更新';
      state = state.copyWith(isRefreshing: false, lastStatusMessage: msg);
      return totalNew;
    } catch (e) {
      state = state.copyWith(
        isRefreshing: false,
        lastStatusMessage: 'RSS 刷新失败：$e',
      );
      return 0;
    }
  }

  Future<void> markRead(int itemId) async {
    await ref.read(rssRepositoryProvider).markRead(itemId);
    await reload();
    unawaited(_syncHomeWidget());
  }

  Future<void> markAllRead({int? subjectId}) async {
    await ref.read(rssRepositoryProvider).markAllRead(subjectId: subjectId);
    await reload();
    unawaited(_syncHomeWidget());
  }

  Future<void> _syncHomeWidget() async {
    try {
      final schedules =
          await ref.read(scheduleRepositoryProvider).loadAllSeasons();
      await HomeWidgetBridge.sync(
        schedules: schedules,
        unreadBySubject: state.unreadBySubject,
        totalUnread: state.totalUnread,
      );
    } catch (_) {}
  }
}

final rssProvider = NotifierProvider<RssNotifier, RssState>(RssNotifier.new);
