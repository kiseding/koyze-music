import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:koyze/core/music_source/platform/music_platform.dart';
import 'package:koyze/core/theme/app_colors.dart';
import 'package:koyze/core/theme/platform_colors.dart';
import 'package:koyze/features/leaderboard/presentation/leaderboard_provider.dart';
import '../../../l10n/app_strings.dart';
import '../../../core/widgets/cupertino_kit.dart';
import '../../../core/widgets/desktop_subpage_kit.dart';
import '../../../core/widgets/fx_switch.dart';
import '../../../core/widgets/gradient_bar_backgrounds.dart';
import '../../../core/widgets/koyze_page_app_bar.dart';
import '../../../core/widgets/koyze_sheet.dart';
import '../../../core/widgets/loading_widget.dart';
import '../../../core/widgets/pressable.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../core/widgets/tv_focusable.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
/// 打开榜单设置弹窗。
///
/// 设置项按平台分页，一次只铺一个平台，四十多个榜不会挤成一条长列表。
/// 高度给到屏高的 0.76：一屏能看到六七个榜，又不会把榜单页整个盖住。
bool _leaderboardSettingsSheetOpen = false;

Future<void> showLeaderboardSettingsSheet(BuildContext context) {
  if (_leaderboardSettingsSheetOpen) return Future<void>.value();
  _leaderboardSettingsSheetOpen = true;
  final media = MediaQuery.sizeOf(context);
  final maxHeight = koyzeSheetMaxHeight(context);
  // 上下都夹一次：矮屏不至于只剩两行，平板不至于变成一张空桌面。
  final desired = math.max(460.0, math.min(680.0, media.height * 0.76));
  return showKoyzeSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => SizedBox(
      height: math.min(desired, maxHeight - 12),
      child: const LeaderboardSettingsSheet(),
    ),
  ).whenComplete(() => _leaderboardSettingsSheetOpen = false);
}

/// 榜单设置弹窗：标题 + 平台分页 + 该平台的榜单开关。
class LeaderboardSettingsSheet extends ConsumerWidget {
  const LeaderboardSettingsSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final categories =
        ref.watch(leaderboardCategoriesProvider).valueOrNull ??
        const <LeaderboardCategory>[];
    final data = _LeaderboardSettingsData.from(
      categories,
      ref.watch(leaderboardLayoutProvider),
    );
    return Column(
      children: [
        KoyzeSheetTitle(
          title: S.of(context).chartSettings,
          // 副标题跟着「全部显示」与关闭键抢宽度，用短句而不是
          // 「共 N 个榜单，已显示 M 个」：手机上后者会被截成省略号。
          subtitle: data.totalCharts == 0
              ? null
              : S
                    .of(context)
                    .chartVisibilityRatio(data.visibleCharts, data.totalCharts),
          onClose: () => Navigator.pop(context),
          closeTooltip: S.of(context).close,
          action: _RestoreAllButton(
            onPressed: () =>
                ref.read(leaderboardLayoutProvider.notifier).restoreAll(),
          ),
        ),
        const Expanded(child: LeaderboardSettingsView()),
      ],
    );
  }
}

/// 榜单设置正文：平台分页 + 平台总开关 + 榜单列表。
///
/// 弹窗与独立页面共用这一块，两者只是外壳不同；分成两套实现的话，
/// 同一个开关在弹窗里和页面里的行为迟早会分叉。
class LeaderboardSettingsView extends ConsumerStatefulWidget {
  const LeaderboardSettingsView({super.key, this.scrollUnderAppBar = false});

  /// 独立页的滚动视口延伸到标题栏背后，弹窗则只滚动榜单。
  final bool scrollUnderAppBar;

  @override
  ConsumerState<LeaderboardSettingsView> createState() =>
      _LeaderboardSettingsViewState();
}

