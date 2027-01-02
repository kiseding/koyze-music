// Copyright 2024 Koyze Contributors
// Licensed under the Apache License, Version 2.0

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_themes.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/cupertino_kit.dart';
import '../../../core/widgets/desktop_subpage_kit.dart';
import '../../../core/widgets/fx_icon_button.dart';
import '../../../core/widgets/gradient_bar_backgrounds.dart';
import '../../../core/widgets/koyze_page_app_bar.dart';
import '../../../core/widgets/loading_widget.dart';
import '../../../core/widgets/origo_chrome.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../l10n/app_strings.dart';
import '../domain/ai_agent.dart';
import '../domain/ai_chat.dart';
import '../domain/ai_config.dart';
import '../domain/ai_tools.dart';
import 'ai_failure_text.dart';
import 'ai_provider.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
/// 对话式助手：一句话说清楚要做什么，模型通过后台接口把操作做完。
///
/// 页面只负责显示和输入，所有动作都发生在 [AiToolbox] 背后的服务层，
/// 所以这里没有任何「模拟点击某个按钮」的路径。
class AiAssistantScreen extends ConsumerStatefulWidget {
  const AiAssistantScreen({super.key});

  @override
  ConsumerState<AiAssistantScreen> createState() => _AiAssistantScreenState();
}

class _AiAssistantScreenState extends ConsumerState<AiAssistantScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _send([String? preset]) {
    final text = (preset ?? _input.text).trim();
    if (text.isEmpty || ref.read(aiChatProvider).busy) return;
    _input.clear();
    ref.read(aiChatProvider.notifier).send(text);
    _scrollToBottom();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final chat = ref.watch(aiChatProvider);
    final config = ref.watch(aiConfigProvider);
    final onSurface = AppColors.onScaffold(context);

    ref.listen<AiChatState>(aiChatProvider, (previous, next) {
      if (next.entries.isEmpty && !next.busy) {
        if (previous != null && !previous.isEmpty && _scroll.hasClients) {
          _scroll.jumpTo(0);
        }
      } else if (previous?.entries.length != next.entries.length) {
        _scrollToBottom();
      }
    });

    if (DesktopShellScope.isDesktopOf(context)) {
      return _buildDesktopView(context, s, chat, config);
    }

    final media = MediaQuery.of(context);
    final isLandscape =
        media.size.width > media.size.height && media.size.width >= 500;
    final isCompactLandscape = isLandscape && media.size.height < 520;
    final keyboardInset = media.viewInsets.bottom;
    final sideRailBottomGap =
        SideRailTransitionScope.chromeOf(context)?.chromeBottomGap;
    final floatingComposerBottom = keyboardInset > 0
        ? keyboardInset + 8.0
        : (sideRailBottomGap ??
              landscapeChromeBottomGap(
                viewportHeight: media.size.height,
                systemTopInset: media.padding.top,
                systemBottomInset: media.padding.bottom,
              ));

