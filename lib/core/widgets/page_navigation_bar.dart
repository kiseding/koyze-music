import 'package:flutter/cupertino.dart';
import 'package:koyze/l10n/app_strings.dart';
import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';
import 'fx_icon_button.dart';
import 'liquid_glass.dart';
import 'root_shell_layout.dart';
import 'package:koyze/core/widgets/koyze_modal.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';

class PageNavigationBar extends StatelessWidget {
  const PageNavigationBar({
    super.key,
    required this.pageIndex,
    required this.pageCount,
    required this.onPageChanged,
    this.enabled = true,
  });

  final int pageIndex;
  final int pageCount;
  final ValueChanged<int> onPageChanged;
  final bool enabled;

  /// 胶囊自身高度（内容 50 + 上下内边距各 4）。
  static const double pillHeight = 58;

  /// 竖屏胶囊距离屏幕底部 32px：相当于典型 iOS 安全区 34px + 原间距
  /// 8px 后整体下移 10px；Android / Windows 竖屏也使用同一实际距离。
  static const double bottomClearance = 32;

  /// 竖屏胶囊高度 58 + 跨平台统一底距 32。
  static const double floatingExtent = pillHeight + bottomClearance;

  /// 最后一行歌曲与胶囊之间的可见间距。
  static const double contentClearance = 24;

  /// 列表需要预留的底部空间，保证最后一行可以滚到分页栏上方。
  static const double listBottomPadding = floatingExtent + contentClearance;

  /// 当前视口下页码胶囊的实际底边距。
  ///
  /// 横屏/桌面存在左侧独立 Tab 栏时，直接复用侧栏注入的 `chromeBottomGap`
  ///（与侧栏卡片、悬浮迷你播放条共用 [landscapeChromeBottomGap]），确保三者
  /// 底缘严格齐平；竖屏保持 [bottomClearance]。
  static double bottomClearanceOf(BuildContext context) {
    final railScope = SideRailTransitionScope.chromeOf(context);
    if ((railScope?.fullRailWidth ?? 0) > 0) {
      if (railScope?.chromeBottomGap != null) {
        return railScope!.chromeBottomGap!;
      }
      final media = MediaQuery.of(context);
      // 子页在 CupertinoPageScaffold 内时，media.padding.top 会包含导航栏高度；
      // 回退计算只取真实系统安全区 viewPadding.top，避免被误判为存在系统顶栏。
      final topInset = media.viewPadding.top;
      final bottomInset = media.padding.bottom > media.viewPadding.bottom
          ? media.padding.bottom
          : media.viewPadding.bottom;
      return landscapeChromeBottomGap(
        viewportHeight: media.size.height,
        systemTopInset: topInset,
        systemBottomInset: bottomInset,
      );
    }
    return bottomClearance;
  }

  /// 当前视口下页码胶囊占用的总悬浮高度（胶囊高度 + 底边距）。
  static double floatingExtentOf(BuildContext context) =>
      pillHeight + bottomClearanceOf(context);

