import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter_sficon/flutter_sficon.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/widgets/koyze_icon.dart';

void main() {
  test('全仓 lib/ 不再直接构造原生 Icon(...)，统一走 KoyzeIcon / SFIcon', () {
    final libDir = Directory('lib');
    final pattern = RegExp(r'(?<![A-Za-z0-9_.])Icon(?=\s*\()');
    final violations = <String>[];

    for (final entity in libDir.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      if (entity.path.contains('/generated/') ||
          entity.path.endsWith('koyze_icon.dart')) {
        continue;
      }
      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final trimmed = lines[i].trimLeft();
        if (trimmed.startsWith('//') || trimmed.startsWith('*')) continue;
        // 忽略注释与 switch 类型分支 `Icon(:final size)`
        final code = trimmed.split('//').first;
        if (code.contains('Icon(:final')) continue;
        if (pattern.hasMatch(code)) {
          violations.add('${entity.path}:${i + 1}: ${lines[i].trim()}');
        }
      }
    }

    expect(
      violations,
      isEmpty,
      reason: '所有应用图标应统一通过 KoyzeIcon 或 SFIcon 渲染 SF Symbols 27',
    );
  });

  test('代表性 CupertinoIcons 均映射到 SF Symbols 27 矢量路径 (sf2)', () {
    for (final icon in const [
      CupertinoIcons.house_fill,
      CupertinoIcons.search,
      CupertinoIcons.play_fill,
      CupertinoIcons.pause_fill,
      CupertinoIcons.heart_fill,
      CupertinoIcons.gear,
      CupertinoIcons.trash,
      CupertinoIcons.wand_stars,
      CupertinoIcons.chat_bubble_text,
      CupertinoIcons.cloud_download,
      CupertinoIcons.antenna_radiowaves_left_right,
      CupertinoIcons.arrow_2_circlepath_circle,
      CupertinoIcons.person_badge_plus,
      CupertinoIcons.eye_slash,
      CupertinoIcons.text_badge_plus,
    ]) {
      final resolved = resolveSfIcon(icon);
      expect(
        resolved.fontFamilyFallback?.first,
        'sf2',
        reason: '$icon 必须映射到 SF Symbols 27 矢量数据',
      );
    }
  });

  testWidgets('KoyzeIcon 渲染 SFIcon、支持 semanticLabel 且空 icon 安全占位', (
    tester,
  ) async {
    await tester.pumpWidget(
      const CupertinoApp(
        home: Column(
          children: [
            KoyzeIcon(
              CupertinoIcons.heart_fill,
              size: 20,
              color: CupertinoColors.systemRed,
              semanticLabel: '收藏',
            ),
            KoyzeIcon(null, size: 18),
          ],
        ),
      ),
    );

    final sfIcon = tester.widget<SFIcon>(find.byType(SFIcon));
    expect(sfIcon.icon, SFIcons.sf_heart_fill);
    expect(sfIcon.fontSize, 20);
    expect(sfIcon.color, CupertinoColors.systemRed);
    expect(sfIcon.semanticsLabel, '收藏');
    expect(tester.takeException(), isNull);
  });

  testWidgets('紧约束容器内 KoyzeIcon 居中绘制 SFIcon，不偏向左上角', (tester) async {
    const boxKey = ValueKey('tight-icon-box');
    await tester.pumpWidget(
      const CupertinoApp(
        home: Center(
          child: SizedBox.square(
            key: boxKey,
            dimension: 48,
            child: KoyzeIcon(CupertinoIcons.heart_fill, size: 18),
          ),
        ),
      ),
    );

    expect(
      tester.getCenter(find.byType(SFIcon)),
      tester.getCenter(find.byKey(boxKey)),
    );
  });

  test('resolveBadgeSfIcon 优先升级为实心变体并准确区分纯线条图标', () {
    final play = resolveBadgeSfIcon(CupertinoIcons.play_circle);
    expect(play.icon, SFIcons.sf_play_circle_fill);
    expect(play.isFilled, isTrue);

    final brush = resolveBadgeSfIcon(CupertinoIcons.paintbrush);
    expect(brush.icon, SFIcons.sf_paintbrush_fill);
    expect(brush.isFilled, isTrue);

    final waveform = resolveBadgeSfIcon(CupertinoIcons.waveform);
    expect(waveform.icon, SFIcons.sf_waveform);
    expect(waveform.isFilled, isFalse);

    final moon = resolveBadgeSfIcon(CupertinoIcons.moon_fill);
    expect(moon.icon, SFIcons.sf_moon_fill);
    expect(moon.isFilled, isTrue);
  });

  testWidgets('KoyzeIcon 不受系统字体缩放影响，与原生 Icon 行为一致', (tester) async {
    Widget buildWithScale(double scale) => MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: const CupertinoApp(
        home: Center(child: KoyzeIcon(CupertinoIcons.heart, size: 20)),
      ),
    );

    await tester.pumpWidget(buildWithScale(1.0));
    final baseSize = tester.getSize(find.byType(SFIcon));

    await tester.pumpWidget(buildWithScale(1.8));
    final scaledSize = tester.getSize(find.byType(SFIcon));

    expect(scaledSize, baseSize);
  });
}