    Widget buildScrollableBody({required double bottomClearance}) {
      return ShellContentFrame(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final maxBubbleWidth =
                (constraints.maxWidth * (isLandscape ? 0.72 : 0.84)).clamp(
                  0.0,
                  isLandscape ? 600.0 : 560.0,
                );
            final emptyPadding = isCompactLandscape
                ? EdgeInsets.fromLTRB(16, 12, 16, bottomClearance)
                : isLandscape
                ? EdgeInsets.fromLTRB(20, 20, 20, bottomClearance)
                : const EdgeInsets.fromLTRB(20, 32, 20, 24);
            final listPadding = EdgeInsets.fromLTRB(
              16,
              isCompactLandscape ? 10 : 14,
              16,
              isLandscape ? bottomClearance : 16,
            );
            return CustomScrollView(
              controller: _scroll,
              slivers: [
                SliverToBoxAdapter(
                  child: SizedBox(height: koyzeAppBarExtent(context)),
                ),
                if (!config.isConfigured)
                  SliverToBoxAdapter(
                    child: _configBanner(
                      context,
                      s,
                      compact: isCompactLandscape,
                    ),
                  ),
                if (chat.entries.isEmpty && !chat.busy)
                  SliverPadding(
                    padding: emptyPadding,
                    sliver: SliverList.list(
                      children: _emptyState(
                        context,
                        s,
                        config: config,
                        maxWidth: constraints.maxWidth - emptyPadding.horizontal,
                        isLandscape: isLandscape,
                        isCompactLandscape: isCompactLandscape,
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: listPadding,
                    sliver: SliverList.builder(
                      itemCount: chat.entries.length + (chat.busy ? 1 : 0),
                      itemBuilder: (context, index) {
                        if (index >= chat.entries.length) {
                          return _busyBubble(
                            context,
                            s,
                            chat.activeTool,
                            showAvatar: isLandscape,
                          );
                        }
                        final entry = chat.entries[index];
                        return Padding(
                          padding: EdgeInsets.only(
                            bottom: isCompactLandscape ? 10 : 12,
                          ),
                          child: entry.isUser
                              ? _userBubble(context, s, entry, maxBubbleWidth)
                              : _assistantBubble(
                                  context,
                                  s,
                                  entry,
                                  maxBubbleWidth,
                                  showAvatar: isLandscape,
                                ),
                        );
                      },
                    ),
                  ),
              ],
            );
          },
        ),
      );
    }

