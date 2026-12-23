import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/koma_theme.dart';
import '../../core/theme/settings_provider.dart';
import '../../core/widgets/koma_ui.dart';

/// Multi-Script Font Customization Studio (中 / 日 / 英) with sticky live
/// trilingual preview, 5 curated presets, independent script pickers,
/// local .ttf/.otf dynamic engine import, and global typography scale slider.
class FontStudioScreen extends ConsumerStatefulWidget {
  const FontStudioScreen({super.key});

  @override
  ConsumerState<FontStudioScreen> createState() => _FontStudioScreenState();
}

class _FontStudioScreenState extends ConsumerState<FontStudioScreen> {
  static const List<({String name, String label})> _zhFonts = [
    (name: 'PingFang SC', label: '苹方 · PingFang SC'),
    (name: 'HarmonyOS Sans SC', label: '鸿蒙黑体 · HarmonyOS Sans'),
    (name: 'MiSans', label: '小米字体 · MiSans'),
    (name: 'Noto Sans CJK SC', label: '思源黑体 · Noto Sans SC'),
    (name: 'Noto Serif CJK SC', label: '思源宋体 · Noto Serif SC'),
    (name: 'Songti SC', label: '华文宋体 · Songti SC'),
    (name: 'Microsoft YaHei UI', label: '微软雅黑 · YaHei UI'),
  ];

  static const List<({String name, String label})> _jpFonts = [
    (name: 'Hiragino Sans', label: '冬青黑体 · Hiragino Sans'),
    (name: 'Hiragino Maru Gothic ProN', label: '冬青圆体 · Maru Gothic'),
    (name: 'Noto Sans JP', label: '源ノ角ゴシック · Noto Sans JP'),
    (name: 'Noto Serif JP', label: '源ノ明朝 · Noto Serif JP'),
    (name: 'Yu Gothic UI', label: '游ゴシック · Yu Gothic UI'),
  ];

  static const List<({String name, String label})> _enFonts = [
    (name: 'SF Pro Text', label: 'SF Pro Text'),
    (name: 'SF Pro Rounded', label: 'SF Pro Rounded'),
    (name: 'Roboto', label: 'Roboto'),
    (name: 'Georgia', label: 'Georgia Serif'),
    (name: 'JetBrains Mono', label: 'JetBrains Mono'),
  ];

  bool _importing = false;

