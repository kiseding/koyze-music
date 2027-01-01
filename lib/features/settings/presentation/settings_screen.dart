import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:flutter_octicons/flutter_octicons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:file_picker/file_picker.dart';
import '../../../core/app_version.dart';
import '../../../core/desktop/audio_files.dart';
import '../../../core/card_expand.dart';
import '../../../core/io/bounded_input.dart';
import '../../../core/logging/app_log.dart';
import '../../../core/motion/motion_tokens.dart';
import '../../../core/platform/android_tv_platform.dart';
import '../../../core/platform/save_file_target.dart';
import '../../../core/storage/cache_maintenance_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_themes.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/cover_palette_provider.dart';
import '../../../core/theme/theme_reveal.dart';
import '../../../core/theme/desktop_fonts.dart';
import '../../../core/theme/desktop_type.dart';
import '../../lyric/domain/lyric_font.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/compact_high_resolution_scale.dart';
import '../../../core/widgets/cupertino_kit.dart';
import '../../../core/widgets/frosted_tab_header.dart';
import '../../../core/widgets/fx_icon_button.dart';
import '../../../core/widgets/gradient_bar_backgrounds.dart';
import '../../../core/widgets/koyze_page_app_bar.dart';
import '../../../core/storage/storage_service.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../core/widgets/sleep_timer_sheet.dart';
import '../../../core/windows/windows_close_handler.dart';
import 'settings_provider.dart';
import 'glass_effect_sheet.dart';
import 'mini_player_options.dart';
import '../../search/presentation/search_provider.dart';
import '../../playlist/data/playlist_repository.dart';
import '../../playlist/presentation/playlist_provider.dart';
import '../../player/platform/android_floating_player.dart';
import '../../player/domain/player_backdrop.dart';
import '../../player/presentation/player_backdrop_sheet.dart';
import '../../player/presentation/widgets/cover_style_sheet.dart';
import '../../player/presentation/widgets/cover_transition_sheet.dart';
import '../../player/presentation/widgets/spectrum_style_sheet.dart';
import '../../updates/domain/hot_update_service.dart';
import '../../updates/presentation/hot_update_provider.dart';
import '../../updates/presentation/update_sheet.dart';
import '../../updates/domain/update_service.dart';
import '../../player/presentation/player_provider.dart';
import '../../equalizer/presentation/equalizer_provider.dart';
import '../../download/presentation/download_provider.dart';
import '../domain/playlist_backup.dart';
import 'app_log_screen.dart';
import '../../../core/widgets/fx_switch.dart';
import '../../../core/widgets/koyze_sheet.dart';
import '../../../l10n/app_strings.dart';
import '../../cloud/presentation/cloud_provider.dart';
import '../../sync/presentation/cloud_sync_provider.dart';
import '../../nas/domain/nas_url.dart';
import '../../car_mode/domain/car_connection.dart';
import '../../car_mode/presentation/car_mode_provider.dart';
import '../../car_mode/presentation/car_mode_sheet.dart';
import '../../custom_source/presentation/custom_source_provider.dart';
import '../../lyric/presentation/lyric_font_provider.dart';
import '../../local_music/presentation/local_music_provider.dart';
import '../domain/settings_reset.dart';
import 'desktop_settings_view.dart';
import 'settings_entry.dart';
import 'settings_search_layer.dart';
import 'settings_section_card.dart';
import 'package:koyze/core/widgets/koyze_modal.dart';
import '../../../core/music_source/platform/imported_platform_store.dart';
import 'imported_platform_provider.dart';
import '../../sync/domain/syncable_settings.dart';
import '../../sync/presentation/sync_phase1_provider.dart';
import '../../leaderboard/presentation/leaderboard_provider.dart';
import '../../home/presentation/home_quick_provider.dart';
import '../../stats/presentation/play_history_provider.dart';
import '../../player/data/playable_song_store.dart';
import '../../ai/presentation/ai_schedule_provider.dart';
import '../../local_music/presentation/scrape_provider.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
const double settingsOptionMaxWidth = 340;

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({
    super.key,
    this.initialAction,
    this.standalone = false,
  });

  final String? initialAction;
  final bool standalone;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _handledInitialAction = false;
  bool _searching = false;

  /// Runs a row picked from search. Search closes first so the page a row
  /// pushes — or the sheet it opens — is not fighting the layer for the
  /// keyboard and the back gesture.
  void _activateFromSearch(SettingsEntry entry) {
    // 开关行没有 onTap：以前这里直接 return，搜索里点一下完全没反应。
    // 就地翻转即可，搜索层留着，方便连着改几项。
    if (entry.isToggle) {
      entry.onToggle!(!(entry.toggleValue ?? false));
      return;
    }
    final action = entry.onTap;
    if (action == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _searching = false);
    action();
  }

  void _scheduleInitialAction(String? action) {
    if (action == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      switch (action) {
        case 'audio-quality':
          _showAudioQualityDialog(context, ref);
        case 'download-quality':
          _showDownloadQualityDialog(context, ref);
        case 'backup':
          _backupData(context, ref);
        case 'restore':
          _restoreData(context, ref);
        case 'clear-cache':
          _clearCache(context, ref);
        case 'diagnostic-log':
          showDiagnosticLogOverlay(context);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_handledInitialAction || widget.initialAction == null) return;
    _handledInitialAction = true;
    _scheduleInitialAction(widget.initialAction);
  }

  @override
  void didUpdateWidget(covariant SettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialAction != oldWidget.initialAction &&
        widget.initialAction != null) {
      _handledInitialAction = true;
      _scheduleInitialAction(widget.initialAction);
    }
  }

  Future<void> _setFloatingPlayer(
    BuildContext context,
    WidgetRef ref,
    bool value,
  ) async {
    if (!value) {
      await ref.read(androidFloatingPlayerProvider.notifier).setEnabled(false);
      return;
    }
    const player = AndroidFloatingPlayer();
    if (await player.canDrawOverlays()) {
      await ref.read(androidFloatingPlayerProvider.notifier).setEnabled(true);
      return;
    }
    await player.requestPermission();
    if (!context.mounted) return;
    showAppNotification(S.of(context).floatingPlayerPermission);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final isDesktopShell = DesktopShellScope.isDesktopOf(context);
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    final isLandscapeShell = RootShellLayout.usesSideNavigationOf(context);
    final sections = _buildSections(context, ref, s);

    if (isDesktopShell) {
      return Container(
        color: AppColors.scaffold(context),
        child: CupertinoPageScaffold(
          backgroundColor: kTransparent,
          resizeToAvoidBottomInset: false,
          child: Stack(
            children: [
              DesktopSettingsView(
                sections: sections,
                bottomPadding: RootShellLayout.obscuredBottomOf(context) + 20,
              ),
              if (!widget.standalone)
                RootHeaderPublisher(index: 3, title: s.settings),
            ],
          ),
        ),
      );
    }
    // 账号卡固定在分栏之前，宽屏也不会被分到某一列里。
    final account = sections.first;
    final groups = sections.skip(1);
    Widget accountCard({double margin = 16}) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: SettingsSectionCard(
        title: '',
        horizontalMargin: margin,
        children: [_buildEntry(context, account.entries.single)],
      ),
    );
    final searchIcon = _searching ? CupertinoIcons.xmark : CupertinoIcons.search;
    final searchLabel = _searching ? s.cancel : s.settingsSearch;
    void toggleSearch() => setState(() => _searching = !_searching);

    return PopScope(
      canPop: !_searching,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _searching) {
          FocusManager.instance.primaryFocus?.unfocus();
          setState(() => _searching = false);
        }
      },
      child: Container(
        color: AppColors.scaffold(context),
        child: CupertinoPageScaffold(
          // The root shell stays fixed behind the keyboard; let this tab resize
          // so its inline search layer can use the reduced viewport.
          resizeToAvoidBottomInset: true,
          backgroundColor: kTransparent,
          navigationBar: widget.standalone
              ? KoyzePageAppBar(
                  title: s.settings,
                  actions: [
                    FxIconButton(
                      icon: KoyzeIcon(searchIcon),
                      tooltip: searchLabel,
                      onPressed: toggleSearch,
                    ),
                  ],
                )
              : null,
          child: Builder(
            builder: (bodyContext) {
              final landscapeTop = landscapeFramelessTopInset(context);
              final topInset = widget.standalone
                  ? koyzeAppBarExtent(bodyContext)
                  : (isLandscapeShell
                        ? landscapeTop
                        : FrostedTabHeader.extent(context));
              final bottomInset = widget.standalone
                  ? MediaQuery.paddingOf(bodyContext).bottom
                  : RootShellLayout.obscuredBottomOf(context);
              final listExtraTop = _searching
                  ? SettingsSearchLayer.barHeight
                  : 0.0;
              return Stack(
                children: [
                  AnimatedPadding(
                    duration: motionDuration(
                      context,
                      _searching
                          ? const Duration(milliseconds: 300)
                          : const Duration(milliseconds: 240),
                    ),
                    curve: _searching
                        ? Curves.easeOutCubic
                        : Curves.easeInCubic,
                    padding: EdgeInsets.only(top: listExtraTop),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                      if (constraints.maxWidth >= 660) {
                        // 宽屏对称多栏：按行权重均衡分配，8:3 超宽车机屏解锁三列、
                        // 常规平板/桌面保持双列，消除底部悬殊留白并将列间距统一为 16pt。
                        final isUltraWide = isUltraWideCockpitOf(context);
                        final columnCount =
                            (isUltraWide && constraints.maxWidth >= 1040) ||
                                constraints.maxWidth >= 1320
                            ? 3
                            : 2;
                        final columns = List.generate(
                          columnCount,
                          (_) => <Widget>[],
                        );
                        final weights = List.filled(columnCount, 0);
                        for (final section in groups) {
                          final weight = section.entries.length + 1;
                          final card = RepaintBoundary(
                            child: SettingsSectionCard(
                              title: section.title,
                              horizontalMargin: 0,
                              children: [
                                for (final entry in section.entries)
                                  _buildEntry(context, entry),
                              ],
                            ),
                          );
                          var target = 0;
                          for (var i = 1; i < columnCount; i++) {
                            if (weights[i] < weights[target]) target = i;
                          }
                          columns[target].add(card);
                          weights[target] += weight;
                        }
                        return ShellContentFrame(
                          maxWidth: 1120,
                          child: SingleChildScrollView(
                            padding: EdgeInsets.fromLTRB(
                              20,
                              topInset,
                              20,
                              bottomInset + 40,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                accountCard(margin: 0),
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    for (var i = 0; i < columnCount; i++) ...[
                                      if (i > 0) const SizedBox(width: 16),
                                      Expanded(
                                        child: Column(children: columns[i]),
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      }
                      final sectionCards = [
                        accountCard(),
                        for (final section in groups)
                          // 一张卡一层：卡片底色、圆角、边线、分隔线和里面的
                          // 所有行一起进这一个图层。不要下沉到行级（原因见上）。
                          RepaintBoundary(
                            child: SettingsSectionCard(
                              title: section.title,
                              children: [
                                for (final entry in section.entries)
                                  _buildEntry(context, entry),
                              ],
                            ),
                          ),
                      ];
                        return ShellContentFrame(
                        // 这里**不要**再给整个 ListView 套 RepaintBoundary：那是把整页
                        // 内容包成一个整屏高的超大图层，滚动时必然撑爆栅格缓存，等于
                        // 每帧全页重画。分层交给下面的卡片（一卡一层）。
                        child: _SettingsScrollList(
                          columns: 1,
                          padding: EdgeInsets.only(
                            top: topInset,
                            bottom: bottomInset,
                          ),
                          footer: const SizedBox(height: 40),
                          children: sectionCards,
                        ),
                      );
                    },
                  ),
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      ignoring: !_searching,
                      child: AnimatedSwitcher(
                        duration: motionDuration(
                          context,
                          const Duration(milliseconds: 300),
                        ),
                        reverseDuration: motionDuration(
                          context,
                          const Duration(milliseconds: 240),
                        ),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        layoutBuilder: (currentChild, previousChildren) =>
                            Stack(
                              fit: StackFit.expand,
                              children: [
                                ...previousChildren,
                                if (currentChild != null) currentChild,
                              ],
                            ),
                        transitionBuilder: (child, animation) {
                          if (child.key ==
                              const ValueKey('settings-search-closed')) {
                            return child;
                          }
                          return SettingsSearchSlideScope(
                            animation: animation,
                            child: child,
                          );
                        },
                        child: _searching
                            ? SettingsSearchLayer(
                                key: const ValueKey('settings-search-layer'),
                                sections: sections,
                                topInset: topInset,
                                bottomInset: bottomInset,
                                keyboardVisible: keyboardVisible,
                                showResultsWhenEmpty: false,
                                onClose: () =>
                                    setState(() => _searching = false),
                                onActivate: _activateFromSearch,
                              )
                            : const SizedBox.shrink(
                                key: ValueKey('settings-search-closed'),
                              ),
                      ),
                    ),
                  ),
                  if (!widget.standalone)
                    RootHeaderPublisher(
                      index: 3,
                      title: s.settings,
                      actions: [
                        FrostedHeaderButton(
                          icon: searchIcon,
                          label: _searching ? s.close : s.searchAction,
                          emphasized: _searching,
                          semanticLabel: searchLabel,
                          onTap: toggleSearch,
                        ),
                      ],
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// 设置项的唯一来源：页面按它渲染，搜索按它建索引。
  ///
  /// 以前每个入口都是 build 里手写的一行，加一项就得记得在两处改；现在
  /// 一张表同时喂给列表和搜索，谁都不会漏。
  List<SettingsSectionSpec> _buildSections(
    BuildContext context,
    WidgetRef ref,
    S s,
  ) {
    final themeMode = ref.watch(themeModeProvider);
    final audioQuality = ref.watch(audioQualityProvider);
    final language = ref.watch(appLanguageProvider);
    final backdropBlur = ref.watch(playerBackdropBlurProvider);
    final backdropScrim = ref.watch(playerBackdropScrimProvider);
    final glassOpacity = ref.watch(glassOpacityProvider);
    final glassBlur = ref.watch(glassBlurProvider);
    final pageTransitionStyle = ref.watch(pageTransitionStyleProvider);
    final followsCover = ref.watch(coverThemedAccentProvider);
    final spectrumSupported = ref.watch(playerSpectrumSupportedProvider);
    final patch = ref.watch(hotUpdateProvider);

    const toneSources = Color(0xFF38BDF8);
    const toneDownloads = Color(0xFF06B6D4);
    const tonePlayback = Color(0xFF6366F1);
    const toneLyrics = Color(0xFFEC4899);
    const toneAppearance = Color(0xFFF59E0B);
    const toneData = Color(0xFF14B8A6);
    const toneGeneral = Color(0xFF64748B);
    const toneAbout = Color(0xFF60A5FA);

    final session = ref.watch(cloudSessionProvider);
    final sync = session.loggedIn ? ref.watch(cloudSyncProvider) : null;
    final hiddenKeywords = ref.watch(searchHiddenKeywordsProvider);
    final sideNavigation = RootShellLayout.usesSideNavigationOf(context);

    // 同一份子项给搜索和弹层使用。弹层用自己的 scope 订阅开关，操作使用
    // 设置页的 ref 和 context，收起弹层后仍能跳转、打开选择器和处理异步结果。
    SettingsEntry group({
      required String title,
      required IconData icon,
      required Color tone,
      required List<SettingsEntry> Function(WidgetRef) entries,
      String? subtitle,
      List<String> keywords = const [],
    }) {
      final children = entries(ref);
      return SettingsEntry(
        title: title,
        subtitle: subtitle ?? children.map((row) => row.title).join(' · '),
        icon: icon,
        iconTone: tone,
        keywords: keywords,
        children: children,
        onTap: () => _showGroup(title, entries),
      );
    }

    return [
      SettingsSectionSpec(
        title: s.accountAndSync,
        entries: [
          SettingsEntry(
            title: session.loggedIn
                ? session.username ?? s.cloudAccount
                : s.cloudAccount,
            subtitle: sync == null
                ? s.cloudAccountSubtitle
                : _syncSummary(context, sync),
            icon: CupertinoIcons.person_crop_circle,
            iconTone: toneData,
            keywords: [
              s.cloudAccount,
              '同步',
              'sync',
              '账号',
              'account',
              '云端',
              'cloud',
            ],
            onTap: () => context.push('/sync'),
            captureExpandOrigin: true,
          ),
        ],
      ),
      SettingsSectionSpec(
        title: s.libraryAndSources,
        entries: [
          SettingsEntry(
            title: s.platformApis,
            subtitle: s.platformApisSubtitle(
              ref.watch(importedPlatformsProvider).length,
            ),
            icon: CupertinoIcons.globe,
            iconTone: toneSources,
            keywords: const [
              '接口',
              'api',
              '平台',
              'platform',
              'endpoint',
              '请求',
              'request',
              '响应',
              'response',
              '音源管理',
              'manage sources',
            ],
            onTap: () => context.push('/platform-apis'),
            captureExpandOrigin: true,
          ),
          SettingsEntry(
            title: s.customSources,
            subtitle: switch (ref.watch(customSourcesProvider).length) {
              0 => s.customSourcesEmpty,
              final count => s.customSourcesCount(count),
            },
            icon: CupertinoIcons.cube_fill,
            iconTone: toneSources,
            keywords: const [
              '音源管理',
              'manage sources',
              '音源',
              'source',
              '自定义源',
              'custom sources',
              '插件',
              'plugin',
            ],
            onTap: () => context.push('/custom-source'),
            captureExpandOrigin: true,
          ),
          SettingsEntry(
            title: s.nasServer,
            subtitle: platformPickerDescription(
              'subsonic',
              locale: Localizations.localeOf(context),
            ),
            icon: CupertinoIcons.tray_2_fill,
            iconTone: toneSources,
            keywords: const ['nas', 'subsonic', '服务器', 'server', '乐库', '自建'],
            onTap: () => context.push('/subsonic-settings'),
            captureExpandOrigin: true,
          ),
          SettingsEntry(
            title: s.localMusicSettings,
            subtitle: s.localLibrarySubtitle,
            icon: CupertinoIcons.folder_open,
            iconTone: toneSources,
            keywords: const [
              '本地',
              'local',
              '扫描',
              'scan',
              '文件夹',
              'folder',
              '音乐库',
              'library',
              '规则',
              'rule',
              '过滤',
              'filter',
              '重复',
              'duplicate',
            ],
            onTap: () => context.push('/local-music'),
            captureExpandOrigin: true,
          ),
          if (!kIsWeb &&
              (Platform.isWindows || Platform.isMacOS || Platform.isLinux))
            group(
              title: s.fileAssociations,
              icon: CupertinoIcons.doc_on_doc,
              tone: toneSources,
              subtitle: Platform.isWindows ? s.selectAudio : s.audioDefaults,
              keywords: [
                '默认播放器',
                '打开方式',
                'default apps',
                ...audioMimeTypes.keys,
              ],
              entries: (_) => [
                if (Platform.isWindows)
                  SettingsEntry(
                    title: s.registerAudio,
                    subtitle: s.selectAudio,
                    icon: CupertinoIcons.gear,
                    iconTone: toneSources,
                    onTap: () => _associate(s),
                  )
                else
                  for (final ext in audioMimeTypes.keys)
                    SettingsEntry(
                      title: ext.toUpperCase(),
                      subtitle: s.confirmAudio,
                      icon: CupertinoIcons.music_note,
                      iconTone: toneSources,
                      onTap: () => _associate(s, ext),
                    ),
              ],
            ),
          SettingsEntry(
            title: s.searchPreferences,
            subtitle: hiddenKeywords.isEmpty
                ? s.searchFilterKeywords
                : '${s.searchFilterKeywords} · ${hiddenKeywords.join('、')}',
            icon: CupertinoIcons.search,
            iconTone: toneSources,
            keywords: const [
              '隐藏',
              '版本',
              '屏蔽',
              '伴奏',
              'live',
              'remix',
              'keyword',
              'filter',
            ],
            onTap: _showSearchPreferences,
          ),
        ],
      ),
      SettingsSectionSpec(
        title: s.playbackAndSound,
        entries: [
          SettingsEntry(
            title: s.audioQuality,
            subtitle: _getQualityName(audioQuality),
            icon: CupertinoIcons.waveform,
            iconTone: tonePlayback,
            keywords: const [
              '音质',
              'quality',
              '码率',
              'bitrate',
              '无损',
              'flac',
              'hires',
              '音效',
            ],
            onTap: () => _showAudioQualityDialog(context, ref),
          ),
          SettingsEntry(
            title: s.equalizer,
            subtitle: equalizerSubtitle(
              ref.watch(equalizerProvider),
              locale: Localizations.localeOf(context),
            ),
            icon: CupertinoIcons.slider_horizontal_3,
            iconTone: tonePlayback,
            keywords: const [
              '均衡器',
              'equalizer',
              'eq',
              '音效',
              'sound effects',
              '低音',
              'bass',
              '频段',
              '交叉馈送',
              'crossfeed',
              '响度',
              'loudness',
              '削波',
              'limiter',
            ],
            onTap: () => context.push('/equalizer'),
            captureExpandOrigin: true,
          ),
          SettingsEntry(
            title: s.autoResume,
            subtitle: s.autoResumeSubtitle,
            icon: CupertinoIcons.play_circle,
            iconTone: tonePlayback,
            keywords: const [
              '续播',
              'resume',
              'autoplay',
              '自动播放',
              '自动恢复播放',
              '接着播',
            ],
            toggleValue: ref.watch(autoResumePlaybackProvider),
            onToggle: (value) {
              ref
                  .read(autoResumePlaybackProvider.notifier)
                  .setAutoResume(value);
            },
          ),
          if (!kIsWeb &&
              (defaultTargetPlatform == TargetPlatform.android ||
                  defaultTargetPlatform == TargetPlatform.iOS ||
                  Platform.operatingSystem == 'ohos'))
            SettingsEntry(
              title: s.resumeAfterInterruption,
              subtitle: s.resumeAfterInterruptionSubtitle,
              icon: CupertinoIcons.play_circle_fill,
              iconTone: tonePlayback,
              keywords: const [
                '音频焦点',
                '打断',
                '中断',
                '来电',
                '自动恢复播放',
                '续播',
                'audio focus',
                'other apps',
                'phone call',
              ],
              toggleValue: ref.watch(resumeAfterInterruptionProvider),
              onToggle: (value) async {
                try {
                  await ref
                      .read(resumeAfterInterruptionProvider.notifier)
                      .setEnabled(value);
                } catch (_) {
                  if (context.mounted) {
                    showAppNotification(
                      s.saveFailed,
                      type: AppNotificationType.error,
                    );
                  }
                }
              },
            ),
          SettingsEntry(
            title: s.skipSilence,
            subtitle: s.skipSilenceSubtitle,
            icon: CupertinoIcons.forward_fill,
            iconTone: tonePlayback,
            keywords: const ['静音', 'silence', '跳过', 'skip', '空白', 'gapless'],
            toggleValue: ref.watch(skipSilenceEnabledProvider),
            onToggle: (value) {
              ref.read(skipSilenceEnabledProvider.notifier).setEnabled(value);
            },
          ),
          SettingsEntry(
            title: s.playbackFade,
            subtitle: s.playbackFadeSubtitle,
            icon: CupertinoIcons.waveform,
            iconTone: tonePlayback,
            keywords: const ['淡入', '淡出', 'fade', '爆音', 'pop', '渐变', 'ramp'],
            toggleValue: ref.watch(playbackFadeEnabledProvider),
            onToggle: (value) {
              ref.read(playbackFadeEnabledProvider.notifier).setEnabled(value);
            },
          ),
          SettingsEntry(
            title: s.sleepTimer,
            subtitle: sleepTimerSubtitle(
              ref.read(sleepTimerProvider),
              locale: Localizations.localeOf(context),
            ),
            subtitleBuilder: (_) => const _SleepTimerSubtitle(),
            icon: CupertinoIcons.moon_fill,
            iconTone: tonePlayback,
            keywords: const ['睡眠', 'sleep', '定时', 'timer', '关闭播放', '睡前'],
            onTap: () => _showSleepTimerMenu(context, ref),
            trailing: const _SleepTimerTrailing(),
          ),
          // 只有设备具备 Car Kit 能力（鸿蒙 + 支持的机型）时才给这个入口；
          // 其它平台永远停在 unsupported，留着只会显示「此设备不支持」。
          if (ref.watch(carConnectionProvider) != CarConnection.unsupported)
            SettingsEntry(
              title: s.carMode,
              subtitle: carModeStatusText(ref.watch(carConnectionProvider), s),
              icon: CupertinoIcons.car_fill,
              iconTone: tonePlayback,
              keywords: const ['车机', 'car', 'hicar', '车载', '投屏', '驾驶'],
              onTap: () => showCarModeSheet(context, ref),
            ),
          if (androidFloatingPlayerSupported)
            SettingsEntry(
              title: s.floatingPlayer,
              subtitle: s.floatingPlayerSubtitle,
              icon: CupertinoIcons.rectangle_on_rectangle,
              iconTone: tonePlayback,
              keywords: const ['悬浮', 'floating', '浮窗', 'overlay', '小窗', '桌面'],
              toggleValue: ref.watch(androidFloatingPlayerProvider),
              onToggle: (value) => _setFloatingPlayer(context, ref, value),
            ),
        ],
      ),
      SettingsSectionSpec(
        title: s.appearanceAndPlayer,
        entries: [
          SettingsEntry(
            title: s.themeModeRow,
            subtitle: switch (themeMode) {
              ThemeMode.light => s.lightMode,
              ThemeMode.dark => s.darkMode,
              ThemeMode.system => s.followSystem,
            },
            icon: CupertinoIcons.circle_lefthalf_fill,
            iconTone: toneAppearance,
            keywords: const [
              '深色',
              'dark',
              '夜间',
              'night',
              '浅色',
              'light',
              '主题',
              'theme',
              '跟随',
              'system',
              '自动',
            ],
            onTap: () => showKoyzeSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (_) => const _ThemeModePickerDialog(),
            ),
          ),
          if (DesktopType.enabled(context))
            SettingsEntry(
              title: s.desktopFont,
              subtitle: _desktopFontName(
                s,
                ref.watch(desktopFontProvider).valueOrNull,
              ),
              icon: CupertinoIcons.textformat,
              iconTone: toneAppearance,
              keywords: const ['字体', 'font', 'Inter', '思源黑体', 'ttf', 'otf'],
              onTap: () => showKoyzeSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (_) => const _DesktopFontPicker(),
              ),
            ),
          SettingsEntry(
            title: s.themeColor,
            // 跟随封面是强调色的一种来源，开关收进了强调色面板（见
            // [_ThemeColorPickerDialog]），这里只回显当前状态。
            subtitle: followsCover
                ? s.accentFollowsCover
                : s.themeColorSubtitle,
            icon: CupertinoIcons.paintbrush,
            iconTone: toneAppearance,
            keywords: const [
              '主题',
              'theme',
              '颜色',
              'color',
              '配色',
              'accent',
              '强调色',
              '封面',
              'cover',
              '取色',
              '跟随',
              'follow',
              'palette',
              'artwork',
            ],
            onTap: () => _showThemeColorDialog(context),
            trailing: const _AccentColorTrailing(),
          ),
          SettingsEntry(
            title: s.glassEffect,
            subtitle: s.glassEffectSummary(
              (glassOpacity * 100).round(),
              (glassBlur * 100).round(),
            ),
            icon: CupertinoIcons.drop,
            iconTone: toneAppearance,
            keywords: const [
              '不透明度',
              'opacity',
              '透明',
              'transparent',
              '虚化',
              '模糊',
              'blur',
              '毛玻璃',
              'glass',
              '液态玻璃',
              'liquid',
              '折射',
              'refraction',
              '质感',
              'surface',
            ],
            onTap: () => showGlassEffectSheet(context),
          ),
          if (!DesktopShellScope.isDesktopOf(context))
            SettingsEntry(
              title: s.pageTransition,
              subtitle: _pageTransitionStyleLabel(s, pageTransitionStyle),
              icon: CupertinoIcons.square_stack_3d_up,
              iconTone: toneAppearance,
              keywords: const [
                '转场',
                '过渡',
                '动画',
                '退出',
                '关闭',
                '缩放',
                '滑出',
                'transition',
                'animation',
                'morph',
                'slide',
              ],
              onTap: () => _showPageTransitionDialog(context),
            ),
          group(
            title: s.miniPlayer,
            subtitle: s.miniPlayerSummary,
            icon: CupertinoIcons.list_bullet,
            tone: toneAppearance,
            keywords: const ['迷你播放条', '底部播放栏', 'mini player'],
            entries: (scope) => miniPlayerOptions(
              context,
              ref,
              scope.watch(miniPlayerSettingsProvider),
              toneAppearance,
            ),
          ),
          group(
            title: s.fullScreenPlayer,
            icon: CupertinoIcons.music_albums_fill,
            tone: toneAppearance,
            keywords: [
              s.playerCoverStyle,
              s.coverTransition,
              if (spectrumSupported) s.playerSpectrumStyle,
            ],
            entries: (scope) {
              final spectrum = scope.watch(playerSpectrumProvider);
              return [
                SettingsEntry(
                  title: s.playerCoverStyle,
                  subtitle: coverStyleLabel(
                    s,
                    scope.watch(playerCoverStyleProvider),
                  ),
                  icon: CupertinoIcons.photo_on_rectangle,
                  iconTone: toneAppearance,
                  keywords: const [
                    '封面',
                    '唱片',
                    '黑胶',
                    'CD',
                    '叠放',
                    '相片',
                    'photo',
                    '相框',
                    'cover',
                    'vinyl',
                    'artwork',
                  ],
                  onTap: () => showCoverStyleSheet(context),
                ),
                SettingsEntry(
                  title: s.coverTransition,
                  subtitle: coverTransitionLabel(
                    s,
                    scope.watch(coverTransitionProvider),
                  ),
                  icon: CupertinoIcons.sparkles,
                  iconTone: toneAppearance,
                  keywords: const [
                    '切歌',
                    '封面',
                    '动效',
                    '转场',
                    '动画',
                    '切换',
                    'cover',
                    'transition',
                    'animation',
                  ],
                  onTap: () => showCoverTransitionSheet(context),
                ),
                SettingsEntry(
                  title: s.playerBackdrop,
                  subtitle:
                      '${s.backdropBlurShort} ${PlayerBackdrop.blurLabel(backdropBlur)} · ${s.backdropScrimShort} ${PlayerBackdrop.scrimLabel(backdropScrim)}',
                  icon: CupertinoIcons.photo_fill,
                  iconTone: toneAppearance,
                  keywords: const [
                    '背景',
                    'background',
                    '模糊',
                    'blur',
                    '遮罩',
                    'scrim',
                    '透明度',
                    'opacity',
                    '播放页',
                    '封面',
                    'cover',
                    '虚化',
                  ],
                  onTap: () => showPlayerBackdropSheet(context),
                ),
                if (scope.watch(playerSpectrumSupportedProvider)) ...[
                  SettingsEntry(
                    title: s.playerSpectrum,
                    subtitle: s.playerSpectrumSubtitle,
                    icon: CupertinoIcons.chart_bar_fill,
                    iconTone: toneAppearance,
                    keywords: const [
                      '频谱',
                      'spectrum',
                      '可视化',
                      'visualizer',
                      '律动',
                    ],
                    toggleValue: spectrum.enabled,
                    onToggle: (value) => ref
                        .read(playerSpectrumProvider.notifier)
                        .setEnabled(value),
                  ),
                  // 样式只在开着时有意义，和预缓存数量同一套从属关系。
                  if (spectrum.enabled)
                    SettingsEntry(
                      title: s.playerSpectrumStyle,
                      subtitle: spectrumStyleLabel(s, spectrum.style),
                      icon: CupertinoIcons.paintbrush_fill,
                      iconTone: toneAppearance,
                      keywords: const [
                        '样式',
                        'style',
                        '频谱',
                        'spectrum',
                        '光点',
                        '柱状',
                      ],
                      onTap: () => showSpectrumStyleSheet(context, ref),
                    ),
                ],
              ];
            },
          ),
          group(
            title: s.screenAndLayout,
            icon: CupertinoIcons.device_phone_landscape,
            tone: toneAppearance,
            entries: (scope) => [
              SettingsEntry(
                title: s.forceLandscape,
                subtitle: s.forceLandscapeSubtitle,
                icon: CupertinoIcons.device_phone_landscape,
                iconTone: toneAppearance,
                keywords: const [
                  '横屏',
                  'landscape',
                  '旋转',
                  'rotate',
                  '方向',
                  'orientation',
                ],
                toggleValue: scope.watch(forceLandscapeProvider),
                onToggle: (value) {
                  ref.read(forceLandscapeProvider.notifier).setEnabled(value);
                },
              ),
              if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
                SettingsEntry(
                  title: '电视模式（桌面布局）',
                  subtitle: AndroidTvPlatform.compileTimeForced
                      ? '当前为 Android TV 专属版，已默认启用桌面三栏布局与遥控器操控'
                      : '使用桌面端三栏布局并支持遥控器方向键、确认键与菜单键操控',
                  icon: CupertinoIcons.tv,
                  iconTone: toneAppearance,
                  keywords: const [
                    'tv',
                    '电视',
                    '遥控器',
                    '桌面',
                    'leanback',
                    'dpad',
                  ],
                  toggleValue: AndroidTvPlatform.compileTimeForced
                      ? null
                      : scope.watch(androidTvModeProvider),
                  onToggle: AndroidTvPlatform.compileTimeForced
                      ? null
                      : (value) {
                          ref
                              .read(androidTvModeProvider.notifier)
                              .setEnabled(value);
                        },
                ),
              if (sideNavigation ||
                  MediaQuery.orientationOf(scope.context) ==
                      Orientation.landscape)
                SettingsEntry(
                  title: s.landscapeScale,
                  subtitle: _landscapeScaleLabel(
                    s,
                    scope.watch(landscapeScaleProvider),
                  ),
                  icon: CupertinoIcons.crop,
                  iconTone: toneAppearance,
                  keywords: const [
                    '横屏缩放',
                    '缩放',
                    '比例',
                    'dpi',
                    '自动',
                    '1.0x',
                    '1.5x',
                    '2.0x',
                    'scale',
                    'landscape',
                  ],
                  onTap: () => _showLandscapeScaleDialog(context),
                ),
              SettingsEntry(
                title: s.simplifyEffects,
                subtitle: s.simplifyEffectsSubtitle,
                icon: CupertinoIcons.bolt_fill,
                iconTone: toneAppearance,
                keywords: const [
                  '动效',
                  'effects',
                  '动画',
                  'animation',
                  '流畅',
                  '性能',
                  'performance',
                ],
                toggleValue: scope.watch(simplifyEffectsProvider),
                onToggle: (value) {
                  ref.read(simplifyEffectsProvider.notifier).setEnabled(value);
                },
              ),
            ],
          ),
        ],
      ),
      SettingsSectionSpec(
        title: s.lyrics,
        entries: [
          SettingsEntry(
            title: s.lyricDisplay,
            subtitle: s.lyricDisplaySubtitle,
            icon: CupertinoIcons.captions_bubble_fill,
            iconTone: toneLyrics,
            keywords: const [
              '歌词',
              'lyric',
              '偏移',
              'offset',
              '对不上',
              '延迟',
              'delay',
              '字号',
              'font',
              '字体',
              'typeface',
              '大小',
              'size',
              '模糊',
              'blur',
              '景深',
              '逐字效果',
              '逐字歌词',
              '逐字高亮',
              'KTV',
              'karaoke',
              'word by word',
              '翻译',
              'translation',
            ],
            onTap: () => context.push('/lyric-display'),
            captureExpandOrigin: true,
          ),
          SettingsEntry(
            title: s.lockScreenLyric,
            subtitle: s.lockScreenLyricSubtitle,
            icon: CupertinoIcons.lock,
            iconTone: toneLyrics,
            keywords: const [
              '歌词',
              'lyric',
              '锁屏',
              'lock',
              '通知栏',
              'notification',
            ],
            toggleValue: ref.watch(lockScreenLyricEnabledProvider),
            onToggle: (value) {
              ref
                  .read(lockScreenLyricEnabledProvider.notifier)
                  .setEnabled(value);
            },
          ),
          if (Platform.isWindows || Platform.isLinux || Platform.isMacOS)
            group(
              title: s.desktopLyricWindow,
              icon: CupertinoIcons.desktopcomputer,
              tone: toneLyrics,
              subtitle: s.desktopLyricWindowSubtitle,
              keywords: [s.desktopLyricLock],
              entries: (scope) => [
                SettingsEntry(
                  title: s.showDesktopLyrics,
                  icon: CupertinoIcons.desktopcomputer,
                  iconTone: toneLyrics,
                  keywords: const ['桌面歌词', 'desktop lyrics', '歌词窗', 'overlay'],
                  toggleValue: scope.watch(desktopLyricEnabledProvider),
                  onToggle: (value) => ref
                      .read(desktopLyricEnabledProvider.notifier)
                      .setEnabled(value),
                ),
                // 锁定只在窗口开着时有意义。
                if (scope.watch(desktopLyricEnabledProvider))
                  SettingsEntry(
                    title: s.desktopLyricLock,
                    subtitle: s.desktopLyricLockSubtitle,
                    icon: CupertinoIcons.lock_shield_fill,
                    iconTone: toneLyrics,
                    keywords: const ['锁定歌词窗', 'click through', '穿透'],
                    toggleValue: scope.watch(desktopLyricLockedProvider),
                    onToggle: (value) => ref
                        .read(desktopLyricLockedProvider.notifier)
                        .setLocked(value),
                  ),
              ],
            ),
        ],
      ),
      SettingsSectionSpec(
        title: s.downloadsAndCache,
        entries: [
          group(
            title: s.downloadPreferences,
            icon: CupertinoIcons.arrow_down_to_line,
            tone: toneDownloads,
            subtitle:
                '${s.downloadQuality} · ${_getQualityName(ref.watch(downloadQualityProvider))}',
            entries: (scope) => [
              SettingsEntry(
                title: s.downloadQuality,
                subtitle: _getQualityName(scope.watch(downloadQualityProvider)),
                icon: CupertinoIcons.hifispeaker_fill,
                iconTone: toneDownloads,
                keywords: const [
                  '下载音质',
                  'download',
                  'quality',
                  '码率',
                  'bitrate',
                  '无损',
                ],
                onTap: () => _showDownloadQualityDialog(context, ref),
              ),
              SettingsEntry(
                title: s.wifiOnly,
                subtitle: s.wifiOnlySubtitle,
                icon: CupertinoIcons.wifi,
                iconTone: toneDownloads,
                keywords: const [
                  'wifi',
                  '无线',
                  '流量',
                  'data',
                  '网络',
                  'network',
                  '下载',
                ],
                toggleValue: scope.watch(wifiOnlyDownloadProvider),
                onToggle: (value) {
                  ref
                      .read(wifiOnlyDownloadProvider.notifier)
                      .setWifiOnly(value);
                  ref.read(setWifiOnlyDownloadProvider)(value);
                },
              ),
              SettingsEntry(
                title: s.downloadDirectory,
                subtitle:
                    scope.watch(downloadDirectoryProvider) ??
                    s.downloadDirectoryDefaultLocation,
                icon: CupertinoIcons.folder_open,
                iconTone: toneDownloads,
                keywords: [
                  s.downloadFolder,
                  '保存位置',
                  'download folder',
                  'directory',
                ],
                onTap: () => context.push('/download-folder'),
                captureExpandOrigin: true,
              ),
              SettingsEntry(
                title: s.downloadFileNaming,
                subtitle: _downloadFileNamingLabel(
                  s,
                  scope.watch(downloadFileNamingProvider),
                ),
                icon: CupertinoIcons.doc_text,
                iconTone: toneDownloads,
                keywords: const [
                  '文件名',
                  '命名',
                  '命名规则',
                  '歌曲名',
                  '歌手',
                  '专辑',
                  'file naming',
                  'filename',
                  'naming rule',
                  'download',
                ],
                onTap: () => _showDownloadFileNamingSheet(context),
              ),
              SettingsEntry(
                title: s.downloadManager,
                subtitle: s.downloadManagerSubtitle,
                icon: CupertinoIcons.arrow_down_circle_fill,
                iconTone: toneDownloads,
                keywords: const ['下载', 'download', '任务', '队列', 'queue'],
                onTap: () => context.push('/download'),
                captureExpandOrigin: true,
              ),
            ],
          ),
          group(
            title: s.cacheManagement,
            icon: CupertinoIcons.arrow_2_circlepath,
            tone: toneDownloads,
            keywords: [s.precacheCount],
            entries: (scope) => [
              SettingsEntry(
                title: s.precacheRecent,
                subtitle: s.precacheRecentSubtitle,
                icon: CupertinoIcons.arrow_2_circlepath,
                iconTone: toneDownloads,
                keywords: const [
                  '预缓存',
                  'precache',
                  '缓存',
                  'cache',
                  '常听',
                  'frequent',
                  '下载',
                ],
                toggleValue: scope.watch(precacheEnabledProvider),
                onToggle: (value) {
                  ref.read(precacheEnabledProvider.notifier).setEnabled(value);
                },
              ),
              if (scope.watch(precacheEnabledProvider))
                SettingsEntry(
                  title: s.precacheCount,
                  subtitle: s.precacheCountValue(
                    scope.watch(precacheCountProvider),
                  ),
                  icon: CupertinoIcons.list_number,
                  iconTone: toneDownloads,
                  keywords: const ['数量', 'count', '预缓存', 'precache'],
                  onTap: () => _showPrecacheCountDialog(context, ref),
                ),
              SettingsEntry(
                title: s.clearCache,
                subtitle: s.clearCacheSubtitle,
                icon: CupertinoIcons.trash,
                iconTone: toneDownloads,
                keywords: const ['缓存', 'cache', '清理', 'clean', '空间', 'storage'],
                onTap: () => _clearCache(context, ref),
              ),
            ],
          ),
        ],
      ),
      SettingsSectionSpec(
        title: s.dataAndPrivacy,
        entries: [
          group(
            title: s.backupAndRestore,
            icon: CupertinoIcons.cloud_upload,
            tone: toneData,
            entries: (scope) => [
              SettingsEntry(
                title: s.backup,
                subtitle: s.backupSubtitle,
                icon: CupertinoIcons.cloud_upload,
                iconTone: toneData,
                keywords: const ['备份', 'backup', '导出', 'export', '数据', 'data'],
                onTap: () => _backupData(context, ref),
              ),
              SettingsEntry(
                title: s.restore,
                subtitle: s.restoreSubtitle,
                icon: CupertinoIcons.arrow_counterclockwise,
                iconTone: toneData,
                keywords: const ['恢复', 'restore', '导入', 'import', '数据', 'data'],
                onTap: () => _restoreData(context, ref),
              ),
            ],
          ),
          SettingsEntry(
            title: s.listeningStats,
            subtitle: s.listeningStatsSubtitle,
            icon: CupertinoIcons.graph_square,
            iconTone: toneData,
            keywords: const ['统计', 'stats', '听歌', '报告', 'report', '数据'],
            onTap: () => context.push('/stats'),
            captureExpandOrigin: true,
          ),
        ],
      ),
      SettingsSectionSpec(
        title: s.general,
        entries: [
          SettingsEntry(
            title: s.language,
            subtitle: s.languageName(language),
            icon: CupertinoIcons.globe,
            iconTone: toneGeneral,
            keywords: const ['语言', 'language', '中文', 'english', '英文', '简体'],
            onTap: () => _showLanguageDialog(context),
          ),
          if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows)
            SettingsEntry(
              title: '关闭主窗口时',
              subtitle: _windowsCloseBehaviorLabel(
                ref.watch(windowsCloseBehaviorProvider),
              ),
              icon: CupertinoIcons.tray_full_fill,
              iconTone: toneGeneral,
              keywords: const [
                '关闭',
                '窗口',
                '托盘',
                '退出',
                '最小化',
                'close',
                'tray',
                'exit',
              ],
              onTap: () => _showWindowsCloseBehaviorDialog(context),
            ),
          SettingsEntry(
            title: s.resetSettings,
            subtitle: s.resetSettingsSubtitle,
            icon: CupertinoIcons.refresh_circled,
            iconTone: AppColors.error,
            keywords: const [
              '重置',
              'reset',
              '默认',
              'default',
              '恢复',
              'restore',
              '设置',
            ],
            onTap: () => _resetPreferences(context, ref),
          ),
        ],
      ),
      SettingsSectionSpec(
        title: s.about,
        entries: [
          SettingsEntry(
            title: s.checkUpdates,
            subtitle: switch (patch.phase) {
              HotUpdatePhase.ready => s.hotUpdateReady,
              HotUpdatePhase.rollback => s.hotUpdateRollback,
              HotUpdatePhase.available => s.hotUpdateTitle,
              HotUpdatePhase.downloading => s.hotUpdateDownloading,
              HotUpdatePhase.downloadFailed => s.hotUpdateDownloadFailed,
              _ => '',
            },
            trailing: Text(
              [
                kAppVersionLabel,
                if (patch.current case final number?) s.hotUpdatePatch(number),
              ].join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: settingsRowSubtitleStyle(AppColors.secondaryText(context)),
            ),
            icon: CupertinoIcons.arrow_down_circle_fill,
            iconTone: toneAbout,
            keywords: const [
              '更新',
              'update',
              '升级',
              'upgrade',
              '版本',
              'version',
              '新版本',
              '热更新',
              '补丁',
              'patch',
            ],
            onTap: () => showUpdateSheet(context),
          ),
          SettingsEntry(
            title: s.projectOnGitHub,
            icon: OctIcons.mark_github_16,
            iconTone: toneAbout,
            keywords: [
              s.githubProject,
              projectUrl,
              'GitHub',
              '项目',
              '开源',
              '源码',
              'repository',
            ],
            onTap: () => openProject(context),
          ),
          SettingsEntry(
            title: s.diagnostics,
            subtitle: s.diagnosticsSubtitle,
            icon: CupertinoIcons.ant_fill,
            iconTone: toneAbout,
            keywords: const [
              '日志',
              'log',
              '诊断',
              '诊断信息',
              'diagnostic information',
              'diagnostics',
              '反馈',
              'feedback',
              '排查',
            ],
            onTap: () => showDiagnosticLogOverlay(context),
          ),
          SettingsEntry(
            title: s.termsTitle,
            subtitle: s.termsEntrySubtitle,
            icon: CupertinoIcons.doc_text,
            iconTone: toneAbout,
            keywords: const [
              '条款',
              'terms',
              '免责',
              'disclaimer',
              '隐私',
              'privacy',
              '协议',
              'license',
              '版权',
              'copyright',
            ],
            onTap: () => context.push('/terms'),
            captureExpandOrigin: true,
          ),
        ],
      ),
    ];
  }

  String _syncSummary(BuildContext context, CloudSyncState sync) {
    final s = S.of(context);
    if (sync.phase == CloudSyncPhase.syncing) return s.syncing;
    if (sync.phase != CloudSyncPhase.idle) return sync.message ?? s.syncTitle;
    final time = sync.report?.completedAt.toLocal();
    if (time == null) return sync.message ?? s.cloudAccountSubtitle;
    final date = '${time.month}/${time.day}';
    final hh = time.hour.toString().padLeft(2, '0');
    final mm = time.minute.toString().padLeft(2, '0');
    return '${s.syncFinished} · $date $hh:$mm';
  }

  Future<void> _associate(S s, [String? ext]) async {
    try {
      await associateAudio(ext);
      showAppNotification(
        ext == null
            ? s.selectAudio
            : '${ext.toUpperCase()} · ${s.audioChanged}',
      );
    } on Object {
      showAppNotification(s.audioFailed);
    }
  }

  Future<void> _showGroup(
    String title,
    List<SettingsEntry> Function(WidgetRef) entries,
  ) async {
    final action = await showKoyzeSheet<VoidCallback>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => Consumer(
        builder: (context, scope, _) {
          return _SettingsOptionPanel(
            title: title,
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 8),
              children: [
                for (final child in entries(scope))
                  _buildEntry(
                    context,
                    child,
                    onNavigate: () => Navigator.pop(sheet, child.onTap),
                  ),
              ],
            ),
          );
        },
      ),
    );
    if (mounted) action?.call();
  }

  Future<void> _showSearchPreferences() async {
    final s = S.of(context);
    var draft = ref.read(searchHiddenKeywordsProvider).join(', ');
    final controller = TextEditingController(text: draft);
    final result = await showKoyzeSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheet).bottom),
        child: _SettingsOptionPanel(
          title: s.searchPreferences,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  s.searchFilterKeywords,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.secondaryText(sheet),
                  ),
                ),
                const SizedBox(height: 6),
                CupertinoTextField(
                  controller: controller,
                  minLines: 2,
                  maxLines: 5,
                  onChanged: (text) => draft = text,
                  placeholder: s.searchFilterExample,
                  placeholderStyle: TextStyle(
                    color: AppColors.mutedText(sheet),
                  ),
                  style: TextStyle(
                    color: AppColors.onScaffold(sheet),
                    fontSize: 14,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.fill(sheet),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.hairline(sheet)),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  s.searchFilterHelp,
                  style: settingsRowSubtitleStyle(
                    AppColors.secondaryText(sheet),
                  ),
                ),
                const SizedBox(height: 16),
                CupertinoButton.filled(
                  onPressed: () => Navigator.pop(sheet, draft),
                  child: Text(s.save),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    controller.dispose();
    if (result == null || !mounted) return;
    try {
      await ref.read(searchHiddenKeywordsProvider.notifier).save(result);
    } catch (_) {
      if (mounted) {
        showAppNotification(s.saveFailed, type: AppNotificationType.error);
      }
    }
  }

  /// 分区卡片管理整体图层，跳转行由 [_SettingsNavTile] 提供独立的展开动画起点。
  Widget _buildEntry(
    BuildContext context,
    SettingsEntry entry, {
    VoidCallback? onNavigate,
  }) {
    if (entry.isToggle) {
      return _buildSwitchTile(
        context,
        entry.title,
        entry.subtitle,
        entry.toggleValue!,
        entry.onToggle!,
        icon: entry.icon,
        iconTone: entry.iconTone,
      );
    }
    return _SettingsNavTile(
      title: entry.title,
      subtitle: entry.subtitle,
      subtitleBuilder: entry.subtitleBuilder,
      icon: entry.icon,
      iconTone: entry.iconTone,
      onTap: entry.onTap == null ? () {} : onNavigate ?? entry.onTap!,
      trailing: entry.trailing,
      captureExpandOrigin: entry.captureExpandOrigin,
    );
  }

  /// 带开关的一行。
  ///
  /// 整行都能点：以前只有右边那颗开关能吃点击，用户按习惯点标题（尤其是
  /// 手指落在副标题上）完全没反应，看起来就像「这个设置不起作用」。
  /// 现在和系统 `SwitchListTile` 一样，点行任意位置都翻转。
  ///
  /// 开关本身套 `IgnorePointer`：它的手势交给外层这一层统一处理，否则按在
  /// 开关上会连着触发两次（先开关、再整行），切回去等于没变。
  Widget _buildSwitchTile(
    BuildContext context,
    String title,
    String subtitle,
    bool value,
    ValueChanged<bool> onChanged, {
    IconData? icon,
    Color? iconTone,
  }) {
    void toggle() {
      unawaited(HapticFeedback.selectionClick());
      onChanged(!value);
    }

    return MergeSemantics(
      child: Builder(
        builder: (rowContext) {
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: toggle,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              // 三种行（纯标题 / 带副标题 / 带开关）统一到同一高度，见
              // [kSettingsRowMinHeight]。
              constraints: const BoxConstraints(
                minHeight: kSettingsRowMinHeight,
              ),
              child: Row(
                children: [
                  if (icon != null) ...[
                    SettingsRowIconBadge(icon: icon, tone: iconTone),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: settingsRowTitleStyle(
                            AppColors.onScaffold(rowContext),
                          ),
                        ),
                        if (subtitle.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            subtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: settingsRowSubtitleStyle(
                              AppColors.secondaryText(rowContext),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  IgnorePointer(
                    child: FxSwitch(
                      value: value,
                      onChanged: onChanged,
                      // 行高由 kSettingsRowMinHeight 统一保证，开关不必再撑
                      // 到 48——否则带开关的行会比别的行高出 8。
                      height: 40,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  String _getQualityName(AudioQualityOption quality) =>
      qualityName(quality, locale: Localizations.localeOf(context));

  void _showSleepTimerMenu(BuildContext context, WidgetRef ref) {
    showSleepTimerSheet(context, ref);
  }

  void _showLanguageDialog(BuildContext context) {
    showKoyzeSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _LanguagePickerDialog(),
    );
  }

  String _windowsCloseBehaviorLabel(WindowsCloseBehavior behavior) {
    return switch (behavior) {
      WindowsCloseBehavior.ask => '每次询问',
      WindowsCloseBehavior.tray => '最小化到系统托盘',
      WindowsCloseBehavior.exit => '完全退出应用',
    };
  }

  void _showWindowsCloseBehaviorDialog(BuildContext context) {
    showKoyzeSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _WindowsCloseBehaviorPickerDialog(),
    );
  }

  void _showLandscapeScaleDialog(BuildContext context) {
    showKoyzeSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _LandscapeScalePickerDialog(),
    );
  }

  void _showPageTransitionDialog(BuildContext context) {
    showKoyzeSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _PageTransitionPickerDialog(),
    );
  }

  void _showThemeColorDialog(BuildContext context) {
    showKoyzeSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _ThemeColorPickerDialog(),
    );
  }

  void _showAudioQualityDialog(BuildContext context, WidgetRef ref) {
    _showQualityDialog(context, ref, S.of(context).chooseQuality, false);
  }

  void _showPrecacheCountDialog(BuildContext context, WidgetRef ref) {
    showKoyzeSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _PrecacheCountPicker(title: S.of(context).precacheCount),
    );
  }

  void _showDownloadQualityDialog(BuildContext context, WidgetRef ref) {
    _showQualityDialog(context, ref, S.of(context).chooseDownloadQuality, true);
  }

  void _showDownloadFileNamingSheet(BuildContext context) {
    showKoyzeSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _DownloadFileNamingSheet(),
    );
  }

  void _showQualityDialog(
    BuildContext context,
    WidgetRef ref,
    String title,
    bool isDownload,
  ) {
    showKoyzeSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) =>
          _QualityPickerDialog(title: title, isDownload: isDownload),
    );
  }

  Future<void> _resetPreferences(BuildContext context, WidgetRef ref) async {
    final s = S.of(context);
    final confirmed = await showKoyzeDialog<bool>(
      context: context,
      builder: (context) => KoyzeDialog(
        title: Text(s.resetSettings),
        content: Text(s.resetSettingsConfirm),
        actions: [
          CupertinoButton(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            onPressed: () => Navigator.pop(context, false),
            child: Text(s.cancel),
          ),
          CupertinoButton(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            color: AppColors.error,
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              s.resetSettingsAction,
              style: const TextStyle(color: CupertinoColors.white),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      final storage = await StorageService.instance;
      final hadCustomDownloadDirectory =
          ref.read(downloadDirectoryProvider) != null;
      final removed = await resetPreferences(storage);
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
        await ref
            .read(windowsCloseBehaviorProvider.notifier)
            .setBehavior(WindowsCloseBehavior.ask);
      }
      // 下载目录是「运行中的服务 + 持久化设置」两份状态，只删存储的话，
      // 本次进程还会继续往旧的目录里写，界面上也还显示旧路径。这里补一次
      // 真正的切换（失败就保持现状，不影响其它项已恢复的默认值）。
      if (hadCustomDownloadDirectory) {
        try {
          await ref.read(switchDownloadDirectoryProvider)(null);
        } catch (error) {
          AppLog.instance.record(
            'settings.reset',
            'restoring the default download directory failed: $error',
            level: AppLogLevel.warning,
          );
        }
      }
      // 通知每个设置项重新读取：它们各自持有内存值，只删存储不会刷新界面。
      for (final provider in <ProviderOrFamily>[
        themeModeProvider,
        accentColorProvider,
        audioQualityProvider,
        downloadQualityProvider,
        wifiOnlyDownloadProvider,
        downloadFileNamingProvider,
        autoResumePlaybackProvider,
        resumeAfterInterruptionProvider,
        androidFloatingPlayerProvider,
        forceLandscapeProvider,
        androidTvModeProvider,
        landscapeScaleProvider,
        simplifyEffectsProvider,
        playbackVolumeProvider,
        playbackSpeedProvider,
        pitchSemitonesProvider,
        skipSilenceEnabledProvider,
        playbackFadeEnabledProvider,
        lockScreenLyricEnabledProvider,
        desktopLyricEnabledProvider,
        desktopLyricLockedProvider,
        desktopLyricFontSizeProvider,
        precacheEnabledProvider,
        precacheCountProvider,
        defaultSearchPlatformProvider,
        searchHiddenKeywordsProvider,
        playerCoverStyleProvider,
        coverTransitionProvider,
        pageTransitionStyleProvider,
        playerBackdropBlurProvider,
        miniPlayerSettingsProvider,
        playerBackdropScrimProvider,
        glassOpacityProvider,
        equalizerProvider,
        localMusicLibraryProvider,
        // 歌词与外观：这些键现在也会被清掉，不重新读一遍会留着内存里的旧值，
        // 界面上看起来就是「点了恢复默认，但有的项没变」。
        lyricOffsetProvider,
        lyricScaleProvider,
        lyricAlignProvider,
        lyricTextAlignProvider,
        lyricTranslationProvider,
        lyricWordModeProvider,
        lyricWordEffectProvider,
        lyricBlurProvider,
        lyricEntranceProvider,
        coverThemedAccentProvider,
        flowingBackdropProvider,
        carModePreferenceProvider,
        lyricFontProvider,
        if (DesktopType.supported) desktopFontProvider,
      ]) {
        ref.invalidate(provider);
      }
      ref.read(setDownloadFileNamingProvider)(
        DownloadFileNamingRule.singerDashSong,
      );
      if (!context.mounted) return;
      showAppNotification(
        s.resetSettingsDone(removed),
        type: AppNotificationType.success,
      );
    } catch (error) {
      if (!context.mounted) return;
      showAppNotification(
        s.resetSettingsFailed('$error'),
        type: AppNotificationType.error,
      );
    }
  }

  Future<void> _backupData(BuildContext context, WidgetRef ref) async {
    // context 在首个 await 后可能失效，先取出对话框标题。
    final exportTitle = S.of(context).exportBackupTitle;
    try {
      final storage = await StorageService.instance;
      final playlists = await ref
          .read(playlistServiceProvider)
          .getAllPlaylists();
      final playlistSnapshot = const PlaylistSnapshotCodec().encode(
        PlaylistSnapshot(schemaVersion: 1, playlists: playlists),
      );
      final backup = <String, dynamic>{
        'version': 1,
        'timestamp': DateTime.now().toIso8601String(),
        'playlists': jsonDecode(playlistSnapshot),
        'search_history': storage.getStringList('search_history'),
        'theme_mode': storage.getInt('theme_mode'),
        'audio_quality': storage.getInt('audio_quality'),
        'download_quality': storage.getInt('download_quality'),
        'wifi_only_download': storage.getBool('wifi_only_download'),
      };

      backup['auto_resume_playback'] = storage.getBool('auto_resume_playback');
      backup['default_search_platform'] = storage.getString(
        'default_search_platform',
      );
      // 其余可同步设置统一从同步目录派生：写一份「键 → 当前值」，
      // 不再手写 21 个 getX，避免备份与同步目录再次漂移。
      final additional = <String, dynamic>{};
      for (final setting in kSyncableSettings) {
        if (kTopLevelBackupSettingKeys.contains(setting.key)) continue;
        final value = storage.get(setting.key);
        if (value != null) additional[setting.key] = value;
      }
      final localDirs = storage.getStringList('local_music_dirs_v1');
      if (localDirs.isNotEmpty) {
        additional['local_music_dirs_v1'] = localDirs;
      }
      final downloadDir = storage.getString('local_music_download_dir_v1');
      if (downloadDir != null && downloadDir.isNotEmpty) {
        additional['local_music_download_dir_v1'] = downloadDir;
      }
      final customSourcesRaw = storage.getString('custom_sources');
      if (customSourcesRaw != null && customSourcesRaw.isNotEmpty) {
        try {
          final decoded = jsonDecode(customSourcesRaw);
          if (decoded is List && decoded.isNotEmpty) {
            additional['custom_sources'] = decoded;
          } else if (decoded is! List) {
            additional['custom_sources'] = customSourcesRaw;
          }
        } catch (_) {
          additional['custom_sources'] = customSourcesRaw;
        }
      }
      backup['additional_settings'] = additional;

      // 用户内容：评分、导入平台、AI 定时、推荐调校、播放历史、可播放曲目、
      // 均衡器、扫描规则、刮削身份。空集合不写，避免把本机内容按空覆盖。
      final ratings = storage.getString('sync_ratings_v1');
      if (ratings != null) backup['ratings'] = jsonDecode(ratings);
      final platforms = storage.getString('imported_platforms_v1');
      final decodedPlatforms = decodeImportedPlatforms(platforms);
      if (decodedPlatforms.isNotEmpty) {
        backup['imported_platforms'] = [
          for (final platform in decodedPlatforms) platform.toJson(),
        ];
      }
      final schedules = storage.getJsonList('ai_schedules_v1');
      if (schedules.isNotEmpty) backup['ai_schedules'] = schedules;
      final tuning = storage.getJson('recommendation_tuning_v1');
      if (tuning != null) backup['recommendation_tuning'] = tuning;
      final history = storage.getJsonList('play_history_v1');
      if (history.isNotEmpty) {
        // 与导入侧的上限对齐：历史本来最多存 5000 条，这里再兜一次，
        // 防止旧数据或手改过的存储产出一份自己都读不回来的备份。
        backup['play_history'] = history.length > 5000
            ? history.sublist(0, 5000)
            : history;
      }
      final playable = storage.getJson('playable_songs_v1');
      if (playable != null) backup['playable_songs'] = playable;
      final equalizer = storage.getJson('equalizer_settings_v1');
      if (equalizer != null) backup['equalizer_settings'] = equalizer;
      final scanRules = storage.getJson('local_scan_rules_v1');
      if (scanRules != null) backup['local_scan_rules'] = scanRules;
      final scrape = storage.getJsonList('music_scrape_v1');
      if (scrape.isNotEmpty) {
        // 刮削身份按曲目存，大库可能上万条。导入侧的总条目预算也是 20000，
        // 超出部分导出就会变成「导得出去、读不回来」。
        backup['music_scrape'] = scrape.length > 20000
            ? scrape.sublist(0, 20000)
            : scrape;
      }

      final jsonStr = const JsonEncoder.withIndent('  ').convert(backup);
      final bytes = Uint8List.fromList(utf8.encode(jsonStr));
      final fileName =
          'koyze_backup_${DateTime.now().millisecondsSinceEpoch}.$backupExtension';
      final savedPath = await FilePicker.saveFile(
        dialogTitle: exportTitle,
        fileName: fileName,
        type: saveFileNeedsBytes ? FileType.any : FileType.custom,
        allowedExtensions: saveFileNeedsBytes ? null : const [backupExtension],
        // 鸿蒙与 Android / iOS 同一条原生保存通道：不传字节会直接抛
        // `ArgumentError`。原先只判 Android/iOS，鸿蒙上导出必失败。
        bytes: saveFileNeedsBytes ? bytes : null,
      );
      if (savedPath == null) return;
      // 反过来，鸿蒙返回的是 `file://docs/...` 而非可写路径，再拿去
      // `File(...)` 会报 13900002。只有「只给路径」的平台才需要自己写。
      if (callerWritesSavedFile) {
        await File(savedPath).writeAsString(jsonStr);
      }

      if (context.mounted) {
        showAppNotification(
          S.of(context).backupExported(savedPath),
          type: AppNotificationType.success,
        );
      }
    } catch (e) {
      if (context.mounted) {
        showAppNotification(
          S.of(context).backupFailed(e),
          type: AppNotificationType.error,
        );
      }
    }
  }

  Future<void> _restoreData(BuildContext context, WidgetRef ref) async {
    try {
      // Android/iOS 按 MIME/UTI 筛选，未知扩展名可能被隐藏。选完再检查文件名和内容。
      final filterByName = Platform.isAndroid || Platform.isIOS;
      final result = await FilePicker.pickFiles(
        type: filterByName ? FileType.any : FileType.custom,
        allowedExtensions: filterByName ? null : backupImportExtensions,
      );
      if (result == null || result.files.isEmpty) return;

      final selected = result.files.first;
      if (!isBackupFileName(selected.name) || selected.path == null) {
        if (context.mounted) {
          showAppNotification(
            S.of(context).backupFileRequired,
            type: AppNotificationType.error,
          );
        }
        return;
      }
      final file = File(selected.path!);
      final bytes = await readFileBytesBounded(
        file,
        maximumBytes: BackupLimits.maximumFileBytes,
      );
      final data = decodeBackup(utf8.decode(bytes, allowMalformed: false));
      await BackupRestoreCoordinator(
        storage: await StorageService.instance,
        playlists: ref.read(playlistServiceProvider),
        publishCommitted: (data) {
          ref
              .read(searchHistoryProvider.notifier)
              .applyCommitted(data.searchHistory);
          ref.read(themeModeProvider.notifier).applyCommitted(data.themeMode);
          ref
              .read(audioQualityProvider.notifier)
              .applyCommitted(data.audioQuality);
          ref
              .read(downloadQualityProvider.notifier)
              .applyCommitted(data.downloadQuality);
          ref
              .read(wifiOnlyDownloadProvider.notifier)
              .applyCommitted(data.wifiOnlyDownload);
          ref.read(setWifiOnlyDownloadProvider)(data.wifiOnlyDownload);
          ref
              .read(autoResumePlaybackProvider.notifier)
              .applyCommitted(data.autoResumePlayback);
          ref
              .read(defaultSearchPlatformProvider.notifier)
              .applyCommitted(data.defaultSearchPlatform);
          final language = data.additionalSettings['app_language'];
          if (language is String) {
            ref
                .read(appLanguageProvider.notifier)
                .applyCommitted(AppLanguage.parse(language));
          }
          // 其余设置与用户内容已被 BackupRestoreCoordinator 写回存储，
          // 这里让每个内存持有者重新读一遍，避免界面留着旧值。
          for (final provider in <ProviderOrFamily>[
            accentColorProvider,
            playerCoverStyleProvider,
            coverTransitionProvider,
            pageTransitionStyleProvider,
            playerBackdropBlurProvider,
            miniPlayerSettingsProvider,
            playerBackdropScrimProvider,
            glassOpacityProvider,
            glassBlurProvider,
            liquidGlassProvider,
            skipSilenceEnabledProvider,
            lockScreenLyricEnabledProvider,
            lyricTranslationProvider,
            lyricWordModeProvider,
            lyricWordEffectProvider,
            lyricScaleProvider,
            lyricAlignProvider,
            lyricTextAlignProvider,
            lyricBlurProvider,
            lyricEntranceProvider,
            precacheEnabledProvider,
            precacheCountProvider,
            audioEnhancementProvider,
            playerSpectrumProvider,
            leaderboardLayoutProvider,
            homeQuickSettingsProvider,
            equalizerProvider,
            playHistoryStoreProvider,
            playableSongStoreProvider,
            ratingServiceProvider,
            importedPlatformsProvider,
            aiSchedulesProvider,
            localMusicLibraryProvider,
            musicScrapeStoreProvider,
          ]) {
            ref.invalidate(provider);
          }
        },
      ).restore(data);

      if (context.mounted) {
        showAppNotification(
          S.of(context).restoreSucceeded,
          type: AppNotificationType.success,
        );
      }
    } catch (e) {
      if (context.mounted) {
        showAppNotification(
          S.of(context).restoreFailed(e),
          type: AppNotificationType.error,
        );
      }
    }
  }

  Future<void> _clearCache(BuildContext context, WidgetRef ref) async {
    final selected = <AppCacheCategory>{...AppCacheCategory.values};
    final copy = S.of(context);
    final choices =
        <({AppCacheCategory category, String title, String subtitle})>[
          (
            category: AppCacheCategory.playback,
            title: copy.playbackCache,
            subtitle: copy.playbackCacheSubtitle,
          ),
          (
            category: AppCacheCategory.artwork,
            title: copy.artworkCache,
            subtitle: copy.artworkCacheSubtitle,
          ),
          (
            category: AppCacheCategory.temporaryFiles,
            title: copy.tempFiles,
            subtitle: copy.tempFilesSubtitle,
          ),
        ];
    final confirmed = await showKoyzeDialog<Set<AppCacheCategory>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) {
          final allSelected = selected.length == AppCacheCategory.values.length;
          final selectAllValue = allSelected
              ? true
              : selected.isEmpty
              ? false
              : null;
          return KoyzeDialog(
            backgroundColor: AppColors.dialogBg(context),
            title: Text(
              copy.chooseCache,
              style: TextStyle(color: AppColors.onScaffold(context)),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CupertinoListTile(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    onTap: () {
                      setState(() {
                        selected.clear();
                        if (selectAllValue != true) {
                          selected.addAll(AppCacheCategory.values);
                        }
                      });
                    },
                    leading: CupertinoCheckbox(
                      value: selectAllValue,
                      tristate: true,
                      activeColor: AppColors.accentOf(context),
                      onChanged: (value) {
                        setState(() {
                          selected.clear();
                          if (value != false) {
                            selected.addAll(AppCacheCategory.values);
                          }
                        });
                      },
                    ),
                    title: Text(
                      copy.selectAll,
                      style: TextStyle(
                        color: AppColors.onScaffold(context),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const CupertinoDivider(height: 1),
                  ...choices.map((choice) {
                    final checked = selected.contains(choice.category);
                    void toggle(bool? value) {
                      setState(() {
                        if (value == true) {
                          selected.add(choice.category);
                        } else {
                          selected.remove(choice.category);
                        }
                      });
                    }

                    return CupertinoListTile(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      onTap: () => toggle(!checked),
                      leading: CupertinoCheckbox(
                        value: checked,
                        activeColor: AppColors.accentOf(context),
                        onChanged: toggle,
                      ),
                      title: Text(
                        choice.title,
                        style: TextStyle(color: AppColors.onScaffold(context)),
                      ),
                      subtitle: Text(
                        choice.subtitle,
                        style: TextStyle(
                          color: AppColors.secondaryText(context),
                          fontSize: 12,
                        ),
                      ),
                    );
                  }),
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      copy.cacheKeepNote,
                      style: TextStyle(
                        color: AppColors.secondaryText(context),
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              CupertinoButton(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(
                  copy.cancel,
                  style: TextStyle(color: AppColors.mutedText(context)),
                ),
              ),
              CupertinoButton(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                onPressed: selected.isEmpty
                    ? null
                    : () => Navigator.pop(
                        dialogContext,
                        Set<AppCacheCategory>.of(selected),
                      ),
                child: Text(
                  copy.clear,
                  style: TextStyle(
                    color: selected.isEmpty
                        ? AppColors.mutedText(context)
                        : AppColors.accentOf(context),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );

    if (confirmed != null && confirmed.isNotEmpty && context.mounted) {
      try {
        final summary = await ref
            .read(cacheMaintenanceProvider)
            .clear(confirmed);
        if (confirmed.contains(AppCacheCategory.artwork)) {
          PaintingBinding.instance.imageCache
            ..clear()
            ..clearLiveImages();
        }
        if (context.mounted) {
          final retained = summary.retainedPlaybackEntries;
          showAppNotification(
            retained == 0
                ? S.of(context).cacheCleared
                : S.of(context).cacheClearedRetained(retained),
            type: AppNotificationType.success,
          );
        }
      } catch (e) {
        if (context.mounted) {
          showAppNotification(
            S.of(context).clearFailed(e),
            type: AppNotificationType.error,
          );
        }
      }
    }
  }
}

/// 设置页的滚动列表：分帧把 `cacheExtent` 放大，把「首滑才第一次建行」的
/// 开销摊到页面上不动的那几帧里。
///
/// 真机探针（5.2.9 探针包，iPhone 17 / 120Hz）测到的形状是：
///   frames=282 worst=110.0ms build_p95=0.5 raster_p95=2.1
/// p95 正常、只有单帧离群，光栅一直很小——贵的是 UI 线程把首屏之外那 30 来行
/// 第一次建成 Element / RenderObject。预排文本解决不了：TextPainter.layout
/// 只让引擎记住 shaping 与字体回退，Element、RenderObject、Paragraph 仍要现建
/// （5.2.9 试过，已删）。
///
/// 这里换一条路，让这些行在**没有动画在跑**的时候提前建好：
///   1. 只扩大 [ListView.scrollCacheExtent]，不滚动，所以只建 + 布局，不产生光栅；
///   2. 一步一步加（每步 6~8 行），单帧只多十几毫秒，静止画面看不出来；
///   3. 手指一碰就暂停，等停下再继续——不和滚动抢帧；
///   4. 最后停在能盖住整页的 [_steps] 末项，40 来行常驻，来回滑不再反复重建。
///
/// 关键细节：[children] 由外层 build 出来、**按同一个 List 实例**传进来。
/// 换 cacheExtent 只重建这个 ListView 自己和它的 sliver，子 widget 还是同一个
/// 对象，`Element.updateChild` 直接跳过，不会把已经建好的行重新 build 一遍。
class _SettingsScrollList extends StatefulWidget {
  const _SettingsScrollList({
    required this.children,
    required this.padding,
    this.columns = 1,
    this.footer,
  });

  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  /// 宽屏下的列数。1 保持原来的单列懒加载；2 把分区两两拼成一行。
  final int columns;

  /// 列表末尾的整宽补白（双列时不能参与拼行，否则会占掉半格）。
  final Widget? footer;

  @override
  State<_SettingsScrollList> createState() => _SettingsScrollListState();
}

class _SettingsScrollListState extends State<_SettingsScrollList> {
  /// 每一步放大的距离，末项要盖住整页（10 个分区约 4300~5000 逻辑像素）。
  static const _steps = <double>[600, 1300, 2100, 3000, 4000, 5200];

  double _cacheExtent = 0;
  int _next = 0;

  /// 当前 tab 是否可见（根壳层用 TickerMode 关掉隐藏分支）。
  bool _visible = false;
  bool _paused = false;
  Timer? _startDelay;

  @override
  void dispose() {
    _startDelay?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible != _visible) {
      _visible = visible;
      if (visible) {
        _restart();
      } else {
        _startDelay?.cancel();
      }
    }
    final columns = widget.columns;
    final children = widget.children;
    final cacheExtent = _cacheExtent == 0
        ? null
        : ScrollCacheExtent.pixels(_cacheExtent);
    if (columns <= 1) {
      return NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: ListView(
          scrollCacheExtent: cacheExtent,
          addRepaintBoundaries: false,
          padding: widget.padding,
          children: [...children, if (widget.footer != null) widget.footer!],
        ),
      );
    }
    // 双列：按行懒建，行高由较高的那张卡决定，另一张顶部对齐——和瀑布流
    // 的观感一致，但行内不会互相拉伸出空白。
    final rowCount = (children.length / columns).ceil();
    final footer = widget.footer;
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: ListView.builder(
        scrollCacheExtent: cacheExtent,
        addRepaintBoundaries: false,
        padding: widget.padding,
        itemCount: rowCount + (footer == null ? 0 : 1),
        itemBuilder: (context, index) {
          if (index >= rowCount) return footer!;
          final start = index * columns;
          final end = start + columns > children.length
              ? children.length
              : start + columns;
          final row = children.sublist(start, end);
          if (row.length == 1) return row.first;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < row.length; i++) ...[
                if (i > 0) const SizedBox(width: 12),
                Expanded(child: row[i]),
              ],
            ],
          );
        },
      ),
    );
  }

  /// 切回这个 tab 时重新开始；延迟 380ms 让 tab 的交叉淡化先播完——
  /// 预热的帧不能和任何动画抢。
  void _restart() {
    _startDelay?.cancel();
    _paused = false;
    if (_next >= _steps.length) return;
    _startDelay = Timer(const Duration(milliseconds: 380), () {
      if (!mounted || !_visible || _paused) return;
      WidgetsBinding.instance.addPostFrameCallback(_advance);
    });
  }

  void _advance(Duration _) {
    if (!mounted || !_visible || _paused || _next >= _steps.length) return;
    setState(() => _cacheExtent = _steps[_next++]);
    if (_next < _steps.length) {
      // 空一帧再走下一步：让这一步的布局先落地，避免两步挤进同一帧。
      WidgetsBinding.instance.addPostFrameCallback(_advance);
    }
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification is ScrollStartNotification) {
      _paused = true;
    } else if (notification is ScrollEndNotification && _paused) {
      _paused = false;
      if (_next < _steps.length) {
        WidgetsBinding.instance.addPostFrameCallback(_advance);
      }
    }
    return false;
  }
}

class _SleepTimerSubtitle extends ConsumerWidget {
  const _SleepTimerSubtitle();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = sleepTimerSubtitle(
      ref.watch(sleepTimerProvider),
      locale: Localizations.localeOf(context),
    );
    if (text.isEmpty) return const SizedBox.shrink();
    return Text(
      text,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: settingsRowSubtitleStyle(
        AppColors.secondaryText(context),
      ).copyWith(fontFeatures: AppText.tabular),
    );
  }
}

class _SleepTimerTrailing extends ConsumerWidget {
  const _SleepTimerTrailing();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final running = ref.watch(sleepTimerProvider) is SleepTimerRunning;
    if (!running) {
      return KoyzeIcon(
        CupertinoIcons.chevron_right,
        size: 20,
        color: AppColors.mutedText(context),
      );
    }
    final s = S.of(context);
    return CupertinoButton(
      onPressed: () {
        ref.read(sleepTimerProvider.notifier).cancelTimer();
        showAppNotification(
          s.sleepTimerCancelled,
          type: AppNotificationType.success,
        );
      },
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      minimumSize: Size.zero,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          KoyzeIcon(
            CupertinoIcons.timer,
            size: 16,
            color: AppColors.accentOf(context),
          ),
          const SizedBox(width: 4),
          Text(
            s.cancel,
            style: TextStyle(
              fontSize: 12,
              color: AppColors.accentOf(context),
            ),
          ),
        ],
      ),
    );
  }
}

