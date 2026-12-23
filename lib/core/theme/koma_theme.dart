import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// Bangumi-inspired accent color palettes for Koma.
enum KomaPalette {
  sakura(
    '樱粉',
    'Bangumi 经典樱花粉',
    Color(0xFFF09199),
    Color(0xFFD96B78),
    Color(0xFFF5A4AB),
  ),
  sky(
    '晴空',
    '番组点格子天空蓝',
    Color(0xFF4BA8D8),
    Color(0xFF2E86B8),
    Color(0xFF6BC0EB),
  ),
  matcha(
    '抹茶',
    '清爽治愈薄荷青',
    Color(0xFF4FB89A),
    Color(0xFF349378),
    Color(0xFF6CD1B4),
  ),
  wisteria(
    '紫藤',
    '静谧夜色紫藤花',
    Color(0xFF9C84DE),
    Color(0xFF7B62C4),
    Color(0xFFB39FF0),
  );

  final String label;
  final String subtitle;
  final Color lightSeed;
  final Color lightDeep;
  final Color darkSeed;

  const KomaPalette(
    this.label,
    this.subtitle,
    this.lightSeed,
    this.lightDeep,
    this.darkSeed,
  );
}

/// Curated multi-script typography presets for Chinese, Japanese, and English.
enum FontPreset {
  elegant('雅致默认', '兼顾中文、日文与英文排版的清爽无衬线'),
  rounded('柔圆日系', '温和圆润的二次元阅读观感'),
  serif('书卷明朝', '适合长评、简介与条目考据的衬线体'),
  mono('极客等宽', '数字评分与统计图表的清脆等宽风格'),
  custom('自定义搭配', '独立配置中 / 日 / 英文或导入字体文件');

  final String label;
  final String subtitle;
  const FontPreset(this.label, this.subtitle);
}

class FontSettings {
  final FontPreset preset;
  final String zhFont;
  final String jpFont;
  final String enFont;
  final double scale;
  final String? customFontPath;
  final String? customFontFamily;

  const FontSettings({
    this.preset = FontPreset.elegant,
    this.zhFont = 'PingFang SC',
    this.jpFont = 'Hiragino Sans',
    this.enFont = 'SF Pro Text',
    this.scale = 1.0,
    this.customFontPath,
    this.customFontFamily,
  });

  List<String> get fallbackChain {
    final chain = <String>[];
    if (customFontFamily != null && customFontFamily!.isNotEmpty) {
      chain.add(customFontFamily!);
    }
    switch (preset) {
      case FontPreset.elegant:
        chain.addAll([
          'SF Pro Text',
          'HarmonyOS Sans SC',
          'MiSans',
          'PingFang SC',
          'Noto Sans CJK SC',
          'Hiragino Sans',
          'Noto Sans JP',
          'Microsoft YaHei UI',
          'Roboto',
        ]);
      case FontPreset.rounded:
        chain.addAll([
          'SF Pro Rounded',
          'Hiragino Maru Gothic ProN',
          'PingFang SC',
          'Noto Sans CJK SC',
          'Yu Gothic UI',
          'Roboto',
        ]);
      case FontPreset.serif:
        chain.addAll([
          'Georgia',
          'Songti SC',
          'Noto Serif CJK SC',
          'Hiragino Mincho ProN',
          'Noto Serif JP',
          'SimSun',
          'serif',
        ]);
      case FontPreset.mono:
        chain.addAll([
          'JetBrains Mono',
          'SF Mono',
          'Cascadia Code',
          'Consolas',
          'PingFang SC',
          'Noto Sans CJK SC',
          'monospace',
        ]);
      case FontPreset.custom:
        if (enFont.isNotEmpty && enFont != 'System') chain.add(enFont);
        if (zhFont.isNotEmpty && zhFont != 'System') chain.add(zhFont);
        if (jpFont.isNotEmpty && jpFont != 'System') chain.add(jpFont);
        chain.addAll([
          'PingFang SC',
          'Noto Sans CJK SC',
          'Hiragino Sans',
          'Roboto',
        ]);
    }
    return chain.toSet().toList();
  }

  String? get primaryFontFamily {
    if (customFontFamily != null && customFontFamily!.isNotEmpty) {
      return customFontFamily;
    }
    final list = fallbackChain;
    return list.isNotEmpty ? list.first : null;
  }

