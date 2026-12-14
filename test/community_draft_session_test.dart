import 'package:flutter_test/flutter_test.dart';
import 'package:mubangumi/core/storage/community_draft_store.dart';
import 'package:mubangumi/features/community/application/community_draft_session.dart';
import 'package:mubangumi/features/community/domain/community_draft.dart';
import 'package:mubangumi/models/community_topic_submission.dart';

class _Store extends CommunityDraftRepository {
  int revision = 3;
  final writes = <CommunityDraftData>[];
  bool failNext = false;
  bool editAfterReceipt = false;

  @override
  Future<CommunityDraftData?> load(String key) async => writes.lastOrNull;

  @override
  Future<void> save(String key, CommunityDraftData draft) =>
      throw UnsupportedError('Expected a versioned save');

  @override
  Future<CommunityDraftSlot> loadVersioned(String key) async =>
      CommunityDraftSlot(data: await load(key), revision: revision);

  @override
  Future<int> saveVersioned(
    String key,
    CommunityDraftData draft, {
    required int expectedRevision,
  }) async {
    await Future<void>.delayed(Duration.zero);
    if (expectedRevision != revision) throw const CommunityDraftConflict();
    if (failNext) {
      failNext = false;
      throw StateError('Temporary write failure');
    }
    writes.add(draft);
    final saved = ++revision;
    if (editAfterReceipt) {
      editAfterReceipt = false;
      writes.add((title: 'new', content: 'edited elsewhere'));
      revision++;
    }
    return saved;
  }
}

void main() {
  test(
    'overlapping saves use the latest revision and recover after failure',
    () async {
      final store = _Store();
      final editor = CommunityDraftSession(store, 'user/topic');
      await expectLater(editor.clear(), throwsStateError);
      await editor.load();
      store.failNext = true;
      final failed = expectLater(editor.clear(), throwsStateError);
      final first = editor.save((title: '', content: 'first'));
      final last = editor.save((title: '', content: 'last'));
      await Future.wait([failed, first, last]);
      expect(store.writes.map((entry) => entry.content), ['first', 'last']);
      expect(store.revision, 5);
    },
  );

  test(
    'confirmed receipt is recorded before cleanup and a newer edit survives',
    () async {
      final store = _Store()..editAfterReceipt = true;
      final editor = CommunityDraftSession(store, 'user/topic');
      await editor.load();
      final submission = CommunityTopicDraft()
        ..attemptedAt = DateTime.utc(2026)
        ..confirmedId = 17;
      await expectLater(
        editor.finishSubmission(
          rejected: false,
          title: 'topic',
          content: 'body',
          submission: submission,
        ),
        throwsA(isA<CommunityDraftConflict>()),
      );
      final restored = CommunityTopicDraft();
      expect(restored.restore(store.writes.first.content), 'body');
      expect(restored.confirmedId, 17);
      expect(store.writes.last.content, 'edited elsewhere');
    },
  );

  test(
    'a rejected blog remains editable with its visibility and tags intact',
    () async {
      final store = _Store();
      final editor = CommunityDraftSession(store, 'user/blog');
      await editor.load();
      await editor.finishSubmission(
        rejected: true,
        title: 'title',
        content: 'body',
        submission: CommunityTopicDraft()..attemptedAt = DateTime.utc(2026),
        blog: CommunityBlogDraft(tags: ['tag'], isPublic: false),
      );
      final restored = CommunityTopicDraft();
      final blog = CommunityBlogDraft();
      expect(
        blog.restore(restored.restore(store.writes.single.content)),
        'body',
      );
      expect(restored.pending, isFalse);
      expect(blog.tags, ['tag']);
      expect(blog.isPublic, isFalse);
    },
  );
}
