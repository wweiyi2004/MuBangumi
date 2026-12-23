import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'koma_theme.dart';

class SettingsNotifier extends Notifier<ThemeSettings> {
  static const _kThemeMode = 'koma_theme_mode';
  static const _kPalette = 'koma_palette';
  static const _kSurfaceStyle = 'koma_surface_style';
  static const _kMotionLevel = 'koma_motion_level';
  static const _kBlur = 'koma_blur';
  static const _kCompactGrid = 'koma_compact_grid';
  static const _kFontPreset = 'koma_font_preset';
  static const _kZhFont = 'koma_zh_font';
  static const _kJpFont = 'koma_jp_font';
  static const _kEnFont = 'koma_en_font';
  static const _kFontScale = 'koma_font_scale';
  static const _kCustomFontPath = 'koma_custom_font_path';
  static const _kCustomFontFamily = 'koma_custom_font_family';

  // Profile Card & Banner customization keys
  static const _kCardTheme = 'koma_card_theme_idx';
  static const _kCardBgPath = 'koma_card_bg_path';
  static const _kCardBgDim = 'koma_card_bg_dim';
  static const _kCardBgBlur = 'koma_card_bg_blur';
  static const _kCardMotto = 'koma_card_motto';
  static const _kCardShowStats = 'koma_card_show_stats';
  static const _kCardShowBio = 'koma_card_show_bio';
  static const _kProfileBannerPath = 'koma_profile_banner_path';

  final Set<String> _dirtyKeys = <String>{};

  @override
  ThemeSettings build() {
    _loadPersisted();
    return const ThemeSettings();
  }

  Future<void> _loadPersisted() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final modeIdx = prefs.getInt(_kThemeMode);
      final palIdx = prefs.getInt(_kPalette);
      final surfIdx = prefs.getInt(_kSurfaceStyle);
      final motionIdx = prefs.getInt(_kMotionLevel);
      final presetIdx = prefs.getInt(_kFontPreset);
      var customPath = prefs.getString(_kCustomFontPath);
      var customFamily = prefs.getString(_kCustomFontFamily);

      var loadedCustomFont = false;
      if (customPath != null &&
          customFamily != null &&
          customPath.isNotEmpty &&
          customFamily.isNotEmpty) {
        loadedCustomFont =
            await _loadFontFileIntoEngine(customPath, customFamily);
        if (!loadedCustomFont) {
          customPath = null;
          customFamily = null;
        }
      } else {
        customPath = null;
        customFamily = null;
      }

      String? cardBg = prefs.getString(_kCardBgPath);
      if (cardBg != null && cardBg.isNotEmpty && !kIsWeb) {
        if (!await File(cardBg).exists()) cardBg = null;
      }
      String? bannerPath = prefs.getString(_kProfileBannerPath);
      if (bannerPath != null && bannerPath.isNotEmpty && !kIsWeb) {
        if (!await File(bannerPath).exists()) bannerPath = null;
      }

      final cur = state;
      final loadedPreset = presetIdx != null &&
              presetIdx >= 0 &&
              presetIdx < FontPreset.values.length
          ? FontPreset.values[presetIdx]
          : FontPreset.elegant;
      final effectivePreset = (!loadedCustomFont &&
              loadedPreset == FontPreset.custom &&
              prefs.getString(_kCustomFontPath) != null)
          ? FontPreset.elegant
          : loadedPreset;

