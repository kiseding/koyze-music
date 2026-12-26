import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_sficon/flutter_sficon.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassButton, GlassContainer;
import 'package:koyze/core/theme/app_theme.dart';
import 'package:koyze/core/theme/glass_config.dart';
import 'package:koyze/core/widgets/fx_icon_button.dart';
import 'package:koyze/core/widgets/glass_backdrop.dart';
import 'package:koyze/core/widgets/gradient_bar_backgrounds.dart';
import 'package:koyze/core/widgets/koyze_icon.dart';
import 'package:koyze/core/widgets/koyze_page_app_bar.dart';
import 'package:koyze/core/widgets/origo_chrome.dart';
import 'package:koyze/features/stats/data/play_history_store.dart';
import 'package:koyze/features/stats/presentation/play_history_provider.dart';
import 'package:koyze/features/stats/presentation/stats_screen.dart';
import 'package:koyze/l10n/generated/app_localizations.dart';

import '../../support/source_text.dart';

/// 从设置 Tab 进去的整页子界面。
///
/// 这里锁两件事：标题栏只从 [KoyzePageAppBar] 出，页面不再自己拼 `AppBar`；
/// 以及这个组件本身的几何 / 排版就是「听歌统计」那一版。
const _pageSources = <String, String>{
  '听歌统计': 'lib/features/stats/presentation/stats_screen.dart',
  '用户条款与免责声明': 'lib/features/settings/presentation/terms_screen.dart',
  '云端账号': 'lib/features/sync/presentation/sync_screen.dart',
  '自定义源': 'lib/features/custom_source/presentation/custom_source_screen.dart',
  'AI 设置': 'lib/features/ai/presentation/ai_settings_screen.dart',
  'AI 定时任务': 'lib/features/ai/presentation/ai_schedules_screen.dart',
  'AI 助手': 'lib/features/ai/presentation/ai_assistant_screen.dart',
  '均衡器': 'lib/features/equalizer/presentation/equalizer_screen.dart',
  '本地音乐设置': 'lib/features/local_music/presentation/local_music_screen.dart',
  '文件管理':
      'lib/features/local_music/presentation/local_file_manager_screen.dart',
  'NAS 音乐服务器':
      'lib/features/subsonic/presentation/subsonic_settings_screen.dart',
  'NAS 音源服务器实际设置路由': 'lib/features/nas/presentation/nas_settings_screen.dart',
  'NAS 音源库': 'lib/features/nas/presentation/nas_library_screen.dart',
  'NAS 音源集合': 'lib/features/nas/presentation/nas_collection_screen.dart',
  'NAS 歌单详情': 'lib/features/nas/presentation/nas_playlist_detail_screen.dart',
  'Subsonic 音源库':
      'lib/features/subsonic/presentation/subsonic_library_screen.dart',
  'Subsonic 歌单详情':
      'lib/features/subsonic/presentation/subsonic_playlist_detail_screen.dart',
  '歌单详情': 'lib/features/playlist/presentation/playlist_detail_screen.dart',
  '重复歌曲': 'lib/features/playlist/presentation/duplicate_screen.dart',
  '推荐': 'lib/features/recommend/presentation/recommendation_screen.dart',
  '专辑详情': 'lib/features/search/presentation/album_detail_screen.dart',
  '歌手详情': 'lib/features/search/presentation/artist_detail_screen.dart',
  '歌曲列表详情': 'lib/features/search/presentation/song_list_detail_screen.dart',
  '榜单设置':
      'lib/features/leaderboard/presentation/leaderboard_settings_screen.dart',
  '榜单详情': 'lib/features/leaderboard/presentation/leaderboard_screen.dart',
  '下载': 'lib/features/download/presentation/download_screen.dart',
  '下载目录': 'lib/features/download/presentation/download_folder_screen.dart',
  '歌词显示': 'lib/features/lyric/presentation/lyric_display_screen.dart',
};

