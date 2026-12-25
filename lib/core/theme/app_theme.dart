import 'package:flutter/cupertino.dart';

import 'app_colors.dart';
import 'app_theme_mode.dart';
import 'app_themes.dart';

export 'app_theme_mode.dart';

/// 原生 iOS Cupertino 主题构建器。
///
/// 字体不指定 `fontFamily` / `fontFamilyFallback`，跟随系统字体：拉丁字形与中文
/// 回退字形都由各平台原生字体引擎解析，避免跨端强制套用 PingFang / HarmonyOS 等
/// 字体导致风格不一致。
abstract final class AppTheme {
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
        textStyle: baseText.textStyle.copyWith(color: textColor, fontSize: 15),
        actionTextStyle: baseText.actionTextStyle.copyWith(
          color: seedColor,
          fontSize: 16,
        ),
        tabLabelTextStyle: baseText.tabLabelTextStyle.copyWith(
          color: secondaryColor,
          fontSize: 10,
        ),
        navTitleTextStyle: baseText.navTitleTextStyle.copyWith(
          color: textColor,
          fontSize: 17,
          fontWeight: FontWeight.w600,
        ),
        navLargeTitleTextStyle: baseText.navLargeTitleTextStyle.copyWith(
          color: textColor,
          fontSize: 32,
          fontWeight: FontWeight.w700,
        ),
        navActionTextStyle: baseText.navActionTextStyle.copyWith(
          color: seedColor,
          fontSize: 16,
        ),
        pickerTextStyle: baseText.pickerTextStyle.copyWith(color: textColor),
        dateTimePickerTextStyle: baseText.dateTimePickerTextStyle.copyWith(
          color: textColor,
        ),
      ),
    );
  }
}
