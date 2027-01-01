import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/core/theme/app_theme.dart';
import 'package:koyze/core/theme/desktop_fonts.dart';
import 'package:koyze/core/theme/desktop_type.dart';
import 'package:koyze/core/theme/font_family.dart';
import 'package:koyze/features/lyric/domain/lyric_font.dart';
import 'package:koyze/features/lyric/presentation/lyric_font_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Lyrics extends LyricFontNotifier {
  @override
  LyricFontState build() => const LyricFontState(
    font: LyricFontFile(
      path: 'lyrics.otf',
      family: 'alias',
      displayName: '歌词',
      nativeFamily: 'Lyrics',
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final bundle = Directory('native/fonts');
  final latin = File('native/fonts/Inter-VF.ttf');
  final han = File('native/fonts/SourceHanSansCN-VF.ttf');
  late Directory temp;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    StorageService.resetInstanceForTesting();
    temp = await Directory.systemTemp.createTemp('koyze-fonts-');
  });
  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    await temp.delete(recursive: true);
  });

  ProviderContainer open({bool lyrics = false}) {
    final container = ProviderContainer(
      overrides: [
        desktopFontProvider.overrideWith(
          () => DesktopFontNotifier(
            bundleDirectory: bundle,
            customDirectory: temp,
          ),
        ),
        if (lyrics) lyricFontProvider.overrideWith(_Lyrics.new),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  test('内置字体真实族名与原生端匹配，拒绝截断的表', () async {
    final bytes = await latin.readAsBytes();
    expect(nativeFontFamily(bytes), 'Inter');
    expect(nativeFontFamily(await han.readAsBytes()), 'Source Han Sans CN VF');
    expect(nativeFontFamily(bytes.sublist(0, 256)), isNull);
    expect(nativeFontFamily(bytes..fillRange(20, 24, 255)), isNull);
  });

  for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
    test('$platform 字体导入、恢复、缺失和切换系统字体', () async {
      debugDefaultTargetPlatformOverride = platform;
      final first = open();
      final initial = await first.read(desktopFontProvider.future);
      expect(initial.families, [DesktopType.latin, DesktopType.chinese]);
      final controller = first.read(desktopFontProvider.notifier);
      final copy = await latin.copy('${temp.path}/自选 字体.ttf');
      await controller.select(DesktopFontMode.custom, file: copy);
      await copy.delete();
      final restored = await open().read(desktopFontProvider.future);
      expect(restored.custom?.displayName, '自选 字体.ttf');
      expect(restored.custom?.nativeFamily, 'Inter');
      final style = AppTheme.resolve(
        mode: ThemeMode.light,
        platformBrightness: Brightness.dark,
        desktopFonts: restored.families,
      ).textTheme.textStyle;
      expect(style.fontFamily, restored.custom!.family);
      expect(style.fontFamilyFallback!.take(2), initial.families);
      expect(
        style.fontFamilyFallback,
        contains(
          platform == TargetPlatform.windows
              ? 'Segoe UI Emoji'
              : 'Noto Color Emoji',
        ),
      );
      final lyrics = open(lyrics: true);
      await lyrics.read(desktopFontProvider.future);
      expect(lyrics.read(nativeLyricFontProvider).family, 'Lyrics');
      final broken = await copy.writeAsBytes([
        0,
        1,
        0,
        0,
        ...List.filled(12, 0),
      ]);
      await expectLater(
        controller.select(DesktopFontMode.custom, file: broken),
        throwsA(isA<LyricFontException>()),
      );
      expect(
        first.read(desktopFontProvider).requireValue.mode,
        DesktopFontMode.custom,
      );
      await File(restored.custom!.path).delete();
      expect(
        (await open().read(desktopFontProvider.future)).mode,
        DesktopFontMode.koyze,
      );
      await controller.select(DesktopFontMode.system);
      expect((await open().read(desktopFontProvider.future)).families, isEmpty);
      await controller.select(DesktopFontMode.koyze);
      expect(
        (await open().read(desktopFontProvider.future)).families,
        initial.families,
      );
    });
  }

  test('macOS 和移动端不加载桌面字体', () async {
    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.iOS,
      TargetPlatform.android,
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      expect((await open().read(desktopFontProvider.future)).families, isEmpty);
    }
  });
}
