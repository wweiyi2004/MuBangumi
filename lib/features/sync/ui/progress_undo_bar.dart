import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/koma_theme.dart';
import '../../../core/widgets/koma_ui.dart';
import '../state/sync_controller.dart';

/// Sleek floating 10-second Undo pill rendered right above the bottom dock
/// whenever the user checks off an episode or steps progress.
class ProgressUndoOverlay extends ConsumerWidget {
  const ProgressUndoOverlay({super.key, required this.bottomOffset});

  final double bottomOffset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final undo = ref.watch(progressUndoProvider);
    final c = KomaColors.of(context);

    return Positioned(
      left: 20,
      right: 20,
      bottom: bottomOffset,
      child: IgnorePointer(
        ignoring: undo == null,
        child: AnimatedSlide(
          offset: undo == null ? const Offset(0, 0.45) : Offset.zero,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: AnimatedOpacity(
            opacity: undo == null ? 0.0 : 1.0,
            duration: const Duration(milliseconds: 180),
            child: undo == null
                ? const SizedBox.shrink()
                : Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: KomaGlass(
                        radius: 20,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.check_circle_rounded,
                              size: 18,
                              color: c.accent,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                undo.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: c.ink,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () {
                                HapticFeedback.mediumImpact();
                                ref
                                    .read(progressUndoProvider.notifier)
                                    .triggerUndo();
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: c.accent.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  '撤销 · ${undo.remainingSeconds}s',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: c.accent,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            GestureDetector(
                              onTap: () => ref
                                  .read(progressUndoProvider.notifier)
                                  .dismiss(),
                              child: Padding(
                                padding: const EdgeInsets.all(4),
                                child: Icon(
                                  Icons.close_rounded,
                                  size: 16,
                                  color: c.inkMuted,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// Compact pill displaying offline queue status with one-tap retry flush.
class SyncStatusPill extends ConsumerWidget {
  const SyncStatusPill({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(pendingSyncProvider);
    if (sync.pendingCount == 0 && !sync.isOffline) {
      return const SizedBox.shrink();
    }
    final c = KomaColors.of(context);
    final label = sync.isFlushing
        ? '同步中 (${sync.pendingCount})'
        : sync.pendingCount > 0
            ? '待同步 ${sync.pendingCount}'
            : '离线模式';
    return GestureDetector(
      onTap: sync.pendingCount > 0 && !sync.isFlushing
          ? () {
              HapticFeedback.selectionClick();
              ref.read(pendingSyncProvider.notifier).flushPending();
            }
          : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: (sync.isOffline ? c.amber : c.epBlue).withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: (sync.isOffline ? c.amber : c.epBlue).withValues(alpha: 0.35),
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              sync.isFlushing
                  ? Icons.sync_rounded
                  : sync.isOffline
                      ? Icons.cloud_off_rounded
                      : Icons.cloud_upload_outlined,
              size: 14,
              color: sync.isOffline ? c.amber : c.epBlue,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: sync.isOffline ? c.amber : c.epBlue,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
