import 'package:sqflite/sqflite.dart';
import 'sqlite_support.dart';

class LocalUserPreference {
  const LocalUserPreference({
    required this.username,
    this.note = '',
    this.blocked = false,
    this.updatedAt,
  });

  final String username;
  final String note;
  final bool blocked;
  final DateTime? updatedAt;

  String get key => username.trim().toLowerCase();

  LocalUserPreference copyWith({String? note, bool? blocked}) =>
      LocalUserPreference(
        username: username,
        note: note ?? this.note,
        blocked: blocked ?? this.blocked,
        updatedAt: DateTime.now(),
      );
}

abstract class UserPreferenceRepository {
  Future<List<LocalUserPreference>> loadAll();
  Future<void> save(LocalUserPreference preference);
}

class UserPreferenceStore extends PersonalSqliteStore
    implements UserPreferenceRepository {
  UserPreferenceStore._();
  UserPreferenceStore.test({super.databasePath});

  static final shared = UserPreferenceStore._();

  @override
  String get databaseName => 'mubangumi_user_preferences.sqlite';

  @override
  Future<List<LocalUserPreference>> loadAll() async {
    final database = await openStoreDatabase();
    final rows = await database.query(
      'user_preference',
      orderBy: 'updated_at DESC',
    );
    return [
      for (final row in rows)
        LocalUserPreference(
          username: row['username']?.toString() ?? '',
          note: row['note']?.toString() ?? '',
          blocked: row['blocked'] == 1,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(
            (row['updated_at'] as num?)?.toInt() ?? 0,
          ),
        ),
    ];
  }

  @override
  Future<void> save(LocalUserPreference preference) => runDbWrite((database) async {
    final key = preference.key;
    if (key.isEmpty) return;
    await database.insert('user_preference', {
      'username': key,
      'note': preference.note.trim(),
      'blocked': preference.blocked ? 1 : 0,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  });

  @override
  Future<void> onCreateDatabase(Database db, int version) => db.execute('''
    CREATE TABLE user_preference (
      username TEXT PRIMARY KEY NOT NULL,
      note TEXT NOT NULL DEFAULT '',
      blocked INTEGER NOT NULL DEFAULT 0,
      updated_at INTEGER NOT NULL
    )
  ''');
}