class _LeaderboardSettingsViewState
    extends ConsumerState<LeaderboardSettingsView> {
  static const _panelPadding = EdgeInsets.fromLTRB(16, 0, 16, 16);
  static const _pageTopGap = 4.0;

  /// 当前查看的平台。为空时落到第一个平台——布局数据是异步加载的，
  /// 首帧还拿不到平台列表，不能把默认值写死在初始化里。
  String? _platform;

  @override
  Widget build(BuildContext context) {
    final categoriesAsync = ref.watch(leaderboardCategoriesProvider);
    final categories =
        categoriesAsync.valueOrNull ?? const <LeaderboardCategory>[];
    final layout = ref.watch(leaderboardLayoutProvider);
    final data = _LeaderboardSettingsData.from(categories, layout);
    final names = ref.watch(platformDisplayNamesProvider);

    if (categories.isEmpty) {
      final Widget status;
      if (categoriesAsync.isLoading && !categoriesAsync.hasError) {
        status = SizedBox(
          width: 24,
          height: 24,
          child: AppLoadingIndicator(
            strokeWidth: 2,
            valueColor: AlwaysStoppedAnimation<Color>(
              AppColors.accentOf(context),
            ),
          ),
        );
      } else {
        status = Text(
          categoriesAsync.hasError
              ? S.of(context).loadSongsFailed
              : S.of(context).noChartData,
          style: TextStyle(color: AppColors.mutedText(context)),
        );
      }
      final emptyState = Center(child: status);
      return widget.scrollUnderAppBar
          ? KoyzeAppBarBody(extra: _pageTopGap, child: emptyState)
          : emptyState;
    }

    final selected = data.platforms.contains(_platform)
        ? _platform!
        : data.platforms.first;
    final tabs = Padding(
      padding: EdgeInsets.only(
        top: 2 + (widget.scrollUnderAppBar ? _pageTopGap : 0),
        bottom: 10,
      ),
      child: _PlatformTabs(
        data: data,
        names: names,
        selected: selected,
        onSelect: (platform) => setState(() => _platform = platform),
      ),
    );
    final panel = _buildPlatformPanel(context, data, selected, names);

    if (widget.scrollUnderAppBar) {
      return CustomScrollView(
        semanticChildCount: panel.estimatedChildCount,
        slivers: [
          PinnedHeaderSliver(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // 顶栏空间留在滚动视口内，只给平台标签铺底色。
                SizedBox(height: koyzeAppBarExtent(context)),
                ColoredBox(
                  color: AppColors.scaffold(context),
                  child: tabs,
                ),
              ],
            ),
          ),
          SliverPadding(
            padding: _panelPadding,
            sliver: SliverList(delegate: panel),
          ),
        ],
      );
    }

    return Column(
      children: [
        tabs,
        Expanded(
          child: ListView.custom(
            padding: _panelPadding,
            childrenDelegate: panel,
            semanticChildCount: panel.estimatedChildCount,
          ),
        ),
      ],
    );
  }

  SliverChildListDelegate _buildPlatformPanel(
    BuildContext context,
    _LeaderboardSettingsData data,
    String platform,
    Map<String, String> names,
  ) {
    final charts = data.grouped[platform] ?? const <LeaderboardCategory>[];
    final platformHidden = data.isPlatformHidden(platform);
    final color = platformBrandColor(context, platform);
    final visible = charts
        .where((chart) => !data.isChartHidden(chart.id))
        .length;
    final notifier = ref.read(leaderboardLayoutProvider.notifier);
    final muted = AppColors.mutedText(context);

    return SliverChildListDelegate([
      Container(
        padding: const EdgeInsets.fromLTRB(13, 11, 10, 11),
        decoration: BoxDecoration(
          color: AppColors.fill(context),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.cardBorder(context), width: 0.6),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.13),
                borderRadius: BorderRadius.circular(12),
              ),
              child: KoyzeIcon(CupertinoIcons.music_albums_fill, color: color, size: 20),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    names[platform] ?? platform,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                      color: AppColors.onScaffold(context),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    S.of(context).chartVisibilityRatio(visible, charts.length),
                    style: TextStyle(fontSize: 11.5, height: 1.2, color: muted),
                  ),
                ],
              ),
            ),
            FxSwitch(
              value: !platformHidden,
              accent: color,
              onChanged: (enabled) =>
                  notifier.setPlatformVisible(platform, enabled),
            ),
          ],
        ),
      ),
      if (platformHidden) ...[
        const SizedBox(height: 9),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              KoyzeIcon(CupertinoIcons.eye_slash_fill, size: 14, color: muted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  S
                      .of(context)
                      .hiddenUntil(names[platform] ?? platform),
                  style: TextStyle(fontSize: 11.5, color: muted),
                ),
              ),
            ],
          ),
        ),
      ],
      const SizedBox(height: 10),
      // 平台关掉时列表变成只读预览：还能看见里面有哪些榜，但点不动。
      // 直接整块隐藏会让用户以为榜单被删了。
      AnimatedOpacity(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        opacity: platformHidden ? 0.4 : 1,
        child: IgnorePointer(
          ignoring: platformHidden,
          child: Container(
            decoration: BoxDecoration(
              color: AppColors.fill(context),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: AppColors.cardBorder(context),
                width: 0.6,
              ),
            ),
            child: Column(
              children: [
                for (var index = 0; index < charts.length; index++) ...[
                  _CategoryVisibilityTile(
                    category: charts[index],
                    color: color,
                    visible: !data.isChartHidden(charts[index].id),
                    onChanged: (visible) {
                      if (visible) {
                        notifier.restoreItem('category:${charts[index].id}');
                      } else {
                        notifier.hideCategory(charts[index].id);
                      }
                    },
                  ),
                  if (index < charts.length - 1)
                    CupertinoDivider(
                      height: 1,
                      indent: 46,
                      endIndent: 14,
                      color: AppColors.cardBorder(context),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
      const SizedBox(height: 12),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            KoyzeIcon(CupertinoIcons.info_circle, size: 14, color: muted),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                S.of(context).chartSettingsHint,
                style: TextStyle(fontSize: 11.5, height: 1.35, color: muted),
              ),
            ),
          ],
        ),
      ),
    ]);
  }
}

