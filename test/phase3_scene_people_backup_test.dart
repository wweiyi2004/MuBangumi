import 'package:flutter_test/flutter_test.dart';
import 'package:mubangumi/core/models/bangumi_models.dart';
import 'package:mubangumi/core/storage/app_database.dart';
import 'package:mubangumi/features/anime_scene/data/anime_scene_match.dart';
import 'package:mubangumi/features/backup/data/backup_archive.dart';
import 'package:mubangumi/features/backup/data/backup_service.dart';
import 'package:mubangumi/features/people/data/people_prefs_repository.dart';
import 'package:mubangumi/features/rss/data/rss_models.dart';
import 'package:mubangumi/features/rss/data/rss_repository.dart';
import 'package:mubangumi/features/schedule/data/schedule_models.dart';
import 'package:mubangumi/features/schedule/data/schedule_repository.dart';

void main() {
  group('Phase 3: Anime Scene Recognition Models & Lookup', () {
    test('parses trace.moe response, deduplicates nearby frames, and finds exact Bangumi match', () async {
      final rawA = AnimeSceneMatch.fromJson({
        'anilist': {
          'id': 154587,
          'title': {
            'native': '葬送のフリーレン',
            'romaji': 'Sousou no Frieren',
            'english': 'Frieren: Beyond Journey\'s End',
          },
          'startDate': {'year': 2023, 'month': 9},
        },
        'similarity': 0.962,
        'episode_start': 10,
        'episode_end': 10,
        'at': 742.5,
        'image': 'https://api.trace.moe/image/demo.jpg',
      });
      final rawDuplicate = AnimeSceneMatch.fromJson({
        'anilist': {'id': 154587, 'title': {'native': '葬送のフリーレン'}},
        'similarity': 0.941,
        'episode_start': 10,
        'episode_end': 10,
        'at': 744.0,
      });

      expect(rawA, isNotNull);
      expect(rawA!.episodeLabel, '第 10 集');
      expect(rawA.timeLabel, '12 分 22 秒');

      final candidates = sceneCandidates([rawA, rawDuplicate!]);
      expect(candidates.length, 1);
      expect(isClearScene(candidates), isTrue);

      final lookup = await SceneSubjectLookup.find(candidates.single, (q) async {
        return const [
          BgmSubject(
            id: 400602,
            type: 2,
            name: '葬送のフリーレン',
            nameCn: '葬送的芙莉莲',
            airdate: '2023-09-29',
          ),
        ];
      });
      expect(lookup.exact, isNotNull);
      expect(lookup.exact!.id, 400602);
    });
  });

  group('Phase 3: People Notes/Blocks & V1-Compatible Backup Archive', () {
    test('exports and re-imports full backup archive with SHA-256 verification', () async {
      final db1 = AppDatabase.inMemory();
      addTearDown(db1.close);

      await ScheduleRepository(db1).upsertItem(
        const SeasonKey(year: 2026, quarter: 3),
        const ScheduleItem(
          subjectId: 400602,
          name: '葬送のフリーレン',
          nameCn: '葬送的芙莉莲',
          weekday: 5,
        ),
      );
      final src = await RssRepository(db1).upsertSource(
        const RssSource(
          id: 0,
          name: 'Mikan',
          url: 'https://mikanani.me/RSS/Classic',
        ),
      );
      await RssRepository(db1).upsertBinding(
        RssBinding(
          id: 0,
          sourceId: src.id,
          subjectId: 400602,
          subjectName: '葬送的芙莉莲',
          seasonKey: '2026-Q3',
          matchKeywords: '芙莉莲',
        ),
      );
      await PeoplePrefsRepository(db1).save(
        const LocalPersonPref(
          username: 'SpamBot',
          note: '广告号',
          blocked: true,
          updatedAt: 1700000000000,
        ),
      );

      final archive = await BackupService(db1).exportArchive(
        owner: const BackupOwner(1001, 'alice'),
      );
      final bytes = archive.encode();

      // Decode verifies canonical SHA-256 checksum
      final decoded = BackupArchive.decode(bytes);
      expect(decoded.owner.username, 'alice');
      expect(decoded.data.containsKey(BackupCategory.schedules), isTrue);
      expect(decoded.data.containsKey(BackupCategory.rss), isTrue);
      expect(decoded.data.containsKey(BackupCategory.people), isTrue);

      // Import into a brand new v3 DB
      final db2 = AppDatabase.inMemory();
      addTearDown(db2.close);
      final summary = await BackupService(db2).importArchive(
        decoded,
        mode: BackupImportMode.merge,
      );
      expect(summary.schedulesCount, 1);
      expect(summary.rssSourcesCount, 1);
      expect(summary.rssBindingsCount, 1);
      expect(summary.peopleCount, 1);

      final people2 = await PeoplePrefsRepository(db2).loadAll();
      expect(people2.single.username, 'spambot');
      expect(people2.single.blocked, isTrue);
    });
  });
}
