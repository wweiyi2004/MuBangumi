import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mubangumi/core/api/bangumi_api.dart';
import 'package:mubangumi/core/auth/auth_provider.dart';
import 'package:mubangumi/core/auth/native_cookie_bridge.dart';
import 'package:mubangumi/core/storage/app_database.dart';
import 'package:mubangumi/core/storage/legacy_migrator.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

void main() {
  group('Phase 0: Credential Domain Isolation', () {
    test('BangumiApiClient isolates v0 Bearer token from web cookies', () {
      const auth = AuthState(
        accessToken: 'secret-pat-123',
        webCookie: 'chii_auth=classic_secret; chiiNextSessionID=next_secret',
        webUserAgent: 'CustomMobileUA/1.0',
        accountRevision: 7,
      );
      final client = BangumiApiClient(auth);

      expect(client.accountRevision, 7);
      // v0 must send Bearer token ONLY, never website cookies
      expect(client.v0HeadersForTest['Authorization'], 'Bearer secret-pat-123');
      expect(client.v0HeadersForTest.containsKey('Cookie'), isFalse);

      // p1 prefers Bearer token and does not leak classic cookies alongside it
      expect(client.p1HeadersForTest['Authorization'], 'Bearer secret-pat-123');
      expect(client.p1HeadersForTest.containsKey('Cookie'), isFalse);

      // web must send Cookie + matched UA ONLY, never Bearer token
      expect(
        client.webHeadersForTest['Cookie'],
        'chii_auth=classic_secret; chiiNextSessionID=next_secret',
      );
      expect(client.webHeadersForTest['User-Agent'], 'CustomMobileUA/1.0');
      expect(client.webHeadersForTest.containsKey('Authorization'), isFalse);
    });

    test('BangumiApiClient uses next session cookie on p1 when no PAT exists', () {
      const auth = AuthState(
        webCookie: 'chiiNextSessionID=next_only',
      );
      final client = BangumiApiClient(auth);

      expect(client.v0HeadersForTest.containsKey('Authorization'), isFalse);
      expect(client.v0HeadersForTest.containsKey('Cookie'), isFalse);
      expect(client.p1HeadersForTest['Cookie'], 'chiiNextSessionID=next_only');
      expect(client.p1HeadersForTest.containsKey('Authorization'), isFalse);
    });

    test('splitCombinedSetCookies preserves Expires commas while splitting cookies', () {
      final split = NativeCookieBridge.splitCombinedSetCookies([
        'chii_auth=abc123; Expires=Wed, 23 Dec 2026 12:00:00 GMT; Path=/, cf_clearance=xyz_789; Path=/; HttpOnly',
      ]);
      expect(split, hasLength(2));
      expect(split[0], startsWith('chii_auth=abc123; Expires=Wed, 23 Dec 2026'));
      expect(split[1], startsWith('cf_clearance=xyz_789; Path=/'));
    });
  });

  group('Phase 0: Unified SQLite AppDatabase & Legacy V2 Migration', () {
    test('AppDatabase initializes all tables and supports KV & Snapshots', () async {
      final db = AppDatabase.inMemory();
      addTearDown(db.close);

      await db.setKv('test_key', 'hello_v3');
      expect(await db.getKv('test_key'), 'hello_v3');

      await db.putSnapshot(
        cacheKey: 'collections:alice:doing',
        accountKey: 'alice',
        category: 'collections',
        payload: '{"items":[1,2,3]}',
        completeness: 'complete',
      );
      final snap = await db.getSnapshot('collections:alice:doing');
      expect(snap, isNotNull);
      expect(snap!.payload, '{"items":[1,2,3]}');
      expect(snap.completeness, 'complete');

      await db.clearAccountSnapshots('alice');
      expect(await db.getSnapshot('collections:alice:doing'), isNull);
    });

    test('LegacyV2Migrator imports v2 schedules, RSS, people, drafts once idempotently', () async {
      final tempDir = await Directory.systemTemp.createTemp('mubangumi_mig_test_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      // 1. Seed synthetic v2 mubangumi_schedule.sqlite
      final schedDb = await appSqliteFactory.openDatabase(
        p.join(tempDir.path, 'mubangumi_schedule.sqlite'),
        options: OpenDatabaseOptions(
          version: 1,
          singleInstance: false,
          onCreate: (db, _) async {
            await db.execute('''
              CREATE TABLE season_schedule (
                season_key TEXT PRIMARY KEY NOT NULL,
                payload TEXT NOT NULL,
                updated_at INTEGER NOT NULL
              )
            ''');
          },
        ),
      );
      await schedDb.insert('season_schedule', {
        'season_key': '2026-Q3',
        'payload': jsonEncode({
          'season': {'year': 2026, 'quarter': 3},
          'items': [
            {
              'subjectId': 400602,
              'type': 2,
              'name': '葬送のフリーレン',
              'nameCn': '葬送的芙莉莲',
              'imageUrl': 'https://lain.bgm.tv/pic/cover/l/demo.jpg',
              'weekday': 5,
              'sortOrder': 0,
              'note': '周五必看',
              'episodeCount': 28,
              'reminderEnabled': true,
              'reminderHour': 22,
              'reminderMinute': 30,
            }
          ],
        }),
        'updated_at': 1700000000000,
      });
      await schedDb.close();

      // 2. Seed synthetic v2 mubangumi_rss.sqlite
      final rssDb = await appSqliteFactory.openDatabase(
        p.join(tempDir.path, 'mubangumi_rss.sqlite'),
        options: OpenDatabaseOptions(
          version: 1,
          singleInstance: false,
          onCreate: (db, _) async {
            await db.execute('''
              CREATE TABLE rss_sources (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                url TEXT NOT NULL,
                name TEXT NOT NULL,
                enabled INTEGER NOT NULL DEFAULT 1,
                etag TEXT NOT NULL DEFAULT '',
                last_modified TEXT NOT NULL DEFAULT '',
                last_fetch_at INTEGER,
                last_error TEXT NOT NULL DEFAULT '',
                created_at INTEGER NOT NULL
              )
            ''');
            await db.execute('''
              CREATE TABLE rss_bindings (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                source_id INTEGER NOT NULL,
                subject_id INTEGER NOT NULL,
                subject_name TEXT NOT NULL,
                season_key TEXT NOT NULL,
                match_keywords TEXT NOT NULL,
                exclude_keywords TEXT NOT NULL,
                enabled INTEGER NOT NULL DEFAULT 1,
                created_at INTEGER NOT NULL
              )
            ''');
          },
        ),
      );
      final srcId = await rssDb.insert('rss_sources', {
        'url': 'https://mikanani.me/RSS/Bangumi?bangumiId=1',
        'name': 'Mikan 测试源',
        'enabled': 1,
        'created_at': 1700000000000,
      });
      await rssDb.insert('rss_bindings', {
        'source_id': srcId,
        'subject_id': 400602,
        'subject_name': '葬送的芙莉莲',
        'season_key': '2026-Q3',
        'match_keywords': '芙莉莲 简日',
        'exclude_keywords': '合集',
        'enabled': 1,
        'created_at': 1700000000000,
      });
      await rssDb.close();

      // 3. Seed synthetic v2 mubangumi_user_preferences.sqlite
      final prefDb = await appSqliteFactory.openDatabase(
        p.join(tempDir.path, 'mubangumi_user_preferences.sqlite'),
        options: OpenDatabaseOptions(
          version: 1,
          singleInstance: false,
          onCreate: (db, _) async {
            await db.execute('''
              CREATE TABLE user_preference (
                username TEXT PRIMARY KEY NOT NULL,
                note TEXT NOT NULL DEFAULT '',
                blocked INTEGER NOT NULL DEFAULT 0,
                updated_at INTEGER NOT NULL
              )
            ''');
          },
        ),
      );
      await prefDb.insert('user_preference', {
        'username': 'troll_user',
        'note': '引战号',
        'blocked': 1,
        'updated_at': 1700000000000,
      });
      await prefDb.close();

      // Run migration into fresh unified v3 DB
      final v3 = AppDatabase(customPath: p.join(tempDir.path, AppDatabase.fileName));
      addTearDown(v3.close);

      final report = await LegacyV2Migrator.runIfNeeded(v3, legacyDir: tempDir);
      expect(report.alreadyCompleted, isFalse);
      expect(report.scheduleItemsImported, 1);
      expect(report.rssSourcesImported, 1);
      expect(report.rssBindingsImported, 1);
      expect(report.peopleImported, 1);

      // Verify second run is a fast no-op
      final second = await LegacyV2Migrator.runIfNeeded(v3, legacyDir: tempDir);
      expect(second.alreadyCompleted, isTrue);

      // Verify migrated rows in v3 DB
      final schedRows = await v3.read((db) => db.query('schedule_items'));
      expect(schedRows.length, 1);
      expect(schedRows.first['subject_id'], 400602);
      expect(schedRows.first['reminder_enabled'], 1);

      final peopleRows = await v3.read((db) => db.query('user_people'));
      expect(peopleRows.length, 1);
      expect(peopleRows.first['blocked'], 1);
    });
  });
}
