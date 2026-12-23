import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart';

import '../../../core/storage/app_database.dart';

class LocalPersonPref {
  const LocalPersonPref({
    required this.username,
    this.note = '',
    this.blocked = false,
    required this.updatedAt,
  });

  final String username;
  final String note;
  final bool blocked;
  final int updatedAt;

  String get key => username.trim().toLowerCase();

  LocalPersonPref copyWith({String? note, bool? blocked}) => LocalPersonPref(
        username: username,
        note: note ?? this.note,
        blocked: blocked ?? this.blocked,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      );

  factory LocalPersonPref.fromRow(Map<String, Object?> row) => LocalPersonPref(
        username: row['username']?.toString() ?? '',
        note: row['note']?.toString() ?? '',
        blocked: (row['blocked'] as num?)?.toInt() == 1,
        updatedAt: (row['updated_at'] as num?)?.toInt() ?? 0,
      );
}

class PeoplePrefsRepository {
  PeoplePrefsRepository(this._db);

  final AppDatabase _db;

  Future<List<LocalPersonPref>> loadAll() async {
    return _db.read((db) async {
      final rows = await db.query('user_people', orderBy: 'updated_at DESC');
      return [for (final r in rows) LocalPersonPref.fromRow(r)];
    });
  }

  Future<void> save(LocalPersonPref pref) async {
    final key = pref.key;
    if (key.isEmpty) return;
    if (pref.note.trim().isEmpty && !pref.blocked) {
      await remove(key);
      return;
    }
    await _db.write((db) async {
      await db.insert(
        'user_people',
        {
          'username': key,
          'note': pref.note.trim(),
          'blocked': pref.blocked ? 1 : 0,
          'updated_at': DateTime.now().millisecondsSinceEpoch,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  Future<void> remove(String username) async {
    final key = username.trim().toLowerCase();
    if (key.isEmpty) return;
    await _db.write((db) async {
      await db.delete('user_people', where: 'username = ?', whereArgs: [key]);
    });
  }
}

final peoplePrefsRepositoryProvider = Provider<PeoplePrefsRepository>((ref) {
  return PeoplePrefsRepository(ref.watch(appDatabaseProvider));
});

class PeoplePrefsNotifier extends Notifier<Map<String, LocalPersonPref>> {
  @override
  Map<String, LocalPersonPref> build() {
    Future.microtask(reload);
    return const {};
  }

  Future<void> reload() async {
    try {
      final list = await ref.read(peoplePrefsRepositoryProvider).loadAll();
      if (!ref.mounted) return;
      state = {for (final item in list) item.key: item};
    } catch (_) {}
  }

  bool isBlocked(String username) =>
      state[username.trim().toLowerCase()]?.blocked ?? false;

  String noteFor(String username) =>
      state[username.trim().toLowerCase()]?.note ?? '';

  Future<void> setNote(String username, String note) async {
    final key = username.trim().toLowerCase();
    if (key.isEmpty) return;
    final current = state[key] ??
        LocalPersonPref(
          username: key,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        );
    await ref
        .read(peoplePrefsRepositoryProvider)
        .save(current.copyWith(note: note));
    await reload();
  }

  Future<void> setBlocked(String username, bool blocked) async {
    final key = username.trim().toLowerCase();
    if (key.isEmpty) return;
    final current = state[key] ??
        LocalPersonPref(
          username: key,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        );
    await ref
        .read(peoplePrefsRepositoryProvider)
        .save(current.copyWith(blocked: blocked));
    await reload();
  }

  Future<void> remove(String username) async {
    await ref.read(peoplePrefsRepositoryProvider).remove(username);
    await reload();
  }
}

final peoplePrefsProvider =
    NotifierProvider<PeoplePrefsNotifier, Map<String, LocalPersonPref>>(
  PeoplePrefsNotifier.new,
);
