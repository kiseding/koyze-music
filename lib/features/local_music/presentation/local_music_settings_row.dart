import 'package:flutter/cupertino.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/cupertino_kit.dart';
import '../../../core/widgets/desktop_subpage_kit.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../settings/presentation/settings_section_card.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
/// 本地音乐的导航和操作共用同一条文字基线。只有路径可以省略，长按可读完整路径。
class LocalMusicSettingsRow extends StatelessWidget {
  const LocalMusicSettingsRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.isPath = false,
    this.trailing,
    this.onTap,
    this.enabled = true,
    this.borderRadius,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool isPath;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool enabled;
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context) {
    final muted = AppColors.mutedText(context);
    final detail = subtitle;
    final row = Container(
      constraints: const BoxConstraints(minHeight: kSettingsRowMinHeight),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          SettingsRowIconBadge(icon: icon, tone: enabled ? null : muted),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: isPath ? 2 : null,
                  overflow: isPath ? TextOverflow.ellipsis : null,
                  style: settingsRowTitleStyle(
                    enabled ? AppColors.onScaffold(context) : muted,
                  ),
                ),
                if (detail != null) ...[
                  const SizedBox(height: 3),
                  if (isPath)
                    CupertinoTooltip(
                      message: detail,
                      child: Text(
                        detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: settingsRowSubtitleStyle(muted),
                      ),
                    )
                  else
                    Text(
                      detail,
                      style: AppText.caption(AppColors.secondaryText(context)),
                    ),
                ],
              ],
            ),
          ),
          if (trailing != null || onTap != null) ...[
            const SizedBox(width: 8),
            trailing ??
                KoyzeIcon(CupertinoIcons.chevron_right, size: 20, color: muted),
          ],
        ],
      ),
    );
    if (onTap == null) return row;
    if (DesktopShellScope.isDesktopOf(context)) {
      return DesktopInteractiveRow(
        semanticLabel: title,
        padding: EdgeInsets.zero,
        onTap: enabled ? onTap : null,
        child: row,
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? onTap : null,
      child: row,
    );
  }
}

/// 导出、写入原文件等操作只响应按钮，避免误触整行就开始批量处理。
class LocalFileActionRow extends StatelessWidget {
  const LocalFileActionRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final stack =
            constraints.maxWidth <
            100 + MediaQuery.textScalerOf(context).scale(14) * 13;
        final button = DesktopShellScope.isDesktopOf(context)
            ? DesktopActionButton(
                label: label,
                compact: true,
                onTap: onPressed,
              )
            : CupertinoButton(
                onPressed: onPressed,
                padding: EdgeInsets.zero,
                minimumSize: const Size(64, 40),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: onPressed == null
                        ? AppColors.fill(context)
                        : AppColors.accentOf(context).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: onPressed == null
                          ? AppColors.mutedText(context)
                          : AppColors.accentTextOf(context),
                    ),
                  ),
                ),
              );
        final row = LocalMusicSettingsRow(
          icon: icon,
          title: title,
          subtitle: subtitle,
          trailing: stack ? null : button,
        );
        if (!stack) return row;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            row,
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: button,
            ),
          ],
        );
      },
    );
  }
}
