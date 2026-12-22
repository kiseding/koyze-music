// 榜单页主卡区并排长方形副卡的源码护栏：与主卡等高 + 封面铺满 + 文字压图。
//
// 钉四件事：
//   1. 副卡两个槽位与主卡统一使用 kHeroChartCardHeight 高度（不再是高耸的 1:1 方形），
//      避免喧宾夺主；
//   2. 副卡与占位卡同一套压图版式：封面 Positioned.fill + Alignment.center 铺满整卡，
//      不留 8pt 玻璃内框，发丝边改画在封面之上；
//   3. 榜名压在左上角，左下角放榜首两首，播放键贴右下角；
//   4. 播放键浮在封面上（onOverlay）时换深色半透明底 + 白图标；常规用法不受影响。
import 'package:flutter_test/flutter_test.dart';
import '../../support/source_text.dart';

void main() {
  final source = readSource(
    'lib/features/leaderboard/presentation/leaderboard_screen.dart',
  );

  test('副卡槽位与主卡等高，呈长方形不再是 1:1 正方形', () {
    final area = source.substring(
      source.indexOf('class _HeroChartArea'),
      source.indexOf('class _HeroChartCard'),
    );
    expect(
      'height: kHeroChartCardHeight'.allMatches(area).length,
      2,
      reason: '真副卡与占位卡两个槽位都必须与主卡等高',
    );
    expect(area, isNot(contains('AspectRatio(aspectRatio: 1')));
  });

  test('长方形副卡：封面铺满整卡，榜名左上，两首歌左下', () {
    final half = source.substring(
      source.indexOf('class _HalfChartCard'),
      source.indexOf('class _PlaceholderChartCard'),
    );
    expect(half, contains('Positioned.fill'));
    expect(half, contains('alignment: Alignment.center'));
    expect(half, contains('LinearGradient'));
    expect(half, contains('onOverlay: true'));
    expect(half, isNot(contains('kSecondaryChartHeight')));
    // 封面直接铺到卡边，靠外层圆角裁切；不再留 8pt 玻璃内框。
    expect(half, isNot(contains('padding: const EdgeInsets.all(8)')));
    expect(half, contains('clipBehavior: Clip.antiAlias'));
    // 榜名在左上角，左下角让给榜首两首；播放键跟着大一号。
    expect(half, contains('songs.take(2)'));
    expect(half, contains('top: 9,'));
    expect(half, contains('diameter: 36'));
  });

  test('占位卡同一套长方形压图版式，也不留内框', () {
    final placeholder = source.substring(
      source.indexOf('class _PlaceholderChartCard'),
      source.indexOf('class _OtherChartsLabel'),
    );
    expect(placeholder, contains('Positioned.fill'));
    expect(placeholder, contains('alignment: Alignment.center'));
    expect(placeholder, contains('LinearGradient'));
    expect(placeholder, contains('CupertinoIcons.slider_horizontal_3'));
    expect(placeholder, isNot(contains('kSecondaryChartHeight')));
    expect(placeholder, isNot(contains('padding: const EdgeInsets.all(8)')));
    expect(placeholder, contains('clipBehavior: Clip.antiAlias'));
    // 设置圆钮与真副卡的 36pt 播放键同尺寸。
    expect(placeholder, contains('width: 36'));
    expect(placeholder, contains('height: 36'));
  });

  test('播放键浮在封面上换深底白标，常规用法不变', () {
    final button = source.substring(
      source.indexOf('class _TilePlayButton'),
      source.indexOf('class _PlatformTab'),
    );
    expect(button, contains('onOverlay'));
    expect(button, contains('CupertinoColors.black.withValues(alpha: 0.35)'));
  });
}