/// 平台分页。横向滚动而不是等分：平台数量随音源增减，等分会在加到第五个
/// 平台时把每个名字都挤成省略号。
class _PlatformTabs extends StatelessWidget {
  const _PlatformTabs({
    required this.data,
    required this.names,
    required this.selected,
    required this.onSelect,
  });

  final _LeaderboardSettingsData data;
  final Map<String, String> names;
  final String selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 38,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: data.platforms.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final platform = data.platforms[index];
          final active = platform == selected;
          final hidden = data.isPlatformHidden(platform);
          final color = platformBrandColor(context, platform);
          final isDark = AppColors.isDark(context);
    return TvFocusable(
      key: ValueKey('settings-platform-tab-$platform'),
      semanticLabel: names[platform] ?? platform,
      selected: active,
      borderRadius: BorderRadius.circular(13),
      onTap: () => onSelect(platform),
      child: Pressable(
        borderRadius: BorderRadius.circular(13),
        selected: active,
        onTap: () => onSelect(platform),
        child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              padding: const EdgeInsets.symmetric(horizontal: 13),
              decoration: BoxDecoration(
                color: active
                    ? color.withValues(alpha: isDark ? 0.20 : 0.11)
                    : AppColors.fill(context),
                borderRadius: BorderRadius.circular(13),
                border: Border.all(
                  color: active
                      ? color.withValues(alpha: 0.45)
                      : const Color(0x00000000),
                  width: 1,
                ),
              ),
              child: Row(
                children: [
                  Text(
                    names[platform] ?? platform,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.1,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: active ? color : AppColors.secondaryText(context),
                    ),
                  ),
                  if (hidden) ...[
                    const SizedBox(width: 4),
                    KoyzeIcon(
                      CupertinoIcons.eye_slash_fill,
                      size: 12,
                      color: AppColors.mutedText(context),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
        },
      ),
    );
  }
}

/// 单条榜单的显隐开关。
///
/// 左侧是自绘的勾选方块，右侧只留一个眼睛：Material 的 Checkbox 在玻璃底
/// 上自带一圈灰色圆角，和这里的圆角卡片不是一个语言。
class _CategoryVisibilityTile extends StatelessWidget {
  const _CategoryVisibilityTile({
    required this.category,
    required this.color,
    required this.visible,
    required this.onChanged,
  });

