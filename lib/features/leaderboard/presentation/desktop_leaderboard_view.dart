import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/music_source/platform/music_platform.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/platform_colors.dart';
import '../../../core/widgets/artwork_image.dart';
import '../../../core/widgets/desktop_song_context_menu.dart';
import '../../../core/widgets/favorite_button.dart';
import '../../../core/widgets/koyze_icon.dart';
import '../../../core/widgets/koyze_song_tile.dart'
    show formatSongDuration, watchIsCurrentSong;
import '../../../core/widgets/platform_icon.dart';
import '../../../core/widgets/song_artwork.dart';
import '../../../l10n/app_strings.dart';
import '../../player/domain/music_item.dart';
import '../../player/presentation/player_provider.dart';
import 'leaderboard_provider.dart';

/// 桌面端排行榜专属视图（方案 A · 焦点杂志风 Bento + 封面方卡墙）：
/// - 顶部：平台切换胶囊行 + 右侧「榜单管理」入口
/// - 首屏「精选主榜」：1 张大主卡（左侧封面海报 + 右侧 Top 5 可直接点播）+ 2 张副主卡（叠层封面 + Top 3）
/// - 下方「更多榜单」：自适应 2–5 列专辑封面方卡墙（按视口懒加载，悬停浮现播放键）
class DesktopLeaderboardView extends ConsumerWidget {
  const DesktopLeaderboardView({
    super.key,
    required this.platforms,
    required this.selectedPlatform,
    required this.counts,
    required this.names,
    required this.icons,
    required this.fullNames,
    required this.charts,
    required this.bottomInset,
    required this.onSelectPlatform,
    required this.onOpenCategory,
    required this.onPlayCategory,
    required this.onOpenSettings,
  });

  final List<String> platforms;
  final String? selectedPlatform;
  final Map<String, int> counts;
  final Map<String, String> names;
  final Map<String, String> icons;
  final Map<String, String> fullNames;
  final List<LeaderboardCategory> charts;
  final double bottomInset;
  final ValueChanged<String> onSelectPlatform;
  final ValueChanged<LeaderboardCategory> onOpenCategory;
  final ValueChanged<LeaderboardCategory> onPlayCategory;
  final VoidCallback onOpenSettings;

  static const _chartAccents = <Color>[
    Color(0xFF10B981),
    Color(0xFFF43F5E),
    Color(0xFF3B82F6),
    Color(0xFF8B5CF6),
    Color(0xFFEC4899),
    Color(0xFF06B6D4),
    Color(0xFFF59E0B),
    Color(0xFF6366F1),
    Color(0xFF14B8A6),
    Color(0xFFD97706),
  ];

  static Color _accentForChart(LeaderboardCategory chart, int index) {
    final seed = chart.id.codeUnits.fold<int>(index * 7, (a, b) => a * 31 + b);
    return _chartAccents[seed.abs() % _chartAccents.length];
  }

