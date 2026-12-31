import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/theme/app_theme.dart';

void main() {
  test('非 Windows 端全局主题使用系统字体，不强制自定义字体回退链', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final themes = <CupertinoThemeData>[
      AppTheme.darkTheme(),
      AppTheme.lightTheme(),
      AppTheme.resolve(
        mode: ThemeMode.system,
        platformBrightness: Brightness.dark,
      ),
    ];
    const forbiddenFallbacks = <String>[
      'PingFang SC',
      'HarmonyOS Sans SC',
      'Noto Sans CJK SC',
      'Microsoft YaHei UI',
    ];
    for (final theme in themes) {
      final tt = theme.textTheme;
      final styles = <TextStyle>[
        tt.textStyle,
        tt.actionTextStyle,
        tt.tabLabelTextStyle,
        tt.navTitleTextStyle,
        tt.navLargeTitleTextStyle,
        tt.navActionTextStyle,
        tt.pickerTextStyle,
        tt.dateTimePickerTextStyle,
      ];
      for (final style in styles) {
        final family = style.fontFamily;
        // CupertinoSystemText / CupertinoSystemDisplay 即 Flutter 的系统字体族，
        // 由平台原生解析为 SF / Roboto / 系统默认字体。
        expect(
          family == null ||
              family == 'CupertinoSystemText' ||
              family == 'CupertinoSystemDisplay',
          isTrue,
          reason: '非系统字体族: $family',
        );
        final fallback = style.fontFamilyFallback;
        if (fallback != null) {
          for (final banned in forbiddenFallbacks) {
            expect(fallback, isNot(contains(banned)));
          }
        }
      }
    }
  });

  test('Windows 端显式使用黑体（Microsoft YaHei UI + SimHei 回退），避免落回宋体', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final themes = <CupertinoThemeData>[
      AppTheme.darkTheme(),
      AppTheme.lightTheme(),
    ];
    for (final theme in themes) {
      final tt = theme.textTheme;
      for (final style in [
        tt.textStyle,
        tt.actionTextStyle,
        tt.tabLabelTextStyle,
        tt.navTitleTextStyle,
        tt.navLargeTitleTextStyle,
        tt.navActionTextStyle,
        tt.pickerTextStyle,
        tt.dateTimePickerTextStyle,
      ]) {
        expect(style.fontFamily, AppTheme.windowsFontFamily);
        expect(style.fontFamilyFallback, containsAll(['Microsoft YaHei', 'SimHei']));
      }
    }
  });
}
