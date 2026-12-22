import 'package:flutter/cupertino.dart';

import 'app_colors.dart';
import 'app_theme_mode.dart';
import 'app_themes.dart';

export 'app_theme_mode.dart';

/// 中英文混排跨平台字体回退链，避免 Windows/Linux/鸿蒙上字重与基线跳动。
const List<String> kKoyzeFontFallback = <String>[
  'PingFang SC',
  'HarmonyOS Sans SC',
  'Noto Sans CJK SC',
  'Microsoft YaHei UI',
];

/// 原生 iOS Cupertino 主题构建器。
abstract final class AppTheme {
  static CupertinoThemeData darkTheme({
    Color seedColor = AppThemes.defaultAccentColor,
  }) => _build(seedColor, Brightness.dark);

  static CupertinoThemeData lightTheme({
    Color seedColor = AppThemes.defaultAccentColor,
  }) => _build(seedColor, Brightness.light);

  /// 根据 [ThemeMode] 和平台亮度解析最终 [CupertinoThemeData]。
  static CupertinoThemeData resolve({
    required ThemeMode mode,
    required Brightness platformBrightness,
    Color seedColor = AppThemes.defaultAccentColor,
  }) {
    final effectiveBrightness = switch (mode) {
      ThemeMode.dark => Brightness.dark,
      ThemeMode.light => Brightness.light,
      ThemeMode.system => platformBrightness,
    };
    return _build(seedColor, effectiveBrightness);
  }

  static TextStyle _withFallback(TextStyle style) =>
      style.copyWith(fontFamilyFallback: kKoyzeFontFallback);

  static CupertinoThemeData _build(Color seedColor, Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final textColor = isDark ? AppColors.textPrimary : AppColors.lightText;
    final secondaryColor =
        isDark ? AppColors.textSecondary : AppColors.lightTextSecondary;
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
        textStyle: _withFallback(
          baseText.textStyle.copyWith(color: textColor, fontSize: 15),
        ),
        actionTextStyle: _withFallback(
          baseText.actionTextStyle.copyWith(color: seedColor, fontSize: 16),
        ),
        tabLabelTextStyle: _withFallback(
          baseText.tabLabelTextStyle.copyWith(
            color: secondaryColor,
            fontSize: 10,
          ),
        ),
        navTitleTextStyle: _withFallback(
          baseText.navTitleTextStyle.copyWith(
            color: textColor,
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
        navLargeTitleTextStyle: _withFallback(
          baseText.navLargeTitleTextStyle.copyWith(
            color: textColor,
            fontSize: 32,
            fontWeight: FontWeight.w700,
          ),
        ),
        navActionTextStyle: _withFallback(
          baseText.navActionTextStyle.copyWith(color: seedColor, fontSize: 16),
        ),
        pickerTextStyle: _withFallback(
          baseText.pickerTextStyle.copyWith(color: textColor),
        ),
        dateTimePickerTextStyle: _withFallback(
          baseText.dateTimePickerTextStyle.copyWith(color: textColor),
        ),
      ),
    );
  }
}