  Future<void> _importLocalFont() async {
    if (_importing) return;
    HapticFeedback.lightImpact();
    setState(() => _importing = true);
    try {
      final files = await FilePicker.pickFiles(
        dialogTitle: '选择本地字体文件 (.ttf / .otf)',
        type: FileType.custom,
        allowedExtensions: const ['ttf', 'otf'],
      );
      if (files.isEmpty) return;
      final path = files.first.path;
      if (path == null || path.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('未能获取所选字体文件的本地路径')),
          );
        }
        return;
      }

      final ok =
          await ref.read(settingsProvider.notifier).importCustomFont(path);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? '已动态载入自定义字体：${files.first.name}'
                : '字体文件载入失败，请确认文件为有效的 TTF/OTF 格式',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('选择字体失败：$e')),
      );
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  String _fileBasename(String path) {
    final parts = path.split(RegExp(r'[/\\]'));
    return parts.isNotEmpty ? parts.last : path;
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final fonts = settings.fonts;
    final hasCustom =
        fonts.customFontPath != null && fonts.customFontPath!.isNotEmpty;

    return Scaffold(
      backgroundColor: c.bg,
      body: KomaAmbientCanvas(
        child: SafeArea(
          child: Column(
            children: [
              // Clean App Bar
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
                child: Row(
                  children: [
                    KomaIconPill(
                      icon: Icons.arrow_back_ios_new_rounded,
                      onTap: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '字体与排版工作室',
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          Text(
                            '中 / 日 / 英 三语分字族引擎',
                            style: TextStyle(fontSize: 11, color: c.inkMuted),
                          ),
                        ],
                      ),
                    ),
                    KomaTagPill(
                      label: '恢复默认',
                      onTap: () async {
                        HapticFeedback.lightImpact();
                        await notifier.clearCustomFont();
                        await notifier.setFontScale(1.0);
                      },
                    ),
                  ],
                ),
              ),

              // Sticky Live Trilingual Preview Card
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                child: _buildLivePreviewCard(c, fonts),
              ),

              // Scrollable Studio Controls
              Expanded(
                child: ListView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(14, 2, 14, 28),
                  children: [
                    // 1. Global Scale Slider
                    KomaCard(
                      padding: const EdgeInsets.fromLTRB(15, 13, 15, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                '全局字号缩放',
                                style: Theme.of(context)
                                    .textTheme
                                    .titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              const Spacer(),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2.5,
                                ),
                                decoration: BoxDecoration(
                                  color: c.accentSoft,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '${(fonts.scale * 100).round()}% (${fonts.scale.toStringAsFixed(2)}x)',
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
                            ],
                          ),
                          const SizedBox(height: 4),
                          SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              activeTrackColor: c.accent,
                              inactiveTrackColor: c.surfaceSubtle,
                              thumbColor: c.accentDeep,
                              overlayColor: c.accent.withValues(alpha: 0.14),
                              trackHeight: 4,
                            ),
                            child: Slider(
                              value: fonts.scale.clamp(0.85, 1.25),
                              min: 0.85,
                              max: 1.25,
                              divisions: 8,
                              onChanged: (v) {
                                HapticFeedback.selectionClick();
                                notifier.setFontScale(v);
                              },
                            ),
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              for (final tick in [0.85, 0.95, 1.0, 1.1, 1.25])
                                KomaPressScale(
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    notifier.setFontScale(tick);
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 2,
                                    ),
                                    child: Text(
                                      '${tick.toStringAsFixed(2)}x',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight:
                                            (fonts.scale - tick).abs() < 0.02
                                                ? FontWeight.w800
                                                : FontWeight.w500,
                                        color: (fonts.scale - tick).abs() < 0.02
                                            ? c.accentDeep
                                            : c.inkMuted,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 14),

                    // 2. 5 Curated Typography Presets
                    Padding(
                      padding: const EdgeInsets.only(left: 4, bottom: 8),
                      child: Text(
                        '精选排版预设',
                        style: Theme.of(context)
                            .textTheme
                            .titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    Wrap(
                      spacing: 9,
                      runSpacing: 9,
                      children: FontPreset.values.map((preset) {
                        final selected = fonts.preset == preset;
                        return SizedBox(
                          width: (MediaQuery.sizeOf(context).width - 37) / 2,
                          child: KomaPressScale(
                            haptic: true,
                            scaleDown: 0.96,
                            onTap: () => notifier.setFontPreset(preset),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 200),
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: selected ? c.accentSoft : c.surface,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: selected ? c.accent : c.border,
                                  width: selected ? 1.4 : 0.8,
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Text(
                                        '沐番 Aa',
                                        style: TextStyle(
                                          fontFamily: _specimenFamily(preset),
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                          color: selected
                                              ? c.accentDeep
                                              : c.ink,
                                        ),
                                      ),
                                      const Spacer(),
                                      if (selected)
                                        Icon(
                                          Icons.check_circle_rounded,
                                          size: 16,
                                          color: c.accentDeep,
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    preset.label,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: c.ink,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    preset.subtitle,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      color: c.inkSecondary,
                                      height: 1.35,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),

                    const SizedBox(height: 16),

                    // 3. Independent Multi-Script Font Pickers (中 / 日 / 英)
                    _ScriptPickerCard(
                      title: '中文主字体',
                      subtitle: '用于条目译名、吐槽短评与界面正文',
                      selectedFont: fonts.zhFont,
                      options: _zhFonts,
                      onSelect: (f) => notifier.setScriptFonts(zhFont: f),
                    ),
                    const SizedBox(height: 10),
                    _ScriptPickerCard(
                      title: '日文字体',
                      subtitle: '用于番剧原名、角色原名与日文声优标注',
                      selectedFont: fonts.jpFont,
                      options: _jpFonts,
                      onSelect: (f) => notifier.setScriptFonts(jpFont: f),
                    ),
                    const SizedBox(height: 10),
                    _ScriptPickerCard(
                      title: '英文与数字字体',
                      subtitle: '用于评分、排名 #Rank 与程序员统计数据',
                      selectedFont: fonts.enFont,
                      options: _enFonts,
                      onSelect: (f) => notifier.setScriptFonts(enFont: f),
                    ),

                    const SizedBox(height: 14),

                    // 4. Custom Local Font Importer (.ttf / .otf)
                    KomaCard(
                      padding: const EdgeInsets.all(15),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: c.accentSoft,
                                  borderRadius: BorderRadius.circular(11),
                                ),
                                child: Icon(
                                  Icons.font_download_outlined,
                                  size: 18,
                                  color: c.accentDeep,
                                ),
                              ),
                              const SizedBox(width: 11),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '本地自定义字体',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                    Text(
                                      '动态注入 Flutter 渲染引擎，支持 .ttf 与 .otf',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: c.inkMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          if (hasCustom) ...[
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: c.mintSoft,
                                borderRadius: BorderRadius.circular(11),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.check_circle_rounded,
                                    size: 15,
                                    color: c.mint,
                                  ),
                                  const SizedBox(width: 7),
                                  Expanded(
                                    child: Text(
                                      '已启用：${_fileBasename(fonts.customFontPath!)}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: c.mint,
                                      ),
                                    ),
                                  ),
                                  KomaPressScale(
                                    haptic: true,
                                    onTap: () => notifier.clearCustomFont(),
                                    child: Text(
                                      '移除',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: c.danger,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          const SizedBox(height: 12),
                          KomaPressScale(
                            haptic: true,
                            onTap: _importLocalFont,
                            child: Container(
                              height: 43,
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [c.accent, c.accentDeep],
                                ),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              alignment: Alignment.center,
                              child: _importing
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.upload_file_rounded,
                                          size: 16,
                                          color: Colors.white,
                                        ),
                                        SizedBox(width: 6),
                                        Text(
                                          '导入本地字体文件 (.ttf / .otf)',
                                          style: TextStyle(
                                            fontSize: 13,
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

  Widget _buildLivePreviewCard(KomaColors c, FontSettings fonts) {
    final fam = fonts.primaryFontFamily;
    final fb = fonts.fallbackChain;
    final s = fonts.scale;

    return KomaCard(
      padding: const EdgeInsets.all(15),
      radius: 20,
      borderSide: BorderSide(color: c.accent.withValues(alpha: 0.28), width: 0.9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              KomaTagPill(
                label: '实时三语预览',
                color: c.accentDeep,
                compact: true,
              ),
              const SizedBox(width: 6),
              Text(
                fonts.preset.label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: c.inkMuted,
                ),
              ),
              const Spacer(),
              Text(
                '${(s * 100).round()}%',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: c.accentDeep,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '葬送的芙莉莲',
            style: TextStyle(
              fontFamily: fam,
              fontFamilyFallback: fb,
              fontSize: 19 * s,
              fontWeight: FontWeight.w800,
              color: c.ink,
              height: 1.22,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '葬送のフリーレン · Frieren: Beyond Journey\'s End',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: fonts.preset == FontPreset.custom ? fonts.jpFont : fam,
              fontFamilyFallback: fb,
              fontSize: 12 * s,
              fontWeight: FontWeight.w500,
              color: c.inkSecondary,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(Icons.star_rounded, size: 15 * s, color: c.amber),
              const SizedBox(width: 3),
              Expanded(
                child: Text(
                  '8.9 · #12 · 24,810人',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily:
                        fonts.preset == FontPreset.custom ? fonts.enFont : fam,
                    fontFamilyFallback: fb,
                    fontSize: 12.5 * s,
                    fontWeight: FontWeight.w800,
                    color: c.amber,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'MuBangumi Editorial',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily:
                        fonts.preset == FontPreset.custom ? fonts.enFont : fam,
                    fontFamilyFallback: fb,
                    fontSize: 11 * s,
                    fontWeight: FontWeight.w600,
                    color: c.inkMuted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '轻盈留白与清晰字距让每一篇长评与点格记录都宛如翻阅画册。',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: fam,
              fontFamilyFallback: fb,
              fontSize: 12.5 * s,
              color: c.inkSecondary,
              height: 1.48,
            ),
          ),
        ],
      ),
    );
  }

  String? _specimenFamily(FontPreset preset) {
    return switch (preset) {
      FontPreset.elegant => 'PingFang SC',
      FontPreset.rounded => 'SF Pro Rounded',
      FontPreset.serif => 'Georgia',
      FontPreset.mono => 'JetBrains Mono',
      FontPreset.custom => null,
    };
  }
}

class _ScriptPickerCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final String selectedFont;
  final List<({String name, String label})> options;
  final ValueChanged<String> onSelect;

  const _ScriptPickerCard({
    required this.title,
    required this.subtitle,
    required this.selectedFont,
    required this.options,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return KomaCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                title,
                style: Theme.of(context)
                    .textTheme
                    .titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              Text(
                selectedFont,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: c.accentDeep,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: TextStyle(fontSize: 11, color: c.inkMuted),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: options.map((opt) {
              final active = opt.name == selectedFont;
              return KomaPressScale(
                haptic: true,
                scaleDown: 0.95,
                onTap: () => onSelect(opt.name),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: active ? c.accentSoft : c.surfaceSubtle,
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(
                      color: active ? c.accent : c.border,
                      width: active ? 1.1 : 0.7,
                    ),
                  ),
                  child: Text(
                    opt.label,
                    style: TextStyle(
                      fontFamily: opt.name,
                      fontSize: 11.8,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: active ? c.accentDeep : c.ink,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}
