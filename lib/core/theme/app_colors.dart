import 'package:flutter/cupertino.dart';

import '../widgets/root_shell_layout.dart' show DesktopShellScope;

/// 原生 iOS Cupertino 语义色板。
///
/// 采用 Apple Human Interface Guidelines 的 System Grouped 背景与文字层级：
/// - 浅色：`#F2F2F7` 分组底 + `#FFFFFF` 分组卡片；
/// - 深色：`#000000` 分组底 + `#1C1C1E` / `#2C2C2E` 分组卡片；
/// - 强调色通过 [accentOf] 读取当前 [CupertinoThemeData.primaryColor]。
abstract final class AppColors {
  static const Color transparent = Color(0x00000000);

  // ---------------- 深色 (iOS Dark Grouped) =================
  /// systemGroupedBackground (dark)
  static const Color bg = Color(0xFF000000);

  /// secondarySystemGroupedBackground (dark)
  static const Color surfaceDark = Color(0xFF1C1C1E);

  /// tertiarySystemGroupedBackground (dark)
  static const Color surfaceVariant = Color(0xFF2C2C2E);

  /// 8% 白色填充
  static const Color surface = Color(0x14FFFFFF);

  /// 12% 白色填充
  static const Color surface2 = Color(0x1FFFFFFF);

  /// opaqueSeparator (dark)
  static const Color border = Color(0xFF38383A);

  /// label (dark)
  static const Color textPrimary = Color(0xFFFFFFFF);

  /// secondaryLabel (dark)
  static const Color textSecondary = Color(0x99EBEBF5);

  /// tertiaryLabel (dark)
  static const Color textMuted = Color(0x66EBEBF5);

  static const Color white = CupertinoColors.white;
  static const Color black = CupertinoColors.black;

  // iOS 系统语义色
  static const Color success = CupertinoColors.systemGreen;
  static const Color warning = CupertinoColors.systemOrange;
  static const Color error = CupertinoColors.systemRed;
  static const Color info = CupertinoColors.systemBlue;

  // ---------------- 浅色 (iOS Light Grouped) =================
  /// systemGroupedBackground (light)
  static const Color lightBg = Color(0xFFF2F2F7);

  /// secondarySystemGroupedBackground (light)
  static const Color lightSurface = CupertinoColors.white;

  /// systemGrey5 (light)
  static const Color lightSurface2 = Color(0xFFE5E5EA);

  /// systemGrey4 (light)
  static const Color lightSurfaceVariant = Color(0xFFD1D1D6);

  /// opaqueSeparator (light)
  static const Color lightBorder = Color(0xFFC6C6C8);

  /// label (light)
  static const Color lightText = Color(0xFF000000);

  /// secondaryLabel (light)
  static const Color lightTextSecondary = Color(0x993C3C43);

  /// tertiaryLabel (light)
  static const Color lightTextMuted = Color(0x663C3C43);

  static const Color lightMiniBar = Color(0xF2F9F9F9);

  /// 播控三键（上一首 / 播放暂停 / 下一首）的柔和前景色：避免纯黑纯白刺眼。
  static const Color playbackDarkInk = Color(0xFF2C2C2E);
  static const Color playbackLightInk = Color(0xFFE5E5EA);

  static bool isDark(BuildContext c) =>
      CupertinoTheme.brightnessOf(c) == Brightness.dark;

  static Color playbackIcon(BuildContext c) =>
      isDark(c) ? playbackLightInk : playbackDarkInk;

  static Color desktopPanel(BuildContext c) =>
      isDark(c) ? const Color(0xFF212121) : lightSurface;

  static Color scaffold(BuildContext c) {
    if (DesktopShellScope.isDesktopOf(c) && !DesktopShellScope.isTvOf(c)) {
      return desktopPanel(c);
    }
    return isDark(c) ? bg : lightBg;
  }

  static Color onScaffold(BuildContext c) =>
      isDark(c) ? textPrimary : lightText;

  static Color secondaryText(BuildContext c) =>
      isDark(c) ? textSecondary : lightTextSecondary;

  static Color mutedText(BuildContext c) =>
      isDark(c) ? textMuted : lightTextMuted;

  static Color card(BuildContext c) => isDark(c) ? surfaceDark : lightSurface;

  /// 分组卡片在页面画布上的基础抬升底色。
  static Color cardSurface(BuildContext c) =>
      isDark(c) ? surfaceDark : lightSurface;

  static Color cardAlt(BuildContext c) =>
      isDark(c) ? surfaceVariant : lightSurfaceVariant;

  static Color cardBorder(BuildContext c) => isDark(c) ? border : lightBorder;

  /// iOS 0.5pt 柔和分割线。
  static Color hairline(BuildContext c) => isDark(c)
      ? const Color(0x38545458)
      : const Color(0x383C3C43);

  static Color fill(BuildContext c) =>
      isDark(c) ? const Color(0x2E787880) : const Color(0x1F787880);

  static Color fill2(BuildContext c) =>
      isDark(c) ? const Color(0x52787880) : const Color(0x33787880);

  static Color accentOf(BuildContext c) => CupertinoTheme.of(c).primaryColor;

  static Color onAccentOf(BuildContext c) =>
      CupertinoTheme.of(c).primaryContrastingColor;

  /// 强调色用于文字/小图标时的可读性兜底。
  static Color accentTextOf(BuildContext c) {
    final accent = accentOf(c);
    if (isDark(c)) return accent;
    if (accent.computeLuminance() <= 0.24) return accent;
    final hsl = HSLColor.fromColor(accent);
    return hsl.withLightness((hsl.lightness * 0.72).clamp(0.24, 0.36)).toColor();
  }

  static Color miniBar(BuildContext c) =>
      isDark(c) ? const Color(0xF01D1D1D) : lightMiniBar;

  static Color dialogBg(BuildContext c) =>
      isDark(c) ? surfaceDark : lightSurface;

  /// Cupertino 导航栏/标签栏半透明底色。
  static Color barBg(BuildContext c) =>
      isDark(c) ? const Color(0xE61D1D1D) : const Color(0xE6F9F9F9);
}
