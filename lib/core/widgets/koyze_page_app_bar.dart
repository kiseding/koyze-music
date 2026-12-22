import 'package:flutter/cupertino.dart';

import '../theme/app_colors.dart';

/// 独立子页面的原生 iOS Cupertino 导航栏。
///
/// 实现 [ObstructingPreferredSizeWidget]，可直接用于 [CupertinoPageScaffold.navigationBar]
/// 或常规顶部布局中。
class KoyzePageAppBar extends StatelessWidget
    implements ObstructingPreferredSizeWidget {
  const KoyzePageAppBar({
    super.key,
    required this.title,
    this.subtitle,
    this.actions,
    this.bottom,
    this.leading,
    this.showGlassBackground = true,
    this.automaticallyImplyLeading = true,
    this.customTitle,
    this.centerTitle = true,
  });

  final String title;
  final Widget? customTitle;
  final Widget? subtitle;
  final List<Widget>? actions;
  final PreferredSizeWidget? bottom;
  final Widget? leading;
  final bool showGlassBackground;
  final bool automaticallyImplyLeading;
  final bool centerTitle;

  static const double titleSize = 17;
  static const FontWeight titleWeight = FontWeight.w600;

  @override
  Size get preferredSize => Size.fromHeight(
    kMinInteractiveDimensionCupertino + (bottom?.preferredSize.height ?? 0),
  );

  @override
  bool shouldFullyObstruct(BuildContext context) => !showGlassBackground;

  @override
  Widget build(BuildContext context) {
    final color = AppColors.onScaffold(context);
    final baseStyle = TextStyle(
      fontSize: titleSize,
      fontWeight: titleWeight,
      color: color,
    );

    final Widget titleWidget =
        customTitle ??
        (subtitle == null
            ? Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: baseStyle,
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: centerTitle
                    ? CrossAxisAlignment.center
                    : CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: centerTitle ? TextAlign.center : TextAlign.start,
                    style: baseStyle,
                  ),
                  const SizedBox(height: 1),
                  subtitle!,
                ],
              ));

    final trailing = actions == null || actions!.isEmpty
        ? null
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: actions!,
          );

    final navBar = CupertinoNavigationBar(
      leading: leading,
      automaticallyImplyLeading: automaticallyImplyLeading,
      middle: titleWidget,
      trailing: trailing,
      backgroundColor: showGlassBackground
          ? AppColors.barBg(context)
          : AppColors.scaffold(context),
      border: Border(
        bottom: BorderSide(color: AppColors.hairline(context), width: 0.5),
      ),
      padding: const EdgeInsetsDirectional.symmetric(horizontal: 8),
    );

    if (bottom == null) return navBar;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        navBar,
        DecoratedBox(
          decoration: BoxDecoration(
            color: showGlassBackground
                ? AppColors.barBg(context)
                : AppColors.scaffold(context),
            border: Border(
              bottom: BorderSide(
                color: AppColors.hairline(context),
                width: 0.5,
              ),
            ),
          ),
          child: bottom!,
        ),
      ],
    );
  }
}
