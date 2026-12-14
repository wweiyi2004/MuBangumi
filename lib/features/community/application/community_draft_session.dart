import '../../../core/storage/community_draft_store.dart';
import '../../../models/community_topic_submission.dart';
import '../domain/community_draft.dart';

/// One editor and its background submission share a single revision chain.
/// The key includes both the account and the destination.
class CommunityDraftSession {
  CommunityDraftSession(this._store, this.key);

  final CommunityDraftRepository _store;
  final String key;
  int? _revision;
  Future<void> _writes = Future.value();

  Future<CommunityDraftData?> load() async {
    final slot = await _store.loadVersioned(key);
    _revision = slot.revision;
    return slot.data;
  }

  Future<void> save(CommunityDraftData draft) {
    final next = _writes.then((_) async {
      final revision = _revision;
      if (revision == null) throw StateError('Load the draft before saving');
      _revision = await _store.saveVersioned(
        key,
        draft,
        expectedRevision: revision,
      );
    });
    // Report this failure to the caller, without poisoning later saves.
    _writes = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<void> clear() => save((title: '', content: ''));

  /// Called only after a definite rejection or success. An uncertain result
  /// leaves the original attempt intact for read-back.
  Future<void> finishSubmission({
    required bool rejected,
    required String title,
    required String content,
    required CommunityTopicDraft submission,
    CommunityBlogDraft? blog,
  }) async {
    if (rejected) submission.clearAttempt();
    if (rejected || submission.confirmedId != null) {
      // Persist a known receipt before clearing. A newer draft must survive.
      await save((
        title: title,
        content: submission.encode(blog?.encode(content) ?? content),
      ));
    }
    if (!rejected) await clear();
  }
}
