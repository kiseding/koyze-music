// 文件说明：应用 Cupertino 主题色板定义。
// 技术要点：保留原生 iOS 中性灰阶结构色，强调色由 primaryColor 单独提供。

import 'package:flutter/cupertino.dart';

import 'app_colors.dart';

/// 主题构建与强调色常量。
abstract final class AppThemes {
  /// 默认强调色（iOS System Blue / 可由用户在设置中切换任意色）。
  static const Color defaultAccentColor = Color(0xFF007AFF);

  /// 设置页中的快捷强调色。
  static const List<Color> accentColors = [
    Color(0xFF007AFF), // iOS Blue
    Color(0xFFFA2D48), // Apple Music Red/Pink
    Color(0xFF1DB954), // Green
    Color(0xFF5856D6), // iOS Indigo
    Color(0xFFAF52DE), // iOS Purple
    Color(0xFFFF2D55), // iOS Pink
    Color(0xFFFF3B30), // iOS Red
    Color(0xFFFF9500), // iOS Orange
    Color(0xFFFFCC00), // iOS Yellow
    Color(0xFF34C759), // iOS Green
    Color(0xFF00C7BE), // iOS Mint
    Color(0xFF30B0C7), // iOS Teal
    Color(0xFF32ADE6), // iOS Cyan
    Color(0xFF5E6C84),
    Color(0xFFA2845E), // iOS Brown
    Color(0xFFB26A00),
    Color(0xFF7D5260),
    Color(0xFF8E8E93), // iOS Grey
  ];

  /// 压在强调色上的文字/图标色。
  static Color onAccentColor(Color accent) {
    return accent.computeLuminance() > 0.41
        ? CupertinoColors.black
        : CupertinoColors.white;
  }

  /// 强调色容器背景色（用于徽章、选中胶囊等）。
  static Color primaryContainer(Color accent, Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    return isDark
        ? Color.alphaBlend(
            accent.withValues(alpha: 0.24),
            AppColors.surfaceDark,
          )
        : Color.alphaBlend(
            accent.withValues(alpha: 0.14),
            CupertinoColors.white,
          );
  }
}
