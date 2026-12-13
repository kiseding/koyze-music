import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../settings/presentation/settings_section_card.dart';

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
                    Tooltip(
                      message: detail,
                      excludeFromSemantics: true,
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
                Icon(Icons.chevron_right_rounded, size: 20, color: muted),
          ],
        ],
      ),
    );
    if (onTap == null) return row;
    return InkWell(
      borderRadius: borderRadius ?? settingsRowBorderRadiusOf(context),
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
        final button = FilledButton.tonal(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            minimumSize: const Size(64, 40),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          ),
          child: Text(label, textAlign: TextAlign.center),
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
