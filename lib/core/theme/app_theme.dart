import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;

import 'app_colors.dart';
import 'app_theme_mode.dart';
import 'app_themes.dart';

export 'app_theme_mode.dart';

/// 桌面端让西文字体处理数字与拉丁字母，中文按本机可用的黑体顺序回退。
abstract final class AppTheme {
  static const windowsFontFamily = 'Segoe UI Variable Text';
  static const windowsFontFallback = [
    'Segoe UI',
    'Source Han Sans SC',
    'Noto Sans CJK SC',
    'Microsoft YaHei UI',
    'Microsoft YaHei',
    'SimHei',
    'Segoe UI Emoji',
    'sans-serif',
  ];
  static const linuxFontFamily = 'Inter';
  static const linuxFontFallback = [
    'Noto Sans',
    'Ubuntu',
    'Cantarell',
    'Source Han Sans SC',
    'Noto Sans CJK SC',
    'Noto Sans SC',
    'WenQuanYi Micro Hei',
    'Noto Color Emoji',
    'sans-serif',
  ];

  static TextStyle _platformStyle(TextStyle style, List<String> desktopFonts) {
    if (kIsWeb) return style;
    final platform = defaultTargetPlatform;
    if (platform != TargetPlatform.windows &&
        platform != TargetPlatform.linux) {
      return style;
    }
    final windows = platform == TargetPlatform.windows;
    final families = [
      ...desktopFonts,
      windows ? windowsFontFamily : linuxFontFamily,
      ...(windows ? windowsFontFallback : linuxFontFallback),
    ];
    return style.copyWith(
      fontFamily: families.first,
      fontFamilyFallback: families.sublist(1),
      // Cupertino 的默认字距针对 SF 设计。保留字形自身的间距与字偶调整。
      letterSpacing: 0,
      leadingDistribution: TextLeadingDistribution.even,
    );
  }

  static CupertinoThemeData darkTheme({
    Color seedColor = AppThemes.defaultAccentColor,
  }) => _build(seedColor, Brightness.dark);

  static CupertinoThemeData lightTheme({
    Color seedColor = AppThemes.defaultAccentColor,
  }) => _build(seedColor, Brightness.light);

  /// 根据 [ThemeMode] 和平台亮度解析最终深浅亮度。
  static Brightness resolveBrightness({
    required ThemeMode mode,
    required Brightness platformBrightness,
  }) => switch (mode) {
    ThemeMode.dark => Brightness.dark,
    ThemeMode.light => Brightness.light,
    ThemeMode.system => platformBrightness,
  };

  /// 根据 [ThemeMode] 和平台亮度解析最终 [CupertinoThemeData]。
  static CupertinoThemeData resolve({
    required ThemeMode mode,
    required Brightness platformBrightness,
    Color seedColor = AppThemes.defaultAccentColor,
    List<String> desktopFonts = const [],
  }) {
    return _build(
      seedColor,
      resolveBrightness(mode: mode, platformBrightness: platformBrightness),
      desktopFonts,
    );
  }

  static CupertinoThemeData _build(
    Color seedColor,
    Brightness brightness, [
    List<String> desktopFonts = const [],
  ]) {
    TextStyle applyPlatformFont(TextStyle style) =>
        _platformStyle(style, desktopFonts);
    final isDark = brightness == Brightness.dark;
    final textColor = isDark ? AppColors.textPrimary : AppColors.lightText;
    final secondaryColor = isDark
        ? AppColors.textSecondary
        : AppColors.lightTextSecondary;
    final scaffoldBg = isDark ? AppColors.bg : AppColors.lightBg;
    final barBg = isDark ? const Color(0xF01D1D1D) : const Color(0xF0F9F9F9);
    final baseText = CupertinoTextThemeData(primaryColor: seedColor);

    return CupertinoThemeData(
      brightness: brightness,
      primaryColor: seedColor,
      primaryContrastingColor: AppThemes.onAccentColor(seedColor),
      scaffoldBackgroundColor: scaffoldBg,
      barBackgroundColor: barBg,
      applyThemeToAll: true,
      textTheme: CupertinoTextThemeData(
        primaryColor: seedColor,
        textStyle: applyPlatformFont(
          baseText.textStyle.copyWith(color: textColor, fontSize: 15),
        ),
        actionTextStyle: applyPlatformFont(
          baseText.actionTextStyle.copyWith(color: seedColor, fontSize: 16),
        ),
        tabLabelTextStyle: applyPlatformFont(
          baseText.tabLabelTextStyle.copyWith(
            color: secondaryColor,
            fontSize: 10,
          ),
        ),
        navTitleTextStyle: applyPlatformFont(
          baseText.navTitleTextStyle.copyWith(
            color: textColor,
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
        navLargeTitleTextStyle: applyPlatformFont(
          baseText.navLargeTitleTextStyle.copyWith(
            color: textColor,
            fontSize: 32,
            fontWeight: FontWeight.w700,
          ),
        ),
        navActionTextStyle: applyPlatformFont(
          baseText.navActionTextStyle.copyWith(color: seedColor, fontSize: 16),
        ),
        pickerTextStyle: applyPlatformFont(
          baseText.pickerTextStyle.copyWith(color: textColor),
        ),
        dateTimePickerTextStyle: applyPlatformFont(
          baseText.dateTimePickerTextStyle.copyWith(color: textColor),
        ),
      ),
    );
  }
}
