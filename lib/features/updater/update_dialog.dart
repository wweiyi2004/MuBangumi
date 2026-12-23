import 'dart:io';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/bangumi_models.dart';
import '../../core/theme/koma_theme.dart';
import '../../core/widgets/koma_brand.dart';
import '../../core/widgets/koma_ui.dart';
import 'update_manager.dart';

/// Displays Koma's Apple Design Award auto-update modal with changelog,
/// user choice controls, and live HTTP Range resumable download progress.
Future<void> showUpdateDialog(BuildContext context, AppUpdateInfo info) {
  HapticFeedback.lightImpact();
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: !info.forceUpdate,
    barrierLabel: '发现新版本',
    barrierColor: Colors.black.withValues(alpha: 0.45),
    transitionDuration: const Duration(milliseconds: 280),
    pageBuilder: (context, _, _) => _KomaUpdateDialog(info: info),
    transitionBuilder: (context, anim, _, child) {
      final curved = CurvedAnimation(
        parent: anim,
        curve: Curves.easeOutBack,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: CurvedAnimation(parent: anim, curve: Curves.easeOut),
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.92, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class _KomaUpdateDialog extends ConsumerWidget {
  final AppUpdateInfo info;
  const _KomaUpdateDialog({required this.info});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = KomaColors.of(context);
    final state = ref.watch(updateProvider);
    final notifier = ref.read(updateProvider.notifier);
    final activeInfo = state.availableUpdate ?? info;
    final isIosSideload = !kIsWeb && Platform.isIOS && !activeInfo.isDemo;
    final displayFileSize = isIosSideload && activeInfo.iosFileSize > 0
        ? activeInfo.iosFileSize
        : activeInfo.fileSize;

    final changelogLines = activeInfo.changelog
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    return BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 372),
            child: Material(
              type: MaterialType.transparency,
              child: Container(
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(26),
                  border: Border.all(
                    color: c.border,
                    width: 0.9,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black
                          .withValues(alpha: c.isDark ? 0.48 : 0.14),
                      blurRadius: 32,
                      offset: const Offset(0, 14),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Luminous Header Band
                    Container(
                      padding: const EdgeInsets.fromLTRB(20, 20, 16, 16),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            c.accentSoft,
                            c.epBlue.withValues(alpha: c.isDark ? 0.10 : 0.07),
                            c.surface,
                          ],
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const KomaLogo(size: 42),
                          const SizedBox(width: 13),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text(
                                      '发现新版本',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleLarge
                                          ?.copyWith(
                                            fontWeight: FontWeight.w800,
                                          ),
                                    ),
                                    if (activeInfo.isDemo) ...[
                                      const SizedBox(width: 6),
                                      KomaTagPill(
                                        label: '演示模式',
                                        color: c.epBlue,
                                        compact: true,
                                      ),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 5),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 2.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: c.accentSoft,
                                        borderRadius:
                                            BorderRadius.circular(999),
                                        border: Border.all(
                                          color: c.accent
                                              .withValues(alpha: 0.3),
                                          width: 0.7,
                                        ),
                                      ),
                                      child: Text(
                                        'v${state.currentVersion} → v${activeInfo.version}',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          color: c.accentDeep,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ),
                                    if (displayFileSize > 0)
                                      Text(
                                        UpdateNotifier.formatBytes(
                                          displayFileSize,
                                        ),
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: c.inkSecondary,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    if (activeInfo.releaseDate.isNotEmpty)
                                      Text(
                                        '· ${activeInfo.releaseDate}',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: c.inkMuted,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          if (!activeInfo.forceUpdate)
                            KomaIconPill(
                              icon: Icons.close_rounded,
                              onTap: () => Navigator.of(context).pop(),
                            ),
                        ],
                      ),
                    ),

                    Divider(height: 0.7, color: c.border),

                    // Scrollable Changelog Card
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                '更新内容',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: c.inkSecondary,
                                ),
                              ),
                              const Spacer(),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: c.mintSoft,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  isIosSideload ? 'iOS 侧载 IPA' : '支持断点续传',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: c.mint,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Container(
                            constraints: const BoxConstraints(maxHeight: 164),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: c.surfaceSubtle,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: c.border, width: 0.7),
                            ),
                            child: SingleChildScrollView(
                              physics: const BouncingScrollPhysics(),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: changelogLines.map((line) {
                                  final clean = line
                                      .replaceFirst(RegExp(r'^[-*•]\s*'), '');
                                  return Padding(
                                    padding: const EdgeInsets.only(bottom: 6),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Container(
                                          width: 5,
                                          height: 5,
                                          margin: const EdgeInsets.only(
                                            top: 6.5,
                                            right: 8,
                                          ),
                                          decoration: BoxDecoration(
                                            color: c.accent,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                        Expanded(
                                          child: Text(
                                            clean,
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              color: c.ink,
                                              height: 1.45,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                }).toList(),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Dynamic Progress & Action Footer
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        child: _buildFooter(
                          context,
                          c: c,
                          state: state,
                          notifier: notifier,
                          activeInfo: activeInfo,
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
    );
  }

  Widget _buildFooter(
    BuildContext context, {
    required KomaColors c,
    required UpdateState state,
    required UpdateNotifier notifier,
    required AppUpdateInfo activeInfo,
  }) {
    if (state.status == UpdateStatus.downloading ||
        state.status == UpdateStatus.paused ||
        state.status == UpdateStatus.verifying) {
      final pct = (state.progress * 100).toStringAsFixed(1);
      final downloadedStr = UpdateNotifier.formatBytes(state.downloadedBytes);
      final totalStr = UpdateNotifier.formatBytes(
        state.totalBytes > 0 ? state.totalBytes : activeInfo.fileSize,
      );
      final speedStr = state.bytesPerSecond > 0
          ? '${UpdateNotifier.formatBytes(state.bytesPerSecond.round())}/s'
          : (state.status == UpdateStatus.paused ? '已暂停' : '校验中');
      final etaStr = state.etaSeconds > 0 ? ' · 约 ${state.etaSeconds}s' : '';

      return Column(
        key: ValueKey('progress_${state.status.name}'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                '$pct%',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: state.status == UpdateStatus.paused
                      ? c.amber
                      : c.accentDeep,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '$downloadedStr / $totalStr · $speedStr$etaStr',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 11.2,
                    fontWeight: FontWeight.w600,
                    color: c.inkSecondary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Silky animated progress track
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(end: state.progress),
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              builder: (context, val, _) {
                return SizedBox(
                  height: 8,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(color: c.surfaceSubtle),
                      FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: val.clamp(0.0, 1.0),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: state.status == UpdateStatus.paused
                                  ? [c.amber, c.amber.withValues(alpha: 0.78)]
                                  : [c.accent, c.epBlue],
                            ),
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),

          const SizedBox(height: 8),

          // Resumable checkpoint status readout
          Row(
            children: [
              Icon(
                state.status == UpdateStatus.verifying
                    ? Icons.verified_user_outlined
                    : state.status == UpdateStatus.paused
                        ? Icons.pause_circle_outline_rounded
                        : Icons.cloud_download_outlined,
                size: 13.5,
                color: state.errorMessage != null ? c.danger : c.inkMuted,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  state.errorMessage ??
                      state.statusHint ??
                      (state.usedRangeResume
                          ? '断点续传已就绪 · HTTP 206 Partial Content'
                          : '断点续传已就绪'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: state.errorMessage != null ? c.danger : c.inkMuted,
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 12),

          if (state.status == UpdateStatus.downloading)
            Row(
              children: [
                Expanded(
                  child: _pillButton(
                    label: '暂停下载',
                    icon: Icons.pause_rounded,
                    filled: false,
                    c: c,
                    onTap: () {
                      HapticFeedback.lightImpact();
                      notifier.pauseDownload();
                    },
                  ),
                ),
                if (activeInfo.isDemo) ...[
                  const SizedBox(width: 8),
                  _pillButton(
                    label: '模拟断网',
                    icon: Icons.wifi_off_rounded,
                    filled: false,
                    accentColor: c.danger,
                    c: c,
                    onTap: () {
                      HapticFeedback.mediumImpact();
                      notifier.simulateNetworkDrop();
                    },
                  ),
                ],
              ],
            )
          else if (state.status == UpdateStatus.paused)
            Row(
              children: [
                Expanded(
                  child: _pillButton(
                    label: '继续断点续传',
                    icon: Icons.play_arrow_rounded,
                    filled: true,
                    c: c,
                    onTap: () {
                      HapticFeedback.lightImpact();
                      notifier.startOrResumeDownload();
                    },
                  ),
                ),
                const SizedBox(width: 8),
                KomaIconPill(
                  icon: Icons.refresh_rounded,
                  tooltip: '重新从头下载',
                  onTap: () {
                    notifier.resetDownload();
                  },
                ),
              ],
            )
          else
            const Center(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 6),
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.2),
                ),
              ),
            ),
        ],
      );
    }

    if (state.status == UpdateStatus.readyToInstall) {
      return Column(
        key: const ValueKey('ready'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: c.mintSoft,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(Icons.verified_rounded, size: 17, color: c.mint),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    state.statusHint ?? 'SHA-256 校验通过 · 安装包已就绪',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: c.mint,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _pillButton(
            label: '立即安装 v${activeInfo.version}',
            icon: Icons.system_update_alt_rounded,
            filled: true,
            c: c,
            onTap: () async {
              HapticFeedback.mediumImpact();
              final msg = await notifier.installDownloadedUpdate();
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(msg)),
                );
              }
            },
          ),
        ],
      );
    }

    if (state.status == UpdateStatus.error) {
      return Column(
        key: const ValueKey('error'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (state.errorMessage != null) ...[
            Text(
              state.errorMessage!,
              style: TextStyle(fontSize: 12, color: c.danger),
            ),
            const SizedBox(height: 10),
          ],
          _pillButton(
            label: '重试下载',
            icon: Icons.refresh_rounded,
            filled: true,
            c: c,
            onTap: () => notifier.startOrResumeDownload(),
          ),
        ],
      );
    }

    // Idle / Available choice buttons
    final isIosSideload = !kIsWeb && Platform.isIOS && !activeInfo.isDemo;
    return Column(
      key: const ValueKey('available'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (isIosSideload && state.statusHint != null) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              state.statusHint!,
              style: TextStyle(fontSize: 11.5, color: c.inkSecondary),
            ),
          ),
        ],
        _pillButton(
          label: isIosSideload ? '获取 iOS 安装包 (IPA)' : '立即更新',
          icon: isIosSideload
              ? Icons.open_in_new_rounded
              : Icons.download_rounded,
          filled: true,
          c: c,
          onTap: () {
            HapticFeedback.lightImpact();
            notifier.startOrResumeDownload();
          },
        ),
        if (!activeInfo.forceUpdate) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _pillButton(
                  label: '忽略此版本',
                  filled: false,
                  c: c,
                  onTap: () async {
                    HapticFeedback.selectionClick();
                    await notifier.ignoreVersion(activeInfo.version);
                    if (context.mounted) Navigator.of(context).pop();
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _pillButton(
                  label: '稍后再说',
                  filled: false,
                  c: c,
                  onTap: () => Navigator.of(context).pop(),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _pillButton({
    required String label,
    IconData? icon,
    required bool filled,
    required KomaColors c,
    Color? accentColor,
    required VoidCallback onTap,
  }) {
    final tone = accentColor ?? c.ink;
    return KomaPressScale(
      haptic: true,
      scaleDown: 0.96,
      onTap: onTap,
      child: Container(
        height: 43,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          gradient: filled
              ? LinearGradient(colors: [c.accent, c.accentDeep])
              : null,
          color: filled ? null : c.surfaceSubtle,
          borderRadius: BorderRadius.circular(999),
          border: filled
              ? null
              : Border.all(
                  color: accentColor != null
                      ? accentColor.withValues(alpha: 0.35)
                      : c.border,
                  width: 0.8,
                ),
        ),
        alignment: Alignment.center,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 16,
                color: filled ? Colors.white : tone,
              ),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: filled ? Colors.white : tone,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