class _AccentColorTrailing extends ConsumerWidget {
  const _AccentColorTrailing();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final followsCover = ref.watch(coverThemedAccentProvider);
    final manualAccent = ref.watch(accentColorProvider);
    final coverAccent = followsCover
        ? ref.watch(coverPaletteProvider.select((v) => v.valueOrNull?.accent))
        : null;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 18,
          height: 18,
          decoration: BoxDecoration(
            color: coverAccent ?? manualAccent,
            shape: BoxShape.circle,
            border: Border.all(color: AppColors.cardBorder(context)),
          ),
        ),
        const SizedBox(width: 6),
        KoyzeIcon(
          CupertinoIcons.chevron_right,
          size: 20,
          color: AppColors.mutedText(context),
        ),
      ],
    );
  }
}

class _SettingsNavTile extends StatefulWidget {
  const _SettingsNavTile({
    required this.title,
    required this.subtitle,
    this.subtitleBuilder,
    this.icon,
    this.iconTone,
    required this.onTap,
    this.trailing,
    this.captureExpandOrigin = false,
  });

  final String title;
  final String subtitle;
  final WidgetBuilder? subtitleBuilder;
  final IconData? icon;
  final Color? iconTone;
  final VoidCallback onTap;
  final Widget? trailing;
  final bool captureExpandOrigin;

