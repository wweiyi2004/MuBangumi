import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

/// Serializes write tasks so concurrent UI updates never race SQLite locks.
class SerialWriteQueue {
  Future<void> _tail = Future<void>.value();

  Future<void> get done => _tail;

  Future<T> run<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _tail = _tail.then((_) async {
      try {
        final result = await action();
        if (!completer.isCompleted) completer.complete(result);
      } catch (error, stack) {
        if (!completer.isCompleted) completer.completeError(error, stack);
      }
    });
    return completer.future;
  }
}

bool _ffiInitialized = false;

/// Selects the right sqflite backend for mobile (native) vs desktop/tests (FFI).
DatabaseFactory get appSqliteFactory {
  if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
    if (!_ffiInitialized) {
      ffi.sqfliteFfiInit();
      _ffiInitialized = true;
    }
    return ffi.databaseFactoryFfi;
  }
  return databaseFactory;
}

/// Unified single-file SQLite database (`mubangumi_v3.sqlite`) consolidating
/// offline snapshots, sync queue, schedules, RSS, PM outbox, drafts, and
/// local user notes/blocks into one clean, fast, backup-friendly store.
class AppDatabase {
  AppDatabase({this.customPath});

  /// Creates an isolated in-memory database for unit tests.
  @visibleForTesting
  AppDatabase.inMemory() : customPath = inMemoryDatabasePath;

  static const String fileName = 'mubangumi_v3.sqlite';
  static const int schemaVersion = 1;

  final String? customPath;
  final SerialWriteQueue _writes = SerialWriteQueue();
  Future<Database>? _opening;

  Future<Database> open() {
    return _opening ??= _openInternal().catchError((Object e, StackTrace st) {
      _opening = null;
      Error.throwWithStackTrace(e, st);
    });
  }

