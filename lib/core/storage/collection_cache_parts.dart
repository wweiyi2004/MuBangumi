import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

/// The parent row owns the parts. Its size is the logical JSON byte count used
/// by the normal cache budget. Existing, unpartitioned snapshots stay readable.
class CollectionCacheParts {
  CollectionCacheParts(this.header, this.parts) {
    var size = utf8.encode(assemble(header, const [])).length;
    for (final part in parts) {
      final bytes = utf8.encode(part);
      size += bytes.length;
      hashes.add(sha256.convert(bytes).toString());
    }
    if (parts.isNotEmpty) size += parts.length - 1;
    marker = '$prefix$size:${parts.length}\n$header';
  }

  final String header;
  final List<String> parts;
  final List<String> hashes = [];
  static const prefix = '@collection:';
  String get payload => assemble(header, parts);
  late final String marker;

  static String assemble(String header, Iterable<String> parts) =>
      '${header.substring(0, header.length - 1)},"items":[${parts.join(',')}]}';

  static String headerOf(String stored) => stored.startsWith(prefix)
      ? stored.substring(stored.indexOf('\n') + 1)
      : stored;

  static Future<String> read(
    DatabaseExecutor db,
    String key,
    String marker,
  ) async {
    final rows = await db.query(
      'collection_cache_parts',
      columns: ['payload'],
      where: 'cache_key = ?',
      whereArgs: [key],
      orderBy: 'part',
    );
    final count = int.parse(
      marker.substring(
        marker.indexOf(':', prefix.length) + 1,
        marker.indexOf('\n'),
      ),
    );
    if (rows.length != count) {
      throw const FormatException('Missing collection cache parts');
    }
    return assemble(
      headerOf(marker),
      rows.map((row) => row['payload'] as String),
    );
  }

  static Future<void> ensureTable(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS collection_cache_parts (
      cache_key TEXT NOT NULL, part INTEGER NOT NULL, hash TEXT NOT NULL,
      payload TEXT NOT NULL, PRIMARY KEY(cache_key, part))''');
    await db.execute(
      '''CREATE TRIGGER IF NOT EXISTS remove_collection_parts
      AFTER DELETE ON community_cache WHEN OLD.payload LIKE '@collection:%'
      BEGIN DELETE FROM collection_cache_parts WHERE cache_key = OLD.cache_key; END''',
    );
    await db.execute(
      '''CREATE TRIGGER IF NOT EXISTS replace_collection_parts
      AFTER INSERT ON community_cache WHEN NEW.cache_key GLOB 'collections_snapshot:*'
        AND NEW.payload NOT LIKE '@collection:%'
      BEGIN DELETE FROM collection_cache_parts WHERE cache_key = NEW.cache_key; END''',
    );
  }

  Future<void> writeChanged(DatabaseExecutor db, String key) async {
    final old = await db.query(
      'collection_cache_parts',
      columns: ['part', 'hash'],
      where: 'cache_key = ?',
      whereArgs: [key],
    );
    final previous = {for (final row in old) row['part'] as int: row['hash']};
    final batch = db.batch();
    for (var i = 0; i < parts.length; i++) {
      if (previous[i] == hashes[i]) continue;
      batch.insert('collection_cache_parts', {
        'cache_key': key,
        'part': i,
        'hash': hashes[i],
        'payload': parts[i],
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    batch.delete(
      'collection_cache_parts',
      where: 'cache_key = ? AND part >= ?',
      whereArgs: [key, parts.length],
    );
    await batch.commit(noResult: true);
  }
}
