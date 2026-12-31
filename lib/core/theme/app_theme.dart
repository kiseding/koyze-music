import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;

import 'app_colors.dart';
import 'app_theme_mode.dart';
import 'app_themes.dart';

export 'app_theme_mode.dart';

/// 原生 iOS Cupertino 主题构建器。
///
/// 非 Windows 端不指定 `fontFamily` / `fontFamilyFallback`，跟随系统字体由原生
/// 字体引擎解析；Windows 端因为 `CupertinoSystemText` 不存在会回退到宋体
/// (`SimSun`)，因此显式指定 Windows 黑体（`Microsoft YaHei UI`，并回退
/// `Microsoft YaHei` / `SimHei` / `Segoe UI`），与桌面歌词窗保持一致。
abstract final class AppTheme {
  static const String windowsFontFamily = 'Microsoft YaHei UI';
  static const List<String> windowsFontFallback = <String>[
    'Microsoft YaHei',
    'SimHei',
    'Segoe UI',
    'sans-serif',
  ];

  static bool get _useWindowsSansFont =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  static TextStyle _applyPlatformFont(TextStyle style) {
    if (!_useWindowsSansFont) return style;
    return style.copyWith(
      fontFamily: windowsFontFamily,
      fontFamilyFallback: windowsFontFallback,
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
  }) {
    return _build(
      seedColor,
      resolveBrightness(mode: mode, platformBrightness: platformBrightness),
    );
  }

  static CupertinoThemeData _build(Color seedColor, Brightness brightness) {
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
        textStyle: _applyPlatformFont(
          baseText.textStyle.copyWith(color: textColor, fontSize: 15),
        ),
        actionTextStyle: _applyPlatformFont(
          baseText.actionTextStyle.copyWith(color: seedColor, fontSize: 16),
        ),
        tabLabelTextStyle: _applyPlatformFont(
          baseText.tabLabelTextStyle.copyWith(
            color: secondaryColor,
            fontSize: 10,
          ),
        ),
        navTitleTextStyle: _applyPlatformFont(
          baseText.navTitleTextStyle.copyWith(
            color: textColor,
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
        navLargeTitleTextStyle: _applyPlatformFont(
          baseText.navLargeTitleTextStyle.copyWith(
            color: textColor,
            fontSize: 32,
            fontWeight: FontWeight.w700,
          ),
        ),
        navActionTextStyle: _applyPlatformFont(
          baseText.navActionTextStyle.copyWith(color: seedColor, fontSize: 16),
        ),
        pickerTextStyle: _applyPlatformFont(
          baseText.pickerTextStyle.copyWith(color: textColor),
        ),
        dateTimePickerTextStyle: _applyPlatformFont(
          baseText.dateTimePickerTextStyle.copyWith(color: textColor),
        ),
      ),
    );
  }
}
