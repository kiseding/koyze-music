import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/fx_switch.dart';
import '../../../core/widgets/origo_chrome.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../l10n/app_strings.dart';
import '../../search/presentation/search_chrome.dart';
import '../../search/presentation/search_controls.dart';
import '../domain/settings_search.dart';
import 'settings_entry.dart';
import 'settings_section_card.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
/// Full-page search over the settings rows.
///
/// Drawn inside the settings page instead of on its own route: the rows stay
/// mounted, so switch results flip the real provider and the list behind the
/// layer is already up to date when the layer closes. A route would have to
/// re-read every provider to stay honest.
/// 由外层 `AnimatedSwitcher.transitionBuilder` 向下注入搜索栏滑入/滑出进度，
/// 让仅顶部搜索栏从上缘滑入滑出，而结果区按淡入淡出衔接。
class SettingsSearchSlideScope extends InheritedWidget {
  const SettingsSearchSlideScope({
    super.key,
    required this.animation,
    required super.child,
  });

  final Animation<double> animation;

  static Animation<double>? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<SettingsSearchSlideScope>()
      ?.animation;

  @override
  bool updateShouldNotify(SettingsSearchSlideScope oldWidget) =>
      oldWidget.animation != animation;
}

class SettingsSearchLayer extends StatefulWidget {
  const SettingsSearchLayer({
    super.key,
    required this.sections,
    required this.topInset,
    required this.bottomInset,
    this.keyboardVisible,
    this.showResultsWhenEmpty = true,
    this.barSlideAnimation,
    required this.onClose,
    required this.onActivate,
  });

  /// 搜索栏本身的高度占位（与 [SearchFieldBar] + 上下内边距一致），
  /// 供设置页底层列表在展开搜索栏时平滑让出顶部空间。
  static const double barHeight = 58.0;

  final List<SettingsSectionSpec> sections;

  /// Space taken by the root header, so the field starts below it.
  final double topInset;

  /// Space covered by the floating mini player.
  final double bottomInset;

  /// Override when an ancestor Scaffold has already consumed viewInsets.
  final bool? keyboardVisible;

  /// 空查询时是否直接铺满结果目录。独立测试保持 `true`；嵌在设置页时传 `false`，
  /// 打开搜索只滑入顶部搜索栏，输入关键词后才渐显过滤结果。
  final bool showResultsWhenEmpty;

  /// 外部路由/切换动画进度：仅驱动顶部搜索栏从顶部滑入滑出，不整页拖曳。
  final Animation<double>? barSlideAnimation;

  final VoidCallback onClose;

  /// Runs a row's own action. Switches are flipped in place instead.
  final ValueChanged<SettingsEntry> onActivate;

  @override
  State<SettingsSearchLayer> createState() => _SettingsSearchLayerState();
}