  @override
  State<_SettingsNavTile> createState() => _SettingsNavTileState();
}

class _SettingsNavTileState extends State<_SettingsNavTile> {
  final GlobalKey _anchorKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final tile = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.captureExpandOrigin
          ? () {
              final anchor = _anchorKey.currentContext;
              // 源矩形在首帧之前已同步记录；GPU 位图异步回读不阻塞跳转首帧，
              // 消除每次点击设置子页前 50~100ms 的停顿。
              if (anchor != null) {
                unawaited(captureCardExpandOrigin(anchor).catchError((_) {}));
              }
              widget.onTap();
            }
          : widget.onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        constraints: const BoxConstraints(minHeight: kSettingsRowMinHeight),
        child: Row(
          children: [
            if (widget.icon != null) ...[
              SettingsRowIconBadge(icon: widget.icon!, tone: widget.iconTone),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: settingsRowTitleStyle(AppColors.onScaffold(context)),
                  ),
                  if (widget.subtitleBuilder != null) ...[
                    const SizedBox(height: 3),
                    widget.subtitleBuilder!(context),
                  ] else if (widget.subtitle.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      widget.subtitle,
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
            widget.trailing ??
                KoyzeIcon(
                  CupertinoIcons.chevron_right,
                  size: 20,
                  color: AppColors.mutedText(context),
                ),
          ],
        ),
      ),
    );
    if (!widget.captureExpandOrigin) return tile;
    return CardExpandSourceVisibility(
      sourceKey: _anchorKey,
      child: RepaintBoundary(key: _anchorKey, child: tile),
    );
  }
}

