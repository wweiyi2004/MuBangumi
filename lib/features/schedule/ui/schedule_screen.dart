import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/api/bangumi_api.dart';
import '../../../core/models/bangumi_models.dart';
import '../../../core/navigation/koma_navigator.dart';
import '../../../core/theme/koma_theme.dart';
import '../../../core/widgets/koma_ui.dart';
import '../../rss/state/rss_controller.dart';
import '../../rss/ui/rss_center_screen.dart';
import '../data/schedule_models.dart';
import '../data/schedule_reminder_service.dart';
import '../state/schedule_controller.dart';
import 'schedule_course_board.dart';

/// Local weekly anime schedule workbench with:
/// - True 7-column WakeUp-style course timetable (`课表` mode, default)
///   with long-press drag-and-drop scheduling, reordering, unschedule pool,
///   and animated red drag-to-delete zone
/// - Single-day detailed list (`列表` mode) with direct move/edit/delete buttons
/// - 1-tap Bangumi seasonal calendar import & search quick-add
/// - High-resolution 7-column PNG course-table poster export (light/dark)
class ScheduleScreen extends ConsumerStatefulWidget {
  const ScheduleScreen({super.key});

  @override
  ConsumerState<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends ConsumerState<ScheduleScreen> {
  int? _selectedWeekday = DateTime.now().weekday;
  bool _showCourseTable = true;
  bool _importing = false;

  Future<void> _importFromBangumiCalendar() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      final cal = await ref.read(bangumiApiProvider).getCalendar();
      final added =
          await ref.read(scheduleProvider.notifier).importFromCalendar(cal);
      if (!mounted) return;
      _showToast(
        added > 0 ? '已从 Bangumi 每日放送导入 $added 部新番到课表' : '当季每日放送作品均已在课表中',
      );
    } catch (e) {
      if (!mounted) return;
      _showToast('导入失败：$e');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  void _showToast(String message, {SnackBarAction? action}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          action: action,
          duration: action != null
              ? const Duration(seconds: 4)
              : const Duration(milliseconds: 2200),
        ),
      );
  }

  Future<void> _confirmClearCurrentSeason() async {
    final state = ref.read(scheduleProvider);
    if (state.items.isEmpty) {
      _showToast('当前季度课表已经是空的啦');
      return;
    }
    final count = state.items.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('清空 ${state.season.label} 课表？'),
        content: Text('将移出本季全部 $count 部新番（并同步清理定时提醒与桌面小组件），清空后仍可通过底部提示条一键撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: KomaColors.of(ctx).danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认清空'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    HapticFeedback.mediumImpact();
    final targetSeason = state.season;
    final snapshot = List<ScheduleItem>.from(state.items);
    _showToast(
      '已清空本季课表（共 $count 部）',
      action: SnackBarAction(
        label: '撤销',
        onPressed: () {
          unawaited(
            ref
                .read(scheduleProvider.notifier)
                .restoreSeasonItems(snapshot, season: targetSeason),
          );
        },
      ),
    );
    await ref.read(scheduleProvider.notifier).clearCurrentSeason();
  }

  Future<void> _removeWithUndo(int subjectId) async {
    final state = ref.read(scheduleProvider);
    final targetSeason = state.season;
    final existing = state.items
        .where((i) => i.subjectId == subjectId)
        .firstOrNull;
    if (existing != null) {
      _showToast(
        '已移出课表：${existing.displayName}',
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            unawaited(
              ref
                  .read(scheduleProvider.notifier)
                  .restoreItem(existing, season: targetSeason),
            );
          },
        ),
      );
    }
    await ref.read(scheduleProvider.notifier).removeSubject(subjectId);
  }

  Future<void> _openQuickAddDialog({int? targetWeekday}) async {
    final queryCtrl = TextEditingController();
    List<BgmSubject> results = const [];
    bool searching = false;
    var chosenDay = targetWeekday ?? (_showCourseTable ? null : _selectedWeekday);

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final c = KomaColors.of(ctx);
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            Future<void> runSearch() async {
              final q = queryCtrl.text.trim();
              if (q.isEmpty) return;
              setModalState(() => searching = true);
              try {
                final res = await ref.read(bangumiApiProvider).searchSubjects(
                      keyword: q,
                      types: const [2],
                      limit: 12,
                    );
                if (!ctx.mounted) return;
                setModalState(() {
                  results = res.items;
                  searching = false;
                });
              } catch (_) {
                if (!ctx.mounted) return;
                setModalState(() => searching = false);
              }
            }

            return Material(
              color: c.surface,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(24)),
              clipBehavior: Clip.antiAlias,
              child: SizedBox(
                height: MediaQuery.sizeOf(ctx).height * 0.78,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                  child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: c.border,
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: queryCtrl,
                          autofocus: true,
                          textInputAction: TextInputAction.search,
                          onSubmitted: (_) => runSearch(),
                          decoration: InputDecoration(
                            hintText: '搜索番剧名称加入课表…',
                            prefixIcon: const Icon(Icons.search_rounded),
                            filled: true,
                            fillColor: c.surfaceSubtle,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide.none,
                            ),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: searching ? null : runSearch,
                        child: const Text('搜索'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 36,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final day in [null, 1, 2, 3, 4, 5, 6, 7]) ...[
                          ChoiceChip(
                            label: Text(
                              day == null ? '待安排' : weekdayLabel(day),
                              style: const TextStyle(fontSize: 12),
                            ),
                            selected: chosenDay == day,
                            onSelected: (_) =>
                                setModalState(() => chosenDay = day),
                          ),
                          const SizedBox(width: 6),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: searching
                        ? const Center(child: CircularProgressIndicator())
                        : results.isEmpty
                            ? Center(
                                child: Text(
                                  '搜索动画加入「${weekdayLabel(chosenDay)}」',
                                  style: TextStyle(color: c.inkMuted),
                                ),
                              )
                            : ListView.separated(
                                itemCount: results.length,
                                separatorBuilder: (_, _) =>
                                    const SizedBox(height: 8),
                                itemBuilder: (_, idx) {
                                  final s = results[idx];
                                  return ListTile(
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    tileColor: c.surfaceSubtle,
                                    leading: ScheduleCoverThumb(
                                      url: s.images.thumb,
                                      width: 40,
                                      height: 54,
                                      radius: 8,
                                    ),
                                    title: Text(
                                      s.displayName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    subtitle: Text(
                                      s.airdate.isNotEmpty
                                          ? '${s.airdate} · ★${s.rating.score.toStringAsFixed(1)}'
                                          : '★${s.rating.score.toStringAsFixed(1)}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: c.inkMuted,
                                      ),
                                    ),
                                    trailing: IconButton(
                                      icon: Icon(
                                        Icons.add_circle_rounded,
                                        color: c.accent,
                                      ),
                                      onPressed: () async {
                                        HapticFeedback.lightImpact();
                                        await ref
                                            .read(scheduleProvider.notifier)
                                            .addSubject(s, weekday: chosenDay);
                                        if (ctx.mounted) Navigator.pop(ctx);
                                        _showToast(
                                          '已加入${weekdayLabel(chosenDay)}：${s.displayName}',
                                        );
                                      },
                                    ),
                                  );
                                },
                              ),
                  ),
                ],
              ),
                ),
              ),
            );
          },
        );
      },
    );
    queryCtrl.dispose();
  }

  /// Fast 1-tap action sheet for every timetable cell & list card:
  /// - 1-tap move to 待安排 or 周一~周日
  /// - 1-tap nudge up/down within the same day
  /// - Open subject, edit reminder & note, or delete with undo
  Future<void> _showItemActionsSheet(ScheduleItem item) async {
    HapticFeedback.selectionClick();
    final schedule = ref.read(scheduleProvider).schedule;
    final bucket = item.isScheduled
        ? schedule.itemsOn(item.weekday!)
        : schedule.unscheduled;
    final slotIndex = bucket.indexWhere((i) => i.subjectId == item.subjectId);
    final canMoveUp = slotIndex > 0;
    final canMoveDown = slotIndex >= 0 && slotIndex < bucket.length - 1;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final c = KomaColors.of(ctx);
        return Material(
          color: c.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 22),
            child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: c.border,
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      ScheduleCoverThumb(
                        url: item.imageUrl,
                        width: 44,
                        height: 60,
                        radius: 9,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.displayName,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w800,
                                color: c.ink,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              item.isScheduled
                                  ? '当前：${weekdayLabel(item.weekday)} · 第 ${slotIndex + 1} 节'
                                  : '当前：待安排池',
                              style: TextStyle(fontSize: 12, color: c.inkMuted),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: '打开条目详情',
                        icon: Icon(Icons.open_in_new_rounded, color: c.accentDeep),
                        onPressed: () {
                          Navigator.pop(ctx);
                          KomaNav.toSubjectById(context, item.subjectId);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    '一键排期 / 改到星期',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: c.inkSecondary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: [
                      for (final day in [null, 1, 2, 3, 4, 5, 6, 7])
                        ChoiceChip(
                          label: Text(
                            day == null ? '待安排' : weekdayLabel(day),
                            style: const TextStyle(fontSize: 12.5),
                          ),
                          selected: item.weekday == day,
                          onSelected: (_) async {
                            Navigator.pop(ctx);
                            HapticFeedback.selectionClick();
                            await ref
                                .read(scheduleProvider.notifier)
                                .moveItem(item.subjectId, weekday: day);
                            _showToast(
                              '已移到${weekdayLabel(day)}：${item.displayName}',
                            );
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: !canMoveUp
                              ? null
                              : () async {
                                  Navigator.pop(ctx);
                                  await ref
                                      .read(scheduleProvider.notifier)
                                      .nudgeOrder(item.subjectId, -1);
                                },
                          icon: const Icon(Icons.arrow_upward_rounded, size: 17),
                          label: const Text('前移一位'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: !canMoveDown
                              ? null
                              : () async {
                                  Navigator.pop(ctx);
                                  await ref
                                      .read(scheduleProvider.notifier)
                                      .nudgeOrder(item.subjectId, 1);
                                },
                          icon:
                              const Icon(Icons.arrow_downward_rounded, size: 17),
                          label: const Text('后移一位'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      item.reminderEnabled
                          ? Icons.notifications_active_rounded
                          : Icons.notifications_none_rounded,
                      color: item.reminderEnabled ? c.epBlue : c.inkSecondary,
                    ),
                    title: const Text('每周更新提醒与备注'),
                    subtitle: Text(
                      item.reminderEnabled && item.isScheduled
                          ? '每${weekdayLabel(item.weekday)} ${item.reminderTimeLabel}${item.note.isNotEmpty ? ' · ${item.note}' : ''}'
                          : (item.note.isNotEmpty ? item.note : '设置放送提醒时间或字幕组备注'),
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () {
                      Navigator.pop(ctx);
                      _editReminderAndNoteSheet(item);
                    },
                  ),
                  const SizedBox(height: 6),
                  FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      backgroundColor:
                          c.danger.withValues(alpha: c.isDark ? 0.22 : 0.12),
                      foregroundColor: c.danger,
                    ),
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await _removeWithUndo(item.subjectId);
                    },
                    icon: const Icon(Icons.delete_outline_rounded, size: 19),
                    label: const Text('删除安排（移出本季课表）'),
                  ),
                ],
              ),
            ),
          ),
          ),
        );
      },
    );
  }

  Future<void> _editReminderAndNoteSheet(ScheduleItem item) async {
    var chosenDay = item.weekday;
    var reminderOn = item.reminderEnabled;
    var hour = item.reminderHour;
    var minute = item.reminderMinute;
    final noteCtrl = TextEditingController(text: item.note);

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final c = KomaColors.of(ctx);
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Material(
              color: c.surface,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(24)),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  18,
                  14,
                  18,
                  18 + MediaQuery.viewInsetsOf(ctx).bottom,
                ),
                child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('每周放送定时提醒'),
                    subtitle: Text(
                      chosenDay == null
                          ? '请先排到具体星期后再开启提醒'
                          : '每${weekdayLabel(chosenDay)} ${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}',
                    ),
                    value: reminderOn,
                    onChanged: chosenDay == null
                        ? null
                        : (v) async {
                            if (v) {
                              final granted = await ScheduleReminderService
                                  .instance
                                  .requestPermission();
                              if (!ctx.mounted) return;
                              if (!granted) {
                                _showToast('未授予通知权限，无法开启放送提醒');
                                setModalState(() => reminderOn = false);
                                return;
                              }
                            }
                            if (!ctx.mounted) return;
                            setModalState(() => reminderOn = v);
                          },
                  ),
                  if (reminderOn && chosenDay != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        icon: const Icon(Icons.access_time_rounded, size: 18),
                        label: Text(
                          '调整提醒时间：${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}',
                        ),
                        onPressed: () async {
                          final picked = await showTimePicker(
                            context: ctx,
                            initialTime: TimeOfDay(hour: hour, minute: minute),
                          );
                          if (picked != null) {
                            setModalState(() {
                              hour = picked.hour;
                              minute = picked.minute;
                            });
                          }
                        },
                      ),
                    ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: noteCtrl,
                    decoration: InputDecoration(
                      labelText: '个人备注（如字幕组 / 平台）',
                      filled: true,
                      fillColor: c.surfaceSubtle,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('取消'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () async {
                          await ref.read(scheduleProvider.notifier).updateItem(
                                item.copyWith(
                                  reminderEnabled: reminderOn,
                                  reminderHour: hour,
                                  reminderMinute: minute,
                                  note: noteCtrl.text.trim(),
                                ),
                              );
                          if (ctx.mounted) Navigator.pop(ctx);
                        },
                        child: const Text('保存'),
                      ),
                    ],
                  ),
                ],
              ),
              ),
            );
          },
        );
      },
    );
    noteCtrl.dispose();
  }

  /// Opens a crisp 7-column course-table PNG poster preview dialog (Light/Dark)
  /// and exports at 2.5x resolution via system share sheet.
  Future<void> _openPosterExportDialog() async {
    final state = ref.read(scheduleProvider);
    if (state.items.isEmpty) {
      _showToast('当前季度课表还是空的，先加几部新番再导出吧');
      return;
    }
    final posterKey = GlobalKey();
    var darkPoster = Theme.of(context).brightness == Brightness.dark;
    var exporting = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final c = KomaColors.of(ctx);
          Future<void> captureAndShare() async {
            if (exporting) return;
            setDialogState(() => exporting = true);
            try {
              await WidgetsBinding.instance.endOfFrame;
              final boundary = posterKey.currentContext?.findRenderObject()
                  as RenderRepaintBoundary?;
              if (boundary == null) {
                throw StateError('海报画布尚未就绪');
              }
              final image = await boundary.toImage(pixelRatio: 2.5);
              final bytes =
                  await image.toByteData(format: ui.ImageByteFormat.png);
              image.dispose();
              if (bytes == null) throw StateError('PNG 编码失败');
              final dir = await getTemporaryDirectory();
              final safeId =
                  state.season.id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
              final file = File('${dir.path}/mubangumi_schedule_$safeId.png');
              await file.writeAsBytes(bytes.buffer.asUint8List(), flush: true);
              final shareOrigin = ctx.mounted ? komaShareOrigin(ctx) : null;
              if (ctx.mounted) Navigator.pop(ctx);
              await SharePlus.instance.share(
                ShareParams(
                  files: [XFile(file.path, mimeType: 'image/png')],
                  text: '沐番 · ${state.season.label} 新番课表',
                  sharePositionOrigin: shareOrigin,
                ),
              );
            } catch (e) {
              if (ctx.mounted) {
                setDialogState(() => exporting = false);
              }
              _showToast('导出海报失败：$e');
            }
          }

          return Dialog(
            backgroundColor: c.surface,
            insetPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 24),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Text(
                        '导出 7 列课表海报',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: c.ink,
                        ),
                      ),
                      const Spacer(),
                      SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(value: false, label: Text('浅色')),
                          ButtonSegment(value: true, label: Text('深色')),
                        ],
                        selected: {darkPoster},
                        showSelectedIcon: false,
                        style: const ButtonStyle(
                          visualDensity: VisualDensity.compact,
                        ),
                        onSelectionChanged: (s) =>
                            setDialogState(() => darkPoster = s.single),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Flexible(
                    child: SingleChildScrollView(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: RepaintBoundary(
                          key: posterKey,
                          child: ScheduleTimetablePoster(
                            schedule: state.schedule,
                            dark: darkPoster,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: exporting ? null : () => Navigator.pop(ctx),
                        child: const Text('取消'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        onPressed: exporting ? null : captureAndShare,
                        icon: exporting
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.ios_share_rounded, size: 17),
                        label: const Text('分享 PNG 海报'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final state = ref.watch(scheduleProvider);
    final rss = ref.watch(rssProvider);
    final schedule = state.schedule;

    final visibleItems = _selectedWeekday == null
        ? schedule.unscheduled
        : schedule.itemsOn(_selectedWeekday!);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        backgroundColor: c.bg,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 0,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 32, height: 32),
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.chevron_left_rounded, size: 22),
              onPressed: () => ref
                  .read(scheduleProvider.notifier)
                  .loadSeason(state.season.previous),
            ),
            Flexible(
              child: Text(
                state.season.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: c.ink,
                ),
              ),
            ),
            IconButton(
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 32, height: 32),
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.chevron_right_rounded, size: 22),
              onPressed: () => ref
                  .read(scheduleProvider.notifier)
                  .loadSeason(state.season.next),
            ),
          ],
        ),
        actions: [
          Stack(
            children: [
              IconButton(
                tooltip: 'RSS 追番订阅',
                icon: const Icon(Icons.rss_feed_rounded),
                onPressed: () => Navigator.of(context).push(
                  komaRoute(const RssCenterScreen()),
                ),
              ),
              if (rss.totalUnread > 0)
                Positioned(
                  right: 8,
                  top: 8,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: c.accent,
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      rss.totalUnread > 99 ? '99+' : '${rss.totalUnread}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          IconButton(
            tooltip: '导出课表 PNG 海报',
            icon: const Icon(Icons.ios_share_rounded, size: 21),
            onPressed: _openPosterExportDialog,
          ),
          PopupMenuButton<String>(
            tooltip: '课表更多操作',
            icon: _importing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.more_vert_rounded),
            color: c.surfaceElevated,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: c.border, width: 0.7),
            ),
            onSelected: (value) {
              if (value == 'import') {
                unawaited(_importFromBangumiCalendar());
              } else if (value == 'clear') {
                unawaited(_confirmClearCurrentSeason());
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem<String>(
                value: 'import',
                enabled: !_importing,
                child: Row(
                  children: [
                    Icon(
                      Icons.download_for_offline_outlined,
                      size: 18,
                      color: c.ink,
                    ),
                    const SizedBox(width: 10),
                    const Text('导入 Bangumi 每日放送'),
                  ],
                ),
              ),
              PopupMenuItem<String>(
                value: 'clear',
                enabled: schedule.items.isNotEmpty,
                child: Row(
                  children: [
                    Icon(
                      Icons.delete_sweep_outlined,
                      size: 18,
                      color: schedule.items.isNotEmpty ? c.danger : c.inkMuted,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '清空本季课表',
                      style: TextStyle(
                        color:
                            schedule.items.isNotEmpty ? c.danger : c.inkMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: c.accent,
        foregroundColor: Colors.white,
        onPressed: () => _openQuickAddDialog(),
        icon: const Icon(Icons.add_rounded),
        label: const Text('加番入表'),
      ),
      body: Column(
        children: [
          // Top Mode Switcher: 课表视图 ↔ 列表视图 + Count
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: c.surfaceSubtle,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: c.border, width: 0.7),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _ViewModeTab(
                        icon: Icons.calendar_view_week_rounded,
                        label: '课表',
                        selected: _showCourseTable,
                        onTap: () {
                          if (_showCourseTable) return;
                          HapticFeedback.selectionClick();
                          setState(() => _showCourseTable = true);
                        },
                      ),
                      _ViewModeTab(
                        icon: Icons.view_list_rounded,
                        label: '列表',
                        selected: !_showCourseTable,
                        onTap: () {
                          if (!_showCourseTable) return;
                          HapticFeedback.selectionClick();
                          setState(() => _showCourseTable = false);
                        },
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                Text(
                  '共 ${schedule.items.length} 部 · 待安排 ${schedule.unscheduled.length} 部',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: c.inkMuted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),

          if (!_showCourseTable)
            SizedBox(
              height: 50,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                children: [
                  for (final day in [1, 2, 3, 4, 5, 6, 7, null]) ...[
                    _DayPill(
                      label: day == null
                          ? '待安排 (${schedule.unscheduled.length})'
                          : '${weekdayLabel(day)} (${schedule.itemsOn(day).length})',
                      isToday: day == DateTime.now().weekday,
                      selected: _selectedWeekday == day,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() => _selectedWeekday = day);
                      },
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
            ),

          Expanded(
            child: state.isLoading
                ? const Center(child: CircularProgressIndicator())
                : _showCourseTable
                    ? ScheduleCourseBoard(
                        schedule: schedule,
                        season: state.season,
                        unreadBySubject: rss.unreadBySubject,
                        today: DateTime.now().weekday,
                        onOpen: (item) =>
                            KomaNav.toSubjectById(context, item.subjectId),
                        onActions: _showItemActionsSheet,
                        onPlace: (subjectId, {weekday, insertIndex}) {
                          HapticFeedback.selectionClick();
                          unawaited(
                            ref.read(scheduleProvider.notifier).moveItem(
                                  subjectId,
                                  weekday: weekday,
                                  insertIndex: insertIndex,
                                ),
                          );
                        },
                        onRemove: (subjectId) =>
                            unawaited(_removeWithUndo(subjectId)),
                        onTapEmptySlot: (day) =>
                            unawaited(_openQuickAddDialog(targetWeekday: day)),
                      )
                    : visibleItems.isEmpty
                        ? _buildEmptyDayView(c)
                        : _buildSingleDayList(c, visibleItems, rss),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyDayView(KomaColors c) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.calendar_today_rounded,
              size: 42,
              color: c.inkMuted.withValues(alpha: 0.45),
            ),
            const SizedBox(height: 12),
            Text(
              '${weekdayLabel(_selectedWeekday)}还没有安排新番',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: c.ink,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '可切到「课表」视图直接拖拽排期，或点右上角导入 Bangumi 每日放送。',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: c.inkMuted),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSingleDayList(
    KomaColors c,
    List<ScheduleItem> visibleItems,
    RssState rss,
  ) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
      itemCount: visibleItems.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (_, idx) {
        final item = visibleItems[idx];
        final unread = rss.unreadBySubject[item.subjectId] ?? 0;
        return KomaCard(
          onTap: () => KomaNav.toSubjectById(context, item.subjectId),
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              ScheduleCoverThumb(
                url: item.imageUrl,
                width: 50,
                height: 68,
                radius: 10,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            item.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: c.ink,
                            ),
                          ),
                        ),
                        if (unread > 0)
                          Container(
                            margin: const EdgeInsets.only(left: 6),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: c.accent,
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              'RSS +$unread',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        if (item.episodeCount > 0)
                          Text(
                            '共 ${item.episodeCount} 话',
                            style: TextStyle(fontSize: 12, color: c.inkMuted),
                          ),
                        if (item.reminderEnabled)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.notifications_active_rounded,
                                size: 13,
                                color: c.epBlue,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                item.reminderTimeLabel,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: c.epBlue,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        if (item.note.isNotEmpty)
                          Text(
                            item.note,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: c.inkSecondary,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '改期 / 调序 / 删除',
                icon: Icon(Icons.more_vert_rounded, color: c.inkMuted),
                onPressed: () => _showItemActionsSheet(item),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ViewModeTab extends StatelessWidget {
  const _ViewModeTab({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? c.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: selected ? c.accentDeep : c.inkMuted),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? c.ink : c.inkMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DayPill extends StatelessWidget {
  const _DayPill({
    required this.label,
    required this.selected,
    required this.isToday,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool isToday;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? c.accent : c.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? c.accent
                : isToday
                    ? c.accent.withValues(alpha: 0.5)
                    : c.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: selected || isToday ? FontWeight.w700 : FontWeight.w500,
            color: selected ? Colors.white : c.ink,
          ),
        ),
      ),
    );
  }
}