  FontSettings copyWith({
    FontPreset? preset,
    String? zhFont,
    String? jpFont,
    String? enFont,
    double? scale,
    String? customFontPath,
    String? customFontFamily,
    bool clearCustom = false,
  }) {
    return FontSettings(
      preset: preset ?? this.preset,
      zhFont: zhFont ?? this.zhFont,
      jpFont: jpFont ?? this.jpFont,
      enFont: enFont ?? this.enFont,
      scale: scale ?? this.scale,
      customFontPath: clearCustom
          ? null
          : (customFontPath ?? this.customFontPath),
      customFontFamily: clearCustom
          ? null
          : (customFontFamily ?? this.customFontFamily),
    );
  }
}

/// Surface material styles so users can freely choose what feels most comfortable:
/// Frosted glass (default, calm & crisp), Solid paper/obsidian, Light mist, or Liquid glass.
enum KomaSurfaceStyle {
  frosted('轻盈磨砂', '柔和克制的磨砂玻璃，清晰舒适（推荐）', 9.0, 0.89, 0.87, false),
  solid('极简纯色', '纯粹纸感与墨黑实底，零模糊最省电', 0.0, 1.0, 1.0, false),
  mist('柔雾微透', '若隐若现的浅层柔雾，通透不抢眼', 5.0, 0.85, 0.83, false),
  liquid('液态玻璃', '高光通透的强折射玻璃，层次更立体', 14.0, 0.76, 0.74, true);

  final String label;
  final String subtitle;
  final double blurSigma;
  final double lightAlpha;
  final double darkAlpha;
  final bool strongRim;

  const KomaSurfaceStyle(
    this.label,
    this.subtitle,
    this.blurSigma,
    this.lightAlpha,
    this.darkAlpha,
    this.strongRim,
  );
}

/// Global motion intensity preference.
enum KomaMotionLevel {
  standard('标准丝滑', '完整的弹簧与光影过渡动效', 1.0),
  snappy('轻快极速', '更利落快速的响应节奏', 0.65),
  reduced('简洁安静', '减弱过渡动画，专注快速浏览', 0.25);

  final String label;
  final String subtitle;
  final double scale;
  const KomaMotionLevel(this.label, this.subtitle, this.scale);
}

/// Persisted customization for Personal Profile Card & Profile Banner.
class ProfileCardCustomization {
  final int themeIndex; // 0..4 built-in themes, 5 = custom gallery image
  final String? customBgPath;
  final double bgDim; // 0.0 .. 0.72
  final double bgBlur; // 0.0 .. 18.0
  final String customMotto;
  final bool showStats;
  final bool showBio;
  final String? profileBannerPath;

  const ProfileCardCustomization({
    this.themeIndex = 0,
    this.customBgPath,
    this.bgDim = 0.28,
    this.bgBlur = 3.0,
    this.customMotto = '',
    this.showStats = true,
    this.showBio = true,
    this.profileBannerPath,
  });

  bool get hasCustomBg => customBgPath != null && customBgPath!.isNotEmpty;
  bool get hasProfileBanner =>
      profileBannerPath != null && profileBannerPath!.isNotEmpty;

  ProfileCardCustomization copyWith({
    int? themeIndex,
    String? customBgPath,
    double? bgDim,
    double? bgBlur,
    String? customMotto,
    bool? showStats,
    bool? showBio,
    String? profileBannerPath,
    bool clearCustomBg = false,
    bool clearProfileBanner = false,
  }) {
    return ProfileCardCustomization(
      themeIndex: themeIndex ?? this.themeIndex,
      customBgPath:
          clearCustomBg ? null : (customBgPath ?? this.customBgPath),
      bgDim: bgDim ?? this.bgDim,
      bgBlur: bgBlur ?? this.bgBlur,
      customMotto: customMotto ?? this.customMotto,
      showStats: showStats ?? this.showStats,
      showBio: showBio ?? this.showBio,
      profileBannerPath: clearProfileBanner
          ? null
          : (profileBannerPath ?? this.profileBannerPath),
    );
  }
}

class ThemeSettings {
  final ThemeMode themeMode;
  final KomaPalette palette;
  final KomaSurfaceStyle surfaceStyle;
  final KomaMotionLevel motionLevel;
  final bool blurEnabled;
  final bool compactEpisodeGrid;
  final FontSettings fonts;
  final ProfileCardCustomization profileCard;