/// Settings pickers share one content rail and one header. The outer glass
/// surface is supplied by [KoyzeDialog], so a picker never nests another glass
/// card inside the modal.
class _SettingsOptionPanel extends StatelessWidget {
  const _SettingsOptionPanel({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // 选择面板保持 iOS 的轻量标题区：没有额外的粗横线，
    // 只用标题、关闭按钮和玻璃边缘来表达层级。
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KoyzeSheetTitle(title: title, onClose: () => Navigator.pop(context)),
        Flexible(child: child),
        const SizedBox(height: 4),
      ],
    );
  }
}

IconData platformPickerIcon(String id) {
  return switch (canonicalSearchPlatform(id)) {
    'all' => CupertinoIcons.globe,
    'local' => CupertinoIcons.folder_fill,
    'favorites' => CupertinoIcons.heart_fill,
    'subsonic' => CupertinoIcons.cloud,
    _ => CupertinoIcons.tray_2_fill,
  };
}

class _SettingsOptionTile extends StatelessWidget {
  const _SettingsOptionTile({
    required this.icon,
    required this.name,
    required this.description,
    required this.selected,
    required this.accent,
    required this.onTap,
    this.enabled = true,
  });

  final IconData icon;
  final String name;
  final String description;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.isDark(context);
    final desktop = DesktopShellScope.isDesktopOf(context);
    final radius = BorderRadius.circular(desktop ? 10 : 14);
    Widget tile(bool active) => AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              decoration: BoxDecoration(
                color: selected
                    ? accent.withValues(alpha: isDark ? 0.14 : 0.10)
                    : active ? AppColors.fill(context) : const Color(0x00000000),
                borderRadius: radius,
                // 选中态只加一道极细的强调色描边：玻璃底上放大色块会脏，
                // 一道 0.9pt 的边就足够把这一行从列表里拎出来。
                border: Border.all(
                  color: selected
                      ? accent.withValues(alpha: isDark ? 0.26 : 0.20)
                      : const Color(0x00000000),
                  width: 0.9,
                ),
              ),
              padding: const EdgeInsets.fromLTRB(10, 10, 12, 10),
              child: Row(
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: selected
                          ? accent.withValues(alpha: isDark ? 0.20 : 0.16)
                          : AppColors.fill(context),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: KoyzeIcon(
                      icon,
                      color: selected ? accent : AppColors.mutedText(context),
                      size: 19,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: selected
                                ? (desktop ? AppColors.accentTextOf(context) : accent)
                                : AppColors.onScaffold(context),
                            fontSize: 14.5,
                            height: 1.15,
                            fontWeight: selected
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: AppColors.secondaryText(context),
                            fontSize: desktop ? 12.5 : 11.5,
                            height: 1.25,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 22,
                    height: 22,
                    child: AnimatedScale(
                      scale: selected ? 1 : 0,
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutBack,
                      child: KoyzeIcon(CupertinoIcons.checkmark, size: 20, color: accent),
                    ),
                  ),
                ],
              ),
            );
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 3, 10, 3),
      child: Opacity(
        opacity: enabled ? 1.0 : 0.45,
        child: desktop
            ? TvFocusable(
                borderRadius: radius,
                semanticLabel: name,
                selected: selected,
                onTap: enabled ? onTap : null,
                builder: (_, focused, hovered) => tile(enabled && (hovered || focused)),
              )
            : GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: enabled ? onTap : null,
                child: tile(false),
              ),
      ),
    );
  }
}

