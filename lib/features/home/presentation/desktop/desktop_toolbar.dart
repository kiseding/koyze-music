import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/cupertino_kit.dart' show CupertinoTooltip;
import '../../../../core/theme/app_theme_mode.dart';
import '../../../../core/theme/theme_reveal.dart';
import '../../../../core/widgets/koyze_icon.dart';
import '../../../../core/widgets/tv_focusable.dart';
import '../../../../router/app_router.dart';
import '../../../player/presentation/player_provider.dart';
import '../../../settings/presentation/settings_provider.dart';
import 'desktop_shell_state.dart';

class DesktopToolbar extends ConsumerWidget {
  const DesktopToolbar({
    super.key,
    required this.history,
    required this.navigate,
    required this.onSearch,
    required this.onTogglePanel,
    required this.open,
  });
  final DesktopNavHistory history;
  final ValueChanged<String> navigate;
  final VoidCallback onSearch, onTogglePanel;
  final bool open;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dark = AppColors.isDark(context);
    final song = ref.watch(currentMusicProvider);
    final muted = AppColors.mutedText(context);
    Widget action(
      IconData icon,
      String label,
      VoidCallback? onTap, {
      bool selected = false,
    }) {
      return CupertinoTooltip(
        message: label,
        child: TvFocusable(
          semanticLabel: label,
          onTap: onTap,
          canRequestFocus: onTap != null,
          builder: (context, focused, hovered) => Container(
            height: 32,
            width: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: (focused || hovered) && onTap != null
                  ? AppColors.fill(context)
                  : null,
              borderRadius: BorderRadius.circular(9),
            ),
            child: KoyzeIcon(
              icon,
              size: 17,
              color: onTap == null
                  ? muted.withValues(alpha: .35)
                  : selected
                  ? AppColors.accentOf(context)
                  : AppColors.secondaryText(context),
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, box) {
        final small = box.maxWidth < 420;
        return Padding(
          padding: EdgeInsets.symmetric(
            horizontal: box.maxWidth > 800 ? 23 : 12,
          ),
          child: Row(
            children: [
              if (!small)
                ListenableBuilder(
                  listenable: history,
                  builder: (context, _) => Row(
                    children: [
                      action(
                        CupertinoIcons.chevron_left,
                        '后退',
                        history.canGoBack
                            ? () => navigate(history.stepBack()!)
                            : null,
                      ),
                      action(
                        CupertinoIcons.chevron_right,
                        '前进',
                        history.canGoForward
                            ? () => navigate(history.stepForward()!)
                            : null,
                      ),
                      const SizedBox(width: 10),
                    ],
                  ),
                ),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TvFocusable(
                    onTap: onSearch,
                    semanticLabel: '搜索歌曲、歌手、专辑',
                    child: Container(
                      height: 36,
                      constraints: const BoxConstraints(maxWidth: 438),
                      padding: const EdgeInsets.symmetric(horizontal: 11),
                      decoration: BoxDecoration(
                        color: AppColors.fill(context),
                        border: Border.all(
                          color: AppColors.hairline(context),
                          width: .6,
                        ),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Row(
                        children: [
                          KoyzeIcon(
                            CupertinoIcons.search,
                            size: 16,
                            color: muted,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '搜索歌曲、歌手、专辑',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 13, color: muted),
                            ),
                          ),
                          if (!small)
                            Text(
                              defaultTargetPlatform == TargetPlatform.macOS
                                  ? '⌘ K'
                                  : 'Ctrl K',
                              style: TextStyle(fontSize: 11, color: muted),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              action(
                dark ? CupertinoIcons.sun_max : CupertinoIcons.moon,
                '切换深浅色',
                () {
                  final notifier = ref.read(themeModeProvider.notifier);
                  unawaited(
                    ThemeRevealController.instance.transition(
                      apply: () => unawaited(
                        notifier.setThemeMode(
                          dark ? ThemeMode.light : ThemeMode.dark,
                        ),
                      ),
                    ),
                  );
                },
              ),
              if (!small)
                action(
                  CupertinoIcons.arrow_up_left_arrow_down_right,
                  '专注听歌',
                  song == null
                      ? null
                      : () => unawaited(
                          pushPlayerRoute(
                            rootNavigatorKey.currentContext ?? context,
                            hasSong: true,
                          ),
                        ),
                ),
              action(
                CupertinoIcons.sidebar_right,
                open ? '收起播放侧栏' : '展开播放侧栏',
                onTogglePanel,
                selected: open,
              ),
            ],
          ),
        );
      },
    );
  }
}
