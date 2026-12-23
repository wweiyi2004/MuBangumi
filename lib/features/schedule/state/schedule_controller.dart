import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/bangumi_models.dart';
import '../../rss/data/rss_repository.dart';
import '../data/home_widget_bridge.dart';
import '../data/schedule_models.dart';
import '../data/schedule_reminder_service.dart';
import '../data/schedule_repository.dart';

class ScheduleState {
  const ScheduleState({
    required this.season,
    this.items = const [],
    this.isLoading = false,
  });

  final SeasonKey season;
  final List<ScheduleItem> items;
  final bool isLoading;

  SeasonSchedule get schedule => SeasonSchedule(season: season, items: items);

  ScheduleState copyWith({
    SeasonKey? season,
    List<ScheduleItem>? items,
    bool? isLoading,
  }) =>
      ScheduleState(
        season: season ?? this.season,
        items: items ?? this.items,
        isLoading: isLoading ?? this.isLoading,
      );
}

/// Manages local seasonal anime schedules, weekly notifications, and Android
/// Home Widget synchronization.
class ScheduleNotifier extends Notifier<ScheduleState> {
  int _loadToken = 0;

  @override
  ScheduleState build() {
    final current = SeasonKey.current();
    Future.microtask(() => loadSeason(current));
    return ScheduleState(season: current, isLoading: true);
  }

  Future<void> loadSeason(SeasonKey season) async {
    if (!ref.mounted) return;
    final token = ++_loadToken;
    state = state.copyWith(season: season, isLoading: true);
    try {
      final repo = ref.read(scheduleRepositoryProvider);
      final loaded = await repo.loadSeason(season);
      if (!ref.mounted || token != _loadToken) return;
      state = ScheduleState(
        season: season,
        items: loaded.items,
        isLoading: false,
      );
    } catch (_) {
      if (!ref.mounted || token != _loadToken) return;
      state = state.copyWith(isLoading: false);
    }
  }

  Future<void> addSubject(
    BgmSubject subject, {
    int? weekday,
  }) async {
    final targetSeason = state.season;
    final repo = ref.read(scheduleRepositoryProvider);
    final existingIdx =
        state.items.indexWhere((i) => i.subjectId == subject.id);
    if (existingIdx >= 0) {
      await moveItem(subject.id, weekday: weekday);
      return;
    }
    final nextOrder = _nextSortOrder(state.schedule, weekday);
    final item = ScheduleItem.fromBgmSubject(
      subject,
      weekday: weekday,
      sortOrder: nextOrder,
    );
    await repo.upsertItem(targetSeason, item);
    await _reloadAndSync(targetSeason);
  }

  int _nextSortOrder(SeasonSchedule schedule, int? weekday) {
    final bucket =
        weekday == null ? schedule.unscheduled : schedule.itemsOn(weekday);
    var next = 0;
    for (final item in bucket) {
      if (item.sortOrder >= next) next = item.sortOrder + 1;
    }
    return next;
  }

  /// Atomically moves [subjectId] to a target [weekday] (`1..7`) or `null`
  /// (待安排 pool), optionally inserting at [insertIndex] within that column,
  /// and normalizes `sortOrder` across all buckets.
  Future<void> moveItem(
    int subjectId, {
    int? weekday,
    int? insertIndex,
  }) async {
    final current = state.schedule;
    final movingIdx =
        current.items.indexWhere((item) => item.subjectId == subjectId);
    if (movingIdx < 0) return;
    final moving = current.items[movingIdx];
    final others = [
      for (final item in current.items)
        if (item.subjectId != subjectId) item,
    ];

    List<ScheduleItem> bucket(int? day) {
      final list = [
        for (final item in others)
          if (day == null ? !item.isScheduled : item.weekday == day) item,
      ]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
      return list;
    }

    final rebuilt = <ScheduleItem>[];
    for (var day = DateTime.monday; day <= DateTime.sunday; day++) {
      final dayItems = bucket(day);
      if (weekday == day) {
        final at = (insertIndex ?? dayItems.length).clamp(0, dayItems.length);
        dayItems.insert(at, moving.copyWith(weekday: day, sortOrder: at));
      }
      for (var i = 0; i < dayItems.length; i++) {
        rebuilt.add(dayItems[i].copyWith(weekday: day, sortOrder: i));
      }
    }

    final pool = bucket(null);
    if (weekday == null) {
      final at = (insertIndex ?? pool.length).clamp(0, pool.length);
      pool.insert(
        at,
        moving.copyWith(
          clearWeekday: true,
          sortOrder: at,
          reminderEnabled: false,
        ),
      );
    }
    for (var i = 0; i < pool.length; i++) {
      rebuilt.add(pool[i].copyWith(clearWeekday: true, sortOrder: i));
    }

    // Optimistic update so drag-and-drop feels instantaneous (0ms frame response).
    final targetSeason = current.season;
    if (ref.mounted) {
      state = state.copyWith(items: rebuilt, isLoading: false);
    }
    final repo = ref.read(scheduleRepositoryProvider);
    await repo.replaceSeason(targetSeason, rebuilt);
    await _reloadAndSync(targetSeason);
  }