String _downloadFileNamingLabel(S s, DownloadFileNamingRule rule) =>
    switch (rule) {
      DownloadFileNamingRule.singerDashSong => s.downloadFileNamingSingerSong,
      DownloadFileNamingRule.songDashSinger => s.downloadFileNamingSongSinger,
      DownloadFileNamingRule.songOnly => s.downloadFileNamingSongOnly,
      DownloadFileNamingRule.singerAlbumSong =>
        s.downloadFileNamingSingerAlbumSong,
    };

String _downloadFileNamingSample(S s, DownloadFileNamingRule rule) =>
    switch (rule) {
      DownloadFileNamingRule.singerDashSong =>
        s.downloadFileNamingSampleSingerSong,
      DownloadFileNamingRule.songDashSinger =>
        s.downloadFileNamingSampleSongSinger,
      DownloadFileNamingRule.songOnly => s.downloadFileNamingSampleSongOnly,
      DownloadFileNamingRule.singerAlbumSong =>
        s.downloadFileNamingSampleSingerAlbumSong,
    };

class _DownloadFileNamingSheet extends ConsumerWidget {
  const _DownloadFileNamingSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final current = ref.watch(downloadFileNamingProvider);
    final accent = AppColors.accentOf(context);
    return _SettingsOptionPanel(
      title: s.downloadFileNamingTitle,
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 12),
        children: [
          for (final rule in DownloadFileNamingRule.values)
            _SettingsOptionTile(
              icon: CupertinoIcons.doc_text,
              name: _downloadFileNamingLabel(s, rule),
              description: _downloadFileNamingSample(s, rule),
              selected: current == rule,
              accent: accent,
              onTap: () {
                ref.read(downloadFileNamingProvider.notifier).setRule(rule);
                ref.read(setDownloadFileNamingProvider)(rule);
                Navigator.pop(context);
              },
            ),
        ],
      ),
    );
  }
}

