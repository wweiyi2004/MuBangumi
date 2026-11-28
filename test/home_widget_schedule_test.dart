import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mubangumi/core/widget/home_widget_bridge.dart';
import 'package:mubangumi/models/schedule_models.dart';

void main() {
  test('widget snapshot preserves each quarter and weekday independently', () {
    ScheduleItem item(int id, int day) => ScheduleItem(
      subjectId: id,
      name: '节目$id',
      nameCn: '',
      imageUrl: '',
      weekday: day,
    );
    final data =
        jsonDecode(
              HomeWidgetBridge.encodeSchedule(
                [
                  SeasonSchedule(
                    season: const SeasonKey(year: 2026, quarter: 2),
                    items: [item(1, 1)],
                  ),
                  SeasonSchedule(
                    season: const SeasonKey(year: 2026, quarter: 3),
                    items: [
                      item(2, 7),
                      for (var i = 3; i <= 7; i++) item(i, 1),
                    ],
                  ),
                ],
                {2: 3},
                3,
              ),
            )
            as Map;
    final days = data['seasons']['2026-Q3'];
    expect(days['1']['count'], 5);
    expect(days['1']['lines'], hasLength(4));
    expect(days['7']['lines'], ['● 节目2']);
    expect(days['2'], isNull);
    expect(data['seasons']['2026-Q2']['1']['lines'], ['· 节目1']);
    expect(data['unread'], 3);
  });
}
