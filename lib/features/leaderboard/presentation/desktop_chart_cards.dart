import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/logging/app_log.dart';
import '../../../core/music_source/platform/music_platform.dart';
import '../../../core/storage/storage_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/artwork_image.dart';
import '../../../core/widgets/cupertino_kit.dart';
import '../../../core/widgets/desktop_song_context_menu.dart';
import '../../../core/widgets/favorite_button.dart';
import '../../../core/widgets/koyze_icon.dart';
import '../../../core/widgets/koyze_menu.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../core/widgets/koyze_song_tile.dart' show watchIsCurrentSong;
import '../../../core/widgets/song_artwork.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../l10n/app_strings.dart';
import '../../../router/app_routes.dart';
import '../../player/domain/music_item.dart';
import '../../player/presentation/player_provider.dart';
import 'leaderboard_provider.dart';

typedef DesktopChartFilter = ({String? platform, bool saved});
const allDesktopCharts = (platform: null, saved: false);
final desktopChartFilterProvider = StateProvider<DesktopChartFilter>(
  (_) => allDesktopCharts,
);

/// 首页和侧栏按榜单管理中的顺序展示，配置刚导入时也能显示尚未写入布局的新榜单。
final desktopVisibleChartsProvider = Provider<List<LeaderboardCategory>>((ref) {
  final categories =
      ref.watch(leaderboardCategoriesProvider).valueOrNull ??
      const <LeaderboardCategory>[];
  final layout = ref.watch(leaderboardLayoutProvider);
  final unavailable = ref.watch(leaderboardUnavailableProvider);
  final hidden = {
    for (final item in layout)
      if (item.hidden) item.key,
  };
  final available = {
    for (final c in categories)
      if (c.platform?.isNotEmpty == true &&
          !unavailable.contains(c.id) &&
          !hidden.contains('category:${c.id}') &&
          !hidden.contains('platform:${c.platform}'))
        c.id: c,
  };
  return [
    for (final item in layout)
      if (item.isCategory)
        if (available.remove(item.categoryId) case final chart?) chart,
    ...available.values,
  ];
});

/// Keep the user's order even when a configured source is temporarily unavailable.
final desktopSavedChartsProvider =
    NotifierProvider<DesktopSavedCharts, List<String>>(DesktopSavedCharts.new);

class DesktopSavedCharts extends Notifier<List<String>> {
  static const _key = 'desktop_saved_charts_v1';
  Future<void> _pending = Future.value();
  bool _disposed = false;
  @override
  List<String> build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    _pending = () async {
      try {
        final store = await StorageService.instance;
        if (!_disposed) state = store.getStringList(_key);
      } catch (e) {
        AppLog.instance.record(
          'desktop.charts',
          '读取常看榜单失败：$e',
          level: AppLogLevel.info,
        );
      }
    }();
    return const [];
  }

  Future<void> toggle(String id) {
    return _pending = _pending.then((_) async {
      if (_disposed) return;
      final before = state;
      final next = before.contains(id)
          ? before.where((key) => key != id).toList()
          : [id, ...before];
      state = next;
      try {
        await (await StorageService.instance).setStringList(_key, next);
      } catch (e) {
        if (!_disposed) state = before;
        showAppNotification('常看榜单保存失败', type: AppNotificationType.error);
      }
    });
  }
}

