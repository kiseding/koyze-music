import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/theme/app_theme.dart';
import 'package:koyze/core/theme/app_colors.dart';
import 'package:koyze/core/theme/app_themes.dart';

void main() {
  group('AppTheme', () {
    test('darkTheme returns valid CupertinoThemeData', () {
      final theme = AppTheme.darkTheme();
      expect(theme.brightness, Brightness.dark);
      expect(theme.applyThemeToAll, true);
      expect(theme.primaryColor, AppThemes.defaultAccentColor);
    });

    test('darkTheme has correct scaffold background', () {
      final theme = AppTheme.darkTheme();
      expect(theme.scaffoldBackgroundColor, AppColors.bg);
    });

    test('primary 就是设置里选的那支颜色，深浅色都不改写', () {
      for (final accent in AppThemes.accentColors) {
        expect(
          AppTheme.darkTheme(seedColor: accent).primaryColor,
          accent,
        );
        expect(
          AppTheme.lightTheme(seedColor: accent).primaryColor,
          accent,
        );
      }
    });

    test('primaryContrastingColor 跟着强调色明暗走，压在色块上的图标仍然看得清', () {
      final indigo = AppTheme.lightTheme(seedColor: const Color(0xFF3F51B5));
      expect(indigo.primaryContrastingColor, CupertinoColors.white);

      final amber = AppTheme.lightTheme(seedColor: const Color(0xFFF9A825));
      expect(amber.primaryContrastingColor, CupertinoColors.black);
    });

    test('changing the accent leaves page surfaces neutral', () {
      final blue = AppTheme.lightTheme();
      final magenta = AppTheme.lightTheme(seedColor: const Color(0xFFD81B60));

      expect(magenta.scaffoldBackgroundColor, blue.scaffoldBackgroundColor);
      expect(magenta.barBackgroundColor, blue.barBackgroundColor);
      expect(
        magenta.textTheme.textStyle.color,
        blue.textTheme.textStyle.color,
      );
      // 只有 primary 这一路跟着强调色走。
      expect(magenta.primaryColor, isNot(blue.primaryColor));
    });

    test('light theme uses light scaffold and dark primary text', () {
      final theme = AppTheme.lightTheme();
      expect(theme.brightness, Brightness.light);
      expect(theme.scaffoldBackgroundColor, AppColors.lightBg);
      expect(theme.textTheme.textStyle.color, AppColors.lightText);
    });

    test('默认强调色是一支绿，且排在色板第一格', () {
      final hsl = HSLColor.fromColor(AppThemes.defaultAccentColor);
      expect(hsl.hue, inInclusiveRange(90, 150));
      expect(hsl.saturation, greaterThan(0.3));

      // 色板第一格就是默认值：选中态才不会落在一块看起来"随机"的色板上。
      expect(AppThemes.accentColors.first, AppThemes.defaultAccentColor);
      expect(
        AppThemes.accentColors.toSet().length,
        AppThemes.accentColors.length,
      );
    });
  });
}
