import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import 'schedule_models.dart';

/// Manages weekly local push notifications for anime in the local schedule.
class ScheduleReminderService {
  ScheduleReminderService._();

  static final ScheduleReminderService instance = ScheduleReminderService._();
  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  void Function(String payload)? _onTapPayload;
  String? _pendingPayload;

  Future<void>? _syncChain;
  List<SeasonSchedule>? _pendingAllSchedules;
  SeasonSchedule? _pendingSingleSchedule;

  static bool get isSupported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// Registers a root callback to route notification tap payloads (such as
  /// `mubangumi://subject/<id>`). Immediately flushes any buffered cold-start
  /// payload received before the UI attached.
  void setTapHandler(void Function(String payload)? handler) {
    _onTapPayload = handler;
    final pending = _pendingPayload;
    if (handler != null && pending != null && pending.isNotEmpty) {
      _pendingPayload = null;
      handler(pending);
    }
  }

  /// Returns and clears any buffered notification launch payload.
  String? consumePendingPayload() {
    final pending = _pendingPayload;
    _pendingPayload = null;
    return pending;
  }

  void _handleNotificationResponse(NotificationResponse response) {
    final payload = response.payload;
    if (payload == null || payload.isEmpty) return;
    _dispatchOrBufferPayload(payload);
  }

  void _dispatchOrBufferPayload(String payload) {
    final handler = _onTapPayload;
    if (handler != null) {
      handler(payload);
    } else {
      _pendingPayload = payload;
    }
  }

  Future<void> ensureInitialized() async {
    if (_initialized || !isSupported) return;
    try {
      tz_data.initializeTimeZones();
      final zoneInfo = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(zoneInfo.identifier));
    } catch (_) {
      // Keep default UTC/local fallback if timezone lookup fails.
    }
    try {
      const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
      const iosSettings = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: androidSettings,
          iOS: iosSettings,
        ),
        onDidReceiveNotificationResponse: _handleNotificationResponse,
      );
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp == true) {
        final payload = launch?.notificationResponse?.payload;
        if (payload != null && payload.isNotEmpty) {
          _dispatchOrBufferPayload(payload);
        }
      }
      _initialized = true;
    } catch (_) {}
  }

  Future<bool> requestPermission() async {
    if (!isSupported) return false;
    await ensureInitialized();
    try {
      if (Platform.isAndroid) {
        final android = _plugin.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
        return (await android?.requestNotificationsPermission()) ?? true;
      }
      if (Platform.isIOS) {
        final ios = _plugin.resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin>();
        return (await ios?.requestPermissions(alert: true, sound: true)) ?? false;
      }
    } catch (_) {}
    return false;
  }

  static int _seasonBucketFor(SeasonKey season) =>
      (season.year * 4 + season.quarter) & 0x3FF;

  static int notificationIdFor(SeasonKey season, int subjectId) {
    final seasonBucket = _seasonBucketFor(season);
    final subjectPart = subjectId.abs() & 0xFFFFF;
    return 10000 + (seasonBucket << 20) + subjectPart;
  }

  static bool _isNotificationInSeason(int notificationId, SeasonKey season) {
    if (notificationId < 10000) return false;
    final bucket = (notificationId - 10000) >> 20;
    return bucket == _seasonBucketFor(season);
  }

  /// Reconciles reminders across ALL seasons using a serialized latest-wins
  /// queue so concurrent edits never cancel newer alarms or wipe other seasons.
  Future<void> syncAllSchedules(List<SeasonSchedule> schedules) {
    _pendingAllSchedules = List<SeasonSchedule>.unmodifiable(schedules);
    _pendingSingleSchedule = null;
    return _syncChain ??= _drainSyncQueue();
  }

  /// Reconciles reminders for [schedule] (or across [allSchedules] if supplied).
  /// When called with only a single season, cancels only notification IDs
  /// belonging to that season so other seasons' reminders remain intact.
  Future<void> syncScheduleReminders(
    SeasonSchedule schedule, {
    List<SeasonSchedule>? allSchedules,
  }) {
    if (allSchedules != null) {
      return syncAllSchedules(allSchedules);
    }
    _pendingSingleSchedule = schedule;
    return _syncChain ??= _drainSyncQueue();
  }

  Future<void> _drainSyncQueue() async {
    try {
      while (_pendingAllSchedules != null || _pendingSingleSchedule != null) {
        final all = _pendingAllSchedules;
        final single = _pendingSingleSchedule;
        _pendingAllSchedules = null;
        _pendingSingleSchedule = null;

        if (!isSupported) continue;
        await ensureInitialized();
        if (!_initialized) continue;

        try {
          if (all != null) {
            await _plugin.cancelAll();
            for (final sched in all) {
              await _scheduleSeasonItems(sched);
            }
          } else if (single != null) {
            final pending = await _plugin.pendingNotificationRequests();
            for (final req in pending) {
              if (_isNotificationInSeason(req.id, single.season)) {
                await _plugin.cancel(id: req.id);
              }
            }
            await _scheduleSeasonItems(single);
          }
        } catch (_) {
          // Never block UI if OS notification scheduling is denied.
        }
      }
    } finally {
      _syncChain = null;
    }
  }

  Future<void> _scheduleSeasonItems(SeasonSchedule schedule) async {
    for (final item in schedule.items) {
      if (!item.reminderEnabled || !item.isScheduled) continue;
      final next = _nextWeeklyInstance(
        weekday: item.weekday!,
        hour: item.reminderHour,
        minute: item.reminderMinute,
      );
      await _plugin.zonedSchedule(
        id: notificationIdFor(schedule.season, item.subjectId),
        title: '新番放送提醒 · ${item.displayName}',
        body: '今天 ${item.reminderTimeLabel} 有更新，记得打开沐番点格子！',
        scheduledDate: next,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'mubangumi_schedule_reminders',
            '新番放送提醒',
            channelDescription: '本地新番表的每周定时更新提醒',
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
          ),
          iOS: DarwinNotificationDetails(),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
        payload: 'mubangumi://subject/${item.subjectId}',
      );
    }
  }

  tz.TZDateTime _nextWeeklyInstance({
    required int weekday,
    required int hour,
    required int minute,
  }) {
    final now = tz.TZDateTime.now(tz.local);
    var dayOffset = 0;
    var scheduled = tz.TZDateTime(
      tz.local,
      now.year,
      now.month,
      now.day,
      hour,
      minute,
    );
    while (scheduled.weekday != weekday || !scheduled.isAfter(now)) {
      dayOffset++;
      scheduled = tz.TZDateTime(
        tz.local,
        now.year,
        now.month,
        now.day + dayOffset,
        hour,
        minute,
      );
    }
    return scheduled;
  }
}