    return CupertinoPageScaffold(
      backgroundColor: AppColors.scaffold(context),
      navigationBar: KoyzePageAppBar(
        title: s.aiAssistantTitle,
        centerTitle: false,
        subtitle: _ModelLine(config: config, s: s),
        actions: [
          FxIconButton(
            tooltip: s.aiAssistantNewChat,
            icon: KoyzeIcon(
              CupertinoIcons.chat_bubble_text,
              color: onSurface.withValues(alpha: chat.isEmpty ? 0.32 : 1.0),
            ),
            onPressed: chat.isEmpty
                ? null
                : () {
                    HapticFeedback.selectionClick();
                    ref.read(aiChatProvider.notifier).clear();
                  },
          ),
          FxIconButton(
            tooltip: s.aiSchedulesTitle,
            icon: KoyzeIcon(CupertinoIcons.clock_fill, color: onSurface),
            onPressed: () => context.push('/ai-schedules'),
          ),
          FxIconButton(
            tooltip: s.aiSettingsTitle,
            icon: KoyzeIcon(CupertinoIcons.slider_horizontal_3, color: onSurface),
            onPressed: () => context.push('/ai-settings'),
          ),
          const SizedBox(width: 4),
        ],
      ),
      child: isLandscape
          ? Stack(
              children: [
                Positioned.fill(
                  child: buildScrollableBody(
                    bottomClearance: floatingComposerBottom + 64,
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: floatingComposerBottom,
                  child: ShellContentFrame(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: _floatingLandscapeComposer(context, s, chat),
                    ),
                  ),
                ),
              ],
            )
          : Column(
              children: [
                Expanded(child: buildScrollableBody(bottomClearance: 16)),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppColors.cardSurface(context),
                    border: Border(
                      top: BorderSide(
                        color: AppColors.hairline(context),
                        width: 0.6,
                      ),
                    ),
                  ),
                  child: ShellContentFrame(child: _composer(context, s, chat)),
                ),
              ],
            ),
    );
  }

  Widget _buildDesktopView(
    BuildContext context,
    S s,
    AiChatState chat,
    AiConfig config,
  ) {
    final accent = AppColors.accentOf(context);
    final (Color? badgeColor, String badgeLabel) = config.model.trim().isEmpty
        ? (AppColors.error, s.aiNotConfigured)
        : config.allowActions
        ? (accent, config.model.trim())
        : (null, s.aiAssistantReadOnly);

    return DesktopSubpageScaffold(
      title: s.aiAssistantTitle,
      maxWidth: 1040,
      badge: DesktopStatusPill(
        label: badgeLabel,
        color: badgeColor,
        showDot: true,
      ),
      actions: [
        DesktopActionButton(
          icon: CupertinoIcons.chat_bubble_text,
          label: s.aiAssistantNewChat,
          onTap: chat.isEmpty
              ? null
              : () {
                  HapticFeedback.selectionClick();
                  ref.read(aiChatProvider.notifier).clear();
                },
        ),
        DesktopActionButton(
          icon: CupertinoIcons.clock_fill,
          label: s.aiSchedulesTitle,
          onTap: () => context.push('/ai-schedules'),
        ),
        DesktopActionButton(
          icon: CupertinoIcons.slider_horizontal_3,
          label: s.aiSettingsTitle,
          onTap: () => context.push('/ai-settings'),
        ),
      ],
      topBanner: config.isConfigured
          ? null
          : DesktopWorkbenchCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  KoyzeIcon(
                    CupertinoIcons.info_circle,
                    size: 16,
                    color: AppColors.accentTextOf(context),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      s.aiNotConfigured,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.onScaffold(context),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  DesktopActionButton(
                    icon: CupertinoIcons.slider_horizontal_3,
                    label: s.aiSettingsTitle,
                    compact: true,
                    primary: true,
                    onTap: () => context.push('/ai-settings'),
                  ),
                ],
              ),
            ),
      fixedBody: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final maxBubbleWidth = (constraints.maxWidth * 0.76).clamp(
                  0.0,
                  760.0,
                );
                return ScrollConfiguration(
                  behavior: ScrollConfiguration.of(
                    context,
                  ).copyWith(scrollbars: false),
                  child: CustomScrollView(
                    controller: _scroll,
                    slivers: [
                      if (chat.entries.isEmpty && !chat.busy)
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(4, 16, 4, 16),
                          sliver: SliverList.list(
                            children: _emptyState(
                              context,
                              s,
                              config: config,
                              maxWidth: constraints.maxWidth - 8,
                              isLandscape: true,
                              isCompactLandscape: false,
                            ),
                          ),
                        )
                      else
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(4, 8, 4, 16),
                          sliver: SliverList.builder(
                            itemCount: chat.entries.length + (chat.busy ? 1 : 0),
                            itemBuilder: (context, index) {
                              if (index >= chat.entries.length) {
                                return _busyBubble(
                                  context,
                                  s,
                                  chat.activeTool,
                                  showAvatar: true,
                                );
                              }
                              final entry = chat.entries[index];
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: entry.isUser
                                    ? _userBubble(
                                        context,
                                        s,
                                        entry,
                                        maxBubbleWidth,
                                      )
                                    : _assistantBubble(
                                        context,
                                        s,
                                        entry,
                                        maxBubbleWidth,
                                        showAvatar: true,
                                      ),
                              );
                            },
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          DesktopWorkbenchCard(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
            borderRadius: 16,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: TvTextEntry(
                    builder: (field) => CupertinoTextField(
                      focusNode: field,
                      controller: _input,
                      enabled: !chat.busy,
                      minLines: 1,
                      maxLines: 4,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      placeholder: s.aiAssistantPlaceholder,
                      placeholderStyle: TextStyle(
                        fontSize: 13.5,
                        color: AppColors.mutedText(context),
                      ),
                      style: TextStyle(
                        fontSize: 13.5,
                        color: AppColors.onScaffold(context),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 9,
                      ),
                      decoration: null,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _input,
                  builder: (context, value, _) {
                    final ready = value.text.trim().isNotEmpty && !chat.busy;
                    return TvFocusable(
                      semanticLabel: s.en ? 'Send' : '发送',
                      borderRadius: BorderRadius.circular(10),
                      onTap: ready
                          ? () {
                              HapticFeedback.selectionClick();
                              _send();
                            }
                          : null,
                      builder: (context, focused, hovered) => AnimatedContainer(
                        duration: const Duration(milliseconds: 120),
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: ready
                              ? (hovered || focused
                                    ? accent.withValues(alpha: 0.88)
                                    : accent)
                              : accent.withValues(alpha: 0.28),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: KoyzeIcon(
                          CupertinoIcons.arrow_up,
                          size: 18,
                          color: AppThemes.onAccentColor(accent),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _configBanner(BuildContext context, S s, {bool compact = false}) {
    final accent = AppColors.accentOf(context);
    final accentText = AppColors.accentTextOf(context);
    return Container(
      margin: EdgeInsets.fromLTRB(16, compact ? 6 : 8, 16, 0),
      padding: EdgeInsets.symmetric(
        horizontal: 12,
        vertical: compact ? 6 : 10,
      ),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: 0.22), width: 0.8),
      ),
      child: Row(
        children: [
          KoyzeIcon(
            CupertinoIcons.info_circle,
            size: compact ? 16 : 17,
            color: accentText,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              s.aiNotConfigured,
              maxLines: compact ? 1 : 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: compact ? 12 : 12.5,
                color: AppColors.onScaffold(context),
              ),
            ),
          ),
          CupertinoButton(
            padding: EdgeInsets.symmetric(
              horizontal: 10,
              vertical: compact ? 4 : 6,
            ),
            minimumSize: Size(0, compact ? 30 : 38),
            onPressed: () => context.push('/ai-settings'),
            child: Text(
              s.aiSettingsTitle,
              style: TextStyle(
                fontSize: compact ? 12.5 : 13,
                fontWeight: FontWeight.w600,
                color: accentText,
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _emptyState(
    BuildContext context,
    S s, {
    required AiConfig config,
    required double maxWidth,
    required bool isLandscape,
    required bool isCompactLandscape,
  }) {
    final onSurface = AppColors.onScaffold(context);
    final muted = AppColors.mutedText(context);
    final accent = AppColors.accentOf(context);
    final isDark = AppColors.isDark(context);
    final examples = [
      (icon: CupertinoIcons.sparkles, text: s.aiAssistantExample1),
      (icon: CupertinoIcons.music_note_list, text: s.aiAssistantExample2),
      (icon: CupertinoIcons.search, text: s.aiAssistantExample3),
      (icon: CupertinoIcons.play_circle, text: s.aiAssistantExample4),
      (icon: CupertinoIcons.heart, text: s.aiAssistantExample5),
      (icon: CupertinoIcons.slider_horizontal_3, text: s.aiAssistantExample6),
    ];

    Widget buildPromptCard(
      ({IconData icon, String text}) item, {
      bool compact = false,
    }) {
      return CupertinoButton(
        padding: EdgeInsets.zero,
        minimumSize: Size.zero,
        onPressed: () {
          HapticFeedback.selectionClick();
          _send(item.text);
        },
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 11 : 14,
            vertical: compact ? 9 : 12,
          ),
          decoration: BoxDecoration(
            color: AppColors.cardSurface(context),
            borderRadius: BorderRadius.circular(compact ? 14 : 16),
            border: Border.fromBorderSide(AppGlass.hairline(context)),
          ),
          child: Row(
            children: [
              Container(
                width: compact ? 26 : 28,
                height: compact ? 26 : 28,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: isDark ? 0.16 : 0.10),
                  borderRadius: BorderRadius.circular(compact ? 8 : 9),
                ),
                child: Center(
                  child: KoyzeIcon(
                    item.icon,
                    size: compact ? 13 : 14,
                    color: AppColors.accentTextOf(context),
                  ),
                ),
              ),
              SizedBox(width: compact ? 9 : 10),
              Expanded(
                child: Text(
                  item.text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: compact ? 12.5 : 13,
                    height: 1.32,
                    color: onSurface,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              KoyzeIcon(
                CupertinoIcons.arrow_up_right,
                size: compact ? 12 : 13,
                color: muted.withValues(alpha: 0.72),
              ),
            ],
          ),
        ),
      );
    }

    Widget buildTwoColGrid({bool compact = false}) {
      final rowGap = compact ? 8.0 : 10.0;
      return Column(
        children: [
          for (var i = 0; i < examples.length; i += 2)
            Padding(
              padding: EdgeInsets.only(
                bottom: i + 2 < examples.length ? rowGap : 0,
              ),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: buildPromptCard(examples[i], compact: compact),
                    ),
                    SizedBox(width: compact ? 8 : 10),
                    Expanded(
                      child: i + 1 < examples.length
                          ? buildPromptCard(examples[i + 1], compact: compact)
                          : const SizedBox.shrink(),
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    }

    Widget buildBadge(double size, double iconSize, double radius) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              accent.withValues(alpha: isDark ? 0.28 : 0.18),
              accent.withValues(alpha: isDark ? 0.10 : 0.06),
            ],
          ),
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(
            color: accent.withValues(alpha: isDark ? 0.34 : 0.24),
            width: 0.8,
          ),
        ),
        child: KoyzeIcon(CupertinoIcons.sparkles, size: iconSize, color: accent),
      );
    }

    // 宽横屏（平板 / 桌面 / 车机宽屏 >= 680dp）：左介绍卡片 + 右双列示例网格，
    // 兼顾视觉重心与操作密度。
    if (isLandscape && maxWidth >= 680) {
      return [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 248,
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.cardSurface(context),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.fromBorderSide(AppGlass.hairline(context)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    buildBadge(44, 22, 14),
                    const SizedBox(height: 12),
                    Text(
                      s.aiAssistantEmptyTitle,
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                        color: onSurface,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      s.aiAssistantEmptyHint,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.5,
                        color: muted,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        _quickChip(
                          context,
                          icon: CupertinoIcons.clock_fill,
                          label: s.aiSchedulesTitle,
                          onTap: () => context.push('/ai-schedules'),
                        ),
                        _quickChip(
                          context,
                          icon: CupertinoIcons.slider_horizontal_3,
                          label: s.aiSettingsTitle,
                          onTap: () => context.push('/ai-settings'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(child: buildTwoColGrid(compact: isCompactLandscape)),
          ],
        ),
      ];
    }

    // 手机横屏 / 紧凑横屏：横向紧凑抬头（节省 100+dp 纵深）+ 2×3 紧凑示例网格，
    // 一屏完整展示全部示例，无需滚动即可点选。
    if (isLandscape) {
      return [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            buildBadge(42, 21, 13),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s.aiAssistantEmptyTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                      color: onSurface,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    s.aiAssistantEmptyHint,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.38,
                      color: muted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        SizedBox(height: isCompactLandscape ? 12 : 16),
        buildTwoColGrid(compact: isCompactLandscape),
      ];
    }

    // 竖屏：居中抬头 + 窄屏单列 / 宽屏双列示例卡。
    return [
      Center(child: buildBadge(56, 28, 18)),
      const SizedBox(height: 16),
      Text(
        s.aiAssistantEmptyTitle,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: onSurface,
        ),
      ),
      const SizedBox(height: 8),
      Text(
        s.aiAssistantEmptyHint,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 13, height: 1.6, color: muted),
      ),
      const SizedBox(height: 24),
      if (maxWidth < 480)
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final item in examples)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: buildPromptCard(item),
              ),
          ],
        )
      else
        buildTwoColGrid(),
    ];
  }

  Widget _quickChip(
    BuildContext context, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    final onSurface = AppColors.onScaffold(context);
    return CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: Size.zero,
      onPressed: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: AppColors.fill(context),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: AppColors.hairline(context), width: 0.7),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            KoyzeIcon(icon, size: 12.5, color: AppColors.accentTextOf(context)),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: onSurface,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _userBubble(
    BuildContext context,
    S s,
    AiChatEntry entry,
    double maxWidth,
  ) {
    final accent = AppColors.accentOf(context);
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        constraints: BoxConstraints(maxWidth: maxWidth),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: accent.withValues(
            alpha: AppColors.isDark(context) ? 0.28 : 0.16,
          ),
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(18),
            topRight: Radius.circular(18),
            bottomLeft: Radius.circular(18),
            bottomRight: Radius.circular(6),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (entry.text.isNotEmpty)
              Text(
                entry.text,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.45,
                  color: AppColors.onScaffold(context),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _assistantAvatar(BuildContext context, {bool isError = false}) {
    final accent = isError ? AppColors.error : AppColors.accentOf(context);
    final isDark = AppColors.isDark(context);
    return Container(
      width: 26,
      height: 26,
      margin: const EdgeInsets.only(top: 2, right: 8),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDark ? 0.20 : 0.12),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(
          color: accent.withValues(alpha: isDark ? 0.30 : 0.22),
          width: 0.7,
        ),
      ),
      child: Center(
        child: KoyzeIcon(
          isError
              ? CupertinoIcons.exclamationmark_circle
              : CupertinoIcons.sparkles,
          size: 13,
          color: isError ? AppColors.error : AppColors.accentTextOf(context),
        ),
      ),
    );
  }

  /// 助手也用气泡，和用户正好左右对称。
  ///
  /// 里面按「来源 → 做了什么 → 说了什么」竖着排：定时任务的来源标签在最上面，
  /// 工具摘要其次，正文最后。整块用一个气泡包住，滚动时不会看成三条独立的消息。
  Widget _assistantBubble(
    BuildContext context,
    S s,
    AiChatEntry entry,
    double maxWidth, {
    bool showAvatar = false,
  }) {
    final onSurface = AppColors.onScaffold(context);
    final failure = entry.failure;
    final isError = failure != null;
    final errorColor = AppColors.error;
    final summary = isError
        ? const <({AiToolCategory category, int count, bool ok})>[]
        : _summarize(entry.toolRuns);

    final bubble = Container(
      constraints: BoxConstraints(
        maxWidth: showAvatar ? (maxWidth - 34).clamp(160.0, maxWidth) : maxWidth,
      ),
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 12),
      decoration: BoxDecoration(
        color: isError
            ? errorColor.withValues(alpha: 0.10)
            : AppColors.cardSurface(context),
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(18),
          topRight: Radius.circular(18),
          bottomLeft: Radius.circular(6),
          bottomRight: Radius.circular(18),
        ),
        border: isError
            ? Border.all(
                color: errorColor.withValues(alpha: 0.34),
                width: 0.8,
              )
            : Border.fromBorderSide(AppGlass.hairline(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (entry.scheduleTitle case final title?) ...[
            _schedulePill(context, s, title),
            const SizedBox(height: 8),
          ],
          if (summary.isNotEmpty) ...[
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final item in summary) _toolPill(context, s, item),
              ],
            ),
            if (entry.text.isNotEmpty) const SizedBox(height: 9),
          ],
          if (isError)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                KoyzeIcon(
                  CupertinoIcons.exclamationmark_circle,
                  size: 15,
                  color: errorColor,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        aiFailureText(s, failure),
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.5,
                          color: errorColor,
                        ),
                      ),
                      if (entry.detail case final detail?) ...[
                        const SizedBox(height: 4),
                        Text(
                          detail,
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.45,
                            color: errorColor.withValues(alpha: 0.72),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            )
          else if (entry.text.isNotEmpty)
            Text(
              entry.text,
              style: TextStyle(fontSize: 14, height: 1.55, color: onSurface),
            ),
        ],
      ),
    );

    return Align(
      alignment: Alignment.centerLeft,
      child: showAvatar
          ? Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [_assistantAvatar(context, isError: isError), bubble],
            )
          : bubble,
    );
  }

  Widget _schedulePill(BuildContext context, S s, String title) {
    final accent = AppColors.accentOf(context);
    final accentText = AppColors.accentTextOf(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: accent.withValues(
          alpha: AppColors.isDark(context) ? 0.20 : 0.12,
        ),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          KoyzeIcon(CupertinoIcons.alarm, size: 12, color: accentText),
          const SizedBox(width: 4),
          Text(
            s.aiSchedulePill(title),
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: accentText,
            ),
          ),
        ],
      ),
    );
  }

  Widget _toolPill(
    BuildContext context,
    S s,
    ({AiToolCategory category, int count, bool ok}) item,
  ) {
    final color = item.ok
        ? AppColors.accentTextOf(context)
        : AppColors.error;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.fill2(context),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppColors.hairline(context), width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          KoyzeIcon(_categoryIcon(item.category), size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            '${_categoryLabel(s, item.category)} · '
            '${s.aiAssistantToolCount(item.count)}',
            style: TextStyle(
              fontSize: 11,
              color: AppColors.secondaryText(context),
              fontFeatures: AppText.tabular,
            ),
          ),
        ],
      ),
    );
  }

  Widget _busyBubble(
    BuildContext context,
    S s,
    AiToolCategory? activeTool, {
    bool showAvatar = false,
  }) {
    final label = activeTool == null
        ? s.aiAssistantThinking
        : s.aiAssistantWorking(_categoryLabel(s, activeTool));
    final bubble = Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 15, 10),
      decoration: BoxDecoration(
        color: AppColors.cardSurface(context),
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(18),
          topRight: Radius.circular(18),
          bottomLeft: Radius.circular(6),
          bottomRight: Radius.circular(18),
        ),
        border: Border.fromBorderSide(AppGlass.hairline(context)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 14,
            height: 14,
            child: AppLoadingIndicator(
              strokeWidth: 2,
              color: AppColors.accentOf(context),
            ),
          ),
          const SizedBox(width: 9),
          Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              color: AppColors.secondaryText(context),
            ),
          ),
        ],
      ),
    );
    return Align(
      alignment: Alignment.centerLeft,
      child: showAvatar
          ? Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [_assistantAvatar(context), bubble],
            )
          : bubble,
    );
  }

  /// 横屏悬浮玻璃输入胶囊：与左侧独立侧栏底缘严格齐平，消息列表可在其后方自然滚过。
  Widget _floatingLandscapeComposer(
    BuildContext context,
    S s,
    AiChatState chat,
  ) {
    final accent = AppColors.accentOf(context);
    return OrigoChromeSurface(
      style: AppGlassStyle.bar,
      emphasized: true,
      shareBackdrop: false,
      borderRadius: BorderRadius.circular(24),
      padding: const EdgeInsets.fromLTRB(6, 5, 6, 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: CupertinoTextField(
              controller: _input,
              enabled: !chat.busy,
              minLines: 1,
              maxLines: 3,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _send(),
              placeholder: s.aiAssistantPlaceholder,
              placeholderStyle: TextStyle(
                fontSize: 13.5,
                color: AppColors.mutedText(context),
              ),
              style: TextStyle(
                fontSize: 13.5,
                color: AppColors.onScaffold(context),
              ),
              padding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 9,
              ),
              decoration: null,
            ),
          ),
          const SizedBox(width: 6),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _input,
            builder: (context, value, _) {
              final ready = value.text.trim().isNotEmpty;
              return IgnorePointer(
                ignoring: chat.busy || !ready,
                child: CupertinoTooltip(
                  message: s.en ? 'Send' : '发送',
                  child: CupertinoButton(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(36, 36),
                    onPressed: ready
                        ? () {
                            HapticFeedback.selectionClick();
                            _send();
                          }
                        : null,
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: ready ? accent : accent.withValues(alpha: 0.28),
                        shape: BoxShape.circle,
                      ),
                      child: KoyzeIcon(
                        CupertinoIcons.arrow_up,
                        size: 18,
                        color: AppThemes.onAccentColor(accent),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _composer(BuildContext context, S s, AiChatState chat) {
    final accent = AppColors.accentOf(context);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: CupertinoTextField(
                controller: _input,
                enabled: !chat.busy,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                placeholder: s.aiAssistantPlaceholder,
                placeholderStyle: TextStyle(
                  fontSize: 14,
                  color: AppColors.mutedText(context),
                ),
                style: TextStyle(
                  fontSize: 14,
                  color: AppColors.onScaffold(context),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: AppColors.fill(context),
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: AppColors.hairline(context),
                    width: 0.8,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            // 只有真的打了字按钮才亮。
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _input,
              builder: (context, value, _) {
                final ready = value.text.trim().isNotEmpty;
                return IgnorePointer(
                  ignoring: chat.busy || !ready,
                  child: CupertinoTooltip(
                    message: s.en ? 'Send' : '发送',
                    child: CupertinoButton(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(44, 44),
                      onPressed: ready
                          ? () {
                              HapticFeedback.selectionClick();
                              _send();
                            }
                          : null,
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: ready
                              ? accent
                              : accent.withValues(alpha: 0.32),
                          shape: BoxShape.circle,
                        ),
                        child: KoyzeIcon(
                          CupertinoIcons.arrow_up,
                          size: 20,
                          color: AppThemes.onAccentColor(accent),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  static List<({AiToolCategory category, int count, bool ok})> _summarize(
    List<AiToolRun> runs,
  ) {
    final order = <AiToolCategory>[];
    final counts = <AiToolCategory, int>{};
    final failed = <AiToolCategory, int>{};
    for (final run in runs) {
      if (!counts.containsKey(run.category)) order.add(run.category);
      counts[run.category] = (counts[run.category] ?? 0) + 1;
      if (!run.ok) failed[run.category] = (failed[run.category] ?? 0) + 1;
    }
    return [
      for (final category in order)
        (
          category: category,
          count: counts[category] ?? 0,
          ok: (failed[category] ?? 0) == 0,
        ),
    ];
  }

  static IconData _categoryIcon(AiToolCategory category) => switch (category) {
    AiToolCategory.library => CupertinoIcons.search,
    AiToolCategory.playback => CupertinoIcons.play_fill,
    AiToolCategory.playlist => CupertinoIcons.list_bullet,
    AiToolCategory.download => CupertinoIcons.arrow_down_to_line,
    AiToolCategory.source => CupertinoIcons.cube_fill,
    AiToolCategory.recommendation => CupertinoIcons.sparkles,
    AiToolCategory.settings => CupertinoIcons.slider_horizontal_3,
  };

  static String _categoryLabel(S s, AiToolCategory category) =>
      switch (category) {
        AiToolCategory.library => s.aiCategoryLibrary,
        AiToolCategory.playback => s.aiCategoryPlayback,
        AiToolCategory.playlist => s.aiCategoryPlaylist,
        AiToolCategory.download => s.aiCategoryDownload,
        AiToolCategory.source => s.aiCategorySource,
        AiToolCategory.recommendation => s.aiCategoryRecommendation,
        AiToolCategory.settings => s.aiCategorySettings,
      };
}

/// 标题下面那行：一个小圆点 + 模型名（或状态）。
///
/// 点用颜色说话——能动手是强调色，只读是灰的，没配是错误色——文字仍然只有
/// 一行，长模型名用省略号收尾。
class _ModelLine extends StatelessWidget {
  const _ModelLine({required this.config, required this.s});

  final AiConfig config;
  final S s;

  @override
  Widget build(BuildContext context) {
    final muted = AppColors.mutedText(context);
    final (color, label) = config.model.trim().isEmpty
        ? (AppColors.error, s.aiNotConfigured)
        : config.allowActions
        ? (AppColors.accentOf(context), config.model.trim())
        : (muted, s.aiAssistantReadOnly);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 5,
          height: 5,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.start,
            style: TextStyle(fontSize: 11, color: muted, height: 1.1),
          ),
        ),
      ],
    );
  }
}