class ChartChip extends StatelessWidget {
  const ChartChip(
    this.label, {
    super.key,
    required this.selected,
    required this.onTap,
    this.leading,
  });
  final String label;
  final bool selected;
  final Widget? leading;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    final tv = DesktopShellScope.isTvOf(context);
    return TvFocusable(
      onTap: onTap,
      selected: selected,
      semanticLabel: label,
      builder: (context, focused, hovered) => Container(
        constraints: const BoxConstraints(maxWidth: 164),
        padding: EdgeInsets.symmetric(
          horizontal: tv ? 13 : 10,
          vertical: tv ? 9 : 7,
        ),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(9),
          color: selected
              ? accent.withValues(alpha: .14)
              : (hovered || focused)
              ? AppColors.hairline(context)
              : AppColors.fill(context),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (leading != null) ...[leading!, const SizedBox(width: 6)],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: tv ? 14 : 12,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected
                      ? AppColors.accentTextOf(context)
                      : AppColors.secondaryText(context),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One feature and two short charts. The preview always uses the same real queue
/// as the detail page, including its leaderboard attribution and song menu.
class DesktopChartGroup extends StatelessWidget {
  const DesktopChartGroup({
    super.key,
    required this.charts,
    required this.names,
    this.reverse = false,
    this.home = false,
  }) : assert(charts.length <= 3);
  final List<LeaderboardCategory> charts;
  final Map<String, String> names;
  final bool reverse, home;
  @override
  Widget build(BuildContext context) {
    if (charts.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, box) {
        final small = box.maxWidth < 740;
        final gap = small ? 10.0 : 14.0;
        final upper = (small ? 110.0 : 124.0) - (home ? 10 : 0);
        final lower = (small ? 92.0 : 104.0) - (home ? 6 : 0);
        final tall = upper + lower + gap;
        Widget card(int i, double h, {bool large = false}) {
          final c = charts[i];
          return SizedBox(
            height: h,
            child: _ChartTile(
              key: ValueKey(c.id),
              chart: c,
              platform: names[c.platform] ?? c.platform ?? '',
              large: large,
              home: home,
              slot: i,
              reverse: reverse,
            ),
          );
        }

        if (charts.length == 1) {
          return card(
            0,
            box.maxWidth < 480 ? tall : upper,
            large: box.maxWidth < 480,
          );
        }
        if (box.maxWidth < 550) {
          return Column(
            children: [
              card(0, tall, large: true),
              SizedBox(height: gap),
              card(1, upper),
              if (charts.length > 2) ...[SizedBox(height: gap), card(2, lower)],
            ],
          );
        }
        final lead = Expanded(flex: 43, child: card(0, tall, large: true));
        final other = Expanded(
          flex: 57,
          child: charts.length == 2
              ? card(1, tall, large: true)
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    card(1, upper),
                    SizedBox(height: gap),
                    card(2, lower),
                  ],
                ),
        );
        return Row(
          children: [
            reverse ? other : lead,
            SizedBox(width: gap),
            reverse ? lead : other,
          ],
        );
      },
    );
  }
}

enum _ChartAction { play, pin, retry }

enum _Edition { stage, trend, vinyl, gallery, mint, sleeves, blue }

class _ChartTile extends ConsumerWidget {
  const _ChartTile({
    super.key,
    required this.chart,
    required this.platform,
    required this.large,
    required this.home,
    required this.slot,
    required this.reverse,
  });
  final LeaderboardCategory chart;
  final String platform;
  final bool large, home, reverse;
  final int slot;