class _QualityPickerDialog extends ConsumerWidget {
  const _QualityPickerDialog({required this.title, required this.isDownload});

  final String title;
  final bool isDownload;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentQuality = ref.watch(
      isDownload ? downloadQualityProvider : audioQualityProvider,
    );
    return _SettingsOptionPanel(
      title: title,
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 12),
        children: [
          ...AudioQualityOption.values.map((quality) {
            final selected = currentQuality == quality;
            final accent = AppColors.accentOf(context);
            final meta = _qualityMeta(
              quality,
              locale: Localizations.localeOf(context),
            );
            return _SettingsOptionTile(
              icon: meta.$1,
              name: qualityName(
                quality,
                locale: Localizations.localeOf(context),
              ),
              description: meta.$2,
              selected: selected,
              accent: accent,
              onTap: () {
                if (isDownload) {
                  ref
                      .read(downloadQualityProvider.notifier)
                      .setQuality(quality);
                } else {
                  ref.read(audioQualityProvider.notifier).setQuality(quality);
                }
                Navigator.pop(context);
              },
            );
          }),
        ],
      ),
    );
  }
}

/// 预缓存数量选择：只给离散档位，避免用户填出「3 首」这种既不省流量
/// 也换不来体验的中间值。
class _PrecacheCountPicker extends ConsumerWidget {
  const _PrecacheCountPicker({required this.title});

  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(precacheCountProvider);
    return _SettingsOptionPanel(
      title: title,
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 12),
        children: [
          for (final count in kPrecacheCountSteps)
            _SettingsOptionTile(
              icon: CupertinoIcons.arrow_down_circle,
              name: S.of(context).precacheCountValue(count),
              // 按 320k 平均一首 8MB 估个量级，比只写数字更能说明代价。
              description: '≈ ${count * 8} MB',
              selected: count == current,
              accent: AppColors.accentOf(context),
              onTap: () {
                ref.read(precacheCountProvider.notifier).setCount(count);
                Navigator.pop(context);
              },
            ),
        ],
      ),
    );
  }
}

