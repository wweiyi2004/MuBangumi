import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/bangumi_api.dart';
import '../../../core/auth/auth_provider.dart';
import '../../../core/models/bangumi_models.dart';
import '../data/sync_repository.dart';

class SyncState {
  const SyncState({
    this.pendingCount = 0,
    this.isFlushing = false,
    this.isOffline = false,
    this.lastSyncedAt,
    this.lastError,
  });

  final int pendingCount;
  final bool isFlushing;
  final bool isOffline;
  final DateTime? lastSyncedAt;
  final String? lastError;

  SyncState copyWith({
    int? pendingCount,
    bool? isFlushing,
    bool? isOffline,
    DateTime? lastSyncedAt,
    String? lastError,
    bool clearError = false,
  }) {
    return SyncState(
      pendingCount: pendingCount ?? this.pendingCount,
      isFlushing: isFlushing ?? this.isFlushing,
      isOffline: isOffline ?? this.isOffline,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}

/// Coordinates offline-first write queuing, 600ms debounced network recovery
/// draining, and account-revision-safe execution.
class PendingSyncNotifier extends Notifier<SyncState> {
  static const int maxAutoRetries = 5;

  StreamSubscription<List<ConnectivityResult>>? _connSub;
  Timer? _recoveryDebounce;
  bool _flushInFlight = false;

  @override
  SyncState build() {
    ref.watch(authProvider.select((a) => a.accountKey));
    ref.watch(authProvider.select((a) => a.accountRevision));

    _flushInFlight = false;
    _initConnectivityWatcher();
    ref.onDispose(() {
      _connSub?.cancel();
      _recoveryDebounce?.cancel();
    });

    Future.microtask(refreshCountAndFlushIfOnline);
    return const SyncState();
  }

  void _initConnectivityWatcher() {
    _connSub?.cancel();
    try {
      _connSub = Connectivity().onConnectivityChanged.listen((results) {
        if (!ref.mounted) return;
        final offline =
            results.isEmpty || results.every((r) => r == ConnectivityResult.none);
        final wasOffline = state.isOffline;
        state = state.copyWith(isOffline: offline);
        if (!offline && (wasOffline || state.pendingCount > 0)) {
          _recoveryDebounce?.cancel();
          _recoveryDebounce = Timer(const Duration(milliseconds: 600), () {
            if (!ref.mounted) return;
            flushPending();
          });
        }
      });
    } catch (_) {
      // Safe no-op in widget test environments without platform channel.
    }
  }

  Future<void> refreshCountAndFlushIfOnline() async {
    if (!ref.mounted) return;
    final auth = ref.read(authProvider);
    final startRev = auth.accountRevision;
    final repo = ref.read(syncRepositoryProvider);
    final count = await repo.countPending(auth.accountKey);
    if (!ref.mounted || ref.read(authProvider).accountRevision != startRev) {
      return;
    }
    state = state.copyWith(pendingCount: count);
    if (count > 0 && !state.isOffline && auth.isAuthenticated) {
      await flushPending();
    }
  }

  /// Records a failed/offline episode status write into SQLite and updates count.
  Future<void> queueEpisodeStatus({
    required int subjectId,
    required int episodeId,
    required BgmEpisodeStatus status,
  }) async {
    final auth = ref.read(authProvider);
    if (auth.accountKey.isEmpty) return;
    final startRev = auth.accountRevision;
    final accountKey = auth.accountKey;
    final repo = ref.read(syncRepositoryProvider);
    await repo.enqueueEpisodeStatus(
      accountKey: accountKey,
      subjectId: subjectId,
      episodeId: episodeId,
      status: status,
    );
    final count = await repo.countPending(accountKey);
    if (!ref.mounted || ref.read(authProvider).accountRevision != startRev) {
      return;
    }
    state = state.copyWith(pendingCount: count);
  }

  Future<void> queueEpisodeBatch({
    required int subjectId,
    required int targetEpisodeId,
    required List<int> episodeIds,
  }) async {
    final auth = ref.read(authProvider);
    if (auth.accountKey.isEmpty) return;
    final startRev = auth.accountRevision;
    final accountKey = auth.accountKey;
    final repo = ref.read(syncRepositoryProvider);
    await repo.enqueueEpisodeBatch(
      accountKey: accountKey,
      subjectId: subjectId,
      targetEpisodeId: targetEpisodeId,
      episodeIds: episodeIds,
    );
    final count = await repo.countPending(accountKey);
    if (!ref.mounted || ref.read(authProvider).accountRevision != startRev) {
      return;
    }
    state = state.copyWith(pendingCount: count);
  }

  Future<void> queueBookProgress({
    required int subjectId,
    int? epStatus,
    int? volStatus,
  }) async {
    final auth = ref.read(authProvider);
    if (auth.accountKey.isEmpty) return;
    final startRev = auth.accountRevision;
    final accountKey = auth.accountKey;
    final repo = ref.read(syncRepositoryProvider);
    await repo.enqueueBookProgress(
      accountKey: accountKey,
      subjectId: subjectId,
      epStatus: epStatus,
      volStatus: volStatus,
    );
    final count = await repo.countPending(accountKey);
    if (!ref.mounted || ref.read(authProvider).accountRevision != startRev) {
      return;
    }
    state = state.copyWith(pendingCount: count);
  }

  Future<void> queueCollectionUpdate({
    required int subjectId,
    required BgmCollectionType type,
    int? rate,
    String? comment,
    List<String>? tags,
    bool? isPrivate,
  }) async {
    final auth = ref.read(authProvider);
    if (auth.accountKey.isEmpty) return;
    final startRev = auth.accountRevision;
    final accountKey = auth.accountKey;
    final repo = ref.read(syncRepositoryProvider);
    await repo.enqueueCollectionUpdate(
      accountKey: accountKey,
      subjectId: subjectId,
      type: type,
      rate: rate,
      comment: comment,
      tags: tags,
      isPrivate: isPrivate,
    );
    final count = await repo.countPending(accountKey);
    if (!ref.mounted || ref.read(authProvider).accountRevision != startRev) {
      return;
    }
    state = state.copyWith(pendingCount: count);
  }

  /// Removes a queued item by dedup key (e.g. cancelling a pending batch on undo).
  Future<void> removePendingByDedupKey(
    String dedupKey, {
    String? accountKey,
  }) async {
    final auth = ref.read(authProvider);
    final startRev = auth.accountRevision;
    final targetAcc = accountKey ?? auth.accountKey;
    if (targetAcc.isEmpty || dedupKey.isEmpty) return;
    final repo = ref.read(syncRepositoryProvider);
    await repo.removeByDedupKey(targetAcc, dedupKey);
    if (!ref.mounted || ref.read(authProvider).accountRevision != startRev) {
      return;
    }
    final count = await repo.countPending(targetAcc);
    if (!ref.mounted || ref.read(authProvider).accountRevision != startRev) {
      return;
    }
    state = state.copyWith(pendingCount: count);
  }

  bool _isPermanentClientError(Object error) {
    if (error is! DioException) return false;
    final code = error.response?.statusCode;
    return code == 400 || code == 404 || code == 422;
  }

  bool _isAuthError(Object error) {
    if (error is! DioException) return false;
    final code = error.response?.statusCode;
    return code == 401 || code == 403;
  }

  /// Drains pending sync queue items sequentially for the active account.
  Future<int> flushPending({bool includeExhausted = false}) async {
    if (_flushInFlight || state.isFlushing) return 0;
    final auth = ref.read(authProvider);
    if (!auth.isAuthenticated || auth.accountKey.isEmpty) return 0;

    final startRev = auth.accountRevision;
    final accountKey = auth.accountKey;
    final repo = ref.read(syncRepositoryProvider);
    final api = ref.read(bangumiApiProvider);

    // Acquire in-flight lock synchronously before any await to prevent double-dispatch.
    _flushInFlight = true;
    state = state.copyWith(isFlushing: true, clearError: true);

    var synced = 0;
    String? lastErr;
    var abortedByRevision = false;

    try {
      final items = await repo.listPending(accountKey);
      if (!ref.mounted || ref.read(authProvider).accountRevision != startRev) {
        abortedByRevision = true;
        return 0;
      }
      if (items.isEmpty) {
        state = state.copyWith(
          isFlushing: false,
          pendingCount: 0,
          clearError: true,
        );
        return 0;
      }

      for (final item in items) {
        // Abort cleanly if account switched mid-flush.
        if (!ref.mounted || ref.read(authProvider).accountRevision != startRev) {
          abortedByRevision = true;
          return synced;
        }
        if (!includeExhausted && item.retryCount >= maxAutoRetries) {
          lastErr = item.lastError.isNotEmpty ? item.lastError : lastErr;
          continue;
        }
        try {
          await _executeItem(api, item);
          await repo.removeItem(item.id);
          synced++;
        } catch (e) {
          if (!ref.mounted || ref.read(authProvider).accountRevision != startRev) {
            abortedByRevision = true;
            return synced;
          }
          lastErr = e.toString();
          if (_isPermanentClientError(e)) {
            await repo.markDeadLetter(
              item.id,
              '永久错误（已停止自动重试）：$lastErr',
              maxAutoRetries,
            );
          } else if (_isAuthError(e)) {
            await repo.markFailed(item.id, '鉴权失败，请重新登录后重试：$lastErr');
            break;
          } else {
            await repo.markFailed(item.id, lastErr);
          }
        }
      }

      if (!ref.mounted || ref.read(authProvider).accountRevision != startRev) {
        abortedByRevision = true;
        return synced;
      }

      final remaining = await repo.countPending(accountKey);
      if (!ref.mounted || ref.read(authProvider).accountRevision != startRev) {
        abortedByRevision = true;
        return synced;
      }
      state = state.copyWith(
        isFlushing: false,
        pendingCount: remaining,
        lastSyncedAt: synced > 0 ? DateTime.now() : state.lastSyncedAt,
        lastError: remaining > 0 ? lastErr : null,
        clearError: remaining == 0,
      );
      return synced;
    } finally {
      _flushInFlight = false;
      if (!abortedByRevision &&
          ref.mounted &&
          ref.read(authProvider).accountRevision == startRev &&
          state.isFlushing) {
        state = state.copyWith(isFlushing: false);
      }
    }
  }

  Future<void> _executeItem(BangumiApiClient api, SyncQueueItem item) async {
    final p = item.payload;
    switch (item.actionType) {
      case SyncActionType.episodeStatus:
        final epId = (p['episodeId'] as num?)?.toInt() ?? 0;
        final subjectId = (p['subjectId'] as num?)?.toInt() ?? item.subjectId;
        final status = BgmEpisodeStatus.fromCode((p['status'] as num?)?.toInt() ?? 0);
        if (epId > 0) {
          await api.updateEpisodeProgress(
            episodeId: epId,
            subjectId: subjectId,
            status: status,
          );
        }
      case SyncActionType.episodeBatch:
        final epId = (p['episodeId'] as num?)?.toInt() ?? 0;
        final subjectId = (p['subjectId'] as num?)?.toInt() ?? item.subjectId;
        final ids = (p['episodeIds'] as List?)
                ?.map((e) => (e as num).toInt())
                .toList() ??
            const <int>[];
        if (epId > 0) {
          await api.updateEpisodeProgress(
            episodeId: epId,
            subjectId: subjectId,
            status: BgmEpisodeStatus.done,
            batchWatchUpTo: true,
            batchEpisodeIds: ids,
          );
        }
      case SyncActionType.bookProgress:
        final subjectId = (p['subjectId'] as num?)?.toInt() ?? item.subjectId;
        await api.updateBookProgress(
          subjectId: subjectId,
          epStatus: (p['epStatus'] as num?)?.toInt(),
          volStatus: (p['volStatus'] as num?)?.toInt(),
        );
      case SyncActionType.collectionUpdate:
        final subjectId = (p['subjectId'] as num?)?.toInt() ?? item.subjectId;
        final type = BgmCollectionType.fromCode((p['type'] as num?)?.toInt() ?? 3);
        final tags = (p['tags'] as List?)?.map((e) => e.toString()).toList();
        await api.collectSubject(
          subjectId: subjectId,
          collectionType: type.code,
          rate: (p['rate'] as num?)?.toInt(),
          comment: p['comment']?.toString(),
          tags: tags,
          isPrivate: (p['private'] as bool?) ?? false,
        );
    }
  }
}

final pendingSyncProvider = NotifierProvider<PendingSyncNotifier, SyncState>(
  PendingSyncNotifier.new,
);

/// 10-second Undo banner model for episode taps / quick +1 progress updates.
class ProgressUndoAction {
  const ProgressUndoAction({
    required this.id,
    required this.label,
    required this.remainingSeconds,
    required this.onUndo,
  });

  final String id;
  final String label;
  final int remainingSeconds;
  final Future<void> Function() onUndo;

  ProgressUndoAction copyWith({int? remainingSeconds}) {
    return ProgressUndoAction(
      id: id,
      label: label,
      remainingSeconds: remainingSeconds ?? this.remainingSeconds,
      onUndo: onUndo,
    );
  }
}

class ProgressUndoNotifier extends Notifier<ProgressUndoAction?> {
  Timer? _ticker;

  @override
  ProgressUndoAction? build() {
    ref.watch(authProvider.select((a) => a.accountRevision));
    _ticker?.cancel();
    _ticker = null;
    ref.onDispose(() => _ticker?.cancel());
    return null;
  }

  void show({
    required String label,
    required Future<void> Function() onUndo,
    int seconds = 10,
  }) {
    _ticker?.cancel();
    final id = 'undo_${DateTime.now().microsecondsSinceEpoch}';
    state = ProgressUndoAction(
      id: id,
      label: label,
      remainingSeconds: seconds,
      onUndo: onUndo,
    );
    _ticker = Timer.periodic(const Duration(seconds: 1), (timer) {
      final current = state;
      if (current == null || current.id != id) {
        timer.cancel();
        return;
      }
      final next = current.remainingSeconds - 1;
      if (next <= 0) {
        timer.cancel();
        state = null;
      } else {
        state = current.copyWith(remainingSeconds: next);
      }
    });
  }

  Future<void> triggerUndo() async {
    final current = state;
    if (current == null) return;
    _ticker?.cancel();
    state = null;
    await current.onUndo();
  }

  void dismiss() {
    _ticker?.cancel();
    state = null;
  }
}

final progressUndoProvider =
    NotifierProvider<ProgressUndoNotifier, ProgressUndoAction?>(
  ProgressUndoNotifier.new,
);