  _Edition get edition {
    if (large) {
      if (slot > 0) return _Edition.mint;
      if (RegExp(r'top\s*\d+', caseSensitive: false).hasMatch(chart.name)) {
        return _Edition.blue;
      }
      return reverse ? _Edition.trend : _Edition.stage;
    }
    if (RegExp(r'top\s*\d+', caseSensitive: false).hasMatch(chart.name)) {
      return _Edition.blue;
    }
    if (slot == 2) return reverse ? _Edition.sleeves : _Edition.gallery;
    return reverse || home ? _Edition.mint : _Edition.vinyl;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final data = ref.watch(leaderboardSongsProvider(chart.id));
    final songs = data.valueOrNull ?? const <MusicItem>[];
    final saved = ref.watch(
      desktopSavedChartsProvider.select((ids) => ids.contains(chart.id)),
    );
    final tv = DesktopShellScope.isTvOf(context);
    final style = edition;
    final dark = AppColors.isDark(context);
    final accent = const [
      Color(0xffffb18d),
      Color(0xffc6afff),
      Color(0xffb44b1f),
      Color(0xff3266b0),
      Color(0xff047752),
      Color(0xffa33666),
      Color(0xff2466d5),
    ][style.index];
    final splitBlue = !large && style == _Edition.blue;
    final rich =
        style == _Edition.stage ||
        style == _Edition.trend ||
        (large && style == _Edition.blue);
    final ink = rich ? CupertinoColors.white : AppColors.onScaffold(context);
    final tint = rich
        ? (style == _Edition.blue ? const Color(0xffc7e9ff) : accent)
        : dark
        ? Color.lerp(accent, CupertinoColors.white, .55)!
        : accent;
    final base = dark ? const Color(0xff1c2026) : CupertinoColors.white;
    final colors = switch (style) {
      _Edition.stage => const [Color(0xff3c222a), Color(0xff201720)],
      _Edition.trend => const [Color(0xff282043), Color(0xff574492)],
      _Edition.blue when large => const [Color(0xff162c83), Color(0xff2162c8)],
      _ => [
        Color.alphaBlend(accent.withValues(alpha: dark ? .24 : .14), base),
        Color.alphaBlend(accent.withValues(alpha: dark ? .09 : .025), base),
      ],
    };
    void open() => context.push(
      AppRoutes.leaderboardDetailUri(id: chart.id, name: chart.name),
    );
    Future<void> play(int index) async {
      try {
        final queue = songs.isNotEmpty
            ? songs
            : await ref.read(leaderboardSongsProvider(chart.id).future);
        if (!context.mounted || queue.length <= index) return;
        await ref
            .read(playerServiceProvider)
            .setQueue(
              queue,
              startIndex: index,
              manualPlayName: queue[index].name,
              leaderboardId: chart.id,
            );
      } catch (e) {
        if (context.mounted) {
          showAppNotification(
            s.desktopChartPlayFailed,
            type: AppNotificationType.error,
          );
        }
      }
    }

    Widget button(
      String label,
      IconData icon,
      VoidCallback tap, {
      bool primary = false,
    }) => CupertinoTooltip(
      message: label,
      child: TvFocusable(
        semanticLabel: label,
        onTap: tap,
        isCircle: true,
        builder: (context, focused, hovered) {
          final active = focused || hovered;
          final size = primary && large ? 36.0 : 30.0;
          return Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: primary
                  ? (rich || dark ? CupertinoColors.white : accent)
                  : active || saved
                  ? tint.withValues(alpha: .15)
                  : null,
              boxShadow: primary && active
                  ? [
                      BoxShadow(
                        color: tint.withValues(alpha: .35),
                        blurRadius: 10,
                        spreadRadius: 2,
                      ),
                    ]
                  : null,
            ),
            child: Center(
              child: KoyzeIcon(
                icon,
                size: primary && !large ? 13 : 16,
                color: primary
                    ? (rich || dark ? colors.first : CupertinoColors.white)
                    : saved || active
                    ? tint
                    : ink.withValues(alpha: .64),
              ),
            ),
          );
        },
      ),
    );
    final playButton = button(
      s.desktopChartPlayNamed(chart.name),
      CupertinoIcons.play_fill,
      () => unawaited(play(0)),
      primary: true,
    );
    final pin = button(
      saved ? s.desktopChartRemoveSaved : s.desktopChartAddSaved,
      saved ? CupertinoIcons.bookmark_fill : CupertinoIcons.bookmark,
      () => unawaited(
        ref.read(desktopSavedChartsProvider.notifier).toggle(chart.id),
      ),
    );
    Widget heading(double width, double available) {
      final labelColor = splitBlue ? CupertinoColors.white : ink;
      final compact = width < (large ? 310 : 380);
      final length = math.max(1, chart.name.characters.length);
      final long = length > (large ? 6 : 4);
      final preferred = large
          ? (compact ? 23.0 : 28.0) - (long ? 4 : 0)
          : (compact ? 17.0 : 20.0) - (long ? 2 : 0);
      // Fit slightly longer names before wrapping a lone final character.
      final size = (available / length).clamp(large ? 18.0 : 14.0, preferred);
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (large) ...[
                Container(width: 15, height: 2, color: tint),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  platform,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: tv || large ? 12 : 11,
                    fontWeight: FontWeight.w500,
                    color: labelColor.withValues(
                      alpha: rich || splitBlue ? .85 : .65,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            chart.name,
            maxLines: large ? 1 : 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              height: 1.15,
              letterSpacing: -.35,
              fontSize: size,
              color: rich || splitBlue ? labelColor : tint,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      );
    }

    Widget tracks() {
      if (songs.isEmpty) {
        if (data.hasError) {
          return TvFocusable(
            onTap: () => ref.invalidate(leaderboardSongsProvider(chart.id)),
            child: Center(
              child: Text(
                s.desktopChartLoadFailedRetry,
                style: TextStyle(color: ink, fontSize: 12),
              ),
            ),
          );
        }
        if (!data.isLoading) {
          return Center(
            child: Text(s.noSongs, style: TextStyle(color: ink, fontSize: 12)),
          );
        }
        return Column(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final width in [.74, .56, .65])
              FractionallySizedBox(
                widthFactor: width,
                child: Container(
                  height: 9,
                  decoration: BoxDecoration(
                    color: ink.withValues(alpha: .13),
                    borderRadius: BorderRadius.circular(5),
                  ),
                ),
              ),
          ],
        );
      }
      return LayoutBuilder(
        builder: (context, box) {
          final count = math.min(3, songs.length);
          // Only split into a gallery when each caption has room to be legible.
          final gallery =
              style == _Edition.gallery &&
              count > 1 &&
              box.maxWidth / count >= (tv ? 88 : 72);
          final covers =
              !gallery &&
              style != _Edition.sleeves &&
              style != _Edition.blue &&
              box.maxWidth >= 228;
          final coverSize = covers
              ? math.min(large ? 28.0 : 24.0, box.maxHeight / count - 5)
              : 0.0;
          return Flex(
            direction: gallery ? Axis.horizontal : Axis.vertical,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < count; i++)
                Expanded(
                  child: _ChartSong(
                    song: songs[i],
                    index: i,
                    ink: ink,
                    tint: tint,
                    gallery: gallery,
                    coverSize: coverSize,
                    large: large,
                    onPlay: () => unawaited(play(i)),
                  ),
                ),
            ],
          );
        },
      );
    }

    Future<void> showActions(Offset position) async {
      final action = await showKoyzeMenu<_ChartAction>(
        context: context,
        anchor: Rect.fromCenter(center: position, width: 1, height: 1),
        items: [
          PopupMenuItem(value: _ChartAction.play, child: Text(s.desktopChartPlayAll)),
          PopupMenuItem(
            value: _ChartAction.pin,
            child: Text(
              saved ? s.desktopChartRemoveSaved : s.desktopChartAddSaved,
            ),
          ),
          if (data.hasError)
            PopupMenuItem(
              value: _ChartAction.retry,
              child: Text(s.desktopChartReload),
            ),
        ],
      );
      if (!context.mounted || action == null) return;
      switch (action) {
        case _ChartAction.play:
          await play(0);
        case _ChartAction.pin:
          await ref.read(desktopSavedChartsProvider.notifier).toggle(chart.id);
        case _ChartAction.retry:
          ref.invalidate(leaderboardSongsProvider(chart.id));
      }
    }

    final radius = BorderRadius.circular(15);
    return TvFocusable(
      onTap: open,
      onContextMenu: tv ? showActions : null,
      semanticLabel: '$platform ${chart.name}',
      borderRadius: radius,
      builder: (context, focused, hovered) => Container(
        clipBehavior: Clip.antiAlias,
        foregroundDecoration: BoxDecoration(
          borderRadius: radius,
          border: focused && rich && !dark
              ? Border.all(color: CupertinoColors.white, width: 4)
              : Border.all(color: ink.withValues(alpha: rich ? .09 : .05)),
        ),
        decoration: BoxDecoration(
          borderRadius: radius,
          gradient: LinearGradient(
            colors: colors,
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          boxShadow: focused || hovered
              ? const [
                  BoxShadow(
                    color: Color(0x1F112631),
                    offset: Offset(0, 4),
                    blurRadius: 14,
                  ),
                ]
              : null,
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            final width = box.maxWidth;
            final pad = width < 330 ? 13.0 : 18.0;
            final deco = chart.name.characters.length <= 4 && width >= 310;
            final titleWidth = math.min(166.0, width * (deco ? .25 : .32));
            final titleGap = splitBlue ? 16.0 : 7.0;
            final inset = width < 360 ? 10.0 : 16.0;
            return Stack(
              fit: StackFit.expand,
              children: [
                if (style == _Edition.stage) ...[
                  if (songs.isNotEmpty)
                    SongArtwork(
                      songs.first,
                      cacheWidth: 680,
                      placeholder: const SizedBox.shrink(),
                    )
                  else if (chart.coverUrl?.isNotEmpty ?? false)
                    ArtworkImage(chart.coverUrl!, cacheWidth: 680),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomLeft,
                        end: Alignment.topRight,
                        colors: [
                          Color(0xfa19121e),
                          Color(0xd12b1a28),
                          Color(0x62221523),
                        ],
                      ),
                    ),
                  ),
                ],
                if (splitBlue)
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    width: titleWidth + inset - 10,
                    child: const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xff163ba8), Color(0xff2467d5)],
                        ),
                      ),
                      child: CustomPaint(
                        painter: _ChartLine(Color(0x55c7e9ff)),
                      ),
                    ),
                  )
                else if (style == _Edition.trend || style == _Edition.blue)
                  Positioned(
                    top: 3,
                    right: 0,
                    width: width * .55,
                    height: box.maxHeight * (width < 310 ? .49 : .6),
                    child: CustomPaint(
                      painter: _ChartLine(tint.withValues(alpha: .68)),
                    ),
                  ),
                if (style == _Edition.vinyl && deco)
                  const Positioned(
                    left: 6,
                    bottom: -56,
                    child: CustomPaint(
                      size: Size.square(90),
                      painter: _RecordPainter(),
                    ),
                  ),
                if (style == _Edition.sleeves && deco)
                  for (var i = 0; i < math.min(3, songs.length); i++)
                    Positioned(
                      left: 20 + i * 14,
                      bottom: -12,
                      child: Transform.rotate(
                        angle: (i - 1) * .2,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: SongArtwork(songs[i], width: 34, height: 34),
                        ),
                      ),
                    ),
                if (large)
                  Padding(
                    padding: EdgeInsets.fromLTRB(pad, 6, pad, home ? 12 : 3),
                    child: Column(
                      children: [
                        Expanded(
                          flex: 4,
                          child: Row(
                            children: [
                              Expanded(
                                child: heading(width, width - 2 * pad - 44),
                              ),
                              const SizedBox(width: 8),
                              playButton,
                            ],
                          ),
                        ),
                        Expanded(flex: 5, child: tracks()),
                        if (!home) ...[
                          const SizedBox(height: 4),
                          Container(
                            height: .6,
                            color: ink.withValues(alpha: .18),
                          ),
                          SizedBox(
                            height: 33,
                            child: Row(
                              children: [
                                Text(
                                  s.desktopChartView,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: ink.withValues(alpha: .83),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                KoyzeIcon(
                                  CupertinoIcons.chevron_right,
                                  size: 10,
                                  color: ink.withValues(alpha: .8),
                                ),
                                const Spacer(),
                                pin,
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  )
                else
                  Padding(
                    padding: EdgeInsets.fromLTRB(inset, 8, 11, 8),
                    child: Row(
                      children: [
                        SizedBox(
                          width: titleWidth,
                          child: Padding(
                            padding: EdgeInsets.only(
                              right: titleGap,
                              bottom:
                                  deco &&
                                      (style == _Edition.vinyl ||
                                          style == _Edition.sleeves)
                                  ? 23
                                  : 0,
                            ),
                            child: heading(width, titleWidth - titleGap),
                          ),
                        ),
                        Expanded(child: tracks()),
                        const SizedBox(width: 6),
                        Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            playButton,
                            if (!home) ...[const SizedBox(height: 6), pin],
                          ],
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ChartSong extends ConsumerWidget {
  const _ChartSong({
    required this.song,
    required this.index,
    required this.ink,
    required this.tint,
    required this.gallery,
    required this.coverSize,
    required this.large,
    required this.onPlay,
  });
  final MusicItem song;
  final int index;
  final Color ink, tint;
  final bool gallery, large;
  final double coverSize;
  final VoidCallback onPlay;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = watchIsCurrentSong(ref, song);
    final tv = DesktopShellScope.isTvOf(context);
    final singer = song.singer.trim();
    return TvFocusable(
      onTap: onPlay,
      semanticLabel: singer.isEmpty ? song.name : '${song.name} · $singer',
      onContextMenu: (pos) => showDesktopSongContextMenu(
        context: context,
        ref: ref,
        globalPosition: pos,
        song: song,
        onPlay: onPlay,
      ),
      builder: (context, focused, hovered) {
        final active = focused || hovered;
        final highlighted = index == 0 || active || current;
        final color = gallery
            ? (highlighted && AppColors.isDark(context)
                  ? CupertinoColors.black
                  : CupertinoColors.white)
            : tint;
        final rank = active || current
            ? KoyzeIcon(
                current ? CupertinoIcons.waveform : CupertinoIcons.play_fill,
                size: large ? 15 : 12,
                color: color,
              )
            : Text(
                '${index + 1}'.padLeft(large ? 2 : 1, '0'),
                maxLines: 1,
                style: TextStyle(
                  fontStyle: FontStyle.italic,
                  fontWeight: FontWeight.w800,
                  color: color,
                  fontSize: large ? 15 : 13,
                ),
              );
        final title = Text(
          song.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: current || (gallery && active) ? tint : ink,
            fontSize:
                (gallery
                    ? 12.0
                    : large
                    ? 14.0
                    : 13.0) +
                (tv ? 1 : 0),
          ),
        );
        if (gallery) {
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(9),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        SongArtwork(song, cacheWidth: 240),
                        Positioned(
                          top: 4,
                          left: 4,
                          child: Container(
                            alignment: Alignment.center,
                            width: 21,
                            height: 21,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(6),
                              color: highlighted
                                  ? tint
                                  : const Color(0x99000000),
                            ),
                            child: rank,
                          ),
                        ),
                        if (active)
                          Positioned(
                            right: 3,
                            top: 3,
                            child: DecoratedBox(
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                color: Color(0x99000000),
                              ),
                            child: FavoriteButton(
                              song: song,
                              iconSize: 14,
                              buttonExtent: 24,
                              inactiveColor: CupertinoColors.white,
                            ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 5),
                title,
              ],
            ),
          );
        }
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          decoration: BoxDecoration(
            color: active || current ? ink.withValues(alpha: .09) : null,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Row(
            children: [
              SizedBox(
                width: large ? 28 : 20,
                child: Align(alignment: Alignment.centerLeft, child: rank),
              ),
              if (coverSize > 0) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(5),
                  child: SizedBox.square(
                    dimension: coverSize,
                    child: SongArtwork(
                      song,
                      cacheWidth: 80,
                      placeholder: ColoredBox(
                        color: ink.withValues(alpha: .09),
                        child: Center(
                          child: KoyzeIcon(
                            CupertinoIcons.music_note,
                            size: 13,
                            color: tint,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) => Row(
                    children: [
                      Expanded(child: title),
                      if (singer.isNotEmpty && box.maxWidth >= 94) ...[
                        const SizedBox(width: 6),
                        SizedBox(
                          width: box.maxWidth * .37,
                          child: Text(
                            singer,
                            textAlign: TextAlign.left,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: tv ? 13 : 12,
                              color: ink.withValues(alpha: .74),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _RecordPainter extends CustomPainter {
  const _RecordPainter();
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    canvas.drawCircle(center, 45, Paint()..color = const Color(0xff291b16));
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..color = const Color(0x66d59c6f);
    for (double r = 16; r < 45; r += 3) {
      canvas.drawCircle(center, r, ring);
    }
    canvas.drawCircle(center, 15, Paint()..color = const Color(0xffff9744));
  }

  @override
  bool shouldRepaint(_RecordPainter oldDelegate) => false;
}

class _ChartLine extends CustomPainter {
  const _ChartLine(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height * .45;
    final path = Path()
      ..moveTo(w * .15, h)
      ..lineTo(w * .36, h * .55)
      ..lineTo(w * .48, h * .69)
      ..lineTo(w * .64, h * .22)
      ..lineTo(w * .81, h * .35)
      ..lineTo(w, h * .11);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeJoin = StrokeJoin.round
        ..shader = LinearGradient(
          colors: [color.withValues(alpha: 0), color],
        ).createShader(Offset.zero & size),
    );
    canvas.drawCircle(Offset(w * .64, h * .22), 5, Paint()..color = color);
    canvas.drawCircle(
      Offset(w * .64, h * .22),
      2.5,
      Paint()..color = CupertinoColors.white.withValues(alpha: color.a),
    );
  }

  @override
  bool shouldRepaint(_ChartLine oldDelegate) => oldDelegate.color != color;
}
