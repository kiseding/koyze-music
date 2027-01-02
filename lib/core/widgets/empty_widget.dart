import 'package:flutter/cupertino.dart';

import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';
import 'root_shell_layout.dart';
import 'tv_focusable.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
/// 统一的空状态 / 错误提示面板：柔和光晕图标徽章 + 清晰主副文案 + 圆角胶囊 CTA。
class EmptyWidget extends StatelessWidget {
  final String message;
  final String? subtitle;
  final String? actionText;
  final VoidCallback? onAction;
  final IconData icon;
  final Color? iconColor;

  const EmptyWidget({
    super.key,
    required this.message,
    this.subtitle,
    this.actionText,
    this.onAction,
    this.icon = CupertinoIcons.tray,
    this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    final accent = iconColor ?? AppColors.accentOf(context);
    final isDark = AppColors.isDark(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 76,
                height: 76,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: isDark ? 0.14 : 0.10),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: accent.withValues(alpha: isDark ? 0.24 : 0.18),
                    width: 1,
                  ),
                ),
                child: KoyzeIcon(
                  icon,
                  size: 32,
                  color: iconColor ?? AppColors.accentTextOf(context),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                message,
                style: AppText.cardTitle(AppColors.onScaffold(context))
                    .copyWith(fontSize: 16),
                textAlign: TextAlign.center,
              ),
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  subtitle!,
                  style: AppText.caption(AppColors.mutedText(context))
                      .copyWith(fontSize: 13, height: 1.45),
                  textAlign: TextAlign.center,
                ),
              ],
              if (actionText != null && onAction != null) ...[
                const SizedBox(height: 20),
                if (DesktopShellScope.isDesktopOf(context))
                  TvFocusable(
                    semanticLabel: actionText!,
                    borderRadius: BorderRadius.circular(999),
                    onTap: onAction,
                    builder: (context, focused, hovered) => AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      height: 38,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      decoration: BoxDecoration(
                        color: (hovered || focused)
                            ? AppColors.accentOf(context).withValues(alpha: 0.88)
                            : AppColors.accentOf(context),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        actionText!,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.onAccentOf(context),
                        ),
                      ),
                    ),
                  )
                else
                  SizedBox(
                    height: 40,
                    child: CupertinoButton(
                      onPressed: onAction,
                      color: AppColors.accentOf(context),
                      minimumSize: const Size(124, 40),
                      borderRadius: BorderRadius.circular(999),
                      padding: const EdgeInsets.symmetric(horizontal: 22),
                      child: Text(
                        actionText!,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.onAccentOf(context),
                        ),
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