  final LeaderboardCategory category;
  final Color color;
  final bool visible;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final onColor = AppColors.onScaffold(context);
    final muted = AppColors.mutedText(context);
    final tile = Pressable(
      borderRadius: BorderRadius.circular(12),
      onTap: () => onChanged(!visible),
      semanticLabel: category.name,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
        child: Row(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                color: visible ? color : const Color(0x00000000),
                borderRadius: BorderRadius.circular(7),
                border: Border.all(
                  color: visible ? color : muted.withValues(alpha: 0.45),
                  width: 1.2,
                ),
              ),
              child: visible
                  ? const KoyzeIcon(
                      CupertinoIcons.checkmark,
                      color: CupertinoColors.white,
                      size: 14,
                    )
                  : null,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                category.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.25,
                  fontWeight: visible ? FontWeight.w600 : FontWeight.w400,
                  color: visible ? onColor : muted,
                ),
              ),
            ),
            const SizedBox(width: 8),
            KoyzeIcon(
              visible ? CupertinoIcons.eye_fill : CupertinoIcons.eye_slash_fill,
              size: 16,
              color: visible ? color : muted.withValues(alpha: 0.7),
            ),
          ],
        ),
      ),
    );
    if (!DesktopShellScope.isDesktopOf(context)) return tile;
    return TvFocusable(
      semanticLabel: category.name,
      selected: visible,
      borderRadius: BorderRadius.circular(12),
      onTap: () => onChanged(!visible),
      child: tile,
    );
  }
}

/// 标题行右侧的「全部显示」。做成胶囊而不是文字按钮：
/// 它在标题行里是次要动作，但不该小到看不见。
class _RestoreAllButton extends StatelessWidget {
  const _RestoreAllButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    return CupertinoButton(
      onPressed: onPressed,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      minimumSize: Size.zero,
      color: accent.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(999),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          KoyzeIcon(CupertinoIcons.checkmark_alt, size: 15, color: accent),
          const SizedBox(width: 4),
          Text(
            S.of(context).showAll,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: accent,
            ),
          ),
        ],
      ),
    );
  }
}

/// 设置页要用到的分组结果与统计，避免弹窗标题和正文各算一遍。
class _LeaderboardSettingsData {
  const _LeaderboardSettingsData({
    required this.platforms,
    required this.grouped,
    required this.hiddenByKey,
    required this.visibleCharts,
    required this.totalCharts,
  });

  factory _LeaderboardSettingsData.from(
    List<LeaderboardCategory> categories,
    List<LeaderboardLayoutItem> layout,
  ) {
    final grouped = <String, List<LeaderboardCategory>>{};
    for (final category in categories) {
      grouped.putIfAbsent(category.platform ?? 'other', () => []).add(category);
    }
    // 布局顺序优先，其余平台追加在末尾——和榜单页的分段顺序保持一致。
    final platforms = <String>[
      ...layout
          .where((item) => item.isPlatform)
          .map((item) => item.platformId!)
          .where(grouped.containsKey),
      ...grouped.keys.where(
        (key) =>
            !layout.any((item) => item.isPlatform && item.platformId == key),
      ),
    ];
    final hiddenByKey = <String, bool>{
      for (final item in layout) item.key: item.hidden,
    };
    var total = 0;
    var visible = 0;
    for (final platform in platforms) {
      for (final category in grouped[platform]!) {
        total++;
        if (!(hiddenByKey['category:${category.id}'] ?? false)) visible++;
      }
    }
    return _LeaderboardSettingsData(
      platforms: platforms,
      grouped: grouped,
      hiddenByKey: hiddenByKey,
      visibleCharts: visible,
      totalCharts: total,
    );
  }

  final List<String> platforms;
  final Map<String, List<LeaderboardCategory>> grouped;
  final Map<String, bool> hiddenByKey;
  final int visibleCharts;
  final int totalCharts;