  Future<Database> _openInternal() async {
    final factory = appSqliteFactory;
    final String dbPath;
    if (customPath != null) {
      dbPath = customPath!;
    } else {
      final root = await factory.getDatabasesPath();
      dbPath = p.join(root, fileName);
    }

    return factory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        singleInstance: customPath != inMemoryDatabasePath,
        onConfigure: (db) async {
          await db.rawQuery('PRAGMA busy_timeout = 5000');
          await db.execute('PRAGMA foreign_keys = ON');
          if (dbPath != inMemoryDatabasePath) {
            try {
              await db.rawQuery('PRAGMA journal_mode = WAL');
            } catch (_) {
              // Fallback safely if platform SQLite rejects WAL.
            }
          }
        },
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
      ),
    );
  }

  Future<T> write<T>(Future<T> Function(Database db) action) {
    return _writes.run(() async {
      final db = await open();
      return action(db);
    });
  }

  Future<T> read<T>(Future<T> Function(Database db) action) async {
    final db = await open();
    return action(db);
  }

  Future<void> flush() => _writes.done;

  Future<void> close() async {
    await _writes.done;
    final pending = _opening;
    _opening = null;
    if (pending != null) {
      final db = await pending;
      await db.close();
    }
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE snapshots (
        cache_key TEXT PRIMARY KEY NOT NULL,
        account_key TEXT NOT NULL DEFAULT '',
        category TEXT NOT NULL,
        payload TEXT NOT NULL,
        completeness TEXT NOT NULL DEFAULT 'unknown',
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_snapshots_account_cat ON snapshots(account_key, category, updated_at DESC)',
    );

    await db.execute('''
      CREATE TABLE sync_queue (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        account_key TEXT NOT NULL,
        dedup_key TEXT NOT NULL,
        subject_id INTEGER NOT NULL DEFAULT 0,
        action_type TEXT NOT NULL,
        payload TEXT NOT NULL,
        retry_count INTEGER NOT NULL DEFAULT 0,
        last_error TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        UNIQUE(account_key, dedup_key)
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_sync_queue_account ON sync_queue(account_key, updated_at ASC)',
    );

    await db.execute('''
      CREATE TABLE schedule_items (
        season_key TEXT NOT NULL,
        subject_id INTEGER NOT NULL,
        type INTEGER NOT NULL DEFAULT 2,
        name TEXT NOT NULL DEFAULT '',
        name_cn TEXT NOT NULL DEFAULT '',
        image_url TEXT NOT NULL DEFAULT '',
        weekday INTEGER,
        sort_order INTEGER NOT NULL DEFAULT 0,
        note TEXT NOT NULL DEFAULT '',
        episode_count INTEGER NOT NULL DEFAULT 0,
        reminder_enabled INTEGER NOT NULL DEFAULT 0,
        reminder_hour INTEGER NOT NULL DEFAULT 21,
        reminder_minute INTEGER NOT NULL DEFAULT 0,
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (season_key, subject_id)
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_schedule_season_day ON schedule_items(season_key, weekday, sort_order)',
    );

    await db.execute('''
      CREATE TABLE rss_sources (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        url TEXT NOT NULL UNIQUE,
        name TEXT NOT NULL,
        enabled INTEGER NOT NULL DEFAULT 1,
        etag TEXT NOT NULL DEFAULT '',
        last_modified TEXT NOT NULL DEFAULT '',
        last_fetch_at INTEGER,
        last_error TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL,
        position INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE rss_bindings (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        source_id INTEGER NOT NULL REFERENCES rss_sources(id) ON DELETE CASCADE,
        subject_id INTEGER NOT NULL,
        subject_name TEXT NOT NULL DEFAULT '',
        season_key TEXT NOT NULL DEFAULT '',
        match_keywords TEXT NOT NULL DEFAULT '',
        exclude_keywords TEXT NOT NULL DEFAULT '',
        enabled INTEGER NOT NULL DEFAULT 1,
        created_at INTEGER NOT NULL,
        position INTEGER NOT NULL DEFAULT 0,
        UNIQUE(source_id, subject_id)
      )
    ''');

    await db.execute('''
      CREATE TABLE rss_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        source_id INTEGER NOT NULL REFERENCES rss_sources(id) ON DELETE CASCADE,
        binding_id INTEGER NOT NULL REFERENCES rss_bindings(id) ON DELETE CASCADE,
        subject_id INTEGER NOT NULL,
        guid TEXT NOT NULL,
        title TEXT NOT NULL,
        link TEXT NOT NULL DEFAULT '',
        magnet TEXT NOT NULL DEFAULT '',
        published_at INTEGER NOT NULL DEFAULT 0,
        is_read INTEGER NOT NULL DEFAULT 0,
        fetched_at INTEGER NOT NULL,
        UNIQUE(binding_id, guid)
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_rss_items_subject_read ON rss_items(subject_id, is_read, published_at DESC)',
    );

    await db.execute('''
      CREATE TABLE pm_outbox (
        id TEXT PRIMARY KEY NOT NULL,
        account_key TEXT NOT NULL,
        recipient_key TEXT NOT NULL,
        recipient_name TEXT NOT NULL DEFAULT '',
        thread_id TEXT NOT NULL DEFAULT '',
        title TEXT NOT NULL DEFAULT '',
        body TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending',
        last_error TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_pm_outbox_queue ON pm_outbox(account_key, recipient_key, created_at ASC)',
    );

    await db.execute('''
      CREATE TABLE drafts (
        draft_key TEXT PRIMARY KEY NOT NULL,
        account_key TEXT NOT NULL DEFAULT '',
        kind TEXT NOT NULL,
        title TEXT NOT NULL DEFAULT '',
        body TEXT NOT NULL DEFAULT '',
        meta_json TEXT NOT NULL DEFAULT '{}',
        revision INTEGER NOT NULL DEFAULT 1,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_drafts_account_kind ON drafts(account_key, kind, updated_at DESC)',
    );

    await db.execute('''
      CREATE TABLE user_people (
        username TEXT PRIMARY KEY NOT NULL,
        note TEXT NOT NULL DEFAULT '',
        blocked INTEGER NOT NULL DEFAULT 0,
        updated_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE local_kv (
        k TEXT PRIMARY KEY NOT NULL,
        v TEXT NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    // Future incremental migrations go here.
  }

  // ==================== KV HELPERS ====================

  Future<String?> getKv(String key) async {
    return read((db) async {
      final rows = await db.query(
        'local_kv',
        columns: const ['v'],
        where: 'k = ?',
        whereArgs: [key],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      return rows.first['v'] as String?;
    });
  }

  Future<void> setKv(String key, String? value) async {
    await write((db) async {
      if (value == null) {
        await db.delete('local_kv', where: 'k = ?', whereArgs: [key]);
      } else {
        await db.insert(
          'local_kv',
          {
            'k': key,
            'v': value,
            'updated_at': DateTime.now().millisecondsSinceEpoch,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  // ==================== SNAPSHOT CACHE HELPERS ====================

  Future<({String payload, String completeness, int updatedAt})?> getSnapshot(
    String cacheKey,
  ) async {
    return read((db) async {
      final rows = await db.query(
        'snapshots',
        where: 'cache_key = ?',
        whereArgs: [cacheKey],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      final row = rows.first;
      return (
        payload: row['payload'] as String,
        completeness: (row['completeness'] as String?) ?? 'unknown',
        updatedAt: (row['updated_at'] as num?)?.toInt() ?? 0,
      );
    });
  }

  Future<void> putSnapshot({
    required String cacheKey,
    required String accountKey,
    required String category,
    required String payload,
    String completeness = 'complete',
  }) async {
    await write((db) async {
      await db.insert(
        'snapshots',
        {
          'cache_key': cacheKey,
          'account_key': accountKey,
          'category': category,
          'payload': payload,
          'completeness': completeness,
          'updated_at': DateTime.now().millisecondsSinceEpoch,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  /// Clears disposable caches for a specific account without touching drafts,
  /// schedules, RSS, or pending sync queues.
  Future<void> clearAccountSnapshots(String accountKey) async {
    await write((db) async {
      await db.delete(
        'snapshots',
        where: 'account_key = ?',
        whereArgs: [accountKey],
      );
    });
  }
}

final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});
