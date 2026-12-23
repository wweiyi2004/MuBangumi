import 'dart:convert';

import 'package:charset/charset.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mubangumi/core/storage/app_database.dart';
import 'package:mubangumi/features/rss/data/rss_fetcher.dart';
import 'package:mubangumi/features/rss/data/rss_models.dart';
import 'package:mubangumi/features/rss/data/rss_repository.dart';
import 'package:mubangumi/features/schedule/data/home_widget_bridge.dart';
import 'package:mubangumi/features/schedule/data/schedule_models.dart';
import 'package:mubangumi/features/schedule/data/schedule_repository.dart';

void main() {
  group('Phase 2: Local Schedule & Android Home Widget Payload', () {
    test('ScheduleRepository persists season items and HomeWidgetBridge encodes payload', () async {
      final db = AppDatabase.inMemory();
      addTearDown(db.close);
      final repo = ScheduleRepository(db);

      const season = SeasonKey(year: 2026, quarter: 3);
      await repo.upsertItem(
        season,
        const ScheduleItem(
          subjectId: 400602,
          name: '葬送のフリーレン',
          nameCn: '葬送的芙莉莲',
          weekday: 5,
          reminderEnabled: true,
          reminderHour: 22,
          reminderMinute: 0,
        ),
      );

      final loaded = await repo.loadSeason(season);
      expect(loaded.items.length, 1);
      expect(loaded.itemsOn(5).single.displayName, '葬送的芙莉莲');

      final rawJson = HomeWidgetBridge.encodePayload(
        schedules: [loaded],
        unreadBySubject: const {400602: 2},
        totalUnread: 2,
      );
      final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
      expect(decoded['unread'], 2);
      final fri = ((decoded['seasons'] as Map)['2026-Q3'] as Map)['5'] as Map;
      expect(fri['count'], 1);
      expect((fri['lines'] as List).single, '● 葬送的芙莉莲');
      expect(HomeWidgetBridge.iosWidgetKind, 'TodayScheduleWidget');
      expect(HomeWidgetBridge.iosAppGroupId, 'group.com.wweiyi.mubangumi');
    });
  });

  group('Phase 2: RSS Parser, GBK Charset Decoding & Keyword Matching', () {
    test('matchesTitle enforces multi-token AND and Latin word-boundary excludes', () {
      const binding = RssBinding(
        id: 1,
        sourceId: 1,
        subjectId: 400602,
        subjectName: '葬送的芙莉莲',
        matchKeywords: '芙莉莲 简日',
        excludeKeywords: '合集,SP,NCOP',
      );

      expect(
        binding.matchesTitle('[ANi] 葬送的芙莉莲 - 12 [1080P][简日双语]'),
        isTrue,
      );
      // Should reject SP as a word, NOT reject "Display" containing "sp"
      expect(binding.matchesTitle('[ANi] 葬送的芙莉莲 SP01 [简日]'), isFalse);
      expect(
        binding.matchesTitle('[ANi] 葬送的芙莉莲 Display 版 [简日]'),
        isTrue,
      );
      expect(binding.matchesTitle('[ANi] 葬送的芙莉莲 合集 [简日]'), isFalse);
    });

    test('parses RSS 2.0 XML + GBK encoded feed and tracks unread counts in SQLite', () async {
      const xmlText = '''<?xml version="1.0" encoding="GBK"?>
<rss version="2.0">
  <channel>
    <title>测试订阅源</title>
    <item>
      <guid>ep-12</guid>
      <title>[ANi] 葬送的芙莉莲 - 12 [简日]</title>
      <link>https://example.com/ep12</link>
      <pubDate>Fri, 20 Dec 2026 14:00:00 +0800</pubDate>
    </item>
    <item>
      <guid>ep-sp</guid>
      <title>[ANi] 葬送的芙莉莲 SP [简日]</title>
      <link>https://example.com/sp</link>
    </item>
  </channel>
</rss>''';

      final gbkBytes = gbk.encode(xmlText);
      final decoded = RssFetcher.decodeFeedBytes(
        gbkBytes,
        contentType: 'application/xml; charset=gbk',
      );
      final entries = RssFetcher.parseFeedXml(decoded);
      expect(entries.length, 2);
      expect(entries.first.title, contains('葬送的芙莉莲'));
      expect(entries.first.publishedAt, isNotNull);

      final db = AppDatabase.inMemory();
      addTearDown(db.close);
      final repo = RssRepository(db);

      final src = await repo.upsertSource(
        const RssSource(id: 0, name: 'Test', url: 'https://example.com/rss'),
      );
      final binding = await repo.upsertBinding(
        RssBinding(
          id: 0,
          sourceId: src.id,
          subjectId: 400602,
          subjectName: '葬送的芙莉莲',
          matchKeywords: '芙莉莲 简日',
        ),
      );

      final saved = await repo.saveMatchedItems(
        sourceId: src.id,
        binding: binding,
        entries: entries,
      );
      expect(saved, 1); // SP entry was excluded!

      final unread = await repo.unreadCountBySubject();
      expect(unread[400602], 1);

      await repo.markAllRead(subjectId: 400602);
      expect(await repo.unreadCountBySubject(), isEmpty);
    });
  });
}
