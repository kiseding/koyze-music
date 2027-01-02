import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/windows/windows_caption_bar.dart';
import '../../../../core/widgets/cupertino_kit.dart' show CupertinoTooltip;
import '../../../../core/theme/app_theme_mode.dart';
import '../../../../core/theme/theme_reveal.dart';
import '../../../../core/widgets/koyze_icon.dart';
import '../../../../core/widgets/tv_focusable.dart';
import '../../../../l10n/app_strings.dart';
import '../../../../router/app_router.dart';
import '../../../player/presentation/player_provider.dart';
import '../../../settings/presentation/settings_provider.dart';

class DesktopToolbar extends ConsumerWidget {
  const DesktopToolbar({
    super.key,
    required this.onSearch,
    required this.onTogglePanel,
    required this.onSettings,
    required this.settingsActive,
    required this.open,
  });
  final VoidCallback onSearch, onTogglePanel, onSettings;
  final bool settingsActive;
  final bool open;

  // 工具栏与播放侧栏共用右上角的按钮落点。
  static const double rightInset = 12;

  static double heightFor(double windowHeight) => switch (windowHeight) {
    < 450 => 40,
    < 740 => 54,
    _ => 62,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final dark = AppColors.isDark(context);
    final song = ref.watch(currentMusicProvider);
    final muted = AppColors.mutedText(context);
    final toolbar = LayoutBuilder(
      builder: (context, box) {
        final small = box.maxWidth < 420;
        return Padding(
          padding: EdgeInsets.only(
            left: box.maxWidth > 800 ? 23 : 12,
            right: rightInset,
          ),
          child: Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TvFocusable(
                    onTap: onSearch,
                    semanticLabel: s.desktopSearchHint,
                    child: Container(
                      height: 34,
                      constraints: const BoxConstraints(maxWidth: 360),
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
                              s.desktopSearchHint,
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
              _toolbarAction(
                dark ? CupertinoIcons.sun_max : CupertinoIcons.moon,
                s.desktopToggleTheme,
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
                _toolbarAction(
                  CupertinoIcons.arrow_up_left_arrow_down_right,
                  s.desktopFocusPlayer,
                  song == null
                      ? null
                      : () => unawaited(
                          pushPlayerRoute(
                            rootNavigatorKey.currentContext ?? context,
                            hasSong: true,
                          ),
                        ),
                ),
              _toolbarAction(
                CupertinoIcons.gear,
                s.settings,
                onSettings,
                selected: settingsActive,
              ),
              if (!open) DesktopPanelToggle(open: false, onTap: onTogglePanel),
            ],
          ),
        );
      },
    );
    return WindowsCaptionDragArea(child: toolbar);
  }
}

class DesktopPanelToggle extends StatelessWidget {
  const DesktopPanelToggle({
    super.key,
    required this.open,
    required this.onTap,
  });

  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final strings = S.of(context);
    return _toolbarAction(
      CupertinoIcons.sidebar_right,
      open ? strings.collapsePlaybackPanel : strings.expandPlaybackPanel,
      onTap,
      selected: open,
    );
  }
}

Widget _toolbarAction(
  IconData icon,
  String label,
  VoidCallback? onTap, {
  bool selected = false,
}) {
  return CupertinoTooltip(
    message: label,
    child: TvFocusable(
      semanticLabel: label,
      selected: selected,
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
              ? AppColors.mutedText(context).withValues(alpha: .35)
              : selected
              ? AppColors.accentOf(context)
              : AppColors.secondaryText(context),
        ),
      ),
    ),
  );
}