  const ThemeSettings({
    this.themeMode = ThemeMode.system,
    this.palette = KomaPalette.sakura,
    this.surfaceStyle = KomaSurfaceStyle.frosted,
    this.motionLevel = KomaMotionLevel.standard,
    this.blurEnabled = true,
    this.compactEpisodeGrid = false,
    this.fonts = const FontSettings(),
    this.profileCard = const ProfileCardCustomization(),
  });

  ThemeSettings copyWith({
    ThemeMode? themeMode,
    KomaPalette? palette,
    KomaSurfaceStyle? surfaceStyle,
    KomaMotionLevel? motionLevel,
    bool? blurEnabled,
    bool? compactEpisodeGrid,
    FontSettings? fonts,
    ProfileCardCustomization? profileCard,
  }) {
    return ThemeSettings(
      themeMode: themeMode ?? this.themeMode,
      palette: palette ?? this.palette,
      surfaceStyle: surfaceStyle ?? this.surfaceStyle,
      motionLevel: motionLevel ?? this.motionLevel,
      blurEnabled: blurEnabled ?? this.blurEnabled,
      compactEpisodeGrid: compactEpisodeGrid ?? this.compactEpisodeGrid,
      fonts: fonts ?? this.fonts,
      profileCard: profileCard ?? this.profileCard,
    );
  }
}

@immutable
class KomaColors extends ThemeExtension<KomaColors> {
  final Color bg;
  final Color surface;
  final Color surfaceElevated;
  final Color surfaceSubtle;
  final Color border;
  final Color ink;
  final Color inkSecondary;
  final Color inkMuted;
  final Color accent;
  final Color accentDeep;
  final Color accentSoft;
  final Color sakura;
  final Color epBlue;
  final Color epBlueSoft;
  final Color mint;
  final Color mintSoft;
  final Color amber;
  final Color amberSoft;
  final Color danger;
  final Color glassFill;
  final Color shimmerBase;
  final Color shimmerHighlight;
  final bool isDark;
  final KomaSurfaceStyle surfaceStyle;
  final KomaMotionLevel motionLevel;

  const KomaColors({
    required this.bg,
    required this.surface,
    required this.surfaceElevated,
    required this.surfaceSubtle,
    required this.border,
    required this.ink,
    required this.inkSecondary,
    required this.inkMuted,
    required this.accent,
    required this.accentDeep,
    required this.accentSoft,
    required this.sakura,
    required this.epBlue,
    required this.epBlueSoft,
    required this.mint,
    required this.mintSoft,
    required this.amber,
    required this.amberSoft,
    required this.danger,
    required this.glassFill,
    required this.shimmerBase,
    required this.shimmerHighlight,
    required this.isDark,
    this.surfaceStyle = KomaSurfaceStyle.frosted,
    this.motionLevel = KomaMotionLevel.standard,
  });

  static KomaColors of(BuildContext context) {
    return Theme.of(context).extension<KomaColors>() ??
        KomaColors.fromBrightness(Brightness.light, KomaPalette.sakura);
  }

