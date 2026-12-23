import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart';

import '../../../core/storage/app_database.dart';

enum PmOutboxStatus {
  /// Saved locally, POST has NOT been attempted yet; safe to auto-send FIFO.
  pending,

  /// POST is actively in flight right now.
  sending,

  /// POST was started but timed out / 5xx / process crashed mid-flight.
  /// NEVER auto-replayed to prevent duplicate private messages!
  ambiguous,

  /// Definite pre-send or 4xx/auth rejection; safe to fix & manually retry.
  failed,
}

class PmOutboxEntry {
  const PmOutboxEntry({
    required this.id,
    required this.accountKey,
    required this.recipientKey,
    required this.recipientName,
    required this.threadId,
    required this.title,
    required this.body,
    required this.status,
    this.lastError = '',
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String accountKey;
  final String recipientKey;
  final String recipientName;
  final String threadId;
  final String title;
  final String body;
  final PmOutboxStatus status;
  final String lastError;
  final int createdAt;
  final int updatedAt;

  factory PmOutboxEntry.fromRow(Map<String, Object?> row) {
    final statusName = row['status']?.toString() ?? 'pending';
    final status = PmOutboxStatus.values.firstWhere(
      (s) => s.name == statusName,
      orElse: () => PmOutboxStatus.ambiguous,
    );
    return PmOutboxEntry(
      id: row['id']?.toString() ?? '',
      accountKey: row['account_key']?.toString() ?? '',
      recipientKey: row['recipient_key']?.toString() ?? '',
      recipientName: row['recipient_name']?.toString() ?? '',
      threadId: row['thread_id']?.toString() ?? '',
      title: row['title']?.toString() ?? '',
      body: row['body']?.toString() ?? '',
      status: status,
      lastError: row['last_error']?.toString() ?? '',
      createdAt: (row['created_at'] as num?)?.toInt() ?? 0,
      updatedAt: (row['updated_at'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Persistent SQLite FIFO private-message outbox with strict duplicate-send
/// protection:
/// - Atomically enqueues a PM command and clears its reply draft in one SQLite txn.
/// - Transitions interrupted in-flight (`sending`) rows to `ambiguous` on boot.
/// - Never automatically replays `ambiguous` messages.
class PmOutboxRepository {
  PmOutboxRepository(this._db);

  final AppDatabase _db;

  /// Marks any stale `sending` entries from a previous crashed session as
  /// `ambiguous` so they are never blindly re-sent.
  Future<int> recoverInterruptedSends() async {
    return _db.write((db) async {
      return db.update(
        'pm_outbox',
        {
          'status': PmOutboxStatus.ambiguous.name,
          'last_error': '上次发送过程中应用中断，请刷新会话确认是否已送达',
          'updated_at': DateTime.now().millisecondsSinceEpoch,
        },
        where: 'status = ?',
        whereArgs: [PmOutboxStatus.sending.name],
      );
    });
  }

  /// Enqueues an immutable PM send command and deletes its draft in one atomic transaction.
  Future<PmOutboxEntry> enqueueAndClearDraft({
    required String id,
    required String accountKey,
    required String recipientKey,
    required String recipientName,
    String threadId = '',
    String title = '',
    required String body,
    String? draftKeyToClear,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final entry = PmOutboxEntry(
      id: id,
      accountKey: accountKey.trim().toLowerCase(),
      recipientKey: recipientKey.trim().toLowerCase(),
      recipientName: recipientName,
      threadId: threadId,
      title: title,
      body: body,
      status: PmOutboxStatus.pending,
      createdAt: now,
      updatedAt: now,
    );
    await _db.write((db) async {
      await db.transaction((txn) async {
        await txn.insert(
          'pm_outbox',
          {
            'id': entry.id,
            'account_key': entry.accountKey,
            'recipient_key': entry.recipientKey,
            'recipient_name': entry.recipientName,
            'thread_id': entry.threadId,
            'title': entry.title,
            'body': entry.body,
            'status': entry.status.name,
            'last_error': '',
            'created_at': entry.createdAt,
            'updated_at': entry.updatedAt,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        if (draftKeyToClear != null && draftKeyToClear.isNotEmpty) {
          await txn.delete(
            'drafts',
            where: 'draft_key = ?',
            whereArgs: [draftKeyToClear],
          );
        }
      });
    });
    return entry;
  }

  Future<List<PmOutboxEntry>> listForRecipient({
    required String accountKey,
    required String recipientKey,
  }) async {
    final acc = accountKey.trim().toLowerCase();
    final rec = recipientKey.trim().toLowerCase();
    return _db.read((db) async {
      final rows = await db.query(
        'pm_outbox',
        where: 'account_key = ? AND recipient_key = ?',
        whereArgs: [acc, rec],
        orderBy: 'created_at ASC',
      );
      return [for (final r in rows) PmOutboxEntry.fromRow(r)];
    });
  }

  /// Returns only entries safe for automatic FIFO dispatch (`pending` only).
  Future<List<PmOutboxEntry>> listAutoSendable(String accountKey) async {
    final acc = accountKey.trim().toLowerCase();
    return _db.read((db) async {
      final rows = await db.query(
        'pm_outbox',
        where: 'account_key = ? AND status = ?',
        whereArgs: [acc, PmOutboxStatus.pending.name],
        orderBy: 'created_at ASC',
      );
      return [for (final r in rows) PmOutboxEntry.fromRow(r)];
    });
  }

  Future<void> markSending(String id) async {
    await _db.write((db) async {
      await db.update(
        'pm_outbox',
        {
          'status': PmOutboxStatus.sending.name,
          'last_error': '',
          'updated_at': DateTime.now().millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
    });
  }

  Future<void> markDelivered(String id) async {
    await _db.write((db) async {
      await db.delete('pm_outbox', where: 'id = ?', whereArgs: [id]);
    });
  }

  Future<void> markAmbiguous(String id, String reason) async {
    await _db.write((db) async {
      await db.update(
        'pm_outbox',
        {
          'status': PmOutboxStatus.ambiguous.name,
          'last_error': reason,
          'updated_at': DateTime.now().millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
    });
  }

  Future<void> markFailed(String id, String reason) async {
    await _db.write((db) async {
      await db.update(
        'pm_outbox',
        {
          'status': PmOutboxStatus.failed.name,
          'last_error': reason,
          'updated_at': DateTime.now().millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
    });
  }

  Future<void> remove(String id) => markDelivered(id);
}

final pmOutboxRepositoryProvider = Provider<PmOutboxRepository>((ref) {
  return PmOutboxRepository(ref.watch(appDatabaseProvider));
});
