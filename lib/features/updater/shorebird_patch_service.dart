import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shorebird_code_push/shorebird_code_push.dart';

enum ShorebirdPatchPhase {
  notChecked,
  unavailable,
  checking,
  upToDate,
  downloading,
  restartRequired,
  error,
}

class ShorebirdPatchState {
  const ShorebirdPatchState({
    this.phase = ShorebirdPatchPhase.notChecked,
    this.currentPatch,
    this.nextPatch,
    this.message,
  });

  final ShorebirdPatchPhase phase;
  final int? currentPatch;
  final int? nextPatch;
  final String? message;

  bool get isRestartReady => phase == ShorebirdPatchPhase.restartRequired;

  String get statusLabel => switch (phase) {
        ShorebirdPatchPhase.notChecked => '尚未检查 Dart 热补丁',
        ShorebirdPatchPhase.unavailable => '当前为普通构建（不含 Shorebird 热更新引擎）',
        ShorebirdPatchPhase.checking => '正在检查 Shorebird 热补丁…',
        ShorebirdPatchPhase.upToDate =>
          currentPatch != null ? '热补丁 #$currentPatch 已是最新' : '当前已是最新基线',
        ShorebirdPatchPhase.downloading => '正在后台下载热补丁…',
        ShorebirdPatchPhase.restartRequired =>
          '热补丁${nextPatch != null ? ' #$nextPatch' : ''}已就绪，下次重启生效',
        ShorebirdPatchPhase.error => message ?? '检查热补丁失败',
      };

  ShorebirdPatchState copyWith({
    ShorebirdPatchPhase? phase,
    int? currentPatch,
    int? nextPatch,
    String? message,
    bool clearMessage = false,
  }) =>
      ShorebirdPatchState(
        phase: phase ?? this.phase,
        currentPatch: currentPatch ?? this.currentPatch,
        nextPatch: nextPatch ?? this.nextPatch,
        message: clearMessage ? null : (message ?? this.message),
      );
}

/// Testable adapter over [ShorebirdUpdater] so patch state transitions are unit-tested.
abstract class ShorebirdPatchEngine {
  bool get isAvailable;
  Future<int?> readCurrentPatchNumber();
  Future<int?> readNextPatchNumber();
  Future<UpdateStatus> checkForUpdate();
  Future<void> downloadUpdate();
}

class DefaultShorebirdPatchEngine implements ShorebirdPatchEngine {
  DefaultShorebirdPatchEngine([ShorebirdUpdater? updater])
      : _updater = updater ?? ShorebirdUpdater();

  final ShorebirdUpdater _updater;

  @override
  bool get isAvailable => !kIsWeb && _updater.isAvailable;

  @override
  Future<int?> readCurrentPatchNumber() async =>
      (await _updater.readCurrentPatch())?.number;

  @override
  Future<int?> readNextPatchNumber() async =>
      (await _updater.readNextPatch())?.number;

  @override
  Future<UpdateStatus> checkForUpdate() => _updater.checkForUpdate();

  @override
  Future<void> downloadUpdate() => _updater.update();
}

final shorebirdEngineProvider = Provider<ShorebirdPatchEngine>(
  (ref) => DefaultShorebirdPatchEngine(),
);

/// Manages on-demand Shorebird Dart hot-patch checks & silent background downloads.
/// Never force-kills the app; patches activate cleanly on the user's next restart.
class ShorebirdPatchNotifier extends Notifier<ShorebirdPatchState> {
  @override
  ShorebirdPatchState build() {
    final engine = ref.watch(shorebirdEngineProvider);
    if (!engine.isAvailable) {
      return const ShorebirdPatchState(phase: ShorebirdPatchPhase.unavailable);
    }
    return const ShorebirdPatchState();
  }

  Future<void> checkAndDownload({bool silent = true}) async {
    final engine = ref.read(shorebirdEngineProvider);
    if (!engine.isAvailable) {
      state = const ShorebirdPatchState(phase: ShorebirdPatchPhase.unavailable);
      return;
    }
    if (state.phase == ShorebirdPatchPhase.checking ||
        state.phase == ShorebirdPatchPhase.downloading) {
      return;
    }

    final prevState = state;
    final wasRestartReady = prevState.phase == ShorebirdPatchPhase.restartRequired;
    state = state.copyWith(
      phase: ShorebirdPatchPhase.checking,
      clearMessage: true,
    );

    try {
      final current = await engine.readCurrentPatchNumber();
      final status = await engine.checkForUpdate();

      switch (status) {
        case UpdateStatus.unavailable:
          state = wasRestartReady
              ? prevState
              : ShorebirdPatchState(
                  phase: ShorebirdPatchPhase.unavailable,
                  currentPatch: current,
                );
        case UpdateStatus.upToDate:
          state = wasRestartReady
              ? prevState
              : ShorebirdPatchState(
                  phase: ShorebirdPatchPhase.upToDate,
                  currentPatch: current,
                );
        case UpdateStatus.restartRequired:
          final next = await engine.readNextPatchNumber();
          state = ShorebirdPatchState(
            phase: ShorebirdPatchPhase.restartRequired,
            currentPatch: current,
            nextPatch: next ?? prevState.nextPatch,
          );
        case UpdateStatus.outdated:
          state = ShorebirdPatchState(
            phase: ShorebirdPatchPhase.downloading,
            currentPatch: current,
          );
          await engine.downloadUpdate();
          final next = await engine.readNextPatchNumber();
          state = ShorebirdPatchState(
            phase: ShorebirdPatchPhase.restartRequired,
            currentPatch: current,
            nextPatch: next,
          );
      }
    } catch (e) {
      if (wasRestartReady) {
        state = prevState;
      } else {
        state = state.copyWith(
          phase: ShorebirdPatchPhase.error,
          message: silent ? '热补丁检查暂不可用' : '热补丁检查失败：$e',
        );
      }
    }
  }
}

final shorebirdPatchProvider =
    NotifierProvider<ShorebirdPatchNotifier, ShorebirdPatchState>(
  ShorebirdPatchNotifier.new,
);
