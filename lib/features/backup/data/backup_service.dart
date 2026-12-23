import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart';

import '../../../core/storage/app_database.dart';
import '../../people/data/people_prefs_repository.dart';
import '../../rss/data/rss_repository.dart';
import '../../schedule/data/schedule_models.dart';
import '../../schedule/data/schedule_repository.dart';
import 'backup_archive.dart';

class BackupImportSummary {
  const BackupImportSummary({
    required this.schedulesCount,
    required this.rssSourcesCount,
    required this.rssBindingsCount,
    required this.peopleCount,
    required this.draftsCount,
  });

  final int schedulesCount;
  final int rssSourcesCount;
  final int rssBindingsCount;
  final int peopleCount;
  final int draftsCount;
}

/// Exports unified `mubangumi_v3.sqlite` data into v1-compatible [BackupArchive]
/// and imports both v2 & v3 backups with merge or replace semantics.
class BackupService {
  BackupService(this._db);

  final AppDatabase _db;

  Future<BackupArchive> exportArchive({required BackupOwner owner}) async {
    final schedRepo = ScheduleRepository(_db);
    final rssRepo = RssRepository(_db);
    final peopleRepo = PeoplePrefsRepository(_db);

    final schedules = await schedRepo.loadAllSeasons();
    final sources = await rssRepo.listSources();
    final bindings = await rssRepo.listBindings();
    final people = await peopleRepo.loadAll();

    final sourceUrlById = {for (final s in sources) s.id: s.url};
    final rows = <BackupCategory, List<Map<String, dynamic>>>{};

    if (schedules.isNotEmpty) {
      rows[BackupCategory.schedules] = [
        for (final s in schedules) s.toJson(),
      ];
    }

    if (sources.isNotEmpty) {
      final rssRows = <Map<String, dynamic>>[];
      for (var i = 0; i < sources.length; i++) {
        final s = sources[i];
        rssRows.add({
          'kind': 'source',
          'url': s.url,
          'name': s.name,
          'enabled': s.enabled,
          'created_at': (s.createdAt ?? DateTime.now()).millisecondsSinceEpoch,
          'position': i,
        });
      }
      var bPos = 0;
      for (final b in bindings) {
        final url = sourceUrlById[b.sourceId];
        if (url == null) continue;
        rssRows.add({
          'kind': 'binding',
          'source_url': url,
          'subject_id': b.subjectId,
          'subject_name': b.subjectName,
          'season_key': b.seasonKey,
          'match_keywords': b.matchKeywords,
          'exclude_keywords': b.excludeKeywords,
          'enabled': b.enabled,
          'created_at': (b.createdAt ?? DateTime.now()).millisecondsSinceEpoch,
          'position': bPos++,
        });
      }
      rows[BackupCategory.rss] = rssRows;
    }

    if (people.isNotEmpty) {
      rows[BackupCategory.people] = [
        for (final p in people)
          {
            'username': p.key,
            'note': p.note,
            'blocked': p.blocked,
            'updated_at': p.updatedAt,
          },
      ];
    }

    // Export community & private-message drafts belonging to this owner
    final ownerKey = owner.username.trim().toLowerCase();
    final draftRows = await _db.read((db) async {
      if (ownerKey.isNotEmpty && ownerKey != 'local_user') {
        return db.query(
          'drafts',
          where: 'account_key = ?',
          whereArgs: [ownerKey],
          orderBy: 'updated_at DESC',
        );
      }
      return db.query('drafts', orderBy: 'updated_at DESC');
    });
    final communityRows = <Map<String, dynamic>>[];
    final privateRows = <Map<String, dynamic>>[];
    for (final d in draftRows) {
      final kind = d['kind']?.toString() ?? '';
      final draftKey = d['draft_key']?.toString() ?? '';
      final title = d['title']?.toString() ?? '';
      final body = d['body']?.toString() ?? '';
      if (title.isEmpty && body.isEmpty) continue;
      final updatedAt = (d['updated_at'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch;
      if (kind == 'community') {
        List<dynamic> target = const [];
        try {
          final parsed = jsonDecode(draftKey);
          if (parsed is List && parsed.length > 1) {
            target = parsed.sublist(1);
          } else if (parsed is List) {
            target = parsed;
          }
        } catch (_) {
          if (draftKey.isNotEmpty) target = draftKey.split(':');
        }
        if (target.isEmpty) continue;
        communityRows.add({
          'target': target,
          'title': title,
          'content': body,
          'updated_at': updatedAt,
        });
      } else if (kind == 'pm_reply') {
        final parts = draftKey.split(':');
        final peer = parts.length >= 3 ? parts.sublist(2).join(':') : '';
        if (peer.isEmpty) continue;
        privateRows.add({
          'peer': peer,
          'title': title,
          'content': body,
          'meta_json': d['meta_json']?.toString() ?? '{}',
          'updated_at': updatedAt,
        });
      }
    }
    if (communityRows.isNotEmpty) {
      rows[BackupCategory.communityDrafts] = communityRows;
    }
    if (privateRows.isNotEmpty) {
      rows[BackupCategory.privateDrafts] = privateRows;
    }

    return BackupArchive.create(owner: owner, data: rows);
  }

  Future<BackupImportSummary> importArchive(
    BackupArchive archive, {
    required BackupImportMode mode,
    String? targetAccountKey,
  }) async {
    var schedCount = 0;
    var srcCount = 0;
    var bindCount = 0;
    var peopleCount = 0;
    var draftsCount = 0;
    final rawTarget = targetAccountKey?.trim().toLowerCase() ?? '';
    final effectiveAccount = rawTarget.isNotEmpty
        ? rawTarget
        : archive.owner.username.trim().toLowerCase();

    await _db.write((db) async {
      await db.transaction((txn) async {
        // 1. Schedules (pre-validate before replacing to avoid wiping on malformed/empty data)
        final schedRows = archive.data[BackupCategory.schedules];
        if (schedRows != null) {
          final parsedSchedules = <({String seasonId, ScheduleItem item})>[];
          for (final seasonRow in schedRows) {
            final rawSeason = seasonRow['season'];
            if (rawSeason is! Map) {
              throw const BackupException('新番表数据缺少有效的季度字段');
            }
            final season = SeasonKey.fromJson(
              Map<String, dynamic>.from(rawSeason),
            );
            final items = (seasonRow['items'] as List? ?? const []);
            for (final raw in items) {
              if (raw is! Map) continue;
              final item =
                  ScheduleItem.fromJson(Map<String, dynamic>.from(raw));
              if (item.subjectId <= 0) continue;
              parsedSchedules.add((seasonId: season.id, item: item));
            }
          }
          if (mode == BackupImportMode.replace && parsedSchedules.isNotEmpty) {
            await txn.delete('schedule_items');
          }
          for (final entry in parsedSchedules) {
            await txn.insert(
              'schedule_items',
              entry.item.toRow(entry.seasonId),
              conflictAlgorithm: mode == BackupImportMode.replace
                  ? ConflictAlgorithm.replace
                  : ConflictAlgorithm.ignore,
            );
            schedCount++;
          }
        }

        // 2. RSS sources & bindings (never cascade-delete existing sources if backup has none)
        final rssRows = archive.data[BackupCategory.rss];
        if (rssRows != null) {
          final validSources = <Map<String, dynamic>>[];
          final validBindings = <Map<String, dynamic>>[];
          for (final row in rssRows) {
            final kind = row['kind'];
            if (kind == 'source') {
              final url = row['url']?.toString().trim() ?? '';
              final name = row['name']?.toString().trim() ?? '';
              if (url.isNotEmpty && name.isNotEmpty) validSources.add(row);
            } else if (kind == 'binding') {
              final subjectId = (row['subject_id'] as num?)?.toInt() ?? 0;
              if (subjectId > 0) validBindings.add(row);
            }
          }
          if (mode == BackupImportMode.replace) {
            if (validSources.isEmpty) {
              throw const BackupException(
                '备份中的 RSS 数据不包含有效订阅源，已中止覆盖以免清空现有订阅',
              );
            }
            await txn.delete('rss_sources');
          }
          final urlToId = <String, int>{};
          for (final row in validSources) {
            final url = row['url']!.toString().trim();
            final name = row['name']!.toString().trim();
            final existing = await txn.query(
              'rss_sources',
              columns: const ['id'],
              where: 'url = ?',
              whereArgs: [url],
              limit: 1,
            );
            if (existing.isNotEmpty) {
              urlToId[url] = (existing.first['id'] as num).toInt();
            } else {
              final id = await txn.insert('rss_sources', {
                'url': url,
                'name': name,
                'enabled': row['enabled'] == false ? 0 : 1,
                'etag': '',
                'last_modified': '',
                'last_error': '',
                'created_at': (row['created_at'] as num?)?.toInt() ??
                    DateTime.now().millisecondsSinceEpoch,
                'position': (row['position'] as num?)?.toInt() ?? 0,
              });
              urlToId[url] = id;
              srcCount++;
            }
          }
          // In merge mode, allow binding-only backups to attach to existing sources
          if (validSources.isEmpty && validBindings.isNotEmpty) {
            final existingSources = await txn.query(
              'rss_sources',
              columns: const ['id', 'url'],
            );
            for (final s in existingSources) {
              final u = s['url']?.toString().trim() ?? '';
              final id = (s['id'] as num?)?.toInt();
              if (u.isNotEmpty && id != null) urlToId[u] = id;
            }
          }
          for (final row in validBindings) {
            final srcId = urlToId[row['source_url']?.toString().trim() ?? ''];
            final subjectId = (row['subject_id'] as num?)?.toInt() ?? 0;
            if (srcId == null || subjectId <= 0) continue;
            final res = await txn.insert(
              'rss_bindings',
              {
                'source_id': srcId,
                'subject_id': subjectId,
                'subject_name': row['subject_name']?.toString() ?? '',
                'season_key': row['season_key']?.toString() ?? '',
                'match_keywords': row['match_keywords']?.toString() ?? '',
                'exclude_keywords': row['exclude_keywords']?.toString() ?? '',
                'enabled': row['enabled'] == false ? 0 : 1,
                'created_at': (row['created_at'] as num?)?.toInt() ??
                    DateTime.now().millisecondsSinceEpoch,
                'position': (row['position'] as num?)?.toInt() ?? 0,
              },
              conflictAlgorithm: mode == BackupImportMode.replace
                  ? ConflictAlgorithm.replace
                  : ConflictAlgorithm.ignore,
            );
            if (res > 0) bindCount++;
          }
        }

        // 3. People notes & blocks
        final peopleRows = archive.data[BackupCategory.people];
        if (peopleRows != null) {
          final validPeople = <({String u, Map<String, dynamic> row})>[];
          for (final row in peopleRows) {
            final u = row['username']?.toString().trim().toLowerCase() ?? '';
            if (u.isNotEmpty) validPeople.add((u: u, row: row));
          }
          if (mode == BackupImportMode.replace && validPeople.isNotEmpty) {
            await txn.delete('user_people');
          }
          for (final entry in validPeople) {
            await txn.insert(
              'user_people',
              {
                'username': entry.u,
                'note': entry.row['note']?.toString() ?? '',
                'blocked': entry.row['blocked'] == true ? 1 : 0,
                'updated_at': (entry.row['updated_at'] as num?)?.toInt() ??
                    DateTime.now().millisecondsSinceEpoch,
              },
              conflictAlgorithm: mode == BackupImportMode.replace
                  ? ConflictAlgorithm.replace
                  : ConflictAlgorithm.ignore,
            );
            peopleCount++;
          }
        }

        // 4. Community drafts (JSON-array draft_key matching DraftRepository/LegacyV2Migrator)
        final draftRows = archive.data[BackupCategory.communityDrafts];
        if (draftRows != null) {
          for (final row in draftRows) {
            final target = row['target'];
            final title = row['title']?.toString() ?? '';
            final content = row['content']?.toString() ?? '';
            if (target is! List ||
                target.isEmpty ||
                (title.isEmpty && content.isEmpty)) {
              continue;
            }
            final normalizedTarget = [
              effectiveAccount,
              ...target,
            ];
            await txn.insert(
              'drafts',
              {
                'draft_key': jsonEncode(normalizedTarget),
                'account_key': effectiveAccount,
                'kind': 'community',
                'title': title,
                'body': content,
                'meta_json': '{}',
                'revision': 1,
                'updated_at': (row['updated_at'] as num?)?.toInt() ??
                    DateTime.now().millisecondsSinceEpoch,
              },
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
            draftsCount++;
          }
        }

        // 5. Private-message reply drafts (`pm_reply:<account>:<peer>`)
        final pmDraftRows = archive.data[BackupCategory.privateDrafts];
        if (pmDraftRows != null) {
          for (final row in pmDraftRows) {
            final peer = row['peer']?.toString().trim().toLowerCase() ?? '';
            final title = row['title']?.toString() ?? '';
            final content = row['content']?.toString() ?? '';
            if (peer.isEmpty || (title.isEmpty && content.isEmpty)) continue;
            await txn.insert(
              'drafts',
              {
                'draft_key': 'pm_reply:$effectiveAccount:$peer',
                'account_key': effectiveAccount,
                'kind': 'pm_reply',
                'title': title,
                'body': content,
                'meta_json': row['meta_json']?.toString() ?? '{}',
                'revision': 1,
                'updated_at': (row['updated_at'] as num?)?.toInt() ??
                    DateTime.now().millisecondsSinceEpoch,
              },
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
            draftsCount++;
          }
        }
      });
    });

    return BackupImportSummary(
      schedulesCount: schedCount,
      rssSourcesCount: srcCount,
      rssBindingsCount: bindCount,
      peopleCount: peopleCount,
      draftsCount: draftsCount,
    );
  }
}

final backupServiceProvider = Provider<BackupService>((ref) {
  return BackupService(ref.watch(appDatabaseProvider));
});