  bool isPlatformHidden(String platform) =>
      hiddenByKey['platform:$platform'] ?? false;

  bool isChartHidden(String categoryId) =>
      hiddenByKey['category:$categoryId'] ?? false;
}

/// 榜单设置的独立页面。
///
/// 首页快捷方式仍以页面形式打开；内容和弹窗共用 [LeaderboardSettingsView]，
/// 两种入口看到的是同一套开关与分组。
class LeaderboardSettingsScreen extends ConsumerWidget {
  const LeaderboardSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (DesktopShellScope.isDesktopOf(context)) {
      return const _DesktopLeaderboardSettingsView();
    }
    final accent = AppColors.accentOf(context);
    return CupertinoPageScaffold(
      backgroundColor: AppColors.scaffold(context),
      navigationBar: KoyzePageAppBar(
        title: S.of(context).chartSettings,
        actions: [
          CupertinoButton(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            minimumSize: Size.zero,
            onPressed: () {
              ref.read(leaderboardLayoutProvider.notifier).restoreAll();
            },
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                KoyzeIcon(CupertinoIcons.eye_fill, size: 17, color: accent),
                const SizedBox(width: 4),
                Text(
                  S.of(context).showAll,
                  style: TextStyle(fontSize: 13, color: accent),
                ),
              ],
            ),
          ),
        ],
      ),
      child: const LeaderboardSettingsView(scrollUnderAppBar: true),
    );
  }
}

class _DesktopLeaderboardSettingsView extends ConsumerStatefulWidget {
  const _DesktopLeaderboardSettingsView();

  @override
  ConsumerState<_DesktopLeaderboardSettingsView> createState() =>
      _DesktopLeaderboardSettingsViewState();
}

