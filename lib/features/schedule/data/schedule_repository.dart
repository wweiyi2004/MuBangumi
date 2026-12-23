import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart';

import '../../../core/storage/app_database.dart';
import 'schedule_models.dart';

/// Persists seasonal anime schedules inside the unified [AppDatabase].
class ScheduleRepository {
  ScheduleRepository(this._db);

  final AppDatabase _db;

  Future<SeasonSchedule> loadSeason(SeasonKey season) async {
    return _db.read((db) async {
      final rows = await db.query(
        'schedule_items',
        where: 'season_key = ?',
        whereArgs: [season.id],
        orderBy: 'sort_order ASC, subject_id ASC',
      );
      return SeasonSchedule(
        season: season,
        items: [for (final r in rows) ScheduleItem.fromRow(r)],
      );
    });
  }

  Future<List<SeasonSchedule>> loadAllSeasons() async {
    return _db.read((db) async {
      final rows = await db.query(
        'schedule_items',
        orderBy: 'season_key DESC, sort_order ASC, subject_id ASC',
      );
      final grouped = <String, List<ScheduleItem>>{};
      for (final row in rows) {
        final key = row['season_key']?.toString() ?? '';
        if (key.isEmpty) continue;
        grouped.putIfAbsent(key, () => []).add(ScheduleItem.fromRow(row));
      }
      return [
        for (final entry in grouped.entries)
          SeasonSchedule(
            season: SeasonKey.fromId(entry.key),
            items: entry.value,
          ),
      ];
    });
  }

  Future<void> upsertItem(SeasonKey season, ScheduleItem item) async {
    await _db.write((db) async {
      await db.insert(
        'schedule_items',
        item.toRow(season.id),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  Future<void> upsertMany(SeasonKey season, List<ScheduleItem> items) async {
    if (items.isEmpty) return;
    await _db.write((db) async {
      await db.transaction((txn) async {
        for (final item in items) {
          await txn.insert(
            'schedule_items',
            item.toRow(season.id),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      });
    });
  }

  Future<void> replaceSeason(SeasonKey season, List<ScheduleItem> items) async {
    await _db.write((db) async {
      await db.transaction((txn) async {
        await txn.delete(
          'schedule_items',
          where: 'season_key = ?',
          whereArgs: [season.id],
        );
        for (final item in items) {
          await txn.insert(
            'schedule_items',
            item.toRow(season.id),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      });
    });
  }

  Future<void> removeItem(SeasonKey season, int subjectId) async {
    await _db.write((db) async {
      await db.delete(
        'schedule_items',
        where: 'season_key = ? AND subject_id = ?',
        whereArgs: [season.id, subjectId],
      );
    });
  }
}

final scheduleRepositoryProvider = Provider<ScheduleRepository>((ref) {
  return ScheduleRepository(ref.watch(appDatabaseProvider));
});
