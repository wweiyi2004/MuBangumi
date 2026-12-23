import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/koma_theme.dart';
import '../data/schedule_models.dart';

class ScheduleDragPayload {
  const ScheduleDragPayload(this.item, this.season);

  final ScheduleItem item;
  final SeasonKey season;
}

const List<String> _shortWeekdays = ['', '一', '二', '三', '四', '五', '六', '日'];

/// WakeUp-style 7-column course timetable board for local seasonal anime schedules:
/// - Top "待安排" pool strip (always visible when non-empty or while dragging)
/// - True 7-column Mon–Sun grid with slot index column (1, 2, 3...)
/// - Long-press drag-and-drop across weekdays, into specific slots, back to 待安排,
///   or down to the animated red Delete Drop Zone
/// - Explicit `⋮` quick-action menu button on every cell + tap empty slot to add
class ScheduleCourseBoard extends StatefulWidget {
  const ScheduleCourseBoard({
    super.key,
    required this.schedule,
    required this.season,
    required this.unreadBySubject,
    required this.today,
    required this.onOpen,
    required this.onActions,
    required this.onPlace,
    required this.onRemove,
    required this.onTapEmptySlot,
  });

  final SeasonSchedule schedule;
  final SeasonKey season;
  final Map<int, int> unreadBySubject;
  final int today;
  final ValueChanged<ScheduleItem> onOpen;
  final ValueChanged<ScheduleItem> onActions;
  final void Function(int subjectId, {int? weekday, int? insertIndex}) onPlace;
  final ValueChanged<int> onRemove;
  final ValueChanged<int> onTapEmptySlot;

  @override
  State<ScheduleCourseBoard> createState() => _ScheduleCourseBoardState();
}

class _ScheduleCourseBoardState extends State<ScheduleCourseBoard> {
  bool _dragging = false;

  void _setDragging(bool value) {
    if (!mounted || _dragging == value) return;
    setState(() => _dragging = value);
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final schedule = widget.schedule;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Unscheduled pool strip (also drop target to unschedule while dragging)
        if (schedule.unscheduled.isNotEmpty || _dragging)
          _UnscheduledPoolBar(
            items: schedule.unscheduled,
            dragging: _dragging,
            unreadBySubject: widget.unreadBySubject,
            season: widget.season,
            onDragStarted: () => _setDragging(true),
            onDragEnded: () => _setDragging(false),
            onAccept: (payload, index) => widget.onPlace(
              payload.item.subjectId,
              weekday: null,
              insertIndex: index,
            ),
            onOpen: widget.onOpen,
            onActions: widget.onActions,
          ),

        // Subtle interaction hint strip
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
          child: Row(
            children: [
              Icon(Icons.touch_app_rounded, size: 13, color: c.inkMuted),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  _dragging
                      ? '拖到目标星期格排期，或拖到底部红色区域删除'
                      : '长按格子拖拽排表/调序 · 点右上角 ⋮ 快捷改期或删除 · 点空格加番',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10.8, color: c.inkMuted),
                ),
              ),
            ],
          ),
        ),

        // 7-Column Course Table
        Expanded(
          child: _CourseTimetableGrid(
            today: widget.today,
            schedule: schedule,
            dragging: _dragging,
            unreadBySubject: widget.unreadBySubject,
            season: widget.season,
            onDragStarted: () => _setDragging(true),
            onDragEnded: () => _setDragging(false),
            onAccept: (payload, weekday, slot) => widget.onPlace(
              payload.item.subjectId,
              weekday: weekday,
              insertIndex: slot,
            ),
            onOpen: widget.onOpen,
            onActions: widget.onActions,
            onTapEmptySlot: widget.onTapEmptySlot,
          ),
        ),

        // Animated Red Drag-to-Delete Drop Zone
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          child: _dragging
              ? _DeleteDropZone(
                  key: const ValueKey('delete-zone-on'),
                  onAccept: (payload) {
                    if (payload.season == widget.season) {
                      HapticFeedback.mediumImpact();
                      widget.onRemove(payload.item.subjectId);
                    }
                  },
                )
              : const SizedBox(key: ValueKey('delete-zone-off'), height: 0),
        ),
      ],
    );
  }
}

class _DeleteDropZone extends StatelessWidget {
  const _DeleteDropZone({super.key, required this.onAccept});