String platformDisplayName(String id, {Locale? locale}) {
  final en = localeIsEnglish(locale);
  switch (canonicalSearchPlatform(id)) {
    case 'all':
      return en ? 'All platforms' : '全网';
    case 'local':
      return en ? 'Local' : '本地';
    case 'favorites':
      return en ? 'Favorites' : '收藏';
    case 'subsonic':
      return en ? 'NAS library' : 'NAS 乐库';
    default:
      // 导入的平台不在编译期名单里，名字来自它自己的配置。
      return ImportedPlatformRegistry.fullName(id) ?? id;
  }
}

String platformPickerDescription(String id, {Locale? locale}) {
  final en = localeIsEnglish(locale);
  switch (canonicalSearchPlatform(id)) {
    case 'all':
      return en ? 'Search imported platforms' : '搜索已导入的平台';
    case 'local':
      return en ? 'Only songs scanned on this device' : '仅本地已扫描歌曲';
    case 'favorites':
      return en ? 'Only favorited songs' : '仅收藏夹内容';
    case 'subsonic':
      return en
          ? 'Navidrome / Emby / Jellyfin / Plex / Synology'
          : 'Navidrome / Emby / Jellyfin / Plex / 群晖';
    default:
      return '';
  }
}

(IconData, String) _qualityMeta(AudioQualityOption quality, {Locale? locale}) {
  final en = localeIsEnglish(locale);
  return switch (quality) {
    AudioQualityOption.low => (
      CupertinoIcons.volume_down,
      en ? '128 kbps, uses less data' : '128kbps，节省流量',
    ),
    AudioQualityOption.high => (
      CupertinoIcons.volume_up,
      en ? '320 kbps, quality and size' : '320kbps，兼顾音质与体积',
    ),
    AudioQualityOption.lossless => (
      CupertinoIcons.music_note_2,
      en ? 'FLAC lossless' : 'FLAC 无损',
    ),
    AudioQualityOption.lossless24 => (
      CupertinoIcons.music_albums,
      en ? 'FLAC 24-bit master' : 'FLAC 24bit 臻品母带',
    ),
    AudioQualityOption.hires => (
      CupertinoIcons.speedometer,
      en ? 'Hi-Res' : 'Hi-Res 高解析',
    ),
  };
}

IconData languagePickerIcon(AppLanguage language) {
  return switch (language) {
    AppLanguage.system => CupertinoIcons.globe,
    AppLanguage.zh => CupertinoIcons.globe,
    AppLanguage.en => CupertinoIcons.globe,
  };
}

String qualityName(AudioQualityOption quality, {Locale? locale}) {
  final en = localeIsEnglish(locale);
  switch (quality) {
    case AudioQualityOption.low:
      return en ? 'Standard (128 kbps)' : '标准 (128kbps)';
    case AudioQualityOption.high:
      return en ? 'High (320 kbps)' : '超高品质 (320kbps)';
    case AudioQualityOption.lossless:
      return en ? 'Lossless (FLAC)' : '无损 (FLAC)';
    case AudioQualityOption.lossless24:
      return en ? 'Master (FLAC 24-bit)' : '臻品母带 (FLAC 24bit)';
    case AudioQualityOption.hires:
      return 'Hi-Res';
  }
}

String _desktopFontName(S s, DesktopFont? font) => switch (font?.mode) {
  DesktopFontMode.system => s.desktopFontSystem,
  DesktopFontMode.custom => font!.custom!.displayName,
  _ => s.desktopFontKoyze,
};

class _DesktopFontPicker extends ConsumerStatefulWidget {
  const _DesktopFontPicker();

  @override
  ConsumerState<_DesktopFontPicker> createState() => _DesktopFontPickerState();
}

class _DesktopFontPickerState extends ConsumerState<_DesktopFontPicker> {
  bool _busy = false;