  static (Color, Color) _gradientForChart(LeaderboardCategory chart, int index) {
    final base = _accentForChart(chart, index);
    final hsl = HSLColor.fromColor(base);
    final dark = hsl
        .withLightness((hsl.lightness * 0.34).clamp(0.10, 0.22))
        .withSaturation((hsl.saturation * 0.92).clamp(0.35, 0.85))
        .toColor();
    return (base, dark);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final heroes = charts.take(3).toList(growable: false);
    final rest = charts.length > 3
        ? charts.sublist(3)
        : const <LeaderboardCategory>[];

    return Container(
      color: AppColors.scaffold(context),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxW = constraints.maxWidth;
          final hPad = maxW >= 1040 ? 32.0 : (maxW >= 680 ? 24.0 : 16.0);
          final gridCols = maxW >= 1100
              ? 5
              : (maxW >= 840 ? 4 : (maxW >= 580 ? 3 : 2));

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 顶部固定工具栏：平台胶囊 + 榜单管理
              Container(
                decoration: BoxDecoration(
                  color: AppColors.scaffold(context),
                  border: Border(
                    bottom: BorderSide(
                      color: AppColors.hairline(context).withValues(alpha: 0.7),
                      width: 0.6,
                    ),
                  ),
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1320),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(hPad, 14, hPad, 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: platforms.isNotEmpty
                                ? ScrollConfiguration(
                                    behavior: ScrollConfiguration.of(
                                      context,
                                    ).copyWith(scrollbars: false),
                                    child: SingleChildScrollView(
                                      scrollDirection: Axis.horizontal,
                                      child: Row(
                                        children: [
                                          for (var i = 0; i < platforms.length; i++) ...[
                                            if (i > 0) const SizedBox(width: 8),
                                            _DesktopPlatformPill(
                                              platform: platforms[i],
                                              label:
                                                  names[platforms[i]] ??
                                                  fullNames[platforms[i]] ??
                                                  platforms[i].toUpperCase(),
                                              iconUrl: icons[platforms[i]],
                                              count: counts[platforms[i]] ?? 0,
                                              selected:
                                                  platforms[i] ==
                                                  selectedPlatform,
                                              onTap: () => onSelectPlatform(
                                                platforms[i],
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  )
                                : Text(
                                    s.charts,
                                    style: TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.onScaffold(context),
                                    ),
                                  ),
                          ),
                          const SizedBox(width: 12),
                          _SettingsManagePill(
                            label: s.chartSettingsShort,
                            onTap: onOpenSettings,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              // 内容区（Bento 精选主榜 + 懒加载方卡封面墙）
              Expanded(
                child: charts.isEmpty
                    ? Center(
                        child: Text(
                          s.noChartData,
                          style: TextStyle(
                            fontSize: 13,
                            color: AppColors.mutedText(context),
                          ),
                        ),
                      )
                    : ScrollConfiguration(
                        behavior: ScrollConfiguration.of(
                          context,
                        ).copyWith(scrollbars: false),
                        child: CustomScrollView(
                          // ignore: deprecated_member_use
                          cacheExtent: 480,
                          slivers: [
                            // 首屏精选主榜 Bento
                            if (heroes.isNotEmpty)
                              SliverToBoxAdapter(
                                child: Center(
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 1320,
                                    ),
                                    child: Padding(
                                      padding: EdgeInsets.fromLTRB(
                                        hPad,
                                        20,
                                        hPad,
                                        rest.isNotEmpty ? 28 : 16,
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          Row(
                                            children: [
                                              Text(
                                                '精选主榜',
                                                style: TextStyle(
                                                  fontSize: 16.5,
                                                  fontWeight: FontWeight.w800,
                                                  letterSpacing: -0.3,
                                                  color: AppColors.onScaffold(
                                                    context,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 10),
                                              Text(
                                                '点曲目直接试听 · 点榜头查看完整榜单',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: AppColors.mutedText(
                                                    context,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 14),
                                          _HeroBentoSection(
                                            heroes: heroes,
                                            availableWidth:
                                                (maxW.clamp(0.0, 1320.0) -
                                                        hPad * 2)
                                                    .clamp(0.0, 1320.0),
                                            onOpen: onOpenCategory,
                                            onPlay: onPlayCategory,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),

                            // 下方更多榜单标题
                            if (rest.isNotEmpty)
                              SliverToBoxAdapter(
                                child: Center(
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 1320,
                                    ),
                                    child: Padding(
                                      padding: EdgeInsets.fromLTRB(
                                        hPad,
                                        0,
                                        hPad,
                                        14,
                                      ),
                                      child: Row(
                                        children: [
                                          Text(
                                            '更多榜单',
                                            style: TextStyle(
                                              fontSize: 16.5,
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: -0.3,
                                              color: AppColors.onScaffold(
                                                context,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: AppColors.fill(context),
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                            ),
                                            child: Text(
                                              '${rest.length} 个',
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w600,
                                                fontFeatures: AppText.tabular,
                                                color: AppColors.mutedText(
                                                  context,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),

                            // 懒加载专辑封面方卡墙
                            if (rest.isNotEmpty)
                              SliverPadding(
                                padding: EdgeInsets.symmetric(
                                  horizontal:
                                      ((maxW - 1320) / 2).clamp(0.0, 4000.0) +
                                      hPad,
                                ),
                                sliver: SliverGrid.builder(
                                  gridDelegate:
                                      SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: gridCols,
                                        crossAxisSpacing: 14,
                                        mainAxisSpacing: 16,
                                        childAspectRatio: 0.75,
                                      ),
                                  itemCount: rest.length,
                                  itemBuilder: (context, index) {
                                    final chart = rest[index];
                                    return _PosterChartCard(
                                      category: chart,
                                      colorIndex: index + 3,
                                      onOpen: () => onOpenCategory(chart),
                                      onPlay: () => onPlayCategory(chart),
                                    );
                                  },
                                ),
                              ),

                            SliverToBoxAdapter(
                              child: SizedBox(height: 28 + bottomInset),
                            ),
                          ],
                        ),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _DesktopPlatformPill extends StatefulWidget {
  const _DesktopPlatformPill({
    required this.platform,
    required this.label,
    required this.iconUrl,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String platform;
  final String label;
  final String? iconUrl;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_DesktopPlatformPill> createState() => _DesktopPlatformPillState();
}

class _DesktopPlatformPillState extends State<_DesktopPlatformPill> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final brand = platformBrandColor(context, widget.platform);
    final hue = platformBrandHue(widget.platform);
    final isDark = AppColors.isDark(context);
    final bg = widget.selected
        ? hue.withValues(alpha: isDark ? 0.22 : 0.14)
        : (_hover ? AppColors.fill(context) : AppColors.card(context));
    final border = widget.selected
        ? hue.withValues(alpha: isDark ? 0.55 : 0.45)
        : AppColors.hairline(context).withValues(alpha: 0.8);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 13),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: border, width: 0.9),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PlatformIcon(
                url: widget.iconUrl ?? '',
                size: 17,
                fallback: Container(
                  width: 17,
                  height: 17,
                  decoration: BoxDecoration(
                    color: hue.withValues(alpha: 0.22),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: hue,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 7),
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: widget.selected
                      ? FontWeight.w700
                      : FontWeight.w500,
                  color: widget.selected
                      ? brand
                      : AppColors.onScaffold(context),
                ),
              ),
              if (widget.count > 0) ...[
                const SizedBox(width: 6),
                Text(
                  '${widget.count}',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    fontFeatures: AppText.tabular,
                    color: widget.selected
                        ? brand.withValues(alpha: 0.82)
                        : AppColors.mutedText(context),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingsManagePill extends StatefulWidget {
  const _SettingsManagePill({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  State<_SettingsManagePill> createState() => _SettingsManagePillState();
}

class _SettingsManagePillState extends State<_SettingsManagePill> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: _hover ? AppColors.fill(context) : AppColors.card(context),
            borderRadius: BorderRadius.circular(17),
            border: Border.all(
              color: _hover
                  ? accent.withValues(alpha: 0.5)
                  : AppColors.hairline(context).withValues(alpha: 0.85),
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              KoyzeIcon(
                CupertinoIcons.slider_horizontal_3,
                size: 14,
                color: _hover ? accent : AppColors.secondaryText(context),
              ),
              const SizedBox(width: 6),
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: _hover ? accent : AppColors.onScaffold(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HeroBentoSection extends StatelessWidget {
  const _HeroBentoSection({
    required this.heroes,
    required this.availableWidth,
    required this.onOpen,
    required this.onPlay,
  });

  final List<LeaderboardCategory> heroes;
  final double availableWidth;
  final ValueChanged<LeaderboardCategory> onOpen;
  final ValueChanged<LeaderboardCategory> onPlay;

  @override
  Widget build(BuildContext context) {
    final boss = heroes.first;
    final subs = heroes.length > 1
        ? heroes.sublist(1)
        : const <LeaderboardCategory>[];

    if (subs.isEmpty) {
      final card = _BossHeroChartCard(
        category: boss,
        colorIndex: 0,
        compactPoster: availableWidth < 560,
        showAlbum: availableWidth >= 680,
        onOpen: () => onOpen(boss),
        onPlay: () => onPlay(boss),
      );
      return availableWidth < 560 ? card : IntrinsicHeight(child: card);
    }

    // 宽屏：左 7 列大主卡 + 右 5 列两张上下堆叠副卡（非对称杂志 Bento）
    if (availableWidth >= 880) {
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              flex: 7,
              child: _BossHeroChartCard(
                category: boss,
                colorIndex: 0,
                compactPoster: false,
                showAlbum: availableWidth >= 940,
                onOpen: () => onOpen(boss),
                onPlay: () => onPlay(boss),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              flex: 5,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < subs.length; i++) ...[
                    if (i > 0) const SizedBox(height: 14),
                    Expanded(
                      child: _SubHeroChartCard(
                        category: subs[i],
                        colorIndex: i + 1,
                        onOpen: () => onOpen(subs[i]),
                        onPlay: () => onPlay(subs[i]),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    }

    // 中屏：上方全宽大主卡 + 下方两张并排副卡
    final bossCard = _BossHeroChartCard(
      category: boss,
      colorIndex: 0,
      compactPoster: availableWidth < 560,
      showAlbum: availableWidth >= 680,
      onOpen: () => onOpen(boss),
      onPlay: () => onPlay(boss),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (availableWidth < 560) bossCard else IntrinsicHeight(child: bossCard),
        const SizedBox(height: 14),
        if (availableWidth >= 560 && subs.length == 2)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _SubHeroChartCard(
                  category: subs[0],
                  colorIndex: 1,
                  onOpen: () => onOpen(subs[0]),
                  onPlay: () => onPlay(subs[0]),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: _SubHeroChartCard(
                  category: subs[1],
                  colorIndex: 2,
                  onOpen: () => onOpen(subs[1]),
                  onPlay: () => onPlay(subs[1]),
                ),
              ),
            ],
          )
        else
          for (var i = 0; i < subs.length; i++) ...[
            if (i > 0) const SizedBox(height: 14),
            _SubHeroChartCard(
              category: subs[i],
              colorIndex: i + 1,
              onOpen: () => onOpen(subs[i]),
              onPlay: () => onPlay(subs[i]),
            ),
          ],
      ],
    );
  }
}

/// 方案 A 主卡（Boss Card）：左侧彩色封面海报 + 右侧 Top 5 实时曲目行。
class _BossHeroChartCard extends ConsumerStatefulWidget {
  const _BossHeroChartCard({
    required this.category,
    required this.colorIndex,
    required this.compactPoster,
    required this.showAlbum,
    required this.onOpen,
    required this.onPlay,
  });

  final LeaderboardCategory category;
  final int colorIndex;
  final bool compactPoster;
  final bool showAlbum;
  final VoidCallback onOpen;
  final VoidCallback onPlay;

  @override
  ConsumerState<_BossHeroChartCard> createState() => _BossHeroChartCardState();
}

class _BossHeroChartCardState extends ConsumerState<_BossHeroChartCard> {
  bool _hoverPoster = false;
  bool _hoverPlay = false;

  @override
  Widget build(BuildContext context) {
    final category = widget.category;
    final songsAsync = ref.watch(leaderboardSongsProvider(category.id));
    final allSongs = songsAsync.valueOrNull ?? const <MusicItem>[];
    final topSongs = allSongs.take(6).toList(growable: false);
    final leadSong = topSongs.isNotEmpty ? topSongs.first : null;
    final (gradStart, gradEnd) = DesktopLeaderboardView._gradientForChart(
      category,
      widget.colorIndex,
    );
    final accent = gradStart;

    final playerService = ref.read(playerServiceProvider);
    final isNowPlayingChart = ref.watch(
      currentMusicProvider.select(
        (music) =>
            music != null && playerService.nowPlayingLeaderboardId == category.id,
      ),
    );

    final posterPanel = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hoverPoster = true),
      onExit: (_) => setState(() => _hoverPoster = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onOpen,
        child: SizedBox(
          width: widget.compactPoster ? double.infinity : 224,
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              // 底层封面/渐变浸染背景
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [gradStart, gradEnd],
                    ),
                  ),
                ),
              ),
              if (leadSong != null ||
                  (category.coverUrl != null && category.coverUrl!.isNotEmpty))
                Positioned.fill(
                  child: Opacity(
                    opacity: _hoverPoster ? 0.34 : 0.24,
                    child: leadSong != null
                        ? SongArtwork(
                            leadSong,
                            fit: BoxFit.cover,
                            deferDuringEntrance: false,
                            placeholder: const SizedBox.shrink(),
                          )
                        : ArtworkImage(
                            category.coverUrl!,
                            fit: BoxFit.cover,
                            deferDuringEntrance: false,
                            placeholder: const SizedBox.shrink(),
                            errorBuilder: (_, _, _) => const SizedBox.shrink(),
                          ),
                  ),
                ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        gradStart.withValues(alpha: 0.72),
                        gradEnd.withValues(alpha: 0.92),
                      ],
                    ),
                  ),
                ),
              ),
              // 前景内容：顶部榜标与标题 + 中间唱片扇形封面展示 + 底部操作栏
              Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // 顶部：官方主榜标签 + 榜名
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: CupertinoColors.black.withValues(
                              alpha: 0.26,
                            ),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            allSongs.isNotEmpty
                                ? '官方主榜 · ${allSongs.length} 首'
                                : '官方主榜',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: CupertinoColors.white,
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          category.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            height: 1.18,
                            letterSpacing: -0.4,
                            color: CupertinoColors.white,
                          ),
                        ),
                      ],
                    ),

                    // 中间视觉焦点：Top 3 扇形封面堆叠 + No.1 焦点曲目（非窄屏）
                    if (!widget.compactPoster)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _BossCoverFan(
                              songs: topSongs.take(3).toList(growable: false),
                              fallbackCoverUrl: category.coverUrl,
                              fallbackColor: gradEnd,
                              hovered: _hoverPoster,
                            ),
                            if (leadSong != null) ...[
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                      vertical: 1.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: CupertinoColors.white.withValues(
                                        alpha: 0.22,
                                      ),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: const Text(
                                      'TOP 1',
                                      style: TextStyle(
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.3,
                                        color: CupertinoColors.white,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      leadSong.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: CupertinoColors.white,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              if (leadSong.singer.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  leadSong.singer,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w500,
                                    color: CupertinoColors.white.withValues(
                                      alpha: 0.76,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ],
                        ),
                      )
                    else if (leadSong != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        'No.1 ${leadSong.name} · ${leadSong.singer}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: CupertinoColors.white.withValues(alpha: 0.84),
                        ),
                      ),
                      const SizedBox(height: 14),
                    ] else
                      const SizedBox(height: 14),

                    // 底部：查看全部胶囊 + 悬浮圆形播放键
                    Row(
                      children: [
                        Container(
                          height: 32,
                          padding: const EdgeInsets.symmetric(horizontal: 11),
                          decoration: BoxDecoration(
                            color: CupertinoColors.white.withValues(
                              alpha: _hoverPoster ? 0.24 : 0.16,
                            ),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: CupertinoColors.white.withValues(
                                alpha: 0.22,
                              ),
                              width: 0.7,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text(
                                '完整榜单',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: CupertinoColors.white,
                                ),
                              ),
                              const SizedBox(width: 3),
                              KoyzeIcon(
                                CupertinoIcons.chevron_right,
                                size: 11.5,
                                color: CupertinoColors.white.withValues(
                                  alpha: 0.86,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Spacer(),
                        MouseRegion(
                          cursor: SystemMouseCursors.click,
                          onEnter: (_) => setState(() => _hoverPlay = true),
                          onExit: (_) => setState(() => _hoverPlay = false),
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: widget.onPlay,
                            child: AnimatedScale(
                              scale: _hoverPlay ? 1.08 : 1.0,
                              duration: const Duration(milliseconds: 120),
                              child: Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: isNowPlayingChart
                                      ? AppColors.accentOf(context)
                                      : CupertinoColors.white,
                                  shape: BoxShape.circle,
                                  boxShadow: [
                                    BoxShadow(
                                      color: CupertinoColors.black.withValues(
                                        alpha: _hoverPlay ? 0.32 : 0.22,
                                      ),
                                      blurRadius: _hoverPlay ? 14 : 10,
                                      offset: const Offset(0, 4),
                                    ),
                                  ],
                                ),
                                alignment: Alignment.center,
                                child: KoyzeIcon(
                                  isNowPlayingChart
                                      ? CupertinoIcons.waveform
                                      : CupertinoIcons.play_fill,
                                  size: 16,
                                  color: isNowPlayingChart
                                      ? CupertinoColors.white
                                      : CupertinoColors.black,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final trackPanel = Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: songsAsync.isLoading && topSongs.isEmpty
          ? const SizedBox(
              height: 260,
              child: Center(child: CupertinoActivityIndicator(radius: 10)),
            )
          : topSongs.isEmpty
          ? SizedBox(
              height: 260,
              child: Center(
                child: Text(
                  '暂无曲目',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: AppColors.mutedText(context),
                  ),
                ),
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
                  child: Row(
                    children: [
                      Text(
                        'TOP ${topSongs.length}',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.6,
                          color: accent,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '实时热曲',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: AppColors.mutedText(context),
                        ),
                      ),
                      const Spacer(),
                      MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: widget.onOpen,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '查看完整榜单',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: AppColors.secondaryText(context),
                                ),
                              ),
                              const SizedBox(width: 2),
                              KoyzeIcon(
                                CupertinoIcons.chevron_right,
                                size: 11,
                                color: AppColors.mutedText(context),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                for (var i = 0; i < topSongs.length; i++)
                  _BentoRankSongRow(
                    rank: i + 1,
                    song: topSongs[i],
                    accentColor: accent,
                    showCover: true,
                    showAlbum: widget.showAlbum,
                    onTap: () => unawaited(
                      ref.read(playerServiceProvider).setQueue(
                        allSongs,
                        startIndex: i,
                        manualPlayName: topSongs[i].name,
                        leaderboardId: category.id,
                      ),
                    ),
                    onContextMenu: (pos) => showDesktopSongContextMenu(
                      context: context,
                      ref: ref,
                      globalPosition: pos,
                      song: topSongs[i],
                      onPlay: () => unawaited(
                        ref.read(playerServiceProvider).setQueue(
                          allSongs,
                          startIndex: i,
                          manualPlayName: topSongs[i].name,
                          leaderboardId: category.id,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
    );

    return Container(
      decoration: BoxDecoration(
        color: AppColors.card(context),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: AppColors.hairline(context).withValues(alpha: 0.78),
          width: 0.75,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: widget.compactPoster
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [posterPanel, trackPanel],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                posterPanel,
                Expanded(child: trackPanel),
              ],
            ),
    );
  }
}

/// 主卡海报中部的 Top 3 唱片扇形封面叠层展示，填充视觉焦点并随悬停轻微展开。
class _BossCoverFan extends StatelessWidget {
  const _BossCoverFan({
    required this.songs,
    required this.fallbackCoverUrl,
    required this.fallbackColor,
    required this.hovered,
  });

  final List<MusicItem> songs;
  final String? fallbackCoverUrl;
  final Color fallbackColor;
  final bool hovered;

  Widget _coverCard({
    required double size,
    required double radius,
    required double borderAlpha,
    required double dimAlpha,
    required Widget child,
  }) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: fallbackColor,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: CupertinoColors.white.withValues(alpha: borderAlpha),
          width: 1.0,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x42000000),
            blurRadius: 16,
            offset: Offset(0, 7),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          child,
          if (dimAlpha > 0)
            ColoredBox(
              color: CupertinoColors.black.withValues(alpha: dimAlpha),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (songs.isEmpty) {
      return SizedBox(
        width: 184,
        height: 126,
        child: Align(
          alignment: Alignment.centerLeft,
          child: _coverCard(
            size: 120,
            radius: 12,
            borderAlpha: 0.35,
            dimAlpha: 0,
            child: fallbackCoverUrl != null && fallbackCoverUrl!.isNotEmpty
                ? ArtworkImage(
                    fallbackCoverUrl!,
                    width: 120,
                    height: 120,
                    fit: BoxFit.cover,
                    deferDuringEntrance: false,
                  )
                : Center(
                    child: KoyzeIcon(
                      CupertinoIcons.music_note_2,
                      size: 34,
                      color: CupertinoColors.white.withValues(alpha: 0.45),
                    ),
                  ),
          ),
        ),
      );
    }

    return SizedBox(
      width: 184,
      height: 128,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (songs.length >= 3)
            AnimatedPositioned(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              left: hovered ? 86 : 76,
              top: 22,
              child: Transform.rotate(
                angle: hovered ? 0.115 : 0.085,
                child: _coverCard(
                  size: 86,
                  radius: 10,
                  borderAlpha: 0.24,
                  dimAlpha: 0.24,
                  child: SongArtwork(
                    songs[2],
                    width: 86,
                    height: 86,
                    cacheWidth: 200,
                    deferDuringEntrance: false,
                  ),
                ),
              ),
            ),
          if (songs.length >= 2)
            AnimatedPositioned(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              left: hovered ? 48 : 40,
              top: 13,
              child: Transform.rotate(
                angle: hovered ? 0.06 : 0.042,
                child: _coverCard(
                  size: 102,
                  radius: 11,
                  borderAlpha: 0.34,
                  dimAlpha: 0.12,
                  child: SongArtwork(
                    songs[1],
                    width: 102,
                    height: 102,
                    cacheWidth: 240,
                    deferDuringEntrance: false,
                  ),
                ),
              ),
            ),
          AnimatedPositioned(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            left: 0,
            top: hovered ? 1 : 3,
            child: _coverCard(
              size: 122,
              radius: 12,
              borderAlpha: 0.48,
              dimAlpha: 0,
              child: SongArtwork(
                songs[0],
                width: 122,
                height: 122,
                cacheWidth: 280,
                deferDuringEntrance: false,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 方案 A 副主卡（Sub Hero Card）：顶部色彩渐变头 + 叠层封面 + 底部 Top 3 紧凑名次行。
class _SubHeroChartCard extends ConsumerStatefulWidget {
  const _SubHeroChartCard({
    required this.category,
    required this.colorIndex,
    required this.onOpen,
    required this.onPlay,
  });

  final LeaderboardCategory category;
  final int colorIndex;
  final VoidCallback onOpen;
  final VoidCallback onPlay;

  @override
  ConsumerState<_SubHeroChartCard> createState() => _SubHeroChartCardState();
}

class _SubHeroChartCardState extends ConsumerState<_SubHeroChartCard> {
  bool _hoverHeader = false;
  bool _hoverPlay = false;

  @override
  Widget build(BuildContext context) {
    final category = widget.category;
    final isDark = AppColors.isDark(context);
    final songsAsync = ref.watch(leaderboardSongsProvider(category.id));
    final allSongs = songsAsync.valueOrNull ?? const <MusicItem>[];
    final topSongs = allSongs.take(3).toList(growable: false);
    final leadSong = topSongs.isNotEmpty ? topSongs.first : null;
    final secondSong = topSongs.length > 1 ? topSongs[1] : null;
    final accent = DesktopLeaderboardView._accentForChart(
      category,
      widget.colorIndex,
    );

    final playerService = ref.read(playerServiceProvider);
    final isNowPlayingChart = ref.watch(
      currentMusicProvider.select(
        (music) =>
            music != null && playerService.nowPlayingLeaderboardId == category.id,
      ),
    );

    return Container(
      decoration: BoxDecoration(
        color: AppColors.card(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppColors.hairline(context).withValues(alpha: 0.78),
          width: 0.75,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) => setState(() => _hoverHeader = true),
            onExit: (_) => setState(() => _hoverHeader = false),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onOpen,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 11),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      accent.withValues(
                        alpha: isDark
                            ? (_hoverHeader ? 0.28 : 0.20)
                            : (_hoverHeader ? 0.18 : 0.12),
                      ),
                      accent.withValues(alpha: isDark ? 0.03 : 0.01),
                    ],
                  ),
                ),
                child: Row(
                  children: [
                    _MiniStackedCover(
                      leadSong: leadSong,
                      secondSong: secondSong,
                      fallbackCoverUrl: category.coverUrl,
                      accentColor: accent,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  category.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.25,
                                    color: AppColors.onScaffold(context),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 3),
                              KoyzeIcon(
                                CupertinoIcons.chevron_right,
                                size: 12,
                                color: AppColors.mutedText(context),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            leadSong != null
                                ? 'No.1 ${leadSong.name}'
                                : '实时榜单',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: AppColors.secondaryText(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    MouseRegion(
                      cursor: SystemMouseCursors.click,
                      onEnter: (_) => setState(() => _hoverPlay = true),
                      onExit: (_) => setState(() => _hoverPlay = false),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.onPlay,
                        child: AnimatedScale(
                          scale: _hoverPlay ? 1.08 : 1.0,
                          duration: const Duration(milliseconds: 120),
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: isNowPlayingChart
                                  ? AppColors.accentOf(context)
                                  : accent,
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: accent.withValues(
                                    alpha: _hoverPlay ? 0.45 : 0.25,
                                  ),
                                  blurRadius: _hoverPlay ? 10 : 7,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                            ),
                            alignment: Alignment.center,
                            child: KoyzeIcon(
                              isNowPlayingChart
                                  ? CupertinoIcons.waveform
                                  : CupertinoIcons.play_fill,
                              size: 13,
                              color: CupertinoColors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          SizedBox(
            height: 0.5,
            child: ColoredBox(
              color: AppColors.hairline(context).withValues(alpha: 0.6),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
            child: songsAsync.isLoading && topSongs.isEmpty
                ? const SizedBox(
                    height: 92,
                    child: Center(child: CupertinoActivityIndicator(radius: 9)),
                  )
                : topSongs.isEmpty
                ? SizedBox(
                    height: 92,
                    child: Center(
                      child: Text(
                        '暂无曲目',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.mutedText(context),
                        ),
                      ),
                    ),
                  )
                : Column(
                    children: [
                      for (var i = 0; i < topSongs.length; i++)
                        _BentoRankSongRow(
                          rank: i + 1,
                          song: topSongs[i],
                          accentColor: accent,
                          showCover: false,
                          compact: true,
                          onTap: () => unawaited(
                            ref.read(playerServiceProvider).setQueue(
                              allSongs,
                              startIndex: i,
                              manualPlayName: topSongs[i].name,
                              leaderboardId: category.id,
                            ),
                          ),
                          onContextMenu: (pos) => showDesktopSongContextMenu(
                            context: context,
                            ref: ref,
                            globalPosition: pos,
                            song: topSongs[i],
                            onPlay: () => unawaited(
                              ref.read(playerServiceProvider).setQueue(
                                allSongs,
                                startIndex: i,
                                manualPlayName: topSongs[i].name,
                                leaderboardId: category.id,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _MiniStackedCover extends StatelessWidget {
  const _MiniStackedCover({
    required this.leadSong,
    required this.secondSong,
    required this.fallbackCoverUrl,
    required this.accentColor,
  });

  final MusicItem? leadSong;
  final MusicItem? secondSong;
  final String? fallbackCoverUrl;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    Widget primary;
    if (leadSong != null) {
      primary = SongArtwork(
        leadSong!,
        width: 44,
        height: 44,
        deferDuringEntrance: false,
      );
    } else if (fallbackCoverUrl != null && fallbackCoverUrl!.isNotEmpty) {
      primary = ArtworkImage(
        fallbackCoverUrl!,
        width: 44,
        height: 44,
        fit: BoxFit.cover,
        deferDuringEntrance: false,
      );
    } else {
      primary = Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [accentColor, accentColor.withValues(alpha: 0.45)],
          ),
        ),
        alignment: Alignment.center,
        child: const KoyzeIcon(
          CupertinoIcons.chart_bar_fill,
          size: 18,
          color: CupertinoColors.white,
        ),
      );
    }

    return SizedBox(
      width: 50,
      height: 44,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (secondSong != null)
            Positioned(
              left: 12,
              top: 4,
              child: Opacity(
                opacity: 0.72,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(7),
                  child: SongArtwork(
                    secondSong!,
                    width: 36,
                    height: 36,
                    deferDuringEntrance: false,
                  ),
                ),
              ),
            ),
          Positioned(
            left: 0,
            top: 0,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(9),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x30000000),
                    blurRadius: 7,
                    offset: Offset(2, 3),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: primary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BentoRankSongRow extends ConsumerStatefulWidget {
  const _BentoRankSongRow({
    required this.rank,
    required this.song,
    required this.accentColor,
    required this.onTap,
    required this.onContextMenu,
    this.showCover = false,
    this.showAlbum = false,
    this.compact = false,
  });

  final int rank;
  final MusicItem song;
  final Color accentColor;
  final VoidCallback onTap;
  final ValueChanged<Offset> onContextMenu;
  final bool showCover;
  final bool showAlbum;
  final bool compact;

  @override
  ConsumerState<_BentoRankSongRow> createState() => _BentoRankSongRowState();
}

class _BentoRankSongRowState extends ConsumerState<_BentoRankSongRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final isPlaying = watchIsCurrentSong(ref, widget.song);
    final accent = AppColors.accentOf(context);
    final duration = formatSongDuration(widget.song.effectiveDuration);
    final showFav = _hover || isPlaying;
    final rankColor = switch (widget.rank) {
      1 => widget.accentColor,
      2 || 3 => AppColors.onScaffold(context).withValues(alpha: 0.86),
      _ => AppColors.mutedText(context),
    };

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onSecondaryTapUp: (d) => widget.onContextMenu(d.globalPosition),
        child: Container(
          margin: const EdgeInsets.only(bottom: 1),
          padding: EdgeInsets.symmetric(
            horizontal: 8,
            vertical: widget.compact ? 5 : 6,
          ),
          decoration: BoxDecoration(
            color: isPlaying
                ? accent.withValues(alpha: 0.14)
                : (_hover ? AppColors.fill(context) : const Color(0x00000000)),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 20,
                child: Center(
                  child: isPlaying
                      ? KoyzeIcon(
                          CupertinoIcons.waveform,
                          size: 13,
                          color: accent,
                        )
                      : (_hover
                            ? KoyzeIcon(
                                CupertinoIcons.play_fill,
                                size: 12,
                                color: widget.accentColor,
                              )
                            : Text(
                                '${widget.rank}',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: widget.rank <= 3
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                  fontFeatures: AppText.tabular,
                                  color: rankColor,
                                ),
                              )),
                ),
              ),
              if (widget.showCover) ...[
                const SizedBox(width: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SongArtwork(
                    widget.song,
                    width: 34,
                    height: 34,
                    deferDuringEntrance: false,
                  ),
                ),
              ],
              const SizedBox(width: 9),
              Expanded(
                child: widget.compact
                    ? Row(
                        children: [
                          Expanded(
                            flex: 5,
                            child: Text(
                              widget.song.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: isPlaying
                                    ? accent
                                    : AppColors.onScaffold(context),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            flex: 4,
                            child: Text(
                              widget.song.singer,
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: AppColors.mutedText(context),
                              ),
                            ),
                          ),
                        ],
                      )
                    : Row(
                        children: [
                          Expanded(
                            flex: 5,
                            child: Text(
                              widget.song.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: isPlaying
                                    ? accent
                                    : AppColors.onScaffold(context),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            flex: 3,
                            child: Text(
                              widget.song.singer,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: AppColors.secondaryText(context),
                              ),
                            ),
                          ),
                          if (widget.showAlbum) ...[
                            const SizedBox(width: 12),
                            Expanded(
                              flex: 3,
                              child: Text(
                                widget.song.album.trim().isNotEmpty
                                    ? widget.song.album.trim()
                                    : '—',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppColors.mutedText(context),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
              ),
              const SizedBox(width: 8),
              IgnorePointer(
                ignoring: !showFav,
                child: Opacity(
                  opacity: showFav ? 1.0 : 0.0,
                  child: FavoriteButton(
                    song: widget.song,
                    iconSize: 15,
                    buttonExtent: 24,
                  ),
                ),
              ),
              if (duration.isNotEmpty) ...[
                const SizedBox(width: 6),
                SizedBox(
                  width: 42,
                  child: Text(
                    duration,
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      fontSize: 12,
                      fontFeatures: AppText.tabular,
                      color: AppColors.mutedText(context),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 方案 A 下方「更多榜单」专辑封面方卡。
class _PosterChartCard extends ConsumerStatefulWidget {
  const _PosterChartCard({
    required this.category,
    required this.colorIndex,
    required this.onOpen,
    required this.onPlay,
  });

  final LeaderboardCategory category;
  final int colorIndex;
  final VoidCallback onOpen;
  final VoidCallback onPlay;

  @override
  ConsumerState<_PosterChartCard> createState() => _PosterChartCardState();
}

class _PosterChartCardState extends ConsumerState<_PosterChartCard> {
  bool _hover = false;
  bool _hoverPlay = false;

  @override
  Widget build(BuildContext context) {
    final category = widget.category;
    final songs = ref.watch(leaderboardSongsProvider(category.id)).valueOrNull;
    final leadSong = (songs != null && songs.isNotEmpty) ? songs.first : null;
    final (gradStart, gradEnd) = DesktopLeaderboardView._gradientForChart(
      category,
      widget.colorIndex,
    );
    final accent = AppColors.accentOf(context);
    final playerService = ref.read(playerServiceProvider);
    final isNowPlayingChart = ref.watch(
      currentMusicProvider.select(
        (music) =>
            music != null && playerService.nowPlayingLeaderboardId == category.id,
      ),
    );

    final fallbackCover = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [gradStart, gradEnd],
        ),
      ),
      child: Center(
        child: KoyzeIcon(
          CupertinoIcons.chart_bar_fill,
          size: 36,
          color: CupertinoColors.white.withValues(alpha: 0.55),
        ),
      ),
    );

    final Widget coverContent;
    if (leadSong != null) {
      coverContent = SongArtwork(
        leadSong,
        fit: BoxFit.cover,
        deferDuringEntrance: false,
        placeholder: fallbackCover,
      );
    } else if (category.coverUrl != null && category.coverUrl!.isNotEmpty) {
      coverContent = ArtworkImage(
        category.coverUrl!,
        fit: BoxFit.cover,
        deferDuringEntrance: false,
        placeholder: fallbackCover,
        errorBuilder: (_, _, _) => fallbackCover,
      );
    } else {
      coverContent = fallbackCover;
    }

    final showPlay = _hover || isNowPlayingChart;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onOpen,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: AppColors.card(context),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: _hover
                  ? gradStart.withValues(alpha: 0.55)
                  : AppColors.hairline(context).withValues(alpha: 0.75),
              width: 0.8,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1:1 封面海报区（纯净封面 + 右下角悬停浮现播放键，不再与下方标题重复压字）
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      AnimatedScale(
                        scale: _hover ? 1.04 : 1.0,
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        child: coverContent,
                      ),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: const [0.0, 0.58, 1.0],
                            colors: [
                              CupertinoColors.black.withValues(alpha: 0.04),
                              CupertinoColors.black.withValues(alpha: 0.0),
                              CupertinoColors.black.withValues(alpha: 0.34),
                            ],
                          ),
                        ),
                      ),
                      // 右下角悬停浮现的圆形播放键
                      Positioned(
                        right: 9,
                        bottom: 9,
                        child: IgnorePointer(
                          ignoring: !showPlay,
                          child: AnimatedOpacity(
                            opacity: showPlay ? 1.0 : 0.0,
                            duration: const Duration(milliseconds: 140),
                            child: AnimatedScale(
                              scale: showPlay
                                  ? (_hoverPlay ? 1.08 : 1.0)
                                  : 0.88,
                              duration: const Duration(milliseconds: 150),
                              child: MouseRegion(
                                cursor: SystemMouseCursors.click,
                                onEnter: (_) =>
                                    setState(() => _hoverPlay = true),
                                onExit: (_) =>
                                    setState(() => _hoverPlay = false),
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: widget.onPlay,
                                  child: Container(
                                    width: 34,
                                    height: 34,
                                    decoration: BoxDecoration(
                                      color: isNowPlayingChart
                                          ? accent
                                          : CupertinoColors.white,
                                      shape: BoxShape.circle,
                                      boxShadow: const [
                                        BoxShadow(
                                          color: Color(0x44000000),
                                          blurRadius: 10,
                                          offset: Offset(0, 3),
                                        ),
                                      ],
                                    ),
                                    alignment: Alignment.center,
                                    child: KoyzeIcon(
                                      isNowPlayingChart
                                          ? CupertinoIcons.waveform
                                          : CupertinoIcons.play_fill,
                                      size: 14,
                                      color: isNowPlayingChart
                                          ? CupertinoColors.white
                                          : CupertinoColors.black,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                category.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.15,
                  color: _hover ? accent : AppColors.onScaffold(context),
                ),
              ),
              const SizedBox(height: 3),
              Text(
                leadSong != null
                    ? '1. ${leadSong.name} · ${leadSong.singer}'
                    : '点击查看全部上榜歌曲',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  color: AppColors.mutedText(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
