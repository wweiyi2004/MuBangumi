import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';

import '../../models/schedule_models.dart';

class HomeWidgetBridge {
  HomeWidgetBridge._();

  static const androidProviderName = 'TodayScheduleWidgetProvider';
  static bool get isSupported => !kIsWeb && Platform.isAndroid;

  static String encodeSchedule(
    List<SeasonSchedule> schedules,
    Map<int, int> unreadBySubject,
    int totalUnread,
  ) {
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
    await HomeWidget.saveWidgetData<String>(
      'schedule_by_day_v1',
      encodeSchedule(schedules, unreadBySubject, totalUnread),
    );
    await HomeWidget.updateWidget(
      name: androidProviderName,
      androidName: androidProviderName,
    );
  }

  static Future<void> clear() async {
    if (!isSupported) return;
    await HomeWidget.saveWidgetData<String>('schedule_by_day_v1', null);
    await HomeWidget.updateWidget(
      name: androidProviderName,
      androidName: androidProviderName,
    );
  }
}