  factory KomaColors.fromBrightness(
    Brightness brightness,
    KomaPalette palette, {
    KomaSurfaceStyle surfaceStyle = KomaSurfaceStyle.frosted,
    KomaMotionLevel motionLevel = KomaMotionLevel.standard,
  }) {
    final isDark = brightness == Brightness.dark;
    final accent = isDark ? palette.darkSeed : palette.lightSeed;
    final accentDeep = isDark ? palette.lightSeed : palette.lightDeep;
    if (isDark) {
      return KomaColors(
        bg: const Color(0xFF101015),
        surface: const Color(0xFF181820),
        surfaceElevated: const Color(0xFF21212C),
        surfaceSubtle: const Color(0xFF1E1E28),
        border: const Color(0xFF2B2B38),
        ink: const Color(0xFFF3F1F7),
        inkSecondary: const Color(0xFFA6A0B5),
        inkMuted: const Color(0xFF6E697E),
        accent: accent,
        accentDeep: accentDeep,
        accentSoft: accent.withValues(alpha: 0.16),
        sakura: const Color(0xFFF39BA3),
        epBlue: const Color(0xFF55B4E6),
        epBlueSoft: const Color(0xFF55B4E6).withValues(alpha: 0.18),
        mint: const Color(0xFF57C9AA),
        mintSoft: const Color(0xFF57C9AA).withValues(alpha: 0.16),
        amber: const Color(0xFFF5B749),
        amberSoft: const Color(0xFFF5B749).withValues(alpha: 0.18),
        danger: const Color(0xFFEF6C7A),
        glassFill: const Color(0xFF181822)
            .withValues(alpha: surfaceStyle.darkAlpha),
        shimmerBase: const Color(0xFF22222E),
        shimmerHighlight: const Color(0xFF2F2F3F),
        isDark: true,
        surfaceStyle: surfaceStyle,
        motionLevel: motionLevel,
      );
    }
    return KomaColors(
      bg: const Color(0xFFF9F7FA),
      surface: const Color(0xFFFFFFFF),
      surfaceElevated: const Color(0xFFFFFFFF),
      surfaceSubtle: const Color(0xFFF4F1F6),
      border: const Color(0xFFECE7EE),
      ink: const Color(0xFF1E1B24),
      inkSecondary: const Color(0xFF676175),
      inkMuted: const Color(0xFF9C96AA),
      accent: accent,
      accentDeep: accentDeep,
      accentSoft: accent.withValues(alpha: 0.12),
      sakura: const Color(0xFFF09199),
      epBlue: const Color(0xFF42A4D6),
      epBlueSoft: const Color(0xFF42A4D6).withValues(alpha: 0.13),
      mint: const Color(0xFF45B595),
      mintSoft: const Color(0xFF45B595).withValues(alpha: 0.13),
      amber: const Color(0xFFEFA124),
      amberSoft: const Color(0xFFEFA124).withValues(alpha: 0.14),
      danger: const Color(0xFFE05768),
      glassFill: const Color(0xFFFFFFFF)
          .withValues(alpha: surfaceStyle.lightAlpha),
      shimmerBase: const Color(0xFFF1ECF2),
      shimmerHighlight: const Color(0xFFFAF7FB),
      isDark: false,
      surfaceStyle: surfaceStyle,
      motionLevel: motionLevel,
    );
  }

  @override
  KomaColors copyWith({
    Color? bg,
    Color? surface,
    Color? surfaceElevated,
    Color? surfaceSubtle,
    Color? border,
    Color? ink,
    Color? inkSecondary,
    Color? inkMuted,
    Color? accent,
    Color? accentDeep,
    Color? accentSoft,
    Color? sakura,
    Color? epBlue,
    Color? epBlueSoft,
    Color? mint,
    Color? mintSoft,
    Color? amber,
    Color? amberSoft,
    Color? danger,
    Color? glassFill,
    Color? shimmerBase,
    Color? shimmerHighlight,
    bool? isDark,
    KomaSurfaceStyle? surfaceStyle,
    KomaMotionLevel? motionLevel,
  }) {
    return KomaColors(
      bg: bg ?? this.bg,
      surface: surface ?? this.surface,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      surfaceSubtle: surfaceSubtle ?? this.surfaceSubtle,
      border: border ?? this.border,
      ink: ink ?? this.ink,
      inkSecondary: inkSecondary ?? this.inkSecondary,
      inkMuted: inkMuted ?? this.inkMuted,
      accent: accent ?? this.accent,
      accentDeep: accentDeep ?? this.accentDeep,
      accentSoft: accentSoft ?? this.accentSoft,
      sakura: sakura ?? this.sakura,
      epBlue: epBlue ?? this.epBlue,
      epBlueSoft: epBlueSoft ?? this.epBlueSoft,
      mint: mint ?? this.mint,
      mintSoft: mintSoft ?? this.mintSoft,
      amber: amber ?? this.amber,
      amberSoft: amberSoft ?? this.amberSoft,
      danger: danger ?? this.danger,
      glassFill: glassFill ?? this.glassFill,
      shimmerBase: shimmerBase ?? this.shimmerBase,
      shimmerHighlight: shimmerHighlight ?? this.shimmerHighlight,
      isDark: isDark ?? this.isDark,
      surfaceStyle: surfaceStyle ?? this.surfaceStyle,
      motionLevel: motionLevel ?? this.motionLevel,
    );
  }

