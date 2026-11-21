import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import '../../models/community_models.dart';
import 'serial_task_queue.dart';
import 'sqlite_support.dart';

typedef CommunityDraftData = ({String title, String content});

class CommunityDraftSlot {
  const CommunityDraftSlot({this.data, this.revision = 0});
  final CommunityDraftData? data;
  final int revision;
}

class CommunityDraftConflict implements Exception {
  const CommunityDraftConflict();
  @override
  String toString() => '草稿已在其他操作中更新，请保留当前输入并重新打开';
}

/// JSON encoding prevents collisions between account and target identifiers.
String? communityDraftKey(String? username, List<Object> target) {
  final account = username?.trim().toLowerCase() ?? '';
  return account.isEmpty ? null : jsonEncode([account, ...target]);
}

abstract class CommunityDraftRepository {
  Future<CommunityDraftData?> load(String key);
  Future<void> save(String key, CommunityDraftData draft);
  Future<CommunityDraftSlot> loadVersioned(String key) async =>
      CommunityDraftSlot(data: await load(key));
  Future<int> saveVersioned(
    String key,
    CommunityDraftData draft, {
    required int expectedRevision,
  }) async {
    await save(key, draft);
    return expectedRevision + 1;
  }
}

class CommunityDraftStore implements CommunityDraftRepository {
  CommunityDraftStore({this.databasePath});

  static final shared = CommunityDraftStore();
  final String? databasePath;
  final _connection = SqliteConnection();
  final _writes = SerialTaskQueue();

  @override
  Future<CommunityDraftData?> load(String key) async {
    return (await loadVersioned(key)).data;
  }

  @override
  Future<CommunityDraftSlot> loadVersioned(String key) async {
    await _writes.done;
    final (row, revision) = await _draftRow(await _open(), key);
    return CommunityDraftSlot(
      revision: revision,
      data: row == null || row['deleted'] == 1
          ? null
          : (title: row['title'] as String, content: row['content'] as String),
    );
  }

  // Older installs and backups may contain either spelling, or both. Keep
  // both bodies recoverable and resolve an uncertain submission first.
  Future<(Map<String, Object?>?, int)> _draftRow(
    DatabaseExecutor db,
    String key,
  ) async {
    final keys = [key];
    try {
      final parts = jsonDecode(key);
      if (parts is List &&
          parts.length == 5 &&
          parts[1] == 'topic' &&
          parts.last is String) {
        final id = CommunityPost.canonicalPostId(parts.last as String);
        if (RegExp(r'^\d+$').hasMatch(id)) {
          parts.last = parts.last == id ? 'post_$id' : id;
          keys.add(jsonEncode(parts));
        }
      }
    } on FormatException {
      // Plain keys used by older callers have no alternative spelling.
    }
    final rows = await db.query(
      'draft',
      where: 'draft_key IN (${keys.map((_) => '?').join(',')})',
      whereArgs: keys,
      orderBy: 'deleted ASC, updated_at DESC, draft_key ASC',
    );
    var selected = rows.firstOrNull;
    if (rows.length == 2 && rows.last['deleted'] == 0) {
      for (final row in rows) {
        try {
          final data = jsonDecode(row['content'] as String);
          if (data is Map &&
              data['mubangumi_draft'] == 'reply' &&
              data['attempted_at'] != null) {
            selected = row;
            break;
          }
        } on FormatException {
          // A legacy plain-text draft has no outstanding attempt.
        }
      }
    }
    // Any write to either spelling invalidates prior editors, including after
    // clearing one draft exposes the other.
    return (
      selected,
      rows.fold<int>(0, (sum, row) => sum + (row['revision'] as int)),
    );
  }

  @override
  Future<void> save(String key, CommunityDraftData draft) {
    // Snapshot values are immutable. A pending autosave cannot overtake the
    // deletion after sending or a newer editor's save.
    return _save(key, draft).then((_) {});
  }

  @override
  Future<int> saveVersioned(
    String key,
    CommunityDraftData draft, {
    required int expectedRevision,
  }) => _save(key, draft, expectedRevision: expectedRevision);

  Future<int> _save(
    String key,
    CommunityDraftData draft, {
    int? expectedRevision,
  }) {
    return _writes.run(
      () async => (await _open()).transaction((txn) async {
        final (row, revision) = await _draftRow(txn, key);
        if (expectedRevision != null && expectedRevision != revision) {
          throw const CommunityDraftConflict();
        }
        await txn.insert('draft', {
          'draft_key': row?['draft_key'] ?? key,
          'title': draft.title,
          'content': draft.content,
          'updated_at': DateTime.now().millisecondsSinceEpoch,
          'revision': ((row?['revision'] as int?) ?? 0) + 1,
          'deleted': draft.title.isEmpty && draft.content.isEmpty ? 1 : 0,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        return revision + 1;
      }),
    );
  }

  Future<String> databaseForBackup() async {
    await _writes.done;
    return (await _open()).path;
  }

  Future<Database> _open() => _connection.open(_create);

  Future<Database> _create() async {
    final factory = sqliteFactory;
    return factory.openDatabase(
      databasePath ??
          await PersonalDatabasePaths.resolve(
            'mubangumi_community_drafts.sqlite',
          ),
      options: OpenDatabaseOptions(
        onConfigure: configurePersonalDatabase,
        version: 2,
        onUpgrade: (db, old, _) async {
          if (old < 2) {
            await db.execute(
              'ALTER TABLE draft ADD COLUMN revision INTEGER NOT NULL DEFAULT 1',
            );
            await db.execute(
              'ALTER TABLE draft ADD COLUMN deleted INTEGER NOT NULL DEFAULT 0',
            );
          }
        },
        onCreate: (db, _) => db.execute('''
          CREATE TABLE draft (
            draft_key TEXT PRIMARY KEY NOT NULL,
            title TEXT NOT NULL,
            content TEXT NOT NULL,
            updated_at INTEGER NOT NULL,
            revision INTEGER NOT NULL DEFAULT 1,
            deleted INTEGER NOT NULL DEFAULT 0
          )
        '''),
      ),
    );
  }

  Future<void> close() async {
    await _writes.done;
    await _connection.close();
  }
}
