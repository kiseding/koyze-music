import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/widgets/desktop_song_table.dart';
import 'package:koyze/core/widgets/koyze_page_app_bar.dart';
import 'package:koyze/core/widgets/root_shell_layout.dart';
import 'package:koyze/core/widgets/page_navigation_bar.dart';
import 'package:koyze/features/playlist/data/playlist_repository.dart';
import 'package:koyze/features/playlist/domain/playlist.dart';
import 'package:koyze/features/playlist/presentation/playlist_detail_screen.dart';
import 'package:koyze/features/playlist/presentation/playlist_provider.dart';
import 'package:koyze/features/player/domain/music_item.dart';
import 'package:koyze/l10n/generated/app_localizations.dart';

import '../../../test_helpers/icon_finder.dart';
/// 收藏列表的多选工具条。
///
/// 这里锁的是一个很容易复发的布局约束：AppBar 把 `leading` 收成 56pt 宽，
/// 一个 48pt 的图标按钮刚好放得下，第二个会被排到盒子外面——图标画得出来、
/// 甚至盖在标题上，但点它的位置不在父盒子范围内，命中不了，表现就是
/// 「按钮点不动」。所以多选的全选按钮必须在 `actions` 里。
void main() {
  Playlist favoritesWith(int count) {
    final now = DateTime.utc(2026);
    return Playlist(
      id: 'favorites',
      name: '收藏列表',
      createdAt: now,
      updatedAt: now,
      songs: List.generate(
        count,
        (i) => MusicItem(
          id: 'song-$i',
          name: 'Song $i',
          singer: 'Artist $i',
          source: 'kw',
        ),
      ),
    );
  }

  Future<void> pumpFavorites(
    WidgetTester tester,
    Playlist playlist, {
    bool desktop = false,
    bool tv = false,
  }) async {
    final container = ProviderContainer(
      overrides: [
        playlistRepositoryProvider.overrideWithValue(
          _MemoryRepository(
            PlaylistSnapshot(schemaVersion: 1, playlists: [playlist]),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(playlistServiceProvider).init();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: CupertinoApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => CupertinoPageScaffold(child: Center(
                child: CupertinoButton(
                  onPressed: () => Navigator.of(context).push(
                    CupertinoPageRoute<void>(
                      builder: (_) {
                        final page = PlaylistDetailScreen(playlistId: playlist.id);
                        return desktop
                            ? DesktopShellScope(isDesktopShell: true, isTv: tv, child: page)
                            : page;
                      },
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pumpAndSettle();
  }

  testWidgets('电视遥控器切页后焦点落在新页第一首', (tester) async {
    await pumpFavorites(tester, favoritesWith(201), desktop: true, tv: true);
    final scroll = tester.widget<DesktopSongTable>(
      find.byType(DesktopSongTable),
    ).scrollController!;
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    final second = find.descendant(
      of: find.byType(PageNavigationBar), matching: find.text('2'),
    );
    Focus.of(tester.element(second)).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(scroll.offset, 0);
    expect(Focus.of(tester.element(find.text('Song 100'))).hasFocus, isTrue);
  });

  testWidgets('桌面收藏按百首分页，页码跟在最后一行并能跳转尾页', (tester) async {
    await pumpFavorites(tester, favoritesWith(201), desktop: true);
    DesktopSongTable table() => tester.widget(find.byType(DesktopSongTable));
    expect(table().songs.length, 100);
    expect(find.byType(PageNavigationBar), findsNothing);
    final scroll = table().scrollController!;
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    final pager = find.byType(PageNavigationBar);
    expect(tester.getTopLeft(pager).dy, greaterThanOrEqualTo(
        tester.getBottomLeft(find.text('Song 99')).dy));
    await tester.tap(find.descendant(of: pager, matching: find.text('3')));
    await tester.pumpAndSettle();
    expect(table().rankOffset, 200);
    expect(table().songs.single.name, 'Song 200');
    expect(scroll.offset, 0);
    await tester.tap(find.descendant(of: pager, matching: find.text('2')));
    await tester.pumpAndSettle();
    expect(table().songs.first.name, 'Song 100');
    expect(table().songs.last.name, 'Song 199');
    expect(find.byType(PageNavigationBar), findsNothing);
  });

  testWidgets('桌面收藏列表可以从零首进入多选、勾选、全选和退出', (tester) async {
    await pumpFavorites(tester, favoritesWith(3), desktop: true);
    final bar = find.byType(KoyzePageAppBar);
    final table = find.byType(DesktopSongTable);
    final firstSongY = tester.getCenter(find.text('Song 0')).dy;
    expect(tester.getSize(bar).height, 40);
    expect(tester.widget<KoyzePageAppBar>(bar).preferredSize.height, 40);
    expect(tester.widget<DesktopSongTable>(table).topInset, 40);
    expect(
      tester.getTopLeft(find.text('#')).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(bar).dy),
    );
    await tester.tap(findKoyzeIcon(CupertinoIcons.checkmark_circle));
    await tester.pumpAndSettle();
    expect(find.text('已选 0 首'), findsOneWidget);
    expect(tester.getCenter(find.text('Song 0')).dy, firstSongY);
    expect(tester.getSize(bar).height, 40);
    await tester.tap(find.text('Song 0'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 首'), findsOneWidget);
    await tester.tap(findKoyzeIcon(CupertinoIcons.checkmark_square));
    await tester.pumpAndSettle();
    expect(find.text('已选 3 首'), findsOneWidget);
    await tester.tap(findKoyzeIcon(CupertinoIcons.xmark_square));
    await tester.pumpAndSettle();
    expect(find.text('已选 0 首'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(findKoyzeIcon(CupertinoIcons.checkmark_circle), findsOneWidget);
  });

  testWidgets('进入多选后全选按钮可以点，点完变成取消全选', (tester) async {
    await pumpFavorites(tester, favoritesWith(30));
    expect(tester.takeException(), isNull, reason: '打开页面不该有溢出或断言');

    // 长按任意一行进入多选。
    await tester.longPress(find.text('Song 0'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '多选工具条出现时不该有 RenderFlex 溢出');

    expect(findKoyzeIcon(CupertinoIcons.checkmark_square), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.tooltip == '全选',
      ),
      findsOneWidget,
    );

    // 关键断言：这个按钮必须真的能被点到。位置若落在 leading 盒子外，
    // tap 会因为目标不在命中链上而失败。
    await tester.tap(findKoyzeIcon(CupertinoIcons.checkmark_square));
    await tester.pumpAndSettle();

    expect(
      findKoyzeIcon(CupertinoIcons.xmark_square),
      findsOneWidget,
      reason: '全选后按钮应切换成「取消全选」',
    );
    expect(find.text('已选 30 首'), findsOneWidget, reason: '整页 30 首应全部选中');
    expect(tester.takeException(), isNull);
  });

  testWidgets('再点一次取消全选，一首不剩时退回普通模式', (tester) async {
    await pumpFavorites(tester, favoritesWith(30));

    await tester.longPress(find.text('Song 0'));
    await tester.pumpAndSettle();

    await tester.tap(findKoyzeIcon(CupertinoIcons.checkmark_square));
    await tester.pumpAndSettle();
    expect(find.text('已选 30 首'), findsOneWidget);

    await tester.tap(findKoyzeIcon(CupertinoIcons.xmark_square));
    await tester.pumpAndSettle();

    // 取消全选后没有选中项，多选工具条自动收起。
    expect(findKoyzeIcon(CupertinoIcons.checkmark_square), findsNothing);
    expect(findKoyzeIcon(CupertinoIcons.xmark_square), findsNothing);
    expect(
      findKoyzeIcon(CupertinoIcons.ellipsis),
      findsOneWidget,
      reason: '回到普通模式的工具栏（收藏页只留三点菜单）',
    );
    expect(
      find.byTooltip('播放全部'),
      findsNothing,
      reason: '收藏页不放右上角播放键，「播放全部」只在三点菜单里',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('关闭键右侧显示已选数量，多选栏不显示删除按钮', (tester) async {
    await pumpFavorites(tester, favoritesWith(30));

    await tester.longPress(find.text('Song 0'));
    await tester.pumpAndSettle();

    expect(findKoyzeIcon(CupertinoIcons.trash), findsNothing);
    expect(find.byTooltip('取消收藏已选歌曲'), findsNothing);
    final count = tester.getRect(find.text('已选 1 首'));
    final close = tester.getRect(findKoyzeIcon(CupertinoIcons.xmark));
    expect(count.left - close.right, inInclusiveRange(0, 32));
    await tester.tap(findKoyzeIcon(CupertinoIcons.checkmark_square));
    await tester.pumpAndSettle();
    expect(find.text('已选 30 首'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.tooltip == '下载已选歌曲',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('普通模式不出现批量取消收藏按钮', (tester) async {
    await pumpFavorites(tester, favoritesWith(30));

    // 未进多选模式时这个按钮根本不存在。
    // 注意不能用「实心心形」判断——收藏列表里每首歌的收藏按钮本来就是
    // 实心的，全页有十几颗。
    expect(find.byTooltip('取消收藏已选歌曲'), findsNothing);
    // 收藏页右上角只有三点菜单：播放键已移除，「播放全部」从菜单进。
    expect(find.byTooltip('播放全部'), findsNothing);
    expect(findKoyzeIcon(CupertinoIcons.play_circle_fill), findsNothing);
    expect(findKoyzeIcon(CupertinoIcons.ellipsis), findsOneWidget);
    // 收藏列表歌曲行尾不再显示三点菜单按钮，仅保留顶栏三点菜单与行尾心形收藏。
    expect(
      find.descendant(
        of: find.byType(KoyzePageAppBar),
        matching: findKoyzeIcon(CupertinoIcons.ellipsis),
      ),
      findsOneWidget,
    );
    expect(find.byTooltip('更多操作'), findsNothing);
  });
}

class _MemoryRepository implements PlaylistRepository {
  _MemoryRepository(this.snapshot);

  PlaylistSnapshot snapshot;

  @override
  Future<PlaylistSnapshot> load() async => snapshot;

  @override
  Future<void> save(PlaylistSnapshot value) async => snapshot = value;
}
