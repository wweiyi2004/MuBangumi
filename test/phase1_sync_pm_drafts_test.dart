import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mubangumi/core/models/bangumi_models.dart';
import 'package:mubangumi/core/storage/app_database.dart';
import 'package:mubangumi/features/community/data/draft_repository.dart';
import 'package:mubangumi/features/community/data/pm_outbox_repository.dart';
import 'package:mubangumi/features/sync/data/sync_repository.dart';
import 'package:mubangumi/features/sync/state/sync_controller.dart';

void main() {
  group('Phase 1: Offline Snapshots & Sync Queue', () {
    test('saves and restores collection and episode snapshots offline', () async {
      final db = AppDatabase.inMemory();
      addTearDown(db.close);
      final repo = SyncRepository(db);

      const subject = BgmSubject(
        id: 400602,
        type: 2,
        name: '葬送のフリーレン',
        nameCn: '葬送的芙莉莲',
        eps: 28,
        interest: BgmInterest(type: 3, epStatus: 12),
      );
      await repo.saveCollectionSnapshot(
        accountKey: 'alice',
        status: 3,
        subjects: const [subject],
        completeness: 'complete',
      );

      final loaded = await repo.loadCollectionSnapshot(
        accountKey: 'alice',
        status: 3,
      );
      expect(loaded, isNotNull);
      expect(loaded!.items.length, 1);
      expect(loaded.items.first.id, 400602);
      expect(loaded.items.first.nameCn, '葬送的芙莉莲');
      expect(loaded.completeness, 'complete');

      const ep = BgmEpisode(
        id: 1001,
        subjectId: 400602,
        sort: 1,
        name: 'Ep 1',
        status: BgmEpisodeStatus.done,
      );
      await repo.saveEpisodesSnapshot(
        accountKey: 'alice',
        subjectId: 400602,
        episodes: const [ep],
      );
      final loadedEps = await repo.loadEpisodesSnapshot(
        accountKey: 'alice',
        subjectId: 400602,
      );
      expect(loadedEps, isNotNull);
      expect(loadedEps!.single.status, BgmEpisodeStatus.done);
    });

    test('deduplicates rapid episode updates in sync_queue by account+dedupKey', () async {
      final db = AppDatabase.inMemory();
      addTearDown(db.close);
      final repo = SyncRepository(db);

      await repo.enqueueEpisodeStatus(
        accountKey: 'alice',
        subjectId: 400602,
        episodeId: 1001,
        status: BgmEpisodeStatus.done,
      );
      await repo.enqueueEpisodeStatus(
        accountKey: 'alice',
        subjectId: 400602,
        episodeId: 1001,
        status: BgmEpisodeStatus.none,
      );

      expect(await repo.countPending('alice'), 1);
      final items = await repo.listPending('alice');
      expect(items.single.payload['status'], BgmEpisodeStatus.none.code);

      await repo.removeItem(items.single.id);
      expect(await repo.countPending('alice'), 0);
    });
  });

  group('Phase 1: 10-second Progress Undo', () {
    test('shows undo action and invokes callback on triggerUndo', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      var undone = false;
      container.read(progressUndoProvider.notifier).show(
            label: '已点亮第 1 话',
            onUndo: () async {
              undone = true;
            },
          );

      final active = container.read(progressUndoProvider);
      expect(active, isNotNull);
      expect(active!.remainingSeconds, 10);

      await container.read(progressUndoProvider.notifier).triggerUndo();
      expect(undone, isTrue);
      expect(container.read(progressUndoProvider), isNull);
    });
  });

  group('Phase 1: Safe FIFO PM Outbox & Persistent Drafts', () {
    test('atomically enqueues PM + clears draft, recovers crashed sending as ambiguous', () async {
      final db = AppDatabase.inMemory();
      addTearDown(db.close);
      final drafts = DraftRepository(db);
      final outbox = PmOutboxRepository(db);

      final draftKey = DraftRepository.pmReplyKey('alice', 'bob');
      final rev1 = await drafts.save(
        draftKey: draftKey,
        accountKey: 'alice',
        kind: 'pm_reply',
        body: '晚上看新番吗？',
      );
      expect(rev1, 1);
      expect((await drafts.load(draftKey))?.body, '晚上看新番吗？');

      // Atomic enqueue + draft deletion
      await outbox.enqueueAndClearDraft(
        id: 'pm_1',
        accountKey: 'alice',
        recipientKey: 'bob',
        recipientName: 'Bob',
        body: '晚上看新番吗？',
        draftKeyToClear: draftKey,
      );
      expect(await drafts.load(draftKey), isNull);
      expect((await outbox.listAutoSendable('alice')).length, 1);

      // Simulate crash mid-POST
      await outbox.markSending('pm_1');
      final recovered = await outbox.recoverInterruptedSends();
      expect(recovered, 1);

      // Ambiguous entries must NEVER appear in listAutoSendable!
      expect(await outbox.listAutoSendable('alice'), isEmpty);
      final allForBob = await outbox.listForRecipient(
        accountKey: 'alice',
        recipientKey: 'bob',
      );
      expect(allForBob.single.status, PmOutboxStatus.ambiguous);
    });
  });
}