  /// Moves [subjectId] one slot earlier (`delta = -1`) or later (`delta = +1`)
  /// inside its current day or unscheduled pool.
  Future<void> nudgeOrder(int subjectId, int delta) async {
    final current = state.schedule;
    final target = current.items
        .where((i) => i.subjectId == subjectId)
        .firstOrNull;
    if (target == null) return;
    final bucket = target.isScheduled
        ? current.itemsOn(target.weekday!)
        : current.unscheduled;
    final idx = bucket.indexWhere((i) => i.subjectId == subjectId);
    if (idx < 0) return;
    final nextIdx = (idx + delta).clamp(0, bucket.length - 1);
    if (nextIdx == idx) return;
    await moveItem(
      subjectId,
      weekday: target.weekday,
      insertIndex: nextIdx,
    );
  }

  Future<void> restoreItem(ScheduleItem item, {SeasonKey? season}) async {
    final targetSeason = season ?? state.season;
    final repo = ref.read(scheduleRepositoryProvider);
    await repo.upsertItem(targetSeason, item);
    await _reloadAndSync(targetSeason);
  }

  /// Clears all items in the active season and returns the previous snapshot
  /// so callers can offer instant one-tap Undo.
  Future<List<ScheduleItem>> clearCurrentSeason() async {
    final targetSeason = state.season;
    final previous = List<ScheduleItem>.from(state.items);
    if (previous.isEmpty) return const [];
    if (ref.mounted) {
      state = state.copyWith(items: const [], isLoading: false);
    }
    final repo = ref.read(scheduleRepositoryProvider);
    await repo.replaceSeason(targetSeason, const []);
    await _reloadAndSync(targetSeason);
    return previous;
  }

  /// Restores a previously cleared season snapshot atomically.
  Future<void> restoreSeasonItems(
    List<ScheduleItem> items, {
    SeasonKey? season,
  }) async {
    if (items.isEmpty) return;
    final targetSeason = season ?? state.season;
    final repo = ref.read(scheduleRepositoryProvider);
    await repo.replaceSeason(targetSeason, items);
    await _reloadAndSync(targetSeason);
  }

  Future<int> importFromCalendar(Map<int, List<BgmCalendarEntry>> calendar) async {
    final targetSeason = state.season;
    final repo = ref.read(scheduleRepositoryProvider);
    final existingIds = {for (final i in state.items) i.subjectId};
    final toAdd = <ScheduleItem>[];
    final nextByDay = <int, int>{
      for (var day = 1; day <= 7; day++)
        day: _nextSortOrder(state.schedule, day),
    };
    for (var day = 1; day <= 7; day++) {
      for (final entry in calendar[day] ?? const <BgmCalendarEntry>[]) {
        if (existingIds.add(entry.subject.id)) {
          final order = nextByDay[day]!;
          nextByDay[day] = order + 1;
          toAdd.add(
            ScheduleItem.fromBgmSubject(
              entry.subject,
              weekday: day,
              sortOrder: order,
            ),
          );
        }
      }
    }
    if (toAdd.isEmpty) return 0;
    await repo.upsertMany(targetSeason, toAdd);
    await _reloadAndSync(targetSeason);
    return toAdd.length;
  }

  Future<void> updateItem(ScheduleItem item) async {
    final targetSeason = state.season;
    final repo = ref.read(scheduleRepositoryProvider);
    final normalized = item.weekday == null && item.reminderEnabled
        ? item.copyWith(reminderEnabled: false)
        : item;
    await repo.upsertItem(targetSeason, normalized);
    await _reloadAndSync(targetSeason);
  }

  Future<ScheduleItem?> removeSubject(int subjectId) async {
    final targetSeason = state.season;
    final existing = state.items
        .where((i) => i.subjectId == subjectId)
        .firstOrNull;
    if (existing != null && ref.mounted) {
      state = state.copyWith(
        items: [
          for (final i in state.items)
            if (i.subjectId != subjectId) i,
        ],
      );
    }
    final repo = ref.read(scheduleRepositoryProvider);
    await repo.removeItem(targetSeason, subjectId);
    await _reloadAndSync(targetSeason);
    return existing;
  }

  Future<void> syncHomeWidgetNow() async {
    try {
      final schedRepo = ref.read(scheduleRepositoryProvider);
      final rssRepo = ref.read(rssRepositoryProvider);
      final allSchedules = await schedRepo.loadAllSeasons();
      final unreadBySubject = await rssRepo.unreadCountBySubject();
      final totalUnread =
          unreadBySubject.values.fold<int>(0, (sum, v) => sum + v);
      await HomeWidgetBridge.sync(
        schedules: allSchedules,
        unreadBySubject: unreadBySubject,
        totalUnread: totalUnread,
      );
    } catch (_) {}
  }

  Future<void> _reloadAndSync(SeasonKey targetSeason) async {
    final repo = ref.read(scheduleRepositoryProvider);
    final loaded = await repo.loadSeason(targetSeason);
    final allSchedules = await repo.loadAllSeasons();
    if (!ref.mounted) return;
    if (state.season == targetSeason) {
      state = ScheduleState(
        season: targetSeason,
        items: loaded.items,
        isLoading: false,
      );
    }
    unawaited(ScheduleReminderService.instance.syncAllSchedules(allSchedules));
    unawaited(syncHomeWidgetNow());
  }
}

final scheduleProvider = NotifierProvider<ScheduleNotifier, ScheduleState>(
  ScheduleNotifier.new,
);
