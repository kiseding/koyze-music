import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/music_source/platform/music_platform.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/desktop_type.dart';
import '../../../core/widgets/koyze_icon.dart';
import '../../../core/widgets/platform_icon.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../core/widgets/root_shell_layout.dart';
import 'desktop_chart_cards.dart';

class DesktopLeaderboardView extends ConsumerStatefulWidget {
  const DesktopLeaderboardView({
    super.key,
    required this.platforms,
    required this.charts,
    required this.names,
    required this.fullNames,
    required this.icons,
    required this.onOpenSettings,
  });
  final List<String> platforms;
  final List<LeaderboardCategory> charts;
  final Map<String, String> names, fullNames, icons;
  final VoidCallback onOpenSettings;
  @override
  ConsumerState<DesktopLeaderboardView> createState() =>
      _DesktopLeaderboardViewState();
}

class _DesktopLeaderboardViewState
    extends ConsumerState<DesktopLeaderboardView> {
  final _query = TextEditingController();
  final _scroll = ScrollController();
  @override
  void dispose() {
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _top() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _select(DesktopChartFilter value) {
    _query.clear();
    ref.read(desktopChartFilterProvider.notifier).state = value;
    setState(_top);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(desktopChartFilterProvider, (_, _) {
      _query.clear();
      _top();
    });
    final filter = ref.watch(desktopChartFilterProvider);
    final saved = ref.watch(desktopSavedChartsProvider);
    final active = widget.platforms.contains(filter.platform)
        ? filter.platform
        : null;
    final ink = AppColors.onScaffold(context),
        muted = AppColors.mutedText(context);
    final names = {...widget.names, ...widget.fullNames};
    final q = _query.text.trim().toLowerCase();
    final byId = {for (final chart in widget.charts) chart.id: chart};
    final charts = filter.saved
        ? saved.map((id) => byId[id]).whereType<LeaderboardCategory>()
        : widget.charts;
    final pool = charts
        .where(
          (c) =>
              (active == null || c.platform == active) &&
              '${names[c.platform]} ${widget.names[c.platform]} ${c.name}'
                  .toLowerCase()
                  .contains(q),
        )
        .toList();
    final overview = active == null && !filter.saved && q.isEmpty;
    final rows =
        <
          ({
            String? heading,
            int count,
            String? platform,
            List<LeaderboardCategory> items,
          })
        >[];
    void addRows(
      List<LeaderboardCategory> items,
      String? platform,
      String heading,
    ) {
      for (var offset = 0; offset < items.length; offset += 3) {
        rows.add((
          heading: offset == 0 ? heading : null,
          count: items.length,
          platform: platform,
          items: items.skip(offset).take(3).toList(),
        ));
        if (overview && platform != null) break;
      }
    }

    if (q.isNotEmpty || filter.saved) {
      addRows(pool, null, q.isNotEmpty ? '搜索结果' : '常看榜单');
    } else {
      for (final id in widget.platforms) {
        addRows(
          pool.where((c) => c.platform == id).toList(),
          id,
          names[id] ?? id,
        );
      }
      final other = pool
          .where((c) => !widget.platforms.contains(c.platform))
          .toList();
      addRows(other, null, '其他榜单');
    }
    Widget mark(String id) => PlatformIcon(
      url: widget.icons[id] ?? '',
      size: 13,
      fallback: ColoredBox(color: AppColors.accentOf(context)),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final hPad = box.maxWidth >= 880 ? 30.0 : 18.0;
        final compact = box.maxWidth < 660;
        return ColoredBox(
          color: AppColors.scaffold(context),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1320),
              child: Column(
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(hPad, 6, hPad, 14),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '排行榜',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: DesktopType.pageTitle(
                              context,
                              TextStyle(
                                fontSize: compact ? 23 : 27,
                                fontWeight: FontWeight.w800,
                                color: ink,
                              ),
                            ),
                          ),
                        ),
                        if (box.maxWidth >= 740)
                          Padding(
                            padding: const EdgeInsets.only(right: 14),
                            child: Text(
                              DesktopShellScope.isTvOf(context)
                                  ? '长按确认可播放或加入常看'
                                  : '${widget.platforms.length} 个平台 · ${widget.charts.length} 个榜单',
                              style: TextStyle(color: muted, fontSize: 12),
                            ),
                          ),
                        if (box.maxWidth > 360)
                          SizedBox(
                            width: compact ? 132 : 194,
                            child: TvTextEntry(
                              builder: (field) => CupertinoSearchTextField(
                                focusNode: field,
                                controller: _query,
                                placeholder: '查找榜单',
                                style: TextStyle(fontSize: 13, color: ink),
                                placeholderStyle: TextStyle(
                                  fontSize: 13,
                                  color: muted,
                                ),
                                onChanged: (_) => setState(_top),
                              ),
                            ),
                          ),
                        const SizedBox(width: 9),
                        ChartChip(
                          '榜单管理',
                          selected: false,
                          onTap: widget.onOpenSettings,
                          leading: KoyzeIcon(
                            CupertinoIcons.slider_horizontal_3,
                            size: 14,
                            color: muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: hPad),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            ChartChip(
                              '全部平台',
                              selected: active == null && !filter.saved,
                              onTap: () => _select(allDesktopCharts),
                            ),
                            for (final id in widget.platforms) ...[
                              const SizedBox(width: 6),
                              ChartChip(
                                widget.names[id] ?? id,
                                selected: active == id,
                                leading: mark(id),
                                onTap: () =>
                                    _select((platform: id, saved: false)),
                              ),
                            ],
                            const SizedBox(width: 6),
                            ChartChip(
                              '常看',
                              selected: filter.saved,
                              leading: KoyzeIcon(
                                CupertinoIcons.bookmark,
                                size: 13,
                                color: muted,
                              ),
                              onTap: () =>
                                  _select((platform: null, saved: true)),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(height: .6, color: AppColors.hairline(context)),
                  Expanded(
                    child: rows.isEmpty
                        ? Center(
                            child: Text(
                              q.isNotEmpty
                                  ? '没有匹配的榜单'
                                  : filter.saved
                                  ? '点击榜单书签，添加到常看'
                                  : '暂无可用榜单',
                              style: TextStyle(color: muted, fontSize: 14),
                            ),
                          )
                        : ListView.builder(
                            controller: _scroll,
                            padding: EdgeInsets.fromLTRB(
                              hPad,
                              0,
                              hPad,
                              24 + RootShellLayout.obscuredBottomOf(context),
                            ),
                            itemCount: rows.length,
                            itemBuilder: (context, index) {
                              final row = rows[index], id = row.platform;
                              return Column(
                                children: [
                                  if (row.heading != null)
                                    Padding(
                                      padding: EdgeInsets.only(
                                        top: compact ? 15 : 22,
                                        bottom: compact ? 10 : 14,
                                      ),
                                      child: Row(
                                        children: [
                                          if (id != null) ...[
                                            mark(id),
                                            const SizedBox(width: 8),
                                          ],
                                          Flexible(
                                            child: Text(
                                              row.heading!,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 17,
                                                fontWeight: FontWeight.w700,
                                                color: ink,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            '${row.count}',
                                            style: TextStyle(
                                              color: muted,
                                              fontSize: 12,
                                            ),
                                          ),
                                          const Spacer(),
                                          if (overview &&
                                              id != null &&
                                              row.count > 3)
                                            TvFocusable(
                                              onTap: () => _select((
                                                platform: id,
                                                saved: false,
                                              )),
                                              child: Padding(
                                                padding: const EdgeInsets.all(
                                                  5,
                                                ),
                                                child: Text(
                                                  '全部 ${row.count} 榜  ›',
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    color: muted,
                                                  ),
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    )
                                  else
                                    const SizedBox(height: 12),
                                  DesktopChartGroup(
                                    charts: row.items,
                                    names: names,
                                    reverse: index.isOdd,
                                  ),
                                ],
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
