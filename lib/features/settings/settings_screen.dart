import 'dart:io';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/auth/auth_provider.dart';
import '../../core/models/bangumi_models.dart';
import '../../core/navigation/koma_navigator.dart';
import '../../core/theme/koma_theme.dart';
import '../../core/theme/settings_provider.dart';
import '../../core/widgets/koma_brand.dart';
import '../../core/widgets/koma_ui.dart';
import '../people/data/people_prefs_repository.dart';
import '../rss/state/rss_controller.dart';
import '../schedule/state/schedule_controller.dart';
import '../sync/state/sync_controller.dart';
import '../updater/shorebird_patch_service.dart';
import '../updater/update_dialog.dart';
import '../updater/update_manager.dart';
import 'auth_screen.dart';
import 'font_studio_screen.dart';

/// Ultra-clean iOS / editorial grouped Settings Hub for Koma.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  static const _guestPreviewUser = BgmUser(
    id: 0,
    username: 'mubangumi_guest',
    nickname: '沐番旅人',
    sign: '沐光追番，折影成诗 · Bangumi.tv',
    stats: BgmUserStats(
      collectCount: 128,
      doingCount: 12,
      wishCount: 46,
      friendsCount: 24,
    ),
  );

  static const _builtInCardThemes = <(String, List<Color>)>[
    ('樱粉纸感', [Color(0xFFFDECEF), Color(0xFFF09199)]),
    ('深邃夜幕', [Color(0xFF28263A), Color(0xFF14131E)]),
    ('晴空玻璃', [Color(0xFFEAF6FE), Color(0xFF4BA8D8)]),
    ('抹茶和纸', [Color(0xFFEAF8F3), Color(0xFF4FB89A)]),
    ('暮光紫藤', [Color(0xFF2D2248), Color(0xFF9C84DE)]),
  ];

  Future<void> _pickProfileBanner(
    BuildContext context,
    SettingsNotifier settingsNotifier,
  ) async {
    HapticFeedback.lightImpact();
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 2048,
        imageQuality: 90,
      );
      if (picked == null) return;
      final ok = await settingsNotifier.setProfileBanner(picked.path);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ok ? '已更新个人主页顶部背景图' : '图片读取失败，请重新选择'),
        ),
      );
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('无法打开相册，请检查相册权限后重试')),
      );
    }
  }

  Future<void> _editFeedUrlDialog(
    BuildContext context,
    WidgetRef ref,
    String currentUrl,
  ) async {
    final next = await showDialog<String>(
      context: context,
      builder: (_) => _EditFeedUrlDialog(initialUrl: currentUrl),
    );
    if (next != null && next.isNotEmpty) {
      await ref.read(updateProvider.notifier).setFeedUrl(next);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已更新自动更新源地址')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = KomaColors.of(context);
    final settings = ref.watch(settingsProvider);
    final settingsNotifier = ref.read(settingsProvider.notifier);
    final auth = ref.watch(authProvider);
    final updateState = ref.watch(updateProvider);
    final updateNotifier = ref.read(updateProvider.notifier);

    return Scaffold(
      backgroundColor: c.bg,
      body: KomaAmbientCanvas(
        child: SafeArea(
          child: Column(
            children: [
              // Clean App Bar
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                child: Row(
                  children: [
                    KomaIconPill(
                      icon: Icons.arrow_back_ios_new_rounded,
                      onTap: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '设置',
                      style: Theme.of(context)
                          .textTheme
                          .titleLarge
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
              ),

              Expanded(
                child: ListView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 30),
                  children: [
                    // 1. Account & Bangumi Sync Card
                    KomaCard(
                      padding: const EdgeInsets.all(14),
                      onTap: () {
                        HapticFeedback.lightImpact();
                        if (KomaNav.openAuth != null) {
                          KomaNav.toAuth(context);
                        } else {
                          Navigator.of(context).push(
                            komaRoute(const AuthScreen()),
                          );
                        }
                      },
                      child: Row(
                        children: [
                          KomaAvatar(
                            url: auth.user?.avatar ?? '',
                            name: auth.user?.nickname ?? 'K',
                            size: 46,
                            showBorder: true,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  auth.isAuthenticated
                                      ? (auth.user?.nickname ?? 'Bangumi 账号')
                                      : '接入 Bangumi 账号',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium
                                      ?.copyWith(fontWeight: FontWeight.w800),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  auth.isAuthenticated
                                      ? '@${auth.user?.handle ?? ''} · 管理令牌与网页会话'
                                      : '支持个人令牌、网页一键登录与 OAuth2',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.8,
                                    color: c.inkSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (auth.isAuthenticated)
                            KomaTagPill(
                              label: '已同步',
                              color: c.mint,
                              compact: true,
                            ),
                          const SizedBox(width: 4),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: c.inkMuted,
                          ),
                        ],
                      ),
                    ),

                    const _GroupLabel('外观与质感'),

                    // 2. Appearance, Material & Motion Group
                    KomaCard(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // ThemeMode segmented pills
                          Text(
                            '明暗模式',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: c.ink,
                            ),
                          ),
                          const SizedBox(height: 9),
                          Container(
                            padding: const EdgeInsets.all(3.5),
                            decoration: BoxDecoration(
                              color: c.surfaceSubtle,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: c.border, width: 0.7),
                            ),
                            child: Row(
                              children: [
                                _modePill(
                                  c,
                                  label: '跟随系统',
                                  icon: Icons.brightness_auto_rounded,
                                  selected:
                                      settings.themeMode == ThemeMode.system,
                                  onTap: () => settingsNotifier
                                      .setThemeMode(ThemeMode.system),
                                ),
                                _modePill(
                                  c,
                                  label: '浅色',
                                  icon: Icons.light_mode_rounded,
                                  selected:
                                      settings.themeMode == ThemeMode.light,
                                  onTap: () => settingsNotifier
                                      .setThemeMode(ThemeMode.light),
                                ),
                                _modePill(
                                  c,
                                  label: '深色',
                                  icon: Icons.dark_mode_rounded,
                                  selected:
                                      settings.themeMode == ThemeMode.dark,
                                  onTap: () => settingsNotifier
                                      .setThemeMode(ThemeMode.dark),
                                ),
                              ],
                            ),
                          ),

                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            child: Divider(height: 0.7, color: c.border),
                          ),

                          // 4 Bangumi Palette Swatches with animated ring
                          Row(
                            children: [
                              Text(
                                '主题配色',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: c.ink,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  settings.palette.subtitle,
                                  textAlign: TextAlign.right,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: c.inkMuted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: KomaPalette.values.map((pal) {
                              final selected = settings.palette == pal;
                              final swatch =
                                  c.isDark ? pal.darkSeed : pal.lightSeed;
                              return Expanded(
                                child: KomaPressScale(
                                  haptic: true,
                                  scaleDown: 0.94,
                                  onTap: () =>
                                      settingsNotifier.setPalette(pal),
                                  child: Column(
                                    children: [
                                      AnimatedContainer(
                                        duration:
                                            const Duration(milliseconds: 220),
                                        curve: Curves.easeOutCubic,
                                        width: 40,
                                        height: 40,
                                        padding: const EdgeInsets.all(3),
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: selected
                                                ? swatch
                                                : Colors.transparent,
                                            width: 2.2,
                                          ),
                                        ),
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            gradient: LinearGradient(
                                              begin: Alignment.topLeft,
                                              end: Alignment.bottomRight,
                                              colors: [swatch, pal.lightDeep],
                                            ),
                                          ),
                                          child: selected
                                              ? const Icon(
                                                  Icons.check_rounded,
                                                  size: 16,
                                                  color: Colors.white,
                                                )
                                              : null,
                                        ),
                                      ),
                                      const SizedBox(height: 5),
                                      Text(
                                        pal.label,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: selected
                                              ? FontWeight.w800
                                              : FontWeight.w500,
                                          color: selected
                                              ? c.ink
                                              : c.inkSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }).toList(),
                          ),

                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            child: Divider(height: 0.7, color: c.border),
                          ),

                          // 4-Choice Surface Material Grid
                          Row(
                            children: [
                              Text(
                                '界面材质风格',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: c.ink,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  settings.surfaceStyle.label,
                                  textAlign: TextAlign.right,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: c.accentDeep,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 9),
                          _buildSurfaceStyleGrid(
                            c,
                            selectedStyle: settings.surfaceStyle,
                            onSelect: (style) =>
                                settingsNotifier.setSurfaceStyle(style),
                          ),

                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            child: Divider(height: 0.7, color: c.border),
                          ),

                          // Motion Level Segmented Pill Bar
                          Row(
                            children: [
                              Text(
                                '动效节奏',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: c.ink,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  settings.motionLevel.subtitle,
                                  textAlign: TextAlign.right,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: c.inkMuted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 9),
                          Container(
                            padding: const EdgeInsets.all(3.5),
                            decoration: BoxDecoration(
                              color: c.surfaceSubtle,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: c.border, width: 0.7),
                            ),
                            child: Row(
                              children: KomaMotionLevel.values.map((level) {
                                final icon = switch (level) {
                                  KomaMotionLevel.standard =>
                                    Icons.auto_awesome_rounded,
                                  KomaMotionLevel.snappy => Icons.bolt_rounded,
                                  KomaMotionLevel.reduced =>
                                    Icons.spa_outlined,
                                };
                                return _modePill(
                                  c,
                                  label: level.label,
                                  icon: icon,
                                  selected: settings.motionLevel == level,
                                  onTap: () =>
                                      settingsNotifier.setMotionLevel(level),
                                );
                              }).toList(),
                            ),
                          ),

                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Divider(height: 0.7, color: c.border),
                          ),

                          _switchRow(
                            c,
                            title: '紧凑点格子网格',
                            subtitle: '条目详情中以更密排的方块展示章节进度',
                            value: settings.compactEpisodeGrid,
                            onChanged: (v) {
                              HapticFeedback.selectionClick();
                              settingsNotifier.setCompactEpisodeGrid(v);
                            },
                          ),
                        ],
                      ),
                    ),

                    const _GroupLabel('个性化主页与名片'),

                    // 2.5 Personalized Profile Banner & Profile Card Studio
                    _buildPersonalizationCard(
                      context,
                      c: c,
                      settings: settings,
                      settingsNotifier: settingsNotifier,
                      auth: auth,
                    ),

                    const _GroupLabel('字体与排版'),

                    // 3. Font Studio Entry
                    KomaCard(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 13,
                      ),
                      onTap: () {
                        HapticFeedback.lightImpact();
                        Navigator.of(context).push(
                          komaRoute(const FontStudioScreen()),
                        );
                      },
                      child: Row(
                        children: [
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: c.accentSoft,
                              borderRadius: BorderRadius.circular(11),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              '字',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: c.accentDeep,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '中 / 日 / 英 字体工作室',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleSmall
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${settings.fonts.preset.label} · 缩放 ${(settings.fonts.scale * 100).round()}%'
                                  '${settings.fonts.customFontPath != null ? ' · 已导入本地字体' : ''}',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: c.inkSecondary,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: c.inkMuted,
                          ),
                        ],
                      ),
                    ),

                    const _GroupLabel('追番工具与本地数据'),

                    KomaCard(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                        children: [
                          _ToolboxTile(
                            icon: Icons.calendar_month_rounded,
                            color: c.accent,
                            title: '本地新番表 & 桌面小组件',
                            subtitle: '季度周表编排 · 每周放送提醒 · 同步桌面小组件',
                            onTap: () => KomaNav.toSchedule(context),
                            trailingAction: TextButton(
                              onPressed: () async {
                                await ref
                                    .read(scheduleProvider.notifier)
                                    .syncHomeWidgetNow();
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('已同步今日新番与未读数至桌面小组件'),
                                  ),
                                );
                              },
                              child: const Text('同步小组件'),
                            ),
                          ),
                          Divider(height: 1, color: c.border, indent: 56),
                          _ToolboxTile(
                            icon: Icons.rss_feed_rounded,
                            color: c.amber,
                            title: 'RSS 追番订阅',
                            subtitle: ref.watch(rssProvider).totalUnread > 0
                                ? '${ref.watch(rssProvider).totalUnread} 条未读资源更新'
                                : '多源关键词匹配 · GBK/UTF-8 自动解码',
                            onTap: () => KomaNav.toRss(context),
                          ),
                          Divider(height: 1, color: c.border, indent: 56),
                          _ToolboxTile(
                            icon: Icons.image_search_rounded,
                            color: c.epBlue,
                            title: '截图识番',
                            subtitle: 'Trace.moe 画面搜索 · 智能画中画自动裁切',
                            onTap: () => KomaNav.toAnimeScene(context),
                          ),
                          Divider(height: 1, color: c.border, indent: 56),
                          _ToolboxTile(
                            icon: Icons.shield_outlined,
                            color: c.mint,
                            title: '备注与屏蔽名单',
                            subtitle: '已记录 ${ref.watch(peoplePrefsProvider).length} 位用户 · 仅本机保存',
                            onTap: () => KomaNav.toPeoplePrefs(context),
                          ),
                          Divider(height: 1, color: c.border, indent: 56),
                          _ToolboxTile(
                            icon: Icons.backup_outlined,
                            color: c.accentDeep,
                            title: '本地数据备份与恢复',
                            subtitle: '导出 / 导入兼容 MuBangumi v2.x 与 v3.0 备份包',
                            onTap: () => KomaNav.toBackup(context),
                          ),
                          Divider(height: 1, color: c.border, indent: 56),
                          _ToolboxTile(
                            icon: Icons.mail_outline_rounded,
                            color: c.epBlue,
                            title: '意见反馈与问题上报',
                            subtitle: '通过邮件通道直接发送问题、建议或功能需求',
                            onTap: () => KomaNav.toFeedback(context),
                          ),
                          if (ref.watch(pendingSyncProvider).pendingCount > 0) ...[
                            Divider(height: 1, color: c.border, indent: 56),
                            _ToolboxTile(
                              icon: Icons.cloud_upload_outlined,
                              color: c.epBlue,
                              title: '离线待同步进度 (${ref.watch(pendingSyncProvider).pendingCount})',
                              subtitle: '点击立即补传至 Bangumi 服务器',
                              onTap: () => ref
                                  .read(pendingSyncProvider.notifier)
                                  .flushPending(),
                            ),
                          ],
                        ],
                      ),
                    ),

                    const _GroupLabel('自动更新与断点续传'),

                    // 4. Auto-Update & Resumable Download Group
                    KomaCard(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 36,
                                height: 36,
                                decoration: BoxDecoration(
                                  color: c.epBlueSoft,
                                  borderRadius: BorderRadius.circular(11),
                                ),
                                child: Icon(
                                  Icons.system_update_rounded,
                                  size: 18,
                                  color: c.epBlue,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '当前版本 v${updateState.currentVersion}',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      updateState.statusHint ??
                                          (!kIsWeb && Platform.isIOS
                                              ? '支持 GitHub / Gitee 双源检查、iOS 侧载 IPA 跳转与热补丁'
                                              : '支持 GitHub / Gitee 双源、HTTP Range 断点续传与 SHA-256 校验'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11.2,
                                        color: c.inkSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (updateState.status == UpdateStatus.paused &&
                                  updateState.hasPartialDownload)
                                KomaTagPill(
                                  label:
                                      '断点 ${(updateState.progress * 100).round()}%',
                                  color: c.amber,
                                  compact: true,
                                  onTap: () {
                                    if (updateState.availableUpdate != null) {
                                      showUpdateDialog(
                                        context,
                                        updateState.availableUpdate!,
                                      );
                                    }
                                  },
                                ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          // Shorebird Dart Hot Patch status bar
                          Builder(
                            builder: (context) {
                              final patch = ref.watch(shorebirdPatchProvider);
                              return Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 11,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: patch.isRestartReady
                                      ? c.mintSoft
                                      : c.surfaceSubtle,
                                  borderRadius: BorderRadius.circular(11),
                                  border: Border.all(
                                    color: patch.isRestartReady
                                        ? c.mint.withValues(alpha: 0.45)
                                        : c.border,
                                    width: 0.7,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      patch.isRestartReady
                                          ? Icons.bolt_rounded
                                          : Icons.auto_fix_high_rounded,
                                      size: 16,
                                      color: patch.isRestartReady
                                          ? c.mint
                                          : c.accentDeep,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Shorebird 热更新 · ${patch.statusLabel}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: patch.isRestartReady
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                          color: patch.isRestartReady
                                              ? c.mint
                                              : c.inkSecondary,
                                        ),
                                      ),
                                    ),
                                    if (patch.phase !=
                                        ShorebirdPatchPhase.unavailable)
                                      TextButton(
                                        style: TextButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                          ),
                                        ),
                                        onPressed: patch.phase ==
                                                    ShorebirdPatchPhase
                                                        .checking ||
                                                patch.phase ==
                                                    ShorebirdPatchPhase
                                                        .downloading
                                            ? null
                                            : () => ref
                                                .read(
                                                  shorebirdPatchProvider
                                                      .notifier,
                                                )
                                                .checkAndDownload(
                                                  silent: false,
                                                ),
                                        child: const Text(
                                          '检查补丁',
                                          style: TextStyle(fontSize: 11.5),
                                        ),
                                      ),
                                  ],
                                ),
                              );
                            },
                          ),
                          const SizedBox(height: 12),
                          // Editable Release Feed URL Row
                          KomaPressScale(
                            onTap: () => _editFeedUrlDialog(
                              context,
                              ref,
                              updateState.feedUrl,
                            ),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                color: c.surfaceSubtle,
                                borderRadius: BorderRadius.circular(11),
                                border: Border.all(color: c.border, width: 0.7),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.rss_feed_rounded,
                                    size: 14,
                                    color: c.inkMuted,
                                  ),
                                  const SizedBox(width: 7),
                                  Expanded(
                                    child: Text(
                                      updateState.feedUrl,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: c.inkSecondary,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    '编辑',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: c.accentDeep,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: KomaPressScale(
                                  haptic: true,
                                  onTap: updateState.status ==
                                          UpdateStatus.checking
                                      ? null
                                      : () async {
                                          final found = await updateNotifier
                                              .checkForUpdates();
                                          if (!context.mounted) return;
                                          if (found != null) {
                                            await showUpdateDialog(
                                              context,
                                              found,
                                            );
                                          } else {
                                            final latest =
                                                ref.read(updateProvider);
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(
                                              SnackBar(
                                                content: Text(
                                                  latest.errorMessage ??
                                                      latest.statusHint ??
                                                      '当前已是最新版本',
                                                ),
                                              ),
                                            );
                                          }
                                        },
                                  child: Container(
                                    height: 41,
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        colors: [c.accent, c.accentDeep],
                                      ),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    alignment: Alignment.center,
                                    child: updateState.status ==
                                            UpdateStatus.checking
                                        ? const SizedBox(
                                            width: 17,
                                            height: 17,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: Colors.white,
                                            ),
                                          )
                                        : const Text(
                                            '检查更新',
                                            style: TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w700,
                                              color: Colors.white,
                                            ),
                                          ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: KomaPressScale(
                                  haptic: true,
                                  onTap: () {
                                    final demo =
                                        updateNotifier.triggerDemoUpdate();
                                    showUpdateDialog(context, demo);
                                  },
                                  child: Container(
                                    height: 41,
                                    decoration: BoxDecoration(
                                      color: c.surfaceSubtle,
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: c.border,
                                        width: 0.8,
                                      ),
                                    ),
                                    alignment: Alignment.center,
                                    child: Text(
                                      '断点续传演示',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        color: c.ink,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),

                    const _GroupLabel('关于沐番 · MuBangumi'),

                    // 5. About Koma Card with KomaLogo + Mochi Mascot Preview
                    KomaCard(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              const KomaLogo(size: 46),
                              const SizedBox(width: 13),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Text(
                                          '沐番 · MuBangumi',
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.w800,
                                              ),
                                        ),
                                        const SizedBox(width: 7),
                                        KomaTagPill(
                                          label:
                                              'v${updateState.currentVersion}',
                                          color: c.accentDeep,
                                          compact: true,
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      '轻盈灵动的原生 Bangumi.tv 移动端客户端',
                                      style: TextStyle(
                                        fontSize: 11.8,
                                        color: c.inkSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(
                                width: 64,
                                height: 42,
                                child: MochiLoadingWidget(
                                  size: 42,
                                  compact: true,
                                ),
                              ),
                            ],
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Divider(height: 0.7, color: c.border),
                          ),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '数据由 Bangumi 番组计划 Open API 驱动 · 与团雀 Mochi 一同点亮每一格进度。',
                                  style: TextStyle(
                                    fontSize: 11.2,
                                    color: c.inkMuted,
                                    height: 1.45,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              KomaTagPill(
                                label: '意见反馈',
                                color: c.accentDeep,
                                onTap: () => KomaNav.toFeedback(context),
                              ),
                              const SizedBox(width: 6),
                              KomaTagPill(
                                label: 'bgm.tv',
                                color: c.epBlue,
                                onTap: () => launchUrl(
                                  Uri.parse('https://bgm.tv'),
                                  mode: LaunchMode.externalApplication,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSurfaceStyleGrid(
    KomaColors c, {
    required KomaSurfaceStyle selectedStyle,
    required ValueChanged<KomaSurfaceStyle> onSelect,
  }) {
    final styles = KomaSurfaceStyle.values;
    return Column(
      children: [
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _SurfaceMaterialTile(
                  style: styles[0],
                  selected: selectedStyle == styles[0],
                  recommended: styles[0] == KomaSurfaceStyle.frosted,
                  onTap: () => onSelect(styles[0]),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: _SurfaceMaterialTile(
                  style: styles[1],
                  selected: selectedStyle == styles[1],
                  recommended: styles[1] == KomaSurfaceStyle.frosted,
                  onTap: () => onSelect(styles[1]),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 9),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _SurfaceMaterialTile(
                  style: styles[2],
                  selected: selectedStyle == styles[2],
                  recommended: styles[2] == KomaSurfaceStyle.frosted,
                  onTap: () => onSelect(styles[2]),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: _SurfaceMaterialTile(
                  style: styles[3],
                  selected: selectedStyle == styles[3],
                  recommended: styles[3] == KomaSurfaceStyle.frosted,
                  onTap: () => onSelect(styles[3]),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPersonalizationCard(
    BuildContext context, {
    required KomaColors c,
    required ThemeSettings settings,
    required SettingsNotifier settingsNotifier,
    required AuthState auth,
  }) {
    final cardCfg = settings.profileCard;
    final hasBanner = cardCfg.hasProfileBanner;
    final usingCustomCardBg = cardCfg.themeIndex == 5 && cardCfg.hasCustomBg;
    final safeThemeIdx =
        cardCfg.themeIndex.clamp(0, _builtInCardThemes.length - 1);
    final themeEntry = _builtInCardThemes[safeThemeIdx];
    final cardStatusText = usingCustomCardBg
        ? '自定义相册背景 · 暗度 ${(cardCfg.bgDim * 100).round()}% · 柔焦 ${cardCfg.bgBlur.round()}'
        : '当前画布：${themeEntry.$1}${cardCfg.customMotto.trim().isNotEmpty ? ' · 已设自定义寄语' : ''}';

    return KomaCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Custom Profile Top Banner
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: c.accentSoft,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: hasBanner
                        ? c.accent.withValues(alpha: 0.45)
                        : c.border,
                    width: 0.8,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: hasBanner && !kIsWeb
                    ? Image.file(
                        File(cardCfg.profileBannerPath!),
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Icon(
                          Icons.wallpaper_rounded,
                          size: 20,
                          color: c.accentDeep,
                        ),
                      )
                    : Icon(
                        Icons.wallpaper_rounded,
                        size: 20,
                        color: c.accentDeep,
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            '个人主页顶部背景图',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .titleSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        if (hasBanner) ...[
                          const SizedBox(width: 6),
                          KomaTagPill(
                            label: '已启用',
                            color: c.mint,
                            compact: true,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2.5),
                    Text(
                      hasBanner
                          ? '已加载相册壁纸 · 柔和渐变融入主页顶部'
                          : '从相册选择一张壁纸，柔和融入个人主页顶部',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.2,
                        color: c.inkSecondary,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: KomaPressScale(
                  haptic: true,
                  scaleDown: 0.97,
                  onTap: () => _pickProfileBanner(context, settingsNotifier),
                  child: Container(
                    height: 36,
                    decoration: BoxDecoration(
                      color: c.accentSoft,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: c.accent.withValues(alpha: 0.32),
                        width: 0.8,
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.photo_library_outlined,
                          size: 14.5,
                          color: c.accentDeep,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          hasBanner ? '更换相册图片' : '从相册选择',
                          style: TextStyle(
                            fontSize: 12.2,
                            fontWeight: FontWeight.w700,
                            color: c.accentDeep,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (hasBanner) ...[
                const SizedBox(width: 8),
                KomaPressScale(
                  haptic: true,
                  scaleDown: 0.96,
                  onTap: () async {
                    await settingsNotifier.clearProfileBanner();
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('已恢复默认主页背景')),
                    );
                  },
                  child: Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: c.surfaceSubtle,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: c.border, width: 0.8),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      '恢复默认',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: c.inkSecondary,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),

          Padding(
            padding: const EdgeInsets.symmetric(vertical: 13),
            child: Divider(height: 0.7, color: c.border),
          ),

          // 2. Custom Personal Profile Card Background & Style
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  gradient: usingCustomCardBg
                      ? null
                      : LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: themeEntry.$2,
                        ),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: c.border,
                    width: 0.8,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (usingCustomCardBg && !kIsWeb)
                      Image.file(
                        File(cardCfg.customBgPath!),
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(colors: themeEntry.$2),
                          ),
                        ),
                      ),
                    if (usingCustomCardBg)
                      ColoredBox(
                        color: Colors.black.withValues(alpha: cardCfg.bgDim),
                      ),
                    Center(
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.88),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Icon(
                          Icons.qr_code_2_rounded,
                          size: 16,
                          color: usingCustomCardBg
                              ? const Color(0xFF1D1821)
                              : c.accentDeep,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '自定义个人名片背景',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2.5),
                    Text(
                      cardStatusText,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.2,
                        color: c.inkSecondary,
                        height: 1.35,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          KomaPressScale(
            haptic: true,
            scaleDown: 0.97,
            onTap: () => KomaNav.toUserQr(
              context,
              auth.user ?? _guestPreviewUser,
            ),
            child: Container(
              height: 38,
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: [c.accent, c.accentDeep]),
                borderRadius: BorderRadius.circular(999),
              ),
              alignment: Alignment.center,
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.auto_fix_high_rounded,
                    size: 15,
                    color: Colors.white,
                  ),
                  SizedBox(width: 6),
                  Text(
                    '预览并自定义名片',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _modePill(
    KomaColors c, {
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: KomaPressScale(
        scaleDown: 0.97,
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? c.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(9.5),
            boxShadow: selected && !c.isDark
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.05),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 13.5,
                color: selected ? c.accentDeep : c.inkSecondary,
              ),
              const SizedBox(width: 3.5),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.6,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    color: selected ? c.accentDeep : c.inkSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _switchRow(
    KomaColors c, {
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: c.ink,
                ),
              ),
              const SizedBox(height: 1.5),
              Text(
                subtitle,
                style: TextStyle(fontSize: 11, color: c.inkMuted),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Switch.adaptive(
          value: value,
          activeThumbColor: Colors.white,
          activeTrackColor: c.accent,
          onChanged: onChanged,
        ),
      ],
    );
  }
}

class _SurfaceMaterialTile extends StatelessWidget {
  final KomaSurfaceStyle style;
  final bool selected;
  final bool recommended;
  final VoidCallback onTap;

  const _SurfaceMaterialTile({
    required this.style,
    required this.selected,
    required this.recommended,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final fillAlpha = c.isDark ? style.darkAlpha : style.lightAlpha;
    final swatchSurface = style == KomaSurfaceStyle.solid
        ? c.surface
        : (c.isDark ? const Color(0xFF1A1A26) : Colors.white)
            .withValues(alpha: (fillAlpha * 0.88).clamp(0.45, 1.0));
    final swatchBorder = switch (style) {
      KomaSurfaceStyle.liquid => c.isDark
          ? Colors.white.withValues(alpha: 0.38)
          : Colors.white.withValues(alpha: 0.96),
      KomaSurfaceStyle.solid => c.border,
      KomaSurfaceStyle.frosted || KomaSurfaceStyle.mist => c.isDark
          ? Colors.white.withValues(alpha: 0.14)
          : Colors.white.withValues(alpha: 0.78),
    };

    Widget floatingBar = Container(
      decoration: BoxDecoration(
        color: style == KomaSurfaceStyle.liquid ? null : swatchSurface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: swatchBorder,
          width: style.strongRim ? 1.15 : 0.75,
        ),
        gradient: style == KomaSurfaceStyle.liquid
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Colors.white.withValues(alpha: c.isDark ? 0.22 : 0.64),
                  swatchSurface,
                  c.accent.withValues(alpha: c.isDark ? 0.10 : 0.08),
                ],
              )
            : null,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: style.strongRim ? 0.16 : (c.isDark ? 0.22 : 0.06),
            ),
            blurRadius: style.strongRim ? 10 : 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        children: [
          Container(
            width: 11,
            height: 11,
            decoration: BoxDecoration(
              color: c.accent.withValues(alpha: 0.88),
              borderRadius: BorderRadius.circular(3.5),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  height: 3.5,
                  width: 36,
                  decoration: BoxDecoration(
                    color: c.ink.withValues(alpha: 0.52),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
                const SizedBox(height: 3.5),
                Container(
                  height: 3,
                  width: 24,
                  decoration: BoxDecoration(
                    color: c.inkMuted.withValues(alpha: 0.48),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    if (style.blurSigma > 0.5) {
      final previewSigma = (style.blurSigma * 0.65).clamp(3.0, 14.0);
      floatingBar = ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: previewSigma,
            sigmaY: previewSigma,
          ),
          child: floatingBar,
        ),
      );
    }

    return KomaPressScale(
      haptic: true,
      scaleDown: 0.96,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.all(9),
        decoration: BoxDecoration(
          color: selected
              ? c.accent.withValues(alpha: c.isDark ? 0.16 : 0.10)
              : c.surfaceSubtle,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? c.accent : c.border,
            width: selected ? 1.5 : 0.75,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Live Mini Material Preview Swatch
            SizedBox(
              height: 46,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // Ambient colorful backdrop so blur/opacity differences pop
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            c.bg,
                            c.isDark
                                ? const Color(0xFF1F1D2C)
                                : const Color(0xFFF0EAF3),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      top: -12,
                      left: -6,
                      width: 44,
                      height: 44,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: c.accent.withValues(alpha: 0.58),
                        ),
                      ),
                    ),
                    Positioned(
                      bottom: -14,
                      right: 2,
                      width: 46,
                      height: 46,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: c.epBlue.withValues(alpha: 0.52),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 12,
                      right: 26,
                      width: 20,
                      height: 20,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: c.mint.withValues(alpha: 0.46),
                        ),
                      ),
                    ),
                    // Sample surface bar
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(7, 8, 7, 8),
                        child: floatingBar,
                      ),
                    ),
                    if (recommended)
                      Positioned(
                        top: 4,
                        left: 4,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: c.accent.withValues(alpha: 0.92),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: const Text(
                            '推荐',
                            style: TextStyle(
                              fontSize: 8.5,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                              height: 1.1,
                            ),
                          ),
                        ),
                      ),
                    if (selected)
                      Positioned(
                        top: 4,
                        right: 4,
                        child: Container(
                          width: 16,
                          height: 16,
                          decoration: BoxDecoration(
                            color: c.accent,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.white,
                              width: 1.2,
                            ),
                          ),
                          child: const Icon(
                            Icons.check_rounded,
                            size: 10.5,
                            color: Colors.white,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 7),
            Text(
              style.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.2,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w700,
                color: selected ? c.accentDeep : c.ink,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              style.subtitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10,
                color: c.inkMuted,
                height: 1.32,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GroupLabel extends StatelessWidget {
  final String text;
  const _GroupLabel(this.text);

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 16, 6, 7),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.8,
          fontWeight: FontWeight.w700,
          color: c.inkMuted,
          letterSpacing: 0.3,
        ),
      ),
    );
  }
}

class _ToolboxTile extends StatelessWidget {
  const _ToolboxTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.trailingAction,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final Widget? trailingAction;

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 18, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 13.8,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: c.inkSecondary,
                    ),
                  ),
                ],
              ),
            ),
            if (trailingAction != null)
              trailingAction!
            else
              Icon(Icons.chevron_right_rounded, size: 18, color: c.inkMuted),
          ],
        ),
      ),
    );
  }
}

class _EditFeedUrlDialog extends StatefulWidget {
  const _EditFeedUrlDialog({required this.initialUrl});
  final String initialUrl;

  @override
  State<_EditFeedUrlDialog> createState() => _EditFeedUrlDialogState();
}

class _EditFeedUrlDialogState extends State<_EditFeedUrlDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialUrl);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return AlertDialog(
      title: const Text('配置更新源地址'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '支持自定义 latest.json 清单或 GitHub Releases API 地址：',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _ctrl,
            maxLines: 2,
            decoration: const InputDecoration(
              hintText:
                  'https://api.github.com/repos/wweiyi2004/MuBangumi/releases/latest',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () =>
              Navigator.of(context).pop(UpdateNotifier.defaultFeedUrl),
          child: Text('恢复默认', style: TextStyle(color: c.inkMuted)),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('取消', style: TextStyle(color: c.inkSecondary)),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
          child: Text('保存', style: TextStyle(color: c.accentDeep)),
        ),
      ],
    );
  }
}
