import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/pm_draft_store.dart';
import '../../core/storage/pm_outbox_repository.dart';
import '../../core/storage/snapshot_cache.dart';
import '../../state/network_status_controller.dart';
import '../../state/session_controller.dart';
import '../../state/website_session_controller.dart';
import 'application/pm_send_queue_controller.dart';
import 'data/pm_service.dart';

final pmFriendsCacheProvider = Provider<SnapshotCache>(
  (ref) => SnapshotCache.shared,
);

// The provider owns app-wide listeners. The queue only sees its account
// callbacks and explicit session/network events, including in unit tests.
final pmSendQueueProvider =
    ChangeNotifierProvider.family<PmSendQueueController, PmService>((
      ref,
      service,
    ) {
      final repository = ref.watch(pmDraftRepositoryProvider);
      final queue = PmSendQueueController(
        repository: repository is PmOutboxRepository
            ? repository as PmOutboxRepository
            : null,
        service: service,
        currentUser: () => ref.read(sessionProvider).user,
        resolveRecipient: (name) async =>
            (await ref.read(bangumiApiProvider).getUser(name)).id,
      );
      ref.listen(
        sessionProvider.select((state) => state.user?.id),
        (_, _) => queue.accountChanged(),
      );
      ref.listen(websiteSessionProvider, (before, after) {
        if (before?.snapshot?.authenticationKey !=
            after.snapshot?.authenticationKey) {
          queue.invalidateSession();
        }
        if (before?.isSynced != true && after.isSynced) {
          unawaited(queue.resumeWaiting());
        }
      });
      ref.listen(networkStatusProvider, (before, after) {
        if (before != NetworkAvailability.available &&
            after == NetworkAvailability.available) {
          unawaited(queue.resumeWaiting());
        }
      });
      scheduleMicrotask(queue.accountChanged);
      return queue;
    });