      state = ThemeSettings(
        themeMode: _dirtyKeys.contains(_kThemeMode)
            ? cur.themeMode
            : (modeIdx != null &&
                    modeIdx >= 0 &&
                    modeIdx < ThemeMode.values.length
                ? ThemeMode.values[modeIdx]
                : ThemeMode.system),
        palette: _dirtyKeys.contains(_kPalette)
            ? cur.palette
            : (palIdx != null &&
                    palIdx >= 0 &&
                    palIdx < KomaPalette.values.length
                ? KomaPalette.values[palIdx]
                : KomaPalette.sakura),
        surfaceStyle: _dirtyKeys.contains(_kSurfaceStyle)
            ? cur.surfaceStyle
            : (surfIdx != null &&
                    surfIdx >= 0 &&
                    surfIdx < KomaSurfaceStyle.values.length
                ? KomaSurfaceStyle.values[surfIdx]
                : KomaSurfaceStyle.frosted),
        motionLevel: _dirtyKeys.contains(_kMotionLevel)
            ? cur.motionLevel
            : (motionIdx != null &&
                    motionIdx >= 0 &&
                    motionIdx < KomaMotionLevel.values.length
                ? KomaMotionLevel.values[motionIdx]
                : KomaMotionLevel.standard),
        blurEnabled: _dirtyKeys.contains(_kBlur)
            ? cur.blurEnabled
            : (prefs.getBool(_kBlur) ?? true),
        compactEpisodeGrid: _dirtyKeys.contains(_kCompactGrid)
            ? cur.compactEpisodeGrid
            : (prefs.getBool(_kCompactGrid) ?? false),
        fonts: FontSettings(
          preset: _dirtyKeys.contains(_kFontPreset)
              ? cur.fonts.preset
              : effectivePreset,
          zhFont: _dirtyKeys.contains(_kZhFont)
              ? cur.fonts.zhFont
              : (prefs.getString(_kZhFont) ?? 'PingFang SC'),
          jpFont: _dirtyKeys.contains(_kJpFont)
              ? cur.fonts.jpFont
              : (prefs.getString(_kJpFont) ?? 'Hiragino Sans'),
          enFont: _dirtyKeys.contains(_kEnFont)
              ? cur.fonts.enFont
              : (prefs.getString(_kEnFont) ?? 'SF Pro Text'),
          scale: _dirtyKeys.contains(_kFontScale)
              ? cur.fonts.scale
              : (prefs.getDouble(_kFontScale) ?? 1.0).clamp(0.85, 1.25),
          customFontPath: _dirtyKeys.contains(_kCustomFontPath)
              ? cur.fonts.customFontPath
              : customPath,
          customFontFamily: _dirtyKeys.contains(_kCustomFontFamily)
              ? cur.fonts.customFontFamily
              : customFamily,
        ),
        profileCard: ProfileCardCustomization(
          themeIndex: _dirtyKeys.contains(_kCardTheme)
              ? cur.profileCard.themeIndex
              : (prefs.getInt(_kCardTheme) ?? 0),
          customBgPath: _dirtyKeys.contains(_kCardBgPath)
              ? cur.profileCard.customBgPath
              : cardBg,
          bgDim: _dirtyKeys.contains(_kCardBgDim)
              ? cur.profileCard.bgDim
              : (prefs.getDouble(_kCardBgDim) ?? 0.28).clamp(0.0, 0.72),
          bgBlur: _dirtyKeys.contains(_kCardBgBlur)
              ? cur.profileCard.bgBlur
              : (prefs.getDouble(_kCardBgBlur) ?? 3.0).clamp(0.0, 18.0),
          customMotto: _dirtyKeys.contains(_kCardMotto)
              ? cur.profileCard.customMotto
              : (prefs.getString(_kCardMotto) ?? ''),
          showStats: _dirtyKeys.contains(_kCardShowStats)
              ? cur.profileCard.showStats
              : (prefs.getBool(_kCardShowStats) ?? true),
          showBio: _dirtyKeys.contains(_kCardShowBio)
              ? cur.profileCard.showBio
              : (prefs.getBool(_kCardShowBio) ?? true),
          profileBannerPath: _dirtyKeys.contains(_kProfileBannerPath)
              ? cur.profileCard.profileBannerPath
              : bannerPath,
        ),
      );
    } catch (_) {}
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _dirtyKeys.add(_kThemeMode);
    state = state.copyWith(themeMode: mode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kThemeMode, mode.index);
  }

  Future<void> setPalette(KomaPalette palette) async {
    _dirtyKeys.add(_kPalette);
    state = state.copyWith(palette: palette);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kPalette, palette.index);
  }

  Future<void> setSurfaceStyle(KomaSurfaceStyle style) async {
    _dirtyKeys
      ..add(_kSurfaceStyle)
      ..add(_kBlur);
    state = state.copyWith(
      surfaceStyle: style,
      blurEnabled: style != KomaSurfaceStyle.solid,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kSurfaceStyle, style.index);
    await prefs.setBool(_kBlur, style != KomaSurfaceStyle.solid);
  }

  Future<void> setMotionLevel(KomaMotionLevel level) async {
    _dirtyKeys.add(_kMotionLevel);
    state = state.copyWith(motionLevel: level);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kMotionLevel, level.index);
  }

  Future<void> setBlurEnabled(bool enabled) async {
    final nextStyle = enabled
        ? (state.surfaceStyle == KomaSurfaceStyle.solid
            ? KomaSurfaceStyle.frosted
            : state.surfaceStyle)
        : KomaSurfaceStyle.solid;
    _dirtyKeys
      ..add(_kBlur)
      ..add(_kSurfaceStyle);
    state = state.copyWith(blurEnabled: enabled, surfaceStyle: nextStyle);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kBlur, enabled);
    await prefs.setInt(_kSurfaceStyle, nextStyle.index);
  }

  Future<void> setCompactEpisodeGrid(bool compact) async {
    _dirtyKeys.add(_kCompactGrid);
    state = state.copyWith(compactEpisodeGrid: compact);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kCompactGrid, compact);
  }

  Future<void> setFontPreset(FontPreset preset) async {
    _dirtyKeys.add(_kFontPreset);
    state = state.copyWith(fonts: state.fonts.copyWith(preset: preset));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kFontPreset, preset.index);
  }

  Future<void> setScriptFonts({
    String? zhFont,
    String? jpFont,
    String? enFont,
  }) async {
    _dirtyKeys
      ..add(_kFontPreset)
      ..add(_kZhFont)
      ..add(_kJpFont)
      ..add(_kEnFont);
    final next = state.fonts.copyWith(
      preset: FontPreset.custom,
      zhFont: zhFont ?? state.fonts.zhFont,
      jpFont: jpFont ?? state.fonts.jpFont,
      enFont: enFont ?? state.fonts.enFont,
    );
    state = state.copyWith(fonts: next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kFontPreset, FontPreset.custom.index);
    await prefs.setString(_kZhFont, next.zhFont);
    await prefs.setString(_kJpFont, next.jpFont);
    await prefs.setString(_kEnFont, next.enFont);
  }

  Future<void> setFontScale(double scale) async {
    _dirtyKeys.add(_kFontScale);
    final clamped = scale.clamp(0.85, 1.25);
    state = state.copyWith(fonts: state.fonts.copyWith(scale: clamped));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_kFontScale, clamped);
  }

  Future<String?> _persistFontCopy(String sourcePath) async {
    if (kIsWeb) return sourcePath;
    try {
      final src = File(sourcePath);
      if (!await src.exists()) return null;
      final dir = await getApplicationDocumentsDirectory();
      final fontDir = Directory('${dir.path}/koma_fonts');
      if (!await fontDir.exists()) {
        await fontDir.create(recursive: true);
      }
      final ext = sourcePath.contains('.')
          ? sourcePath.split('.').last.toLowerCase()
          : 'ttf';
      final safeExt =
          const {'ttf', 'otf', 'ttc', 'woff', 'woff2'}.contains(ext)
              ? ext
              : 'ttf';
      final dest = File(
        '${fontDir.path}/custom_font_${DateTime.now().millisecondsSinceEpoch}.$safeExt',
      );
      await src.copy(dest.path);
      return dest.path;
    } catch (_) {
      return null;
    }
  }

  Future<bool> importCustomFont(String filePath) async {
    final storedPath = await _persistFontCopy(filePath);
    if (storedPath == null) return false;
    final familyName =
        'KomaCustomFont_${DateTime.now().millisecondsSinceEpoch}';
    final ok = await _loadFontFileIntoEngine(storedPath, familyName);
    if (!ok) {
      if (!kIsWeb && storedPath != filePath) {
        try {
          await File(storedPath).delete();
        } catch (_) {}
      }
      return false;
    }

    _dirtyKeys
      ..add(_kFontPreset)
      ..add(_kCustomFontPath)
      ..add(_kCustomFontFamily);
    state = state.copyWith(
      fonts: state.fonts.copyWith(
        preset: FontPreset.custom,
        customFontPath: storedPath,
        customFontFamily: familyName,
      ),
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kFontPreset, FontPreset.custom.index);
    await prefs.setString(_kCustomFontPath, storedPath);
    await prefs.setString(_kCustomFontFamily, familyName);
    return true;
  }

  Future<void> clearCustomFont() async {
    _dirtyKeys
      ..add(_kFontPreset)
      ..add(_kCustomFontPath)
      ..add(_kCustomFontFamily);
    state = state.copyWith(
      fonts: state.fonts.copyWith(
        preset: FontPreset.elegant,
        clearCustom: true,
      ),
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kCustomFontPath);
    await prefs.remove(_kCustomFontFamily);
    await prefs.setInt(_kFontPreset, FontPreset.elegant.index);
  }

  // ==================== PROFILE CARD & BANNER CUSTOMIZATION ====================

  Future<String?> _persistImageCopy(String sourcePath, String prefix) async {
    if (kIsWeb) return sourcePath;
    try {
      final src = File(sourcePath);
      if (!await src.exists()) return null;
      final dir = await getApplicationDocumentsDirectory();
      final mediaDir = Directory('${dir.path}/koma_media');
      if (!await mediaDir.exists()) {
        await mediaDir.create(recursive: true);
      }
      final ext = sourcePath.contains('.')
          ? sourcePath.split('.').last.toLowerCase()
          : 'jpg';
      final safeExt =
          const {'jpg', 'jpeg', 'png', 'webp'}.contains(ext) ? ext : 'jpg';
      final dest = File(
        '${mediaDir.path}/${prefix}_${DateTime.now().millisecondsSinceEpoch}.$safeExt',
      );
      await src.copy(dest.path);
      return dest.path;
    } catch (_) {
      return sourcePath;
    }
  }

  Future<void> updateProfileCard({
    int? themeIndex,
    double? bgDim,
    double? bgBlur,
    String? customMotto,
    bool? showStats,
    bool? showBio,
  }) async {
    if (themeIndex != null) _dirtyKeys.add(_kCardTheme);
    if (bgDim != null) _dirtyKeys.add(_kCardBgDim);
    if (bgBlur != null) _dirtyKeys.add(_kCardBgBlur);
    if (customMotto != null) _dirtyKeys.add(_kCardMotto);
    if (showStats != null) _dirtyKeys.add(_kCardShowStats);
    if (showBio != null) _dirtyKeys.add(_kCardShowBio);
    final next = state.profileCard.copyWith(
      themeIndex: themeIndex,
      bgDim: bgDim?.clamp(0.0, 0.72),
      bgBlur: bgBlur?.clamp(0.0, 18.0),
      customMotto: customMotto,
      showStats: showStats,
      showBio: showBio,
    );
    state = state.copyWith(profileCard: next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kCardTheme, next.themeIndex);
    await prefs.setDouble(_kCardBgDim, next.bgDim);
    await prefs.setDouble(_kCardBgBlur, next.bgBlur);
    await prefs.setString(_kCardMotto, next.customMotto);
    await prefs.setBool(_kCardShowStats, next.showStats);
    await prefs.setBool(_kCardShowBio, next.showBio);
  }

  Future<bool> setCustomCardBackground(String pickedPath) async {
    final stored = await _persistImageCopy(pickedPath, 'card_bg');
    if (stored == null) return false;
    _dirtyKeys
      ..add(_kCardTheme)
      ..add(_kCardBgPath);
    final next = state.profileCard.copyWith(
      themeIndex: 5, // custom photo slot
      customBgPath: stored,
    );
    state = state.copyWith(profileCard: next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kCardTheme, 5);
    await prefs.setString(_kCardBgPath, stored);
    return true;
  }

  Future<void> clearCustomCardBackground() async {
    _dirtyKeys
      ..add(_kCardTheme)
      ..add(_kCardBgPath);
    final next = state.profileCard.copyWith(
      themeIndex: 0,
      clearCustomBg: true,
    );
    state = state.copyWith(profileCard: next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kCardTheme, 0);
    await prefs.remove(_kCardBgPath);
  }

  Future<bool> setProfileBanner(String pickedPath) async {
    final stored = await _persistImageCopy(pickedPath, 'profile_banner');
    if (stored == null) return false;
    _dirtyKeys.add(_kProfileBannerPath);
    final next = state.profileCard.copyWith(profileBannerPath: stored);
    state = state.copyWith(profileCard: next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kProfileBannerPath, stored);
    return true;
  }

  Future<void> clearProfileBanner() async {
    _dirtyKeys.add(_kProfileBannerPath);
    final next = state.profileCard.copyWith(clearProfileBanner: true);
    state = state.copyWith(profileCard: next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kProfileBannerPath);
  }

  Future<bool> _loadFontFileIntoEngine(String path, String family) async {
    try {
      final file = File(path);
      if (!await file.exists()) return false;
      final bytes = await file.readAsBytes();
      final loader = FontLoader(family);
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
      await loader.load();
      return true;
    } catch (_) {
      return false;
    }
  }
}

final settingsProvider = NotifierProvider<SettingsNotifier, ThemeSettings>(
  SettingsNotifier.new,
);