  /// 当前视口下列表需要预留的底部空间。
  static double listBottomPaddingOf(BuildContext context) =>
      floatingExtentOf(context) + contentClearance;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final bottomInset = media.padding.bottom > media.viewPadding.bottom
        ? media.padding.bottom
        : media.viewPadding.bottom;
    if (pageCount <= 1) return SizedBox(height: bottomInset);
    final clearance = bottomClearanceOf(context);
    return SizedBox(
      height: pillHeight + clearance,
      child: Padding(
        padding: EdgeInsets.only(bottom: clearance),
        child: Align(
          alignment: Alignment.bottomCenter,
          child: LiquidGlassSurface.controlBar(
            context,
            borderRadius: BorderRadius.circular(29),
            floating: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: SizedBox(
                height: 50,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildArrowButton(context, isPrevious: true),
                    const SizedBox(width: 2),
                    _buildPageTextButton(context),
                    const SizedBox(width: 2),
                    _buildArrowButton(context, isPrevious: false),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPageTextButton(BuildContext context) {
    return CupertinoButton(
      onPressed: enabled ? () => _showPagePickerDialog(context) : null,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      minimumSize: const Size(48, 48),
      child: Text(
        S.of(context).pagePosition(pageIndex + 1, pageCount),
        style: TextStyle(
          fontSize: 15,
          color: AppColors.secondaryText(context),
          fontWeight: FontWeight.w600,
          fontFeatures: AppText.tabular,
        ),
      ),
    );
  }

  Widget _buildArrowButton(BuildContext context, {required bool isPrevious}) {
    final arrowEnabled =
        enabled && (isPrevious ? pageIndex > 0 : pageIndex + 1 < pageCount);
    final foreground = arrowEnabled
        ? AppColors.secondaryText(context)
        : AppColors.mutedText(context).withValues(alpha: 0.5);
    return SizedBox.square(
      dimension: 48,
      child: FxIconButton(
        tooltip: isPrevious
            ? S.of(context).previousPage
            : S.of(context).nextPage,
        onPressed: arrowEnabled
            ? () => onPageChanged(pageIndex + (isPrevious ? -1 : 1))
            : null,
        icon: KoyzeIcon(
          isPrevious ? CupertinoIcons.chevron_left : CupertinoIcons.chevron_right,
          size: 20,
          color: foreground,
        ),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 48, height: 48),
      ),
    );
  }

  Future<void> _showPagePickerDialog(BuildContext context) async {
    final selected = await showKoyzeDialog<int>(
      context: context,
      builder: (context) {
        final accent = AppColors.accentOf(context);
        final fill = AppColors.fill(context);
        final onSurface = AppColors.onScaffold(context);
        return KoyzeDialog(
          title: Text(S.of(context).choosePage),
          content: LayoutBuilder(
            builder: (context, constraints) {
              const columns = 5;
              const gap = 9.0;
              // 390 宽的屏幕上每块约 51×44：比原来 4 列时的 65×52 收一圈，
              // 又不像最早的 5 列 1.5 那样只有 34 高、数字快贴边。
              const ratio = 1.15;
              // 网格高度按「整行」算，最后一行不会露半截；上限同时受屏幕高度
              // 约束，横屏这种矮视口也不会把弹窗顶出屏幕。
              final cellWidth =
                  (constraints.maxWidth - gap * (columns - 1)) / columns;
              final rowStep = cellWidth / ratio + gap;
              final screenLimit = MediaQuery.sizeOf(context).height * 0.6;
              final limit = screenLimit < 420.0 ? screenLimit : 420.0;
              final rows = (pageCount / columns).ceil();
              final fitRows = ((limit + gap) / rowStep).floor().clamp(1, rows);
              return SizedBox(
                height: fitRows * rowStep - gap,
                child: GridView.builder(
                  // 滚动组件不给 padding 时默认会吃掉 MediaQuery.padding 的
                  // 上下安全区（刘海屏是 47 + 34），弹窗里就变成标题下面空
                  // 一大块、最后一个页码块下面再空一块。这里必须显式清零。
                  padding: EdgeInsets.zero,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisSpacing: gap,
                    crossAxisSpacing: gap,
                    childAspectRatio: ratio,
                  ),
                  itemCount: pageCount,
                  itemBuilder: (context, index) {
                    final page = index + 1;
                    final isCurrent = index == pageIndex;
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => Navigator.pop(context, page),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: isCurrent
                              ? accent.withValues(alpha: 0.16)
                              : fill,
                          borderRadius: BorderRadius.circular(11),
                        ),
                        child: Center(
                          child: Text(
                            '$page',
                            style: TextStyle(
                              fontSize: 15,
                              color: isCurrent ? accent : onSurface,
                              fontWeight: isCurrent
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              fontFeatures: AppText.tabular,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              );
            },
          ),
          actions: [
            CupertinoButton(
              onPressed: () => Navigator.pop(context),
              child: Text(S.of(context).cancel),
            ),
          ],
        );
      },
    );
    if (selected == null) return;
    onPageChanged((selected - 1).clamp(0, pageCount - 1).toInt());
  }
}
