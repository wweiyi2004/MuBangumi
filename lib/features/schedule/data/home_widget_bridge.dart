import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';

import 'schedule_models.dart';

/// Pushes today's local schedule + RSS unread badge to the Android
/// `TodayScheduleWidgetProvider` and iOS WidgetKit `TodayScheduleWidget`
/// home-screen widgets.
class HomeWidgetBridge {
  HomeWidgetBridge._();

  static const androidProviderName = 'TodayScheduleWidgetProvider';
  static const iosWidgetKind = 'TodayScheduleWidget';
  static const iosAppGroupId = 'group.com.wweiyi.mubangumi';

  static bool get isSupported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  static String encodePayload({
    required List<SeasonSchedule> schedules,
    required Map<int, int> unreadBySubject,
    required int totalUnread,
  }) {
    final seasons = <String, Object>{};
    for (final schedule in schedules) {
      final days = <String, Object>{};
      for (var day = 1; day <= 7; day++) {
        final items = schedule.itemsOn(day);
        if (items.isEmpty) continue;
        days['$day'] = {
          'count': items.length,
          'lines': [
            for (final item in items.take(4))
              '${(unreadBySubject[item.subjectId] ?? 0) > 0 ? '●' : '·'} ${item.displayName}',
          ],
        };
      }
      seasons[schedule.season.id] = days;
    }
    return jsonEncode({'unread': totalUnread, 'seasons': seasons});
  }

  static Future<void> sync({
    required List<SeasonSchedule> schedules,
    required Map<int, int> unreadBySubject,
    required int totalUnread,
  }) async {
    if (!isSupported) return;
    try {
      if (Platform.isIOS) {
        await HomeWidget.setAppGroupId(iosAppGroupId);
      }
      await HomeWidget.saveWidgetData<String>(
        'schedule_by_day_v1',
        encodePayload(
          schedules: schedules,
          unreadBySubject: unreadBySubject,
          totalUnread: totalUnread,
        ),
      );
      await HomeWidget.updateWidget(
        name: androidProviderName,
        androidName: androidProviderName,
        iOSName: iosWidgetKind,
      );
    } catch (_) {
      // Non-fatal if home widget provider is not pinned yet.
    }
  }
}