  @override
  KomaColors lerp(ThemeExtension<KomaColors>? other, double t) {
    if (other is! KomaColors) return this;
    return KomaColors(
      bg: Color.lerp(bg, other.bg, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      surfaceSubtle: Color.lerp(surfaceSubtle, other.surfaceSubtle, t)!,
      border: Color.lerp(border, other.border, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      inkSecondary: Color.lerp(inkSecondary, other.inkSecondary, t)!,
      inkMuted: Color.lerp(inkMuted, other.inkMuted, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentDeep: Color.lerp(accentDeep, other.accentDeep, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      sakura: Color.lerp(sakura, other.sakura, t)!,
      epBlue: Color.lerp(epBlue, other.epBlue, t)!,
      epBlueSoft: Color.lerp(epBlueSoft, other.epBlueSoft, t)!,
      mint: Color.lerp(mint, other.mint, t)!,
      mintSoft: Color.lerp(mintSoft, other.mintSoft, t)!,
      amber: Color.lerp(amber, other.amber, t)!,
      amberSoft: Color.lerp(amberSoft, other.amberSoft, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      glassFill: Color.lerp(glassFill, other.glassFill, t)!,
      shimmerBase: Color.lerp(shimmerBase, other.shimmerBase, t)!,
      shimmerHighlight: Color.lerp(shimmerHighlight, other.shimmerHighlight, t)!,
      isDark: t < 0.5 ? isDark : other.isDark,
      surfaceStyle: t < 0.5 ? surfaceStyle : other.surfaceStyle,
      motionLevel: t < 0.5 ? motionLevel : other.motionLevel,
    );
  }
}

ThemeData buildKomaTheme(Brightness brightness, ThemeSettings settings) {
  final c = KomaColors.fromBrightness(
    brightness,
    settings.palette,
    surfaceStyle: settings.blurEnabled
        ? settings.surfaceStyle
        : KomaSurfaceStyle.solid,
    motionLevel: settings.motionLevel,
  );
  final fontFamily = settings.fonts.primaryFontFamily;
  final fallback = settings.fonts.fallbackChain;

  TextStyle ts(double size, FontWeight weight, {Color? color, double? height}) {
    return TextStyle(
      fontFamily: fontFamily,
      fontFamilyFallback: fallback,
      fontSize: size,
      fontWeight: weight,
      color: color ?? c.ink,
      height: height,
      letterSpacing: size >= 18 ? -0.3 : 0.0,
    );
  }

  final colorScheme = ColorScheme(
    brightness: brightness,
    primary: c.accent,
    onPrimary: Colors.white,
    secondary: c.epBlue,
    onSecondary: Colors.white,
    error: c.danger,
    onError: Colors.white,
    surface: c.surface,
    onSurface: c.ink,
    surfaceContainerHighest: c.surfaceSubtle,
    outline: c.border,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: c.bg,
    fontFamily: fontFamily,
    fontFamilyFallback: fallback,
    splashFactory: InkSparkle.splashFactory,
    extensions: [c],
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: ts(18, FontWeight.w700),
      iconTheme: IconThemeData(color: c.ink, size: 21),
    ),
    cardTheme: CardThemeData(
      color: c.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: c.border, width: 0.8),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: c.border,
      thickness: 0.6,
      space: 0.6,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.surfaceSubtle,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      hintStyle: ts(14, FontWeight.w400, color: c.inkMuted),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: c.accent, width: 1.2),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.surface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: c.isDark ? c.surfaceElevated : c.ink,
      contentTextStyle: ts(13, FontWeight.w500, color: Colors.white),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    textTheme: TextTheme(
      headlineLarge: ts(26, FontWeight.w700, height: 1.25),
      headlineMedium: ts(21, FontWeight.w700, height: 1.28),
      titleLarge: ts(17, FontWeight.w700, height: 1.32),
      titleMedium: ts(15, FontWeight.w600, height: 1.35),
      titleSmall: ts(13.5, FontWeight.w600, height: 1.35),
      bodyLarge: ts(15, FontWeight.w400, height: 1.5),
      bodyMedium: ts(13.5, FontWeight.w400, height: 1.48),
      bodySmall: ts(12, FontWeight.w400, color: c.inkSecondary, height: 1.4),
      labelLarge: ts(13, FontWeight.w600),
      labelMedium: ts(11.5, FontWeight.w600, color: c.inkSecondary),
      labelSmall: ts(10.5, FontWeight.w500, color: c.inkMuted),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: CupertinoPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.windows: CupertinoPageTransitionsBuilder(),
        TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.linux: CupertinoPageTransitionsBuilder(),
      },
    ),
  );
}