  final ValueChanged<ScheduleDragPayload> onAccept;

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return DragTarget<ScheduleDragPayload>(
      onWillAcceptWithDetails: (_) => true,
      onAcceptWithDetails: (details) => onAccept(details.data),
      builder: (context, candidate, _) {
        final active = candidate.isNotEmpty;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          decoration: BoxDecoration(
            color: active
                ? c.danger
                : c.danger.withValues(alpha: c.isDark ? 0.24 : 0.14),
            border: Border(
              top: BorderSide(
                color: c.danger.withValues(alpha: active ? 1.0 : 0.45),
                width: 1.2,
              ),
            ),
          ),
          child: SafeArea(
            top: false,
            child: SizedBox(
              height: 58,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    active ? Icons.delete_forever_rounded : Icons.delete_outline_rounded,
                    color: active ? Colors.white : c.danger,
                    size: 21,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    active ? '松手移出本季课表' : '拖到这里删除安排',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: active ? Colors.white : c.danger,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _UnscheduledPoolBar extends StatelessWidget {
  const _UnscheduledPoolBar({
    required this.items,
    required this.dragging,
    required this.unreadBySubject,
    required this.season,
    required this.onDragStarted,
    required this.onDragEnded,
    required this.onAccept,
    required this.onOpen,
    required this.onActions,
  });

  final List<ScheduleItem> items;
  final bool dragging;
  final Map<int, int> unreadBySubject;
  final SeasonKey season;
  final VoidCallback onDragStarted;
  final VoidCallback onDragEnded;
  final void Function(ScheduleDragPayload payload, int index) onAccept;
  final ValueChanged<ScheduleItem> onOpen;
  final ValueChanged<ScheduleItem> onActions;

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return DragTarget<ScheduleDragPayload>(
      onWillAcceptWithDetails: (details) => details.data.season == season,
      onAcceptWithDetails: (details) => onAccept(details.data, items.length),
      builder: (context, candidate, _) {
        final highlight = candidate.isNotEmpty;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          margin: const EdgeInsets.fromLTRB(10, 4, 10, 4),
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
          decoration: BoxDecoration(
            color: highlight
                ? c.accentSoft
                : c.surfaceSubtle,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: highlight ? c.accent : c.border,
              width: highlight ? 1.2 : 0.75,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.inbox_outlined,
                    size: 13.5,
                    color: highlight ? c.accentDeep : c.inkSecondary,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    highlight
                        ? '松手放到待安排'
                        : items.isEmpty
                            ? '待安排 · 拖到这里取消排期'
                            : '待安排（${items.length}）· 长按拖入课表或点 ⋮ 排期',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: highlight ? c.accentDeep : c.inkSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              SizedBox(
                height: 76,
                child: items.isEmpty
                    ? Center(
                        child: Text(
                          dragging ? '松手移回待安排池' : '暂无待安排番剧',
                          style: TextStyle(fontSize: 11.5, color: c.inkMuted),
                        ),
                      )
                    : ListView.separated(
                        scrollDirection: Axis.horizontal,
                        physics: const BouncingScrollPhysics(),
                        itemCount: items.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (_, idx) {
                          final item = items[idx];
                          return _PoolChipCell(
                            item: item,
                            season: season,
                            unreadCount: unreadBySubject[item.subjectId] ?? 0,
                            onDragStarted: onDragStarted,
                            onDragEnded: onDragEnded,
                            onOpen: () => onOpen(item),
                            onActions: () => onActions(item),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _PoolChipCell extends StatelessWidget {
  const _PoolChipCell({
    required this.item,
    required this.season,
    required this.unreadCount,
    required this.onDragStarted,
    required this.onDragEnded,
    required this.onOpen,
    required this.onActions,
  });

  final ScheduleItem item;
  final SeasonKey season;
  final int unreadCount;
  final VoidCallback onDragStarted;
  final VoidCallback onDragEnded;
  final VoidCallback onOpen;
  final VoidCallback onActions;

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final card = Material(
      color: c.surface,
      borderRadius: BorderRadius.circular(11),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Container(
          width: 122,
          padding: const EdgeInsets.fromLTRB(6, 5, 4, 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: c.border, width: 0.7),
          ),
          child: Row(
            children: [
              ScheduleCoverThumb(
                url: item.imageUrl,
                width: 42,
                height: 62,
                radius: 7,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      item.displayName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.8,
                        fontWeight: FontWeight.w700,
                        color: c.ink,
                        height: 1.2,
                      ),
                    ),
                    if (unreadCount > 0) ...[
                      const SizedBox(height: 3),
                      Text(
                        '+$unreadCount 更新',
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          color: c.accentDeep,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onActions,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
                  child: Icon(
                    Icons.more_vert_rounded,
                    size: 16,
                    color: c.inkMuted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return LongPressDraggable<ScheduleDragPayload>(
      data: ScheduleDragPayload(item, season),
      hapticFeedbackOnStart: true,
      delay: const Duration(milliseconds: 220),
      onDragStarted: onDragStarted,
      onDragEnd: (_) => onDragEnded(),
      onDraggableCanceled: (_, _) => onDragEnded(),
      feedback: _DragFeedbackCard(item: item),
      childWhenDragging: Opacity(opacity: 0.28, child: card),
      child: card,
    );
  }
}

/// True 7-column WakeUp-style course timetable grid.
class _CourseTimetableGrid extends StatelessWidget {
  const _CourseTimetableGrid({
    required this.today,
    required this.schedule,
    required this.dragging,
    required this.unreadBySubject,
    required this.season,
    required this.onDragStarted,
    required this.onDragEnded,
    required this.onAccept,
    required this.onOpen,
    required this.onActions,
    required this.onTapEmptySlot,
  });

  final int today;
  final SeasonSchedule schedule;
  final bool dragging;
  final Map<int, int> unreadBySubject;
  final SeasonKey season;
  final VoidCallback onDragStarted;
  final VoidCallback onDragEnded;
  final void Function(ScheduleDragPayload payload, int weekday, int slot)
      onAccept;
  final ValueChanged<ScheduleItem> onOpen;
  final ValueChanged<ScheduleItem> onActions;
  final ValueChanged<int> onTapEmptySlot;

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final itemsByDay = <int, List<ScheduleItem>>{
      for (var d = 1; d <= 7; d++) d: schedule.itemsOn(d),
    };
    final maxRows = [
      for (var d = 1; d <= 7; d++) itemsByDay[d]!.length,
    ].fold<int>(0, math.max);
    // Always keep at least 3 rows + 1 open slot row at the bottom for dropping/adding.
    final slots = math.max(3, maxRows + 1);

    return LayoutBuilder(
      builder: (context, constraints) {
        final pad = constraints.maxWidth < 400 ? 6.0 : 10.0;
        final tableWidth = math.max(0.0, constraints.maxWidth - pad * 2);
        final indexWidth = tableWidth < 360
            ? 18.0
            : tableWidth < 440
                ? 22.0
                : 30.0;
        final dayWidth = (tableWidth - indexWidth) / 7;
        final dense = dayWidth < 76;
        final rowHeight = dense
            ? (dayWidth < 50 ? 92.0 : 102.0)
            : 112.0;
        final headerHeight = dense ? 40.0 : 46.0;

        return SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: EdgeInsets.fromLTRB(pad, 0, pad, dragging ? 16 : 92),
          child: SizedBox(
            width: tableWidth,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Weekday Header Row (Mon - Sun)
                Container(
                  decoration: BoxDecoration(
                    color: c.surfaceSubtle,
                    borderRadius:
                        const BorderRadius.vertical(top: Radius.circular(14)),
                    border: Border.all(color: c.border, width: 0.8),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Row(
                    children: [
                      SizedBox(
                        width: indexWidth,
                        height: headerHeight,
                        child: Center(
                          child: Icon(
                            Icons.grid_view_rounded,
                            size: dense ? 12 : 15,
                            color: c.inkMuted,
                          ),
                        ),
                      ),
                      for (var day = 1; day <= 7; day++)
                        Expanded(
                          child: DragTarget<ScheduleDragPayload>(
                            onWillAcceptWithDetails: (d) =>
                                d.data.season == season,
                            onAcceptWithDetails: (d) => onAccept(
                              d.data,
                              day,
                              itemsByDay[day]!.length,
                            ),
                            builder: (context, candidate, _) {
                              final hot = candidate.isNotEmpty;
                              final isToday = day == today;
                              final count = itemsByDay[day]!.length;
                              return Container(
                                height: headerHeight,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: hot
                                      ? c.accent.withValues(alpha: 0.25)
                                      : isToday
                                          ? c.accentSoft
                                          : null,
                                  border: Border(
                                    left: BorderSide(
                                      color: c.border,
                                      width: 0.7,
                                    ),
                                  ),
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      dense
                                          ? _shortWeekdays[day]
                                          : weekdayLabel(day),
                                      style: TextStyle(
                                        fontSize: dense ? 12.5 : 13,
                                        fontWeight: FontWeight.w800,
                                        color: isToday || hot
                                            ? c.accentDeep
                                            : c.ink,
                                      ),
                                    ),
                                    const SizedBox(height: 1),
                                    Text(
                                      '$count',
                                      style: TextStyle(
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w600,
                                        color: isToday
                                            ? c.accentDeep.withValues(alpha: 0.8)
                                            : c.inkMuted,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                    ],
                  ),
                ),

                // Grid Rows (1..slots)
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: c.surface,
                    border: Border(
                      left: BorderSide(color: c.border, width: 0.8),
                      right: BorderSide(color: c.border, width: 0.8),
                      bottom: BorderSide(color: c.border, width: 0.8),
                    ),
                    borderRadius: const BorderRadius.vertical(
                      bottom: Radius.circular(14),
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: const BorderRadius.vertical(
                      bottom: Radius.circular(13.2),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var slot = 0; slot < slots; slot++)
                          SizedBox(
                            height: rowHeight,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Container(
                                  width: indexWidth,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: c.surfaceSubtle,
                                    border: Border(
                                      top: BorderSide(
                                        color: c.border,
                                        width: 0.7,
                                      ),
                                    ),
                                  ),
                                  child: Text(
                                    '${slot + 1}',
                                    style: TextStyle(
                                      fontSize: dense ? 10.5 : 12,
                                      fontWeight: FontWeight.w700,
                                      color: c.inkMuted,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                                for (var day = 1; day <= 7; day++)
                                  Expanded(
                                    child: _CourseSlotCell(
                                      day: day,
                                      slot: slot,
                                      isToday: day == today,
                                      dense: dense,
                                      item: slot < itemsByDay[day]!.length
                                          ? itemsByDay[day]![slot]
                                          : null,
                                      unreadCount: slot < itemsByDay[day]!.length
                                          ? (unreadBySubject[
                                                  itemsByDay[day]![slot]
                                                      .subjectId] ??
                                              0)
                                          : 0,
                                      season: season,
                                      onAccept: onAccept,
                                      onDragStarted: onDragStarted,
                                      onDragEnded: onDragEnded,
                                      onOpen: onOpen,
                                      onActions: onActions,
                                      onTapEmptySlot: () => onTapEmptySlot(day),
                                    ),
                                  ),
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
        );
      },
    );
  }
}

class _CourseSlotCell extends StatelessWidget {
  const _CourseSlotCell({
    required this.day,
    required this.slot,
    required this.isToday,
    required this.dense,
    required this.item,
    required this.unreadCount,
    required this.season,
    required this.onAccept,
    required this.onDragStarted,
    required this.onDragEnded,
    required this.onOpen,
    required this.onActions,
    required this.onTapEmptySlot,
  });

  final int day;
  final int slot;
  final bool isToday;
  final bool dense;
  final ScheduleItem? item;
  final int unreadCount;
  final SeasonKey season;
  final void Function(ScheduleDragPayload payload, int weekday, int slot)
      onAccept;
  final VoidCallback onDragStarted;
  final VoidCallback onDragEnded;
  final ValueChanged<ScheduleItem> onOpen;
  final ValueChanged<ScheduleItem> onActions;
  final VoidCallback onTapEmptySlot;

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return DragTarget<ScheduleDragPayload>(
      onWillAcceptWithDetails: (d) => d.data.season == season,
      onAcceptWithDetails: (d) => onAccept(d.data, day, slot),
      builder: (context, candidate, _) {
        final hot = candidate.isNotEmpty;
        return Container(
          padding: EdgeInsets.all(dense ? 2.5 : 3.5),
          decoration: BoxDecoration(
            color: hot
                ? c.accent.withValues(alpha: 0.22)
                : isToday
                    ? c.accentSoft.withValues(alpha: c.isDark ? 0.16 : 0.28)
                    : null,
            border: Border(
              left: BorderSide(color: c.border, width: 0.65),
              top: BorderSide(color: c.border, width: 0.65),
            ),
          ),
          child: item == null
              ? InkWell(
                  borderRadius: BorderRadius.circular(7),
                  onTap: onTapEmptySlot,
                  child: Center(
                    child: hot
                        ? Icon(
                            Icons.add_circle_rounded,
                            size: 18,
                            color: c.accentDeep,
                          )
                        : Icon(
                            Icons.add_rounded,
                            size: 13,
                            color: c.inkMuted.withValues(alpha: 0.26),
                          ),
                  ),
                )
              : _DraggableCourseCard(
                  item: item!,
                  dense: dense,
                  unreadCount: unreadCount,
                  season: season,
                  onDragStarted: onDragStarted,
                  onDragEnded: onDragEnded,
                  onOpen: () => onOpen(item!),
                  onActions: () => onActions(item!),
                ),
        );
      },
    );
  }
}

class _DraggableCourseCard extends StatelessWidget {
  const _DraggableCourseCard({
    required this.item,
    required this.dense,
    required this.unreadCount,
    required this.season,
    required this.onDragStarted,
    required this.onDragEnded,
    required this.onOpen,
    required this.onActions,
  });

  final ScheduleItem item;
  final bool dense;
  final int unreadCount;
  final SeasonKey season;
  final VoidCallback onDragStarted;
  final VoidCallback onDragEnded;
  final VoidCallback onOpen;
  final VoidCallback onActions;

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final card = Material(
      color: c.surfaceSubtle,
      borderRadius: BorderRadius.circular(dense ? 8 : 10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(dense ? 8 : 10),
            border: Border.all(
              color: c.border.withValues(alpha: 0.85),
              width: 0.6,
            ),
          ),
          child: Stack(
            children: [
              Padding(
                padding: EdgeInsets.all(dense ? 2.5 : 3.5),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: LayoutBuilder(
                        builder: (_, box) => ScheduleCoverThumb(
                          url: item.imageUrl,
                          width: box.maxWidth,
                          height: box.maxHeight,
                          radius: 6,
                        ),
                      ),
                    ),
                    const SizedBox(height: 2.5),
                    SizedBox(
                      height: 22,
                      child: Text(
                        item.displayName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: dense ? 8.8 : 9.8,
                          height: 1.12,
                          fontWeight: FontWeight.w700,
                          color: c.ink,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // Explicit top-right quick menu button (1-tap reschedule / delete)
              Positioned(
                top: 2,
                right: 2,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    onActions();
                  },
                  child: Container(
                    width: 19,
                    height: 19,
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.56),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    alignment: Alignment.center,
                    child: const Icon(
                      Icons.more_horiz_rounded,
                      size: 13,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
              if (unreadCount > 0)
                Positioned(
                  left: 2,
                  top: 2,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: c.accent,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      unreadCount > 9 ? '9+' : '$unreadCount',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 8.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              if (item.reminderEnabled && item.isScheduled)
                Positioned(
                  right: 3,
                  bottom: 24,
                  child: Container(
                    padding: const EdgeInsets.all(2.5),
                    decoration: BoxDecoration(
                      color: c.epBlue.withValues(alpha: 0.9),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.notifications_active_rounded,
                      size: 9.5,
                      color: Colors.white,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    return LongPressDraggable<ScheduleDragPayload>(
      data: ScheduleDragPayload(item, season),
      hapticFeedbackOnStart: true,
      delay: const Duration(milliseconds: 220),
      onDragStarted: onDragStarted,
      onDragEnd: (_) => onDragEnded(),
      onDraggableCanceled: (_, _) => onDragEnded(),
      feedback: _DragFeedbackCard(item: item),
      childWhenDragging: Opacity(opacity: 0.25, child: card),
      child: card,
    );
  }
}

class _DragFeedbackCard extends StatelessWidget {
  const _DragFeedbackCard({required this.item});

  final ScheduleItem item;

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return Material(
      elevation: 10,
      borderRadius: BorderRadius.circular(11),
      clipBehavior: Clip.antiAlias,
      color: c.surface,
      child: SizedBox(
        width: 74,
        height: 100,
        child: Column(
          children: [
            Expanded(
              child: ScheduleCoverThumb(
                url: item.imageUrl,
                width: 74,
                height: 76,
                radius: 0,
              ),
            ),
            Container(
              width: double.infinity,
              color: c.accentSoft,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
              child: Text(
                item.displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  color: c.accentDeep,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shared cover thumbnail used across timetable cells, list rows, and PNG posters.
class ScheduleCoverThumb extends StatelessWidget {
  const ScheduleCoverThumb({
    super.key,
    required this.url,
    required this.width,
    required this.height,
    required this.radius,
  });

  final String url;
  final double width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: url.isNotEmpty
          ? CachedNetworkImage(
              imageUrl: url,
              width: width,
              height: height,
              fit: BoxFit.cover,
              placeholder: (_, _) => Container(
                width: width,
                height: height,
                color: c.surfaceSubtle,
              ),
              errorWidget: (_, _, _) => Container(
                width: width,
                height: height,
                color: c.surfaceSubtle,
                child: Icon(Icons.movie_outlined, size: 16, color: c.inkMuted),
              ),
            )
          : Container(
              width: width,
              height: height,
              color: c.surfaceSubtle,
              child: Icon(Icons.movie_outlined, size: 16, color: c.inkMuted),
            ),
    );
  }
}

/// High-resolution 7-column course-timetable poster widget for PNG export & sharing.
class ScheduleTimetablePoster extends StatelessWidget {
  const ScheduleTimetablePoster({
    super.key,
    required this.schedule,
    this.dark = false,
  });

  final SeasonSchedule schedule;
  final bool dark;

  static const _brandPink = Color(0xFFF09199);

  @override
  Widget build(BuildContext context) {
    final bg = dark ? const Color(0xFF12141A) : const Color(0xFFF7F7FA);
    final card = dark ? const Color(0xFF1C1F28) : Colors.white;
    final ink = dark ? const Color(0xFFF2F3F7) : const Color(0xFF1D2433);
    final muted = dark ? const Color(0xFFA0A6B5) : const Color(0xFF6B7280);
    final line = dark ? const Color(0xFF2A2F3C) : const Color(0xFFE5E5EC);
    final headerBg = dark ? const Color(0xFF252A36) : const Color(0xFFF1F1F6);

    final scheduled = [
      for (var day = 1; day <= 7; day++) schedule.itemsOn(day),
    ];
    final maxRows = math.max(
      1,
      scheduled.map((l) => l.length).fold<int>(0, math.max),
    );
    final unscheduled = schedule.unscheduled;
    final placed = schedule.items.where((i) => i.isScheduled).length;
    final today = DateTime.now().weekday;

    return Container(
      width: 480,
      color: bg,
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 5,
                height: 28,
                decoration: BoxDecoration(
                  color: _brandPink,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${schedule.season.label} 新番课表',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: ink,
                      ),
                    ),
                    Text(
                      '共 ${schedule.items.length} 部 · 已排期 $placed 部',
                      style: TextStyle(fontSize: 10.5, color: muted),
                    ),
                  ],
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: _brandPink.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Text(
                  '沐番 · MuBangumi',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: _brandPink,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            decoration: BoxDecoration(
              color: card,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: line),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                Container(
                  color: headerBg,
                  height: 28,
                  child: Row(
                    children: [
                      for (var day = 1; day <= 7; day++)
                        Expanded(
                          child: Container(
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              border: Border(
                                right: day == 7
                                    ? BorderSide.none
                                    : BorderSide(color: line),
                              ),
                            ),
                            child: Text(
                              weekdayLabel(day),
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: day == today ? _brandPink : ink,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                for (var row = 0; row < maxRows; row++)
                  Container(
                    decoration: BoxDecoration(
                      border: Border(top: BorderSide(color: line)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var dayIdx = 0; dayIdx < 7; dayIdx++)
                          Expanded(
                            child: Container(
                              height: 98,
                              padding: const EdgeInsets.all(3),
                              decoration: BoxDecoration(
                                border: Border(
                                  right: dayIdx == 6
                                      ? BorderSide.none
                                      : BorderSide(color: line),
                                ),
                              ),
                              child: row < scheduled[dayIdx].length
                                  ? Column(
                                      children: [
                                        Expanded(
                                          child: ScheduleCoverThumb(
                                            url: scheduled[dayIdx][row]
                                                .imageUrl,
                                            width: double.infinity,
                                            height: double.infinity,
                                            radius: 5,
                                          ),
                                        ),
                                        const SizedBox(height: 2.5),
                                        SizedBox(
                                          height: 22,
                                          child: Text(
                                            scheduled[dayIdx][row].displayName,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            textAlign: TextAlign.center,
                                            style: TextStyle(
                                              fontSize: 8.5,
                                              height: 1.12,
                                              fontWeight: FontWeight.w700,
                                              color: ink,
                                            ),
                                          ),
                                        ),
                                      ],
                                    )
                                  : const SizedBox.shrink(),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          if (unscheduled.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              '待安排：${unscheduled.map((e) => e.displayName).join(' · ')}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10, color: muted),
            ),
          ],
        ],
      ),
    );
  }
}
