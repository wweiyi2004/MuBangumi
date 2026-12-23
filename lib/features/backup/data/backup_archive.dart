import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

enum BackupCategory {
  schedules('新番表'),
  rss('RSS 订阅与规则'),
  people('备注与屏蔽'),
  pins('首页置顶'),
  browsing('浏览偏好与搜索历史'),
  recommendations('推荐反馈'),
  communityDrafts('社区草稿'),
  privateDrafts('私信草稿');

  const BackupCategory(this.label);
  final String label;
}

enum BackupImportMode { merge, replace }

class BackupOwner {
  const BackupOwner(this.id, this.username);
  final int id;
  final String username;
  Map<String, dynamic> toJson() => {'id': id, 'username': username};
}

class BackupException implements Exception {
  const BackupException(this.message);
  final String message;
  @override
  String toString() => message;
}

typedef BackupRows = Map<BackupCategory, List<Map<String, dynamic>>>;

String canonicalBackupJson(Object? value) => jsonEncode(_canonical(value));

Object? _canonical(Object? value) {
  if (value is Map) {
    final keys = value.keys.cast<String>().toList()..sort();
    return {for (final key in keys) key: _canonical(value[key])};
  }
  if (value is List) return value.map(_canonical).toList();
  return value;
}

String backupDigest(Object? value) =>
    sha256.convert(utf8.encode(canonicalBackupJson(value))).toString();

/// 100% compatible with MuBangumi v2.x `mubangumi-backup` v1 JSON archive format
/// (canonical SHA-256 checksum, strict size/schema validation).
class BackupArchive {
  BackupArchive._(this.owner, this.createdAt, this.data, this.checksum);

  static const format = 'mubangumi-backup';
  static const version = 1;
  static const maxBytes = 16 * 1024 * 1024;
  static const maxRows = 50000;

  final BackupOwner owner;
  final DateTime createdAt;
  final BackupRows data;
  final String checksum;

  int get totalRowCount =>
      data.values.fold<int>(0, (sum, rows) => sum + rows.length);

  factory BackupArchive.create({
    required BackupOwner owner,
    required BackupRows data,
    DateTime? createdAt,
  }) {
    final nonEmpty = <BackupCategory, List<Map<String, dynamic>>>{
      for (final e in data.entries)
        if (e.value.isNotEmpty) e.key: e.value,
    };
    if (nonEmpty.isEmpty) {
      throw const BackupException('当前没有可导出的本地数据');
    }
    final payload = _payload(
      owner,
      (createdAt ?? DateTime.now()).toUtc(),
      nonEmpty,
    );
    return BackupArchive.decode(
      Uint8List.fromList(
        utf8.encode(
          jsonEncode({...payload, 'checksum': backupDigest(payload)}),
        ),
      ),
    );
  }

  static Map<String, dynamic> _payload(
    BackupOwner owner,
    DateTime date,
    BackupRows data,
  ) =>
      {
        'format': format,
        'version': version,
        'owner': owner.toJson(),
        'created_at': date.toUtc().toIso8601String(),
        'data': {for (final e in data.entries) e.key.name: e.value},
      };

  Uint8List encode() => Uint8List.fromList(
        utf8.encode(
          jsonEncode({..._payload(owner, createdAt, data), 'checksum': checksum}),
        ),
      );

  factory BackupArchive.decode(Uint8List bytes) {
    if (bytes.length > maxBytes) {
      throw const BackupException('备份文件超过 16 MB 限制');
    }
    try {
      final text = utf8.decode(bytes, allowMalformed: false);
      final root = jsonDecode(text);
      if (root is! Map<String, dynamic>) {
        throw const BackupException('备份格式不正确');
      }
      if (root['format'] != format || root['version'] != version) {
        throw const BackupException('不支持此备份格式或版本');
      }
      final who = root['owner'];
      if (who is! Map || who['id'] is! int || who['username'] is! String) {
        throw const BackupException('备份账号字段无效');
      }
      final dateText = root['created_at']?.toString() ?? '';
      final date = DateTime.tryParse(dateText);
      if (date == null || !date.isUtc) {
        throw const BackupException('备份时间无效');
      }
      final checksum = root['checksum']?.toString() ?? '';
      if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(checksum)) {
        throw const BackupException('校验信息无效');
      }
      final payload = Map<String, dynamic>.from(root)..remove('checksum');
      if (backupDigest(payload) != checksum) {
        throw const BackupException('备份校验失败，文件可能已损坏或被修改');
      }
      final rawData = root['data'];
      if (rawData is! Map || rawData.isEmpty) {
        throw const BackupException('备份不包含任何数据类别');
      }

      final parsed = <BackupCategory, List<Map<String, dynamic>>>{};
      var total = 0;
      for (final entry in rawData.entries) {
        final cat = BackupCategory.values.firstWhere(
          (c) => c.name == entry.key,
          orElse: () => throw const BackupException('备份包含未知数据类别'),
        );
        if (entry.value is! List) {
          throw BackupException('${cat.label}数据格式错误');
        }
        final rows = <Map<String, dynamic>>[];
        for (final r in entry.value as List) {
          if (r is! Map) throw BackupException('${cat.label}记录格式错误');
          rows.add(Map<String, dynamic>.from(r));
          if (++total > maxRows) {
            throw const BackupException('备份记录超过上限');
          }
        }
        parsed[cat] = List.unmodifiable(rows);
      }

      return BackupArchive._(
        BackupOwner(who['id'] as int, who['username'] as String),
        date,
        Map.unmodifiable(parsed),
        checksum,
      );
    } on BackupException {
      rethrow;
    } catch (_) {
      throw const BackupException('备份内容无效，无法解析');
    }
  }
}