  Future<void> _choose(DesktopFontMode mode) async {
    if (_busy) return;
    final s = S.of(context);
    setState(() => _busy = true);
    try {
      File? file;
      if (mode == DesktopFontMode.custom) {
        final result = await FilePicker.pickFiles(
          type: FileType.custom,
          allowedExtensions: kLyricFontExtensions.toList(),
        );
        if (!mounted || result == null || result.files.isEmpty) return;
        final path = result.files.single.path;
        if (path == null) {
          throw const LyricFontException(LyricFontIssue.unavailablePath);
        }
        file = File(path);
      }
      await ref.read(desktopFontProvider.notifier).select(mode, file: file);
      if (mounted) Navigator.pop(context);
    } on Object catch (error) {
      if (!mounted) return;
      final message = switch (error) {
        InputLimitException() => s.lyricFontTooLarge,
        LyricFontException(:final issue) => switch (issue) {
          LyricFontIssue.unsupportedFormat => s.lyricFontUnsupported,
          LyricFontIssue.tooLarge => s.lyricFontTooLarge,
          LyricFontIssue.emptyFile => s.lyricFontEmpty,
          LyricFontIssue.invalidData => s.lyricFontInvalid,
          LyricFontIssue.unavailablePath => s.lyricFontReadFailed,
          LyricFontIssue.loadFailed => s.lyricFontLoadFailed,
        },
        FileSystemException() => s.lyricFontReadFailed,
        _ => s.lyricFontLoadFailed,
      };
      showAppNotification(message, type: AppNotificationType.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = ref.watch(desktopFontProvider);
    final s = S.of(context);
    final options = [
      (
        DesktopFontMode.koyze,
        CupertinoIcons.textformat,
        s.desktopFontKoyze,
        s.desktopFontKoyzeHint,
      ),
      (
        DesktopFontMode.system,
        CupertinoIcons.desktopcomputer,
        s.desktopFontSystem,
        s.desktopFontSystemHint,
      ),
      (
        DesktopFontMode.custom,
        CupertinoIcons.folder,
        s.desktopFontCustom,
        current.valueOrNull?.custom?.displayName ?? s.lyricFontFormats,
      ),
    ];
    return _SettingsOptionPanel(
      title: s.desktopFont,
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 8),
        children: [
          for (final option in options)
            _SettingsOptionTile(
              icon: option.$2,
              name: option.$3,
              description: option.$4,
              selected: current.valueOrNull?.mode == option.$1,
              enabled: !_busy && !current.isLoading,
              accent: AppColors.accentOf(context),
              onTap: () => _choose(option.$1),
            ),
          if (_busy) const Center(child: CupertinoActivityIndicator()),
        ],
      ),
    );
  }
}

/// 主题：浅色 / 深色 / 跟随系统，三选一。
///
/// 以前是两个并列开关（「深色模式」「跟随系统」）驱动同一个三态值：拨「跟随
/// 系统」会让「深色模式」自己弹回去，拨「深色模式」又会把「跟随系统」关掉。
/// 用户看到的是两个开关互相打架，反馈成「设置不起作用」。三态本来就是单选。
class _ThemeModePickerDialog extends ConsumerWidget {
  const _ThemeModePickerDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(themeModeProvider);
    final s = S.of(context);
    final accent = AppColors.accentOf(context);
    final options = <(ThemeMode, IconData, String, String)>[
      (
        ThemeMode.light,
        CupertinoIcons.sun_max_fill,
        s.lightMode,
        s.lightModeSubtitle,
      ),
      (ThemeMode.dark, CupertinoIcons.moon_fill, s.darkMode, s.darkModeSubtitle),
      (
        ThemeMode.system,
        CupertinoIcons.sun_max,
        s.followSystem,
        s.followSystemThemeSubtitle,
      ),
    ];
    return _SettingsOptionPanel(
      title: s.themeModeRow,
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 8),
        children: [
          for (final option in options)
            _SettingsOptionTile(
              icon: option.$2,
              name: option.$3,
              description: option.$4,
              selected: current == option.$1,
              accent: accent,
              onTap: () {
                final next = option.$1;
                // 必须在 Navigator.pop 前取出 notifier：transition 异步等待帧/抓图
                // 期间弹窗可能已被销毁，届时再读 ref 会抛 disposed 异常导致切换失败。
                final notifier = ref.read(themeModeProvider.notifier);
                final platformBrightness =
                    View.of(context).platformDispatcher.platformBrightness;
                final changesBrightness =
                    AppTheme.resolveBrightness(
                      mode: current,
                      platformBrightness: platformBrightness,
                    ) !=
                    AppTheme.resolveBrightness(
                      mode: next,
                      platformBrightness: platformBrightness,
                    );
                Navigator.pop(context);
                if (!changesBrightness) {
                  unawaited(notifier.setThemeMode(next));
                  return;
                }
                unawaited(
                  ThemeRevealController.instance.transition(
                    apply: () => unawaited(notifier.setThemeMode(next)),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

String _landscapeScaleLabel(S s, LandscapeUiScale scale) => switch (scale) {
  LandscapeUiScale.auto => s.landscapeScaleAuto,
  LandscapeUiScale.x10 => '1.0×',
  LandscapeUiScale.x15 => '1.5×',
  LandscapeUiScale.x20 => '2.0×',
};

String _pageTransitionStyleLabel(S s, PageTransitionStyle style) =>
    switch (style) {
      PageTransitionStyle.anchorShrink => s.pageTransitionAnchorShrink,
      PageTransitionStyle.slidePush => s.pageTransitionSlidePush,
      PageTransitionStyle.cardStack => s.pageTransitionCardStack,
      PageTransitionStyle.island => s.pageTransitionIsland,
    };

class _PageTransitionPickerDialog extends ConsumerWidget {
  const _PageTransitionPickerDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(pageTransitionStyleProvider);
    final s = S.of(context);
    final accent = AppColors.accentOf(context);
    final options = <(PageTransitionStyle, IconData, String, String)>[
      (
        PageTransitionStyle.slidePush,
        CupertinoIcons.arrow_right_square,
        s.pageTransitionSlidePush,
        s.pageTransitionSlidePushDesc,
      ),
      (
        PageTransitionStyle.anchorShrink,
        CupertinoIcons.crop,
        s.pageTransitionAnchorShrink,
        s.pageTransitionAnchorShrinkDesc,
      ),
      (
        PageTransitionStyle.cardStack,
        CupertinoIcons.square_stack_3d_up,
        s.pageTransitionCardStack,
        s.pageTransitionCardStackDesc,
      ),
      (
        PageTransitionStyle.island,
        CupertinoIcons.rectangle_on_rectangle,
        s.pageTransitionIsland,
        s.pageTransitionIslandDesc,
      ),
    ];
    return _SettingsOptionPanel(
      title: s.pageTransition,
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 8),
        children: [
          for (final option in options)
            _SettingsOptionTile(
              icon: option.$2,
              name: option.$3,
              description: option.$4,
              selected: current == option.$1,
              accent: accent,
              onTap: () {
                ref
                    .read(pageTransitionStyleProvider.notifier)
                    .setStyle(option.$1);
                Navigator.pop(context);
              },
            ),
        ],
      ),
    );
  }
}

class _LandscapeScalePickerDialog extends ConsumerWidget {
  const _LandscapeScalePickerDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(landscapeScaleProvider);
    final s = S.of(context);
    final accent = AppColors.accentOf(context);
    final media = MediaQuery.of(context);
    final rawScope = AppFrameRawViewportScope.maybeOf(context);
    final rawSize = rawScope?.rawLogicalSize ?? media.size;
    final rawDpr = rawScope?.rawDevicePixelRatio ?? media.devicePixelRatio;
    final platform = defaultTargetPlatform;
    final options = <(LandscapeUiScale, IconData, String)>[
      (
        LandscapeUiScale.auto,
        CupertinoIcons.sparkles,
        s.landscapeScaleDescAuto,
      ),
      (
        LandscapeUiScale.x10,
        CupertinoIcons.desktopcomputer,
        s.landscapeScaleDesc10,
      ),
      (LandscapeUiScale.x15, CupertinoIcons.device_laptop, s.landscapeScaleDesc15),
      (
        LandscapeUiScale.x20,
        CupertinoIcons.car_fill,
        s.landscapeScaleDesc20,
      ),
    ];
    return _SettingsOptionPanel(
      title: s.landscapeScale,
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 8),
        children: [
          for (final option in options)
            Builder(
              builder: (context) {
                final supported = isLandscapeScaleSupported(
                  platform: platform,
                  rawLogicalSize: rawSize,
                  rawDevicePixelRatio: rawDpr,
                  option: option.$1,
                );
                return _SettingsOptionTile(
                  icon: option.$2,
                  name: _landscapeScaleLabel(s, option.$1),
                  description: supported
                      ? option.$3
                      : s.landscapeScaleUnsupported,
                  selected: current == option.$1,
                  enabled: supported,
                  accent: accent,
                  onTap: () {
                    ref
                        .read(landscapeScaleProvider.notifier)
                        .setScale(option.$1);
                    Navigator.pop(context);
                  },
                );
              },
            ),
        ],
      ),
    );
  }
}

class _LanguagePickerDialog extends ConsumerWidget {
  const _LanguagePickerDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(appLanguageProvider);
    final s = S.of(context);
    final accent = AppColors.accentOf(context);
    final options = <(AppLanguage, String, String)>[
      (AppLanguage.system, s.followSystem, s.followSystemLanguageSubtitle),
      (AppLanguage.zh, '简体中文', s.chineseInterface),
      (AppLanguage.en, 'English', s.englishInterface),
    ];
    return _SettingsOptionPanel(
      title: s.language,
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 8),
        children: [
          for (final option in options)
            _SettingsOptionTile(
              icon: languagePickerIcon(option.$1),
              name: option.$2,
              description: option.$3,
              selected: current == option.$1,
              accent: accent,
              onTap: () {
                ref.read(appLanguageProvider.notifier).setLanguage(option.$1);
                Navigator.pop(context);
              },
            ),
        ],
      ),
    );
  }
}

class _WindowsCloseBehaviorPickerDialog extends ConsumerWidget {
  const _WindowsCloseBehaviorPickerDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(windowsCloseBehaviorProvider);
    final accent = AppColors.accentOf(context);
    const options = <(WindowsCloseBehavior, IconData, String, String)>[
      (
        WindowsCloseBehavior.ask,
        CupertinoIcons.question_circle,
        '每次询问',
        '点击关闭按钮时弹出选择窗，方便按需决定',
      ),
      (
        WindowsCloseBehavior.tray,
        CupertinoIcons.tray_full_fill,
        '最小化到系统托盘',
        '隐藏主窗口并继续后台播放，双击托盘图标恢复',
      ),
      (
        WindowsCloseBehavior.exit,
        CupertinoIcons.power,
        '完全退出应用',
        '直接停止播放并关闭 Koyze 进程',
      ),
    ];
    return _SettingsOptionPanel(
      title: '关闭主窗口时',
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 8),
        children: [
          for (final option in options)
            _SettingsOptionTile(
              icon: option.$2,
              name: option.$3,
              description: option.$4,
              selected: current == option.$1,
              accent: accent,
              onTap: () {
                ref
                    .read(windowsCloseBehaviorProvider.notifier)
                    .setBehavior(option.$1);
                Navigator.pop(context);
              },
            ),
        ],
      ),
    );
  }
}

/// 主题色选择：origo-x 的强调色列表，选一个就换整套 M3 色板。
class _ThemeColorPickerDialog extends ConsumerWidget {
  const _ThemeColorPickerDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final current = ref.watch(accentColorProvider);
    final followsCover = ref.watch(coverThemedAccentProvider);
    return _SettingsOptionPanel(
      title: s.themeColor,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
            child: Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                for (final color in AppThemes.accentColors)
                  _AccentSwatch(
                    color: color,
                    selected: current.toARGB32() == color.toARGB32(),
                    onTap: () {
                      final colorChanged =
                          current.toARGB32() != color.toARGB32() ||
                          followsCover;
                      // 提前取出 notifier，避免弹窗 pop 销毁后异步 apply 读 ref 报错。
                      final coverNotifier = ref.read(
                        coverThemedAccentProvider.notifier,
                      );
                      final accentNotifier = ref.read(
                        accentColorProvider.notifier,
                      );
                      // 手动挑色就是「不再跟封面走」：否则点了色块界面
                      // 纹丝不动，用户只会以为这个色选坏了。
                      void applyAccent() {
                        coverNotifier.setEnabled(false);
                        unawaited(accentNotifier.setAccentColor(color));
                      }

                      Navigator.pop(context);
                      if (!colorChanged) {
                        applyAccent();
                        return;
                      }
                      unawaited(
                        ThemeRevealController.instance.transition(
                          apply: applyAccent,
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
          CupertinoDivider(
            height: 1,
            thickness: 0.5,
            indent: 20,
            endIndent: 20,
            color: AppColors.cardBorder(context),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
            child: FxSwitchTile(
              value: followsCover,
              onChanged: (value) => ref
                  .read(coverThemedAccentProvider.notifier)
                  .setEnabled(value),
              title: Text(
                s.accentFollowsCover,
                // 用和列表行同一套字：这面板里的开关说明的是同一个设置，
                // 字号或颜色差一档就会看出是后加的一块。
                style: settingsRowTitleStyle(AppColors.onScaffold(context)),
              ),
              subtitle: Text(
                s.accentFollowsCoverSubtitle,
                style: settingsRowSubtitleStyle(
                  AppColors.secondaryText(context),
                ),
              ),
              contentPadding: const EdgeInsets.symmetric(horizontal: 12),
              accent: AppColors.accentOf(context),
            ),
          ),
        ],
      ),
    );
  }
}

class _AccentSwatch extends StatelessWidget {
  const _AccentSwatch({
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(
              color: selected
                  ? AppColors.onScaffold(context)
                  : AppColors.cardBorder(context),
              width: selected ? 2 : 1,
            ),
          ),
          child: selected
              // 勾号跟着色块明暗走：亮黄、亮橙上用白勾等于没画。
              ? KoyzeIcon(
                  CupertinoIcons.checkmark,
                  size: 18,
                  color: AppThemes.onAccentColor(color),
                )
              : null,
        ),
      ),
    );
  }
}