void main() {
  group('KoyzePageAppBar 与听歌统计保持一致', () {
    testWidgets('工具栏高度与根 Tab 栏同为 60', (tester) async {
      final bodyKey = GlobalKey();
      await tester.pumpWidget(
        CupertinoApp(
          theme: AppTheme.lightTheme(),
          home: CupertinoPageScaffold(
            navigationBar: const KoyzePageAppBar(title: '听歌统计'),
            child: SizedBox.expand(key: bodyKey),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final appBar = tester.widget<KoyzePageAppBar>(
        find.byType(KoyzePageAppBar),
      );
      expect(appBar.preferredSize.height, koyzeToolbarHeight);
      // 半透明导航栏下 body 从 y=0 穿过栏底，实际栏高为 koyzeToolbarHeight。
      expect(
        tester.getSize(find.byType(KoyzePageAppBar)).height,
        koyzeToolbarHeight,
        reason: '标题栏不能比 Tab 栏高或矮',
      );
    });

    testWidgets('听歌统计页玻璃背板从状态栏顶端覆盖到工具栏底部', (tester) async {
      GlassEffectConfig.setSurfaceBlur(1);
      final store = PlayHistoryStore(() async => throw StateError('unused'));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [playHistoryStoreProvider.overrideWithValue(store)],
          child: CupertinoApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: AppTheme.darkTheme(),
            home: const MediaQuery(
              data: MediaQueryData(
                size: Size(393, 852),
                padding: EdgeInsets.only(top: 59),
                viewPadding: EdgeInsets.only(top: 59),
              ),
              child: StatsScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final backdrop = find.descendant(
        of: find.byType(StatsScreen),
        matching: find.byType(GlassBackdrop),
      );
      expect(backdrop, findsOneWidget);
      expect(
        tester.getRect(backdrop),
        const Rect.fromLTWH(0, 0, 800, 59 + koyzeToolbarHeight),
        reason: '独立页顶栏材质必须像 Tab 栏一样覆盖状态栏',
      );
      expect(find.byType(CupertinoNavigationBar), findsOneWidget);

      store.dispose();
    });

    testWidgets('标题 18 / w600，且不再自带返回按钮', (tester) async {
      await tester.pumpWidget(
        CupertinoApp(
          theme: AppTheme.lightTheme(),
          home: const CupertinoPageScaffold(
            navigationBar: KoyzePageAppBar(title: '听歌统计'),
            child: SizedBox.shrink(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final appBar = tester.widget<CupertinoNavigationBar>(
        find.byType(CupertinoNavigationBar),
      );
      final title = tester.widget<Text>(find.text('听歌统计'));
      expect(title.style?.fontSize, KoyzePageAppBar.titleSize);
      expect(title.style?.fontWeight, FontWeight.w600);
      expect(
        appBar.leading,
        isNull,
        reason: '返回键交给 Cupertino 默认实现，不要每页自己拼一个图标按钮',
      );
    });

    testWidgets('左对齐标题贴着返回键，默认仍居中', (tester) async {
      await tester.pumpWidget(
        CupertinoApp(
          theme: AppTheme.lightTheme(),
          home: const CupertinoPageScaffold(
            navigationBar: KoyzePageAppBar(title: '平台接口', centerTitle: false),
            child: SizedBox.shrink(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final appBar = tester.widget<KoyzePageAppBar>(
        find.byType(KoyzePageAppBar),
      );
      expect(appBar.centerTitle, isFalse);

      await tester.pumpWidget(
        CupertinoApp(
          theme: AppTheme.lightTheme(),
          home: const CupertinoPageScaffold(
            navigationBar: KoyzePageAppBar(title: '听歌统计'),
            child: SizedBox.shrink(),
          ),
        ),
      );
      expect(
        tester.widget<KoyzePageAppBar>(find.byType(KoyzePageAppBar)).centerTitle,
        isTrue,
      );
    });

    testWidgets('副标题只加一行小字，标题本身不变形', (tester) async {
      await tester.pumpWidget(
        CupertinoApp(
          theme: AppTheme.lightTheme(),
          home: const CupertinoPageScaffold(
            navigationBar: KoyzePageAppBar(
              title: 'AI 助手',
              subtitle: Text('gpt-4o-mini'),
            ),
            child: SizedBox.shrink(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final title = tester.widget<Text>(find.text('AI 助手'));
      expect(title.style?.fontSize, KoyzePageAppBar.titleSize);
      expect(title.style?.fontWeight, FontWeight.w600);
      expect(find.text('gpt-4o-mini'), findsOneWidget);
    });

    testWidgets('子页返回键浮在 CupertinoNavigationBar 外层，按压放大不被 44pt ClipRect 裁剪', (
      tester,
    ) async {
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        CupertinoApp(
          navigatorKey: nav,
          theme: AppTheme.lightTheme(),
          home: const CupertinoPageScaffold(child: SizedBox.expand()),
        ),
      );
      unawaited(
        nav.currentState!.push(
          CupertinoPageRoute<void>(
            builder: (_) => const CupertinoPageScaffold(
              navigationBar: KoyzePageAppBar(title: '详情'),
              child: SizedBox.expand(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final backButton = find.byType(GlassButton);
      expect(backButton, findsOneWidget);
      // 圆形返回键左边缘与子页标准 16dp 内容边距对齐。
      expect(
        tester.getTopLeft(backButton).dx,
        KoyzePageAppBar.horizontalPadding,
      );
      // 不能挂在自带 44pt ClipRect 的 CupertinoNavigationBar 内部，也不能被祖先 ClipRect 裁剪。
      expect(
        find.ancestor(
          of: backButton,
          matching: find.byType(CupertinoNavigationBar),
        ),
        findsNothing,
      );
      expect(
        find.ancestor(of: backButton, matching: find.byType(ClipRect)),
        findsNothing,
      );

      await tester.tap(backButton);
      await tester.pumpAndSettle();
      expect(nav.currentState!.canPop(), isFalse);
    });

    testWidgets('自定义 GlassButton 作为 leading 时同样浮在导航栏外层不被裁剪', (
      tester,
    ) async {
      var tapped = false;
      await tester.pumpWidget(
        CupertinoApp(
          theme: AppTheme.lightTheme(),
          home: CupertinoPageScaffold(
            navigationBar: KoyzePageAppBar(
              title: '编辑歌单',
              leading: GlassButton(
                icon: const Icon(CupertinoIcons.xmark),
                label: '关闭',
                width: 36,
                height: 36,
                useOwnLayer: true,
                onTap: () => tapped = true,
              ),
            ),
            child: const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final closeButton = find.byType(GlassButton);
      expect(closeButton, findsOneWidget);
      expect(
        find.ancestor(
          of: closeButton,
          matching: find.byType(CupertinoNavigationBar),
        ),
        findsNothing,
      );
      expect(
        find.ancestor(of: closeButton, matching: find.byType(ClipRect)),
        findsNothing,
      );

      await tester.tap(closeButton);
      await tester.pumpAndSettle();
      expect(tapped, isTrue);
    });

    testWidgets('右上角操作胶囊与左侧返回键保持同等 36dp 高度、垂直居中与 17pt/w600 图标规格', (
      tester,
    ) async {
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        CupertinoApp(
          navigatorKey: nav,
          theme: AppTheme.darkTheme(),
          home: const CupertinoPageScaffold(child: SizedBox.expand()),
        ),
      );
      unawaited(
        nav.currentState!.push(
          CupertinoPageRoute<void>(
            builder: (_) => CupertinoPageScaffold(
              navigationBar: KoyzePageAppBar(
                title: '平台接口',
                actions: [
                  FxIconButton(
                    icon: const KoyzeIcon(CupertinoIcons.add),
                    onPressed: () {},
                  ),
                  FxIconButton(
                    icon: const KoyzeIcon(CupertinoIcons.refresh),
                    onPressed: () {},
                  ),
                ],
              ),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final backRect = tester.getRect(find.byType(GlassButton));
      final trailingGlass = find.byType(GlassContainer);
      expect(trailingGlass, findsOneWidget);
      final trailingRect = tester.getRect(trailingGlass);

      expect(backRect.height, KoyzePageAppBar.chromeButtonExtent);
      expect(trailingRect.height, KoyzePageAppBar.chromeButtonExtent);
      expect(trailingRect.center.dy, closeTo(backRect.center.dy, 0.5));

      final trailingIcons = tester
          .widgetList<SFIcon>(
            find.descendant(of: trailingGlass, matching: find.byType(SFIcon)),
          )
          .toList();
      expect(trailingIcons, hasLength(2));
      for (final icon in trailingIcons) {
        expect(icon.fontSize, KoyzePageAppBar.chromeIconSize);
        expect(icon.fontWeight, KoyzePageAppBar.chromeIconWeight);
      }
    });
  });

  group('标题栏材质跟随「界面质感」三项设置', () {
    tearDown(() {
      GlassEffectConfig.setSurfaceBlur(GlassEffectConfig.defaultSurfaceBlur);
      GlassEffectConfig.setSurfaceOpacity(
        GlassEffectConfig.defaultSurfaceOpacity,
      );
    });

    Widget app() => CupertinoApp(
      theme: AppTheme.darkTheme(),
      home: const CupertinoPageScaffold(
        navigationBar: KoyzePageAppBar(title: '听歌统计'),
        child: SizedBox.expand(),
      ),
    );

    Finder barBackdrop() => find.descendant(
      of: find.byType(KoyzePageAppBar),
      matching: find.byType(GlassBackdrop),
    );

    testWidgets('虚化档位改变标题栏的采样半径', (tester) async {
      GlassEffectConfig.setSurfaceBlur(GlassEffectConfig.defaultSurfaceBlur);
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();

      expect(barBackdrop(), findsOneWidget, reason: '标题栏必须真的采样背景，不能退成实色');
      final base = tester.widget<GlassBackdrop>(barBackdrop()).sigma;
      expect(base, greaterThan(0));

      GlassEffectConfig.setSurfaceBlur(1);
      await tester.pump();

      final strong = tester.widget<GlassBackdrop>(barBackdrop()).sigma;
      expect(strong, greaterThan(base), reason: '拖到满档必须更糊');
      expect(strong, closeTo(base * 2, 0.01), reason: '满档是半档的两倍');
    });

    testWidgets('不透明度档位改变标题栏的染色浓度', (tester) async {
      double barAlpha() {
        final boxes = tester.widgetList<DecoratedBox>(
          find.descendant(
            of: find.byType(GradientFrost),
            matching: find.byType(DecoratedBox),
          ),
        );
        for (final box in boxes) {
          final decoration = box.decoration;
          if (decoration is BoxDecoration && decoration.color != null) {
            return decoration.color!.a;
          }
        }
        return -1;
      }

      GlassEffectConfig.setSurfaceOpacity(0);
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      final transparent = barAlpha();

      GlassEffectConfig.setSurfaceOpacity(0.8);
      await tester.pump();
      final tinted = barAlpha();

      expect(transparent, greaterThanOrEqualTo(0));
      expect(tinted, greaterThan(transparent), reason: '提高不透明度必须更实');
      expect(tinted, closeTo(0.8, 0.01), reason: '档位即最终值，所见即所得');
    });
  });

  group('标题栏材质调用点共用同一栏基色', () {
    test('GradientAppBarBackground 把调用方基色传给 GradientFrost', () {
      final source = readSourceOrFail(
        'lib/core/widgets/gradient_bar_backgrounds.dart',
      );
      expect(
        source.contains('base: background,'),
        isTrue,
        reason: '调用方传入的栏基色必须实际进入 GradientFrost',
      );
    });

    // 榜单的平台筛选条跟随页面底色，吸顶和回顶由 leaderboard_platform_chips_test 覆盖。
    testWidgets('独立页面标题栏使用公共栏基色', (tester) async {
      await tester.pumpWidget(
        CupertinoApp(
          theme: AppTheme.darkTheme(),
          home: const CupertinoPageScaffold(
            navigationBar: KoyzePageAppBar(title: '榜单详情'),
            child: SizedBox.shrink(),
          ),
        ),
      );
      final backdrop = find.byType(GradientAppBarBackground);
      expect(
        tester.widget<GradientAppBarBackground>(backdrop).background,
        koyzeAppBarBackground(tester.element(backdrop)),
      );
    });

    for (final entry in <String, String>{
      '界面质感预览': 'lib/features/settings/presentation/glass_effect_sheet.dart',
      '非根壳层标题栏': 'lib/core/widgets/frosted_tab_header.dart',
    }.entries) {
      test('${entry.key} 使用公共栏基色', () {
        final source = readSourceOrFail(entry.value);
        expect(
          source.contains('background: koyzeAppBarBackground(context),'),
          isTrue,
          reason: '${entry.key} 没有使用公共栏基色，材质会与实际标题栏分叉',
        );
      });
    }
  });

  group('设置子页不再各自实现标题栏', () {
    for (final entry in _pageSources.entries) {
      test('${entry.key} 使用共享标题栏', () {
        final source = readSourceOrFail(entry.value);
        expect(
          source.contains('KoyzePageAppBar('),
          isTrue,
          reason: '${entry.key} 没有走 KoyzePageAppBar',
        );
        expect(
          source.contains('appBar: AppBar('),
          isFalse,
          reason: '${entry.key} 仍在手写 AppBar，标题栏会再次分叉',
        );
      });
    }
  });
}