class _DesktopLeaderboardSettingsViewState
    extends ConsumerState<_DesktopLeaderboardSettingsView> {
  String? _platform;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final categoriesAsync = ref.watch(leaderboardCategoriesProvider);
    final categories =
        categoriesAsync.valueOrNull ?? const <LeaderboardCategory>[];
    final layout = ref.watch(leaderboardLayoutProvider);
    final data = _LeaderboardSettingsData.from(categories, layout);
    final names = ref.watch(platformDisplayNamesProvider);
    final notifier = ref.read(leaderboardLayoutProvider.notifier);

    if (categories.isEmpty) {
      return DesktopSubpageScaffold(
        title: s.chartSettings,
        fixedBody: Center(
          child: categoriesAsync.isLoading && !categoriesAsync.hasError
              ? AppLoadingIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    AppColors.accentOf(context),
                  ),
                )
              : Text(
                  categoriesAsync.hasError
                      ? s.loadSongsFailed
                      : s.noChartData,
                  style: TextStyle(color: AppColors.mutedText(context)),
                ),
        ),
      );
    }

    final selected = data.platforms.contains(_platform)
        ? _platform!
        : data.platforms.first;
    final charts = data.grouped[selected] ?? const <LeaderboardCategory>[];
    final platformHidden = data.isPlatformHidden(selected);
    final color = platformBrandColor(context, selected);
    final visible = charts.where((c) => !data.isChartHidden(c.id)).length;

    return DesktopSubpageScaffold(
      title: s.chartSettings,
      subtitle: s.chartSettingsHint,
      badge: DesktopStatusPill(
        label: s.chartVisibilityRatio(data.visibleCharts, data.totalCharts),
        color: AppColors.accentOf(context),
      ),
      actions: [
        DesktopActionButton(
          icon: CupertinoIcons.eye_fill,
          label: s.showAll,
          onTap: notifier.restoreAll,
        ),
      ],
      body: DesktopSplitWorkbench(
        breakpoint: 780,
        leftWidth: 300,
        left: DesktopWorkbenchCard(
          title: s.en ? 'Platforms' : '音源平台',
          icon: CupertinoIcons.square_grid_2x2,
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final platform in data.platforms) ...[
                Builder(
                  builder: (context) {
                    final active = platform == selected;
                    final pColor = platformBrandColor(context, platform);
                    final pHidden = data.isPlatformHidden(platform);
                    final pCharts =
                        data.grouped[platform] ?? const <LeaderboardCategory>[];
                    final pVisible = pCharts
                        .where((c) => !data.isChartHidden(c.id))
                        .length;
                    final isDark = AppColors.isDark(context);
                    final badgeColor = pHidden
                        ? AppColors.mutedText(context)
                        : pColor;
                    return DesktopInteractiveRow(
                      key: ValueKey('settings-platform-tab-$platform'),
                      semanticLabel: names[platform] ?? platform,
                      selected: active,
                      borderRadius: 12,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 11,
                      ),
                      onTap: () => setState(() => _platform = platform),
                      child: Row(
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: badgeColor.withValues(
                                alpha: active
                                    ? (isDark ? 0.24 : 0.16)
                                    : (isDark ? 0.14 : 0.10),
                              ),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            alignment: Alignment.center,
                            child: KoyzeIcon(
                              pHidden
                                  ? CupertinoIcons.eye_slash_fill
                                  : CupertinoIcons.music_albums_fill,
                              size: 16,
                              color: badgeColor,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  names[platform] ?? platform,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: active
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                    color: active
                                        ? AppColors.onScaffold(context)
                                        : AppColors.secondaryText(context),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  s.chartVisibilityRatio(
                                    pVisible,
                                    pCharts.length,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: AppColors.mutedText(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          KoyzeIcon(
                            CupertinoIcons.chevron_right,
                            size: 14,
                            color: active
                                ? AppColors.accentOf(context)
                                : AppColors.mutedText(context).withValues(
                                    alpha: 0.6,
                                  ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                const SizedBox(height: 6),
              ],
            ],
          ),
        ),
        right: DesktopWorkbenchCard(
          title: names[selected] ?? selected,
          subtitle: s.chartVisibilityRatio(visible, charts.length),
          icon: CupertinoIcons.music_albums_fill,
          iconTone: color,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                platformHidden
                    ? (s.en ? 'Hidden' : '已隐藏')
                    : (s.en ? 'Visible' : '显示中'),
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.mutedText(context),
                ),
              ),
              const SizedBox(width: 8),
              TvFocusable(
                semanticLabel: names[selected] ?? selected,
                borderRadius: BorderRadius.circular(16),
                onTap: () => notifier.setPlatformVisible(
                  selected,
                  platformHidden,
                ),
                child: FxSwitch(
                  value: !platformHidden,
                  accent: color,
                  onChanged: (enabled) =>
                      notifier.setPlatformVisible(selected, enabled),
                ),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (platformHidden) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(
                    children: [
                      KoyzeIcon(
                        CupertinoIcons.eye_slash_fill,
                        size: 14,
                        color: AppColors.mutedText(context),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          s.hiddenUntil(names[selected] ?? selected),
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.mutedText(context),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              AnimatedOpacity(
                duration: const Duration(milliseconds: 180),
                opacity: platformHidden ? 0.42 : 1,
                child: IgnorePointer(
                  ignoring: platformHidden,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final cols = constraints.maxWidth >= 540 ? 2 : 1;
                      final itemW = cols == 2
                          ? (constraints.maxWidth - 10) / 2
                          : constraints.maxWidth;
                      return Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          for (final category in charts)
                            SizedBox(
                              width: itemW,
                              child: Container(
                                decoration: BoxDecoration(
                                  color: AppColors.scaffold(context),
                                  borderRadius: BorderRadius.circular(11),
                                  border: Border.all(
                                    color: AppColors.hairline(context),
                                    width: 0.6,
                                  ),
                                ),
                                child: _CategoryVisibilityTile(
                                  category: category,
                                  color: color,
                                  visible: !data.isChartHidden(category.id),
                                  onChanged: (isVis) {
                                    if (isVis) {
                                      notifier.restoreItem(
                                        'category:${category.id}',
                                      );
                                    } else {
                                      notifier.hideCategory(category.id);
                                    }
                                  },
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