class _SettingsSearchLayerState extends State<SettingsSearchLayer> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  Timer? _focusTimer;

  @override
  void initState() {
    super.initState();
    // 等搜索层先柔和浮现后再拉起键盘，避免首帧同步弹出键盘打断入场过渡。
    _focusTimer = Timer(const Duration(milliseconds: 180), () {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _focusTimer?.cancel();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _clear() {
    _controller.clear();
    _focusNode.requestFocus();
    setState(() {});
  }

  void _activate(SettingsEntry entry) {
    if (entry.isToggle) {
      entry.onToggle!(!entry.toggleValue!);
      return;
    }
    widget.onActivate(entry);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    // Rebuilt on every keystroke and every provider change: the index holds
    // live closures and live switch values, so it must not be cached.
    final hits = searchSettings(
      buildSettingsIndex(widget.sections),
      _controller.text,
    );
    // Ranked order first, then grouped by section for display: the group that
    // owns the best hit floats to the top, rows inside it keep their rank.
    final grouped = <String, List<SettingsSearchItem>>{};
    for (final hit in hits) {
      grouped.putIfAbsent(hit.sectionLabel, () => []).add(hit);
    }

    final hasQuery = _controller.text.trim().isNotEmpty;
    final showResults = widget.showResultsWhenEmpty || hasQuery;
    final keyboardIsVisible =
        widget.keyboardVisible ?? MediaQuery.viewInsetsOf(context).bottom > 0;
    final slideAnim =
        widget.barSlideAnimation ?? SettingsSearchSlideScope.maybeOf(context);

    Widget searchBar = Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
      child: Row(
        children: [
          Expanded(
            child: OrigoChromeSurface(
              borderRadius: BorderRadius.circular(16),
              style: AppGlassStyle.bar,
              shareBackdrop: false,
              child: SearchFieldBar(
                controller: _controller,
                focusNode: _focusNode,
                hintText: s.settingsSearchHint,
                autofocus: false,
                inlineSubmit: false,
                decorated: false,
                height: 46,
                clearTooltip: s.clearSearch,
                submitTooltip: s.searchAction,
                onChanged: (_) => setState(() {}),
                onClear: _clear,
                // 回车直取第一条：搜「音质」再敲一下回车就该进到那个面板，
                // 不必再用手指去点结果。
                onSubmit: (_) {
                  if (hits.isNotEmpty) _activate(hits.first.entry);
                },
              ),
            ),
          ),
          const SizedBox(width: 10),
          OrigoChromeSurface(
            borderRadius: BorderRadius.circular(16),
            style: AppGlassStyle.bar,
            shareBackdrop: false,
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _controller,
              builder: (context, value, _) {
                final ready = value.text.trim().isNotEmpty;
                return SearchGoButton(
                  size: 46,
                  enabled: ready,
                  tooltip: s.searchAction,
                  onTap: ready
                      ? () {
                          if (hits.isNotEmpty) _activate(hits.first.entry);
                        }
                      : _focusNode.requestFocus,
                );
              },
            ),
          ),
        ],
      ),
    );
    if (slideAnim != null) {
      final barOffset = Tween<Offset>(
        begin: const Offset(0, -1.0),
        end: Offset.zero,
      ).animate(slideAnim);
      searchBar = ClipRect(
        child: SlideTransition(position: barOffset, child: searchBar),
      );
    }

    final resultsPanel = DecoratedBox(
      decoration: BoxDecoration(color: AppColors.scaffold(context)),
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (_) {},
        child: grouped.isEmpty
            ? _EmptyResult(label: s.settingsSearchEmpty)
            : ListView(
                padding: const EdgeInsets.only(top: 6, bottom: 28),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                children: [
                  for (final group in grouped.entries)
                    SettingsSectionCard(
                      title: group.key,
                      children: [
                        for (final item in group.value)
                          _SearchResultTile(
                            item: item,
                            onTap: () => _activate(item.entry),
                          ),
                      ],
                    ),
                ],
              ),
      ),
    );

    final Widget resultsArea = widget.showResultsWhenEmpty
        ? (slideAnim != null
              ? FadeTransition(opacity: slideAnim, child: resultsPanel)
              : resultsPanel)
        : IgnorePointer(
            ignoring: !showResults,
            child: slideAnim != null
                ? FadeTransition(
                    opacity: slideAnim,
                    child: AnimatedOpacity(
                      opacity: showResults ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOut,
                      child: showResults
                          ? resultsPanel
                          : const SizedBox.expand(),
                    ),
                  )
                : AnimatedOpacity(
                    opacity: showResults ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    child: showResults ? resultsPanel : const SizedBox.expand(),
                  ),
          );

    return Padding(
      padding: EdgeInsets.only(
        top: widget.topInset,
        // The settings Scaffold resizes its body above the keyboard. The
        // mini-player is outside that resized viewport, so keep its extra
        // reservation only while the keyboard is hidden.
        bottom: keyboardIsVisible ? 0 : widget.bottomInset,
      ),
      child: Column(
        children: [
          ColoredBox(
            color: showResults
                ? AppColors.scaffold(context)
                : const Color(0x00000000),
            child: ShellContentFrame(child: searchBar),
          ),
          Expanded(
            child: showResults
                ? ColoredBox(
                    color: AppColors.scaffold(context),
                    child: ShellContentFrame(child: resultsArea),
                  )
                : resultsArea,
          ),
        ],
      ),
    );
  }
}

class _SearchResultTile extends StatelessWidget {
  const _SearchResultTile({required this.item, required this.onTap});

  final SettingsSearchItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final entry = item.entry;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        // 搜索结果和设置页里那一行必须一样高，否则同一个设置在两处是两种
        // 行距，看起来像两套界面。
        constraints: const BoxConstraints(minHeight: kSettingsRowMinHeight),
        child: Row(
          children: [
            if (entry.icon != null) ...[
              SettingsRowIconBadge(icon: entry.icon!, tone: entry.iconTone),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: settingsRowTitleStyle(AppColors.onScaffold(context)),
                  ),
                  if (entry.subtitleBuilder != null) ...[
                    const SizedBox(height: 3),
                    entry.subtitleBuilder!(context),
                  ] else if (entry.subtitle.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      entry.subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: settingsRowSubtitleStyle(
                        AppColors.secondaryText(context),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (entry.isToggle)
              // 整行由外层 InkWell 负责翻转，开关只当指示器，否则按在开关
              // 上会连续触发两次。
              IgnorePointer(
                child: FxSwitch(
                  value: entry.toggleValue!,
                  onChanged: entry.onToggle,
                  height: 40,
                ),
              )
            else
              // 和列表里那一行保持一致：主题色还是那颗色点，睡眠定时还带
              // 「取消」，没自定义的直接给箭头。
              entry.trailing ??
                  KoyzeIcon(
                    CupertinoIcons.chevron_right,
                    size: 20,
                    color: AppColors.mutedText(context),
                  ),
          ],
        ),
      ),
    );
  }
}

class _EmptyResult extends StatelessWidget {
  const _EmptyResult({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 0, 32, 48),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            KoyzeIcon(
              CupertinoIcons.search,
              size: 30,
              color: AppColors.mutedText(context).withValues(alpha: 0.7),
            ),
            const SizedBox(height: 10),
            Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: AppColors.secondaryText(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
