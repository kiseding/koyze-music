import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../../core/logging/app_log.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/cupertino_kit.dart';
import '../../../core/widgets/desktop_subpage_kit.dart';
import '../../../core/widgets/fx_switch.dart';
import '../../../core/widgets/gradient_bar_backgrounds.dart';
import '../../../core/widgets/koyze_page_app_bar.dart';
import '../../../core/widgets/loading_widget.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../l10n/app_strings.dart';
import '../../settings/presentation/settings_provider.dart';
import '../domain/lyric_font.dart';
import '../presentation/lyric_effects.dart';
import '../presentation/lyric_font_provider.dart';
import 'lyric_preview.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
/// 歌词显示设置页。
///
/// 从底部弹窗改成整页：这一页现在有模糊、字号、偏移、字体、附加行好几组，
/// 弹窗里挤下来只会一直滚，而且弹窗的关闭手势和滑杆拖动会互相抢。
///
/// 路由挂在 `/lyric-display`，和其它子页共用 `expandablePage`：入口那行的
/// 矩形会一起带过去，打开是从设置行长成整页、关闭是收拢回那一行，中途还能
/// 右滑跟手返回。这里曾经用 `CupertinoPageRoute`，转场是系统默认的整页横推，
/// 和全应用其它子页不是一套。
class LyricDisplayScreen extends ConsumerStatefulWidget {
  const LyricDisplayScreen({super.key});

  @override
  ConsumerState<LyricDisplayScreen> createState() => _LyricDisplayScreenState();
}

class _LyricDisplayScreenState extends ConsumerState<LyricDisplayScreen> {
  bool _pickingFont = false;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final offset = ref.watch(lyricOffsetProvider);
    final scale = ref.watch(lyricScaleProvider);
    final align = ref.watch(lyricAlignProvider);
    final textAlign = ref.watch(lyricTextAlignProvider);
    final translation = ref.watch(lyricTranslationProvider);
    final wordMode = ref.watch(lyricWordModeProvider);
    final wordEffect = ref.watch(lyricWordEffectProvider);
    final blur = ref.watch(lyricBlurProvider);
    final entrance =
        LyricEntranceStyle.values[ref.watch(lyricEntranceProvider).clamp(0, 3)];
    final font = ref.watch(lyricFontProvider);

    void resetAll() {
      HapticFeedback.selectionClick();
      _setWordMode(LyricWordMode.timed);
      _setWordEffect(LyricWordEffect.softSweep);
      ref
          .read(lyricOffsetProvider.notifier)
          .setOffset(LyricOffsetNotifier.defaultOffsetMs);
      ref.read(lyricScaleProvider.notifier).setScale(1);
      ref.read(lyricAlignProvider.notifier).setAlign(0.38);
      ref
          .read(lyricTextAlignProvider.notifier)
          .setAlign(LyricTextAlignNotifier.center);
      ref.read(lyricBlurProvider.notifier).setBlur(LyricBlurNotifier.defaultBlur);
    }

    if (DesktopShellScope.isDesktopOf(context)) {
      return DesktopSubpageScaffold(
        title: s.lyricDisplay,
        actions: [
          DesktopActionButton(
            icon: CupertinoIcons.refresh_circled,
            label: s.resetToDefault,
            onTap: resetAll,
          ),
        ],
        body: DesktopSplitWorkbench(
          breakpoint: 860,
          leftFlex: 5,
          rightFlex: 7,
          left: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DesktopWorkbenchCard(
                title: s.en ? 'Live Preview' : '实时效果预览',
                subtitle: s.en
                    ? 'Click preview to replay entrance animation'
                    : '点击预览区可重播入场过渡动画',
                icon: CupertinoIcons.eye,
                child: LyricPreview(
                  scale: scale,
                  blur: blur,
                  showTranslation: translation,
                  wordMode: wordMode,
                  wordEffect: wordEffect,
                  entrance: entrance,
                  fontFamily: font.family,
                  textAlign: textAlign,
                ),
              ),
              const SizedBox(height: 14),
              DesktopWorkbenchCard(
                title: s.lyricFont,
                icon: CupertinoIcons.textformat,
                child: _FontTile(
                  fontName: font.displayName,
                  loading: font.loading || _pickingFont,
                  onPick: _pickFont,
                  onClear: font.isCustom
                      ? () => ref.read(lyricFontProvider.notifier).clear()
                      : null,
                  embedded: true,
                ),
              ),
              const SizedBox(height: 14),
              DesktopWorkbenchCard(
                title: s.lyricTiming,
                icon: CupertinoIcons.timer,
                child: _LyricSlider(
                  label: s.lyricOffset,
                  valueText: _offsetLabel(offset),
                  value: offset.toDouble(),
                  min: LyricOffsetNotifier.minOffsetMs.toDouble(),
                  max: LyricOffsetNotifier.maxOffsetMs.toDouble(),
                  divisions: 40,
                  onChanged: (value) => ref
                      .read(lyricOffsetProvider.notifier)
                      .setOffset(value.round()),
                  hint: s.lyricOffsetHint,
                ),
              ),
            ],
          ),
          right: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DesktopWorkbenchCard(
                title: s.lyricDistortion,
                icon: CupertinoIcons.sparkles,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _LyricEffectSelector(
                      label: s.lyricWordMode,
                      selected: wordEffect,
                      wordModeOff: wordMode == LyricWordMode.off,
                      onSelected: (effect) {
                        _setWordEffect(effect);
                        if (wordMode == LyricWordMode.off) {
                          _setWordMode(LyricWordMode.estimate);
                        }
                      },
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: CupertinoDivider(
                        height: 1,
                        thickness: 0.6,
                        color: AppColors.hairline(context),
                      ),
                    ),
                    _LyricChoiceRow(
                      label: s.en ? 'Word timing source' : '逐字时间',
                      values: [
                        (LyricWordMode.off.index, s.lyricWordOff),
                        (LyricWordMode.timed.index, s.lyricWordTimed),
                        (LyricWordMode.estimate.index, s.lyricWordEstimate),
                      ],
                      selected: wordMode.index,
                      onSelected: (index) =>
                          _setWordMode(LyricWordMode.values[index]),
                      hint: s.lyricWordHint,
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: CupertinoDivider(
                        height: 1,
                        thickness: 0.6,
                        color: AppColors.hairline(context),
                      ),
                    ),
                    _LyricSlider(
                      label: s.lyricBlur,
                      valueText: '${(blur * 100).round()}%',
                      value: blur,
                      min: LyricBlurNotifier.minBlur,
                      max: LyricBlurNotifier.maxBlur,
                      divisions: 20,
                      onChanged: (value) =>
                          ref.read(lyricBlurProvider.notifier).setBlur(value),
                      hint: s.lyricBlurHint,
                    ),
                    const SizedBox(height: 10),
                    _LyricSlider(
                      label: s.lyricFontScale,
                      valueText: '${(scale * 100).round()}%',
                      value: scale,
                      min: LyricScaleNotifier.minScale,
                      max: LyricScaleNotifier.maxScale,
                      divisions: 10,
                      onChanged: (value) =>
                          ref.read(lyricScaleProvider.notifier).setScale(value),
                    ),
                    const SizedBox(height: 10),
                    _LyricSlider(
                      label: s.lyricAlign,
                      valueText: '${(align * 100).round()}%',
                      value: align,
                      min: LyricAlignNotifier.minAlign,
                      max: LyricAlignNotifier.maxAlign,
                      divisions: 20,
                      onChanged: (value) =>
                          ref.read(lyricAlignProvider.notifier).setAlign(value),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: CupertinoDivider(
                        height: 1,
                        thickness: 0.6,
                        color: AppColors.hairline(context),
                      ),
                    ),
                    _LyricChoiceRow(
                      label: s.lyricTextAlign,
                      values: [
                        (0, s.lyricTextAlignLeft),
                        (1, s.lyricTextAlignCenter),
                        (2, s.lyricTextAlignRight),
                      ],
                      selected: textAlign,
                      onSelected: (value) => ref
                          .read(lyricTextAlignProvider.notifier)
                          .setAlign(value),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              DesktopWorkbenchCard(
                title: s.lyricExtras,
                icon: CupertinoIcons.wand_stars,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DesktopInteractiveRow(
                      semanticLabel: s.lyricTranslation,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 4,
                      ),
                      onTap: () => ref
                          .read(lyricTranslationProvider.notifier)
                          .setEnabled(!translation),
                      child: _LyricSwitch(
                        label: s.lyricTranslation,
                        value: translation,
                        onChanged: (value) => ref
                            .read(lyricTranslationProvider.notifier)
                            .setEnabled(value),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: CupertinoDivider(
                        height: 1,
                        thickness: 0.6,
                        color: AppColors.hairline(context),
                      ),
                    ),
                    _LyricChoiceRow(
                      label: s.lyricEntrance,
                      values: [
                        (0, s.lyricEntranceSlide),
                        (1, s.lyricEntranceFade),
                        (2, s.lyricEntranceZoom),
                        (3, s.lyricEntranceBlur),
                      ],
                      selected: entrance.index,
                      onSelected: (value) => ref
                          .read(lyricEntranceProvider.notifier)
                          .setAnimation(value),
                      hint: s.en
                          ? 'Plays whenever a new lyric line enters focus or you switch tracks.'
                          : '每句歌词切入当前高亮焦点及切换歌曲时的过渡动画，点击左侧预览可重播。',
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    return CupertinoPageScaffold(
      backgroundColor: AppColors.scaffold(context),
      navigationBar: KoyzePageAppBar(title: s.lyricDisplay),
      child: ShellContentFrame(
        child: ListView(
          padding: koyzeAppBarContentPadding(
            context,
            extra: 8,
            bottom: 40 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            LyricPreview(
              scale: scale,
              blur: blur,
              showTranslation: translation,
              wordMode: wordMode,
              wordEffect: wordEffect,
              entrance: entrance,
              fontFamily: font.family,
              textAlign: textAlign,
            ),
            KoyzeSectionHeader(
              title: s.lyricDistortion,
              padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
            ),
            _LyricSectionCard(
              children: [
                _LyricEffectSelector(
                  label: s.lyricWordMode,
                  selected: wordEffect,
                  wordModeOff: wordMode == LyricWordMode.off,
                  onSelected: (effect) {
                    _setWordEffect(effect);
                    if (wordMode == LyricWordMode.off) {
                      _setWordMode(LyricWordMode.estimate);
                    }
                  },
                ),
                _LyricChoiceRow(
                  label: s.en ? 'Word timing source' : '逐字时间',
                  values: [
                    (LyricWordMode.off.index, s.lyricWordOff),
                    (LyricWordMode.timed.index, s.lyricWordTimed),
                    (LyricWordMode.estimate.index, s.lyricWordEstimate),
                  ],
                  selected: wordMode.index,
                  onSelected: (index) =>
                      _setWordMode(LyricWordMode.values[index]),
                  hint: s.lyricWordHint,
                ),
                _LyricSlider(
                  label: s.lyricBlur,
                  valueText: '${(blur * 100).round()}%',
                  value: blur,
                  min: LyricBlurNotifier.minBlur,
                  max: LyricBlurNotifier.maxBlur,
                  divisions: 20,
                  onChanged: (value) =>
                      ref.read(lyricBlurProvider.notifier).setBlur(value),
                  hint: s.lyricBlurHint,
                ),
                _LyricSlider(
                  label: s.lyricFontScale,
                  valueText: '${(scale * 100).round()}%',
                  value: scale,
                  min: LyricScaleNotifier.minScale,
                  max: LyricScaleNotifier.maxScale,
                  divisions: 10,
                  onChanged: (value) =>
                      ref.read(lyricScaleProvider.notifier).setScale(value),
                ),
                _LyricSlider(
                  label: s.lyricAlign,
                  valueText: '${(align * 100).round()}%',
                  value: align,
                  min: LyricAlignNotifier.minAlign,
                  max: LyricAlignNotifier.maxAlign,
                  divisions: 20,
                  onChanged: (value) =>
                      ref.read(lyricAlignProvider.notifier).setAlign(value),
                ),
                _LyricChoiceRow(
                  label: s.lyricTextAlign,
                  values: [
                    (0, s.lyricTextAlignLeft),
                    (1, s.lyricTextAlignCenter),
                    (2, s.lyricTextAlignRight),
                  ],
                  selected: textAlign,
                  onSelected: (value) =>
                      ref.read(lyricTextAlignProvider.notifier).setAlign(value),
                ),
              ],
            ),
            KoyzeSectionHeader(
              title: s.lyricTiming,
              padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
            ),
            _LyricSectionCard(
              children: [
                _LyricSlider(
                  label: s.lyricOffset,
                  valueText: _offsetLabel(offset),
                  value: offset.toDouble(),
                  min: LyricOffsetNotifier.minOffsetMs.toDouble(),
                  max: LyricOffsetNotifier.maxOffsetMs.toDouble(),
                  divisions: 40,
                  onChanged: (value) => ref
                      .read(lyricOffsetProvider.notifier)
                      .setOffset(value.round()),
                  hint: s.lyricOffsetHint,
                ),
              ],
            ),
            KoyzeSectionHeader(
              title: s.lyricFont,
              padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
            ),
            _FontTile(
              fontName: font.displayName,
              loading: font.loading || _pickingFont,
              onPick: _pickFont,
              onClear: font.isCustom
                  ? () => ref.read(lyricFontProvider.notifier).clear()
                  : null,
            ),
            KoyzeSectionHeader(
              title: s.lyricExtras,
              padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
            ),
            _LyricSectionCard(
              children: [
                _LyricSwitch(
                  label: s.lyricTranslation,
                  value: translation,
                  onChanged: (value) => ref
                      .read(lyricTranslationProvider.notifier)
                      .setEnabled(value),
                ),
                _LyricChoiceRow(
                  label: s.lyricEntrance,
                  values: [
                    (0, s.lyricEntranceSlide),
                    (1, s.lyricEntranceFade),
                    (2, s.lyricEntranceZoom),
                    (3, s.lyricEntranceBlur),
                  ],
                  selected: entrance.index,
                  onSelected: (value) => ref
                      .read(lyricEntranceProvider.notifier)
                      .setAnimation(value),
                  hint: s.en
                      ? 'Plays whenever a new lyric line enters focus or you switch tracks.'
                      : '每句歌词切入当前高亮焦点及切换歌曲时的过渡动画，点击上方预览可重播。',
                ),
              ],
            ),
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerRight,
              child: CupertinoButton(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 42),
                onPressed: () {
                  HapticFeedback.selectionClick();
                  _setWordMode(LyricWordMode.timed);
                  _setWordEffect(LyricWordEffect.softSweep);
                  ref
                      .read(lyricOffsetProvider.notifier)
                      .setOffset(LyricOffsetNotifier.defaultOffsetMs);
                  ref.read(lyricScaleProvider.notifier).setScale(1);
                  ref.read(lyricAlignProvider.notifier).setAlign(0.38);
                  ref
                      .read(lyricTextAlignProvider.notifier)
                      .setAlign(LyricTextAlignNotifier.center);
                  ref
                      .read(lyricBlurProvider.notifier)
                      .setBlur(LyricBlurNotifier.defaultBlur);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.fill(context),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: AppColors.hairline(context)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      KoyzeIcon(
                        CupertinoIcons.refresh_circled,
                        size: 16,
                        color: AppColors.secondaryText(context),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        s.resetToDefault,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.secondaryText(context),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 选字体：立刻弹系统文件选择器，选完立即生效。
  ///
  /// 三种非正常路径都各有明确反馈：取消什么都不做（不弹提示，用户自己知道
  /// 取消了）；格式不支持 / 内容不是字体 / 太大，各给一条对应文案；读取异常
  /// 走兜底的通用失败提示，并把细节写进诊断日志。
  Future<void> _pickFont() async {
    final s = S.of(context);
    setState(() => _pickingFont = true);
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: kLyricFontExtensions.toList(growable: false),
        withData: true,
      );
      if (!mounted) return;
      if (result == null || result.files.isEmpty) {
        AppLog.instance.record('lyric.font', 'font pick cancelled');
        return;
      }
      final picked = result.files.single;
      final bytes = picked.bytes;
      if (bytes == null) {
        showAppNotification(
          s.lyricFontReadFailed,
          type: AppNotificationType.error,
        );
        return;
      }
      await ref
          .read(lyricFontProvider.notifier)
          .adopt(fileName: picked.name, bytes: bytes);
      if (!mounted) return;
      showAppNotification(
        s.lyricFontApplied,
        type: AppNotificationType.success,
      );
    } on LyricFontException catch (error) {
      if (!mounted) return;
      AppLog.instance.record(
        'lyric.font',
        'font rejected: ${error.issue.name} ${error.detail ?? ''}',
        level: AppLogLevel.warning,
      );
      showAppNotification(
        _messageFor(s, error),
        type: AppNotificationType.error,
      );
    } on Object catch (error, stackTrace) {
      if (!mounted) return;
      AppLog.instance.record(
        'lyric.font',
        'font pick failed: $error',
        level: AppLogLevel.error,
        stackTrace: stackTrace,
      );
      showAppNotification(
        s.lyricFontReadFailed,
        type: AppNotificationType.error,
      );
    } finally {
      if (mounted) setState(() => _pickingFont = false);
    }
  }

  Future<void> _setWordMode(LyricWordMode mode) async {
    try {
      await ref.read(lyricWordModeProvider.notifier).setMode(mode);
    } catch (_) {
      if (mounted) {
        showAppNotification(
          S.of(context).saveFailed,
          type: AppNotificationType.error,
        );
      }
    }
  }

  Future<void> _setWordEffect(LyricWordEffect effect) async {
    try {
      await ref.read(lyricWordEffectProvider.notifier).setEffect(effect);
    } catch (_) {
      if (mounted) {
        showAppNotification(
          S.of(context).saveFailed,
          type: AppNotificationType.error,
        );
      }
    }
  }

  String _messageFor(S s, LyricFontException error) {
    return switch (error.issue) {
      LyricFontIssue.unsupportedFormat => s.lyricFontUnsupported,
      LyricFontIssue.tooLarge => s.lyricFontTooLarge,
      LyricFontIssue.emptyFile => s.lyricFontEmpty,
      LyricFontIssue.invalidData => s.lyricFontInvalid,
      LyricFontIssue.unavailablePath => s.lyricFontReadFailed,
      LyricFontIssue.loadFailed => s.lyricFontLoadFailed,
    };
  }

  static String _offsetLabel(int ms) {
    if (ms == 0) return '0 ms';
    final sign = ms > 0 ? '+' : '−';
    return '$sign${ms.abs()} ms';
  }
}

class _LyricSectionCard extends StatelessWidget {
  const _LyricSectionCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      style: AppGlassStyle.regular,
      backdrop: false,
      solidBehind: true,
      borderRadius: BorderRadius.circular(AppSpace.cardRadius),
      border: Border.fromBorderSide(AppGlass.hairline(context)),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              CupertinoDivider(
                height: 1,
                thickness: 0.6,
                color: AppColors.hairline(context),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: children[i],
            ),
          ],
        ],
      ),
    );
  }
}

class _LyricSlider extends StatelessWidget {
  const _LyricSlider({
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.divisions,
    this.hint,
  });

  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final String? hint;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppColors.onScaffold(context),
                ),
              ),
            ),
            Text(
              valueText,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                fontFeatures: AppText.tabular,
                color: AppColors.accentTextOf(context),
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        SizedBox(
          width: double.infinity,
          child: DesktopTvSlider(
            value: value.clamp(min, max).toDouble(),
            min: min,
            max: max,
            divisions: divisions,
            activeColor: accent,
            onChanged: onChanged,
          ),
        ),
        if (hint != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              hint!,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.4,
                color: AppColors.mutedText(context),
              ),
            ),
          ),
      ],
    );
  }
}

class _LyricSwitch extends StatelessWidget {
  const _LyricSwitch({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return FxSwitchTile(
      value: value,
      onChanged: onChanged,
      title: Text(
        label,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: AppColors.onScaffold(context),
        ),
      ),
      contentPadding: EdgeInsets.zero,
      accent: AppColors.accentOf(context),
    );
  }
}

/// 逐字视觉过渡特效选择器：5 种风格以精致胶囊网格平铺，附带当前特效说明。
class _LyricEffectSelector extends StatelessWidget {
  const _LyricEffectSelector({
    required this.label,
    required this.selected,
    required this.wordModeOff,
    required this.onSelected,
  });

  final String label;
  final LyricWordEffect selected;
  final bool wordModeOff;
  final ValueChanged<LyricWordEffect> onSelected;

  static const _items =
      <(LyricWordEffect, IconData, String, String, String, String)>[
        (
          LyricWordEffect.softSweep,
          CupertinoIcons.sparkles,
          '柔光流扫',
          'Soft Sweep',
          '羽化软边丝滑流扫，伴随轻盈上浮与前沿微光（推荐）',
          'Feathered gradient sweep with subtle lift and leading glow.',
        ),
        (
          LyricWordEffect.auroraGlow,
          CupertinoIcons.sun_max_fill,
          '流光溢彩',
          'Aurora Glow',
          '多层虹彩高光流扫与灵动拖尾光晕，氛围感十足',
          'Iridescent multi-stop sheen with luminous trailing halo.',
        ),
        (
          LyricWordEffect.waveBounce,
          CupertinoIcons.waveform,
          '弹跳波浪',
          'Wave Bounce',
          '随节奏逐字 Q 弹跃起缩放，形成动感波浪推进效果',
          'Playful kinetic wave bounce as each syllable lights up.',
        ),
        (
          LyricWordEffect.mistFocus,
          CupertinoIcons.eye_fill,
          '雾散聚焦',
          'Mist Focus',
          '未唱字柔雾失焦，唱到时如镜头合焦般锐利清晰绽放',
          'Upcoming words rest in soft mist and snap into crisp focus.',
        ),
        (
          LyricWordEffect.neonBloom,
          CupertinoIcons.bolt_fill,
          '霓虹光晕',
          'Neon Bloom',
          '立体霓虹外发光与逐字光绽点亮，深色背景下极具质感',
          'Dual-layer neon aura blooming word by word.',
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final en = S.of(context).en;
    final isDark = AppColors.isDark(context);
    final accent = AppColors.accentOf(context);
    final accentText = AppColors.accentTextOf(context);
    final on = AppColors.onScaffold(context);
    final muted = AppColors.mutedText(context);
    final activeItem = _items.firstWhere(
      (item) => item.$1 == selected,
      orElse: () => _items.first,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: on,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final item in _items)
              _EffectChip(
                icon: item.$2,
                label: en ? item.$4 : item.$3,
                selected: !wordModeOff && item.$1 == selected,
                accent: accent,
                accentText: accentText,
                isDark: isDark,
                onTap: () {
                  HapticFeedback.selectionClick();
                  onSelected(item.$1);
                },
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          wordModeOff
              ? (en
                    ? 'Word timing is off — tap any effect to turn it on automatically.'
                    : '当前已关闭逐字时间，点击上方任一特效将自动开启智能逐字。')
              : (en ? activeItem.$6 : activeItem.$5),
          style: TextStyle(fontSize: 11.5, height: 1.4, color: muted),
        ),
      ],
    );
  }
}

class _EffectChip extends StatelessWidget {
  const _EffectChip({
    required this.icon,
    required this.label,
    required this.selected,
    required this.accent,
    required this.accentText,
    required this.isDark,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final Color accent;
  final Color accentText;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final border = selected
        ? accent.withValues(alpha: isDark ? 0.60 : 0.48)
        : AppColors.hairline(context).withValues(alpha: 0.78);
    final fg = selected ? accentText : AppColors.secondaryText(context);

    return TvFocusable(
      semanticLabel: label,
      selected: selected,
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      builder: (context, focused, hovered) {
        final bg = selected
            ? accent.withValues(alpha: isDark ? 0.22 : 0.14)
            : ((hovered || focused)
                  ? AppColors.fill(context)
                  : AppColors.card(context));
        return AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: border,
              width: selected ? 1.1 : 0.75,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              KoyzeIcon(icon, size: 14, color: fg),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 一行横向可选项（入场动画）。
///
/// 用 [SegmentedButton] 而不是下拉：可选项只有 4 个，摊开比多一次点击好，
/// 而且当前值一眼可见。
class _LyricChoiceRow extends StatelessWidget {
  const _LyricChoiceRow({
    required this.label,
    this.hint,
    required this.values,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final List<(int, String)> values;
  final String? hint;
  final int selected;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final isDesktop = DesktopShellScope.isDesktopOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: AppColors.onScaffold(context),
          ),
        ),
        const SizedBox(height: 10),
        if (isDesktop)
          DesktopFilterPillBar<int>(
            items: [
              for (final (value, text) in values)
                (value: value, label: text, count: null, icon: null),
            ],
            selected: selected,
            onSelected: (value) {
              HapticFeedback.selectionClick();
              onSelected(value);
            },
          )
        else
          GlassSegmentedControl(
            useOwnLayer: true,
            height: 36,
            backgroundColor: AppColors.fill(context),
            selectedIndex: values
                .indexWhere((entry) => entry.$1 == selected)
                .clamp(0, values.length - 1),
            selectedTextStyle: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: AppColors.accentTextOf(context),
            ),
            unselectedTextStyle: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: AppColors.secondaryText(context),
            ),
            segments: [
              for (final (_, text) in values) GlassSegment(label: text),
            ],
            onSegmentSelected: (index) {
              HapticFeedback.selectionClick();
              onSelected(values[index].$1);
            },
          ),
        if (hint != null) ...[
          const SizedBox(height: 8),
          Text(
            hint!,
            style: TextStyle(
              fontSize: 11.5,
              height: 1.4,
              color: AppColors.mutedText(context),
            ),
          ),
        ],
      ],
    );
  }
}

/// 自定义字体这一行：一句当前状态 + 「选择」「恢复默认」。
class _FontTile extends StatelessWidget {
  const _FontTile({
    required this.fontName,
    required this.loading,
    required this.onPick,
    required this.onClear,
    this.embedded = false,
  });

  final String? fontName;
  final bool loading;
  final VoidCallback onPick;
  final VoidCallback? onClear;
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final accent = AppColors.accentOf(context);
    final accentText = AppColors.accentTextOf(context);
    final row = Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: (fontName == null ? AppColors.mutedText(context) : accent)
                .withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Center(
            child: loading
                ? SizedBox(
                    width: 16,
                    height: 16,
                    child: AppLoadingIndicator(
                      strokeWidth: 2,
                      color: accent,
                    ),
                  )
                : KoyzeIcon(
                    CupertinoIcons.textformat,
                    size: 19,
                    color: fontName == null
                        ? AppColors.secondaryText(context)
                        : accentText,
                  ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                fontName ?? s.lyricFontDefaultName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppColors.onScaffold(context),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                s.lyricFontFormats,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  color: AppColors.mutedText(context),
                ),
              ),
            ],
          ),
        ),
        if (onClear != null)
          embedded
              ? DesktopActionButton(
                  key: const Key('lyric-font-reset'),
                  label: s.lyricFontReset,
                  compact: true,
                  onTap: loading ? null : onClear,
                )
              : CupertinoButton(
                  key: const Key('lyric-font-reset'),
                  onPressed: loading ? null : onClear,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  minimumSize: const Size(0, 40),
                  child: Text(
                    s.lyricFontReset,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppColors.secondaryText(context),
                    ),
                  ),
                ),
        const SizedBox(width: 6),
        embedded
            ? DesktopActionButton(
                label: s.lyricFontPick,
                compact: true,
                primary: true,
                loading: loading,
                onTap: loading ? null : onPick,
              )
            : CupertinoButton(
                onPressed: loading ? null : onPick,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                minimumSize: const Size(0, 36),
                borderRadius: BorderRadius.circular(999),
                color: accent.withValues(alpha: 0.16),
                child: Text(
                  s.lyricFontPick,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: accentText,
                  ),
                ),
              ),
      ],
    );
    if (embedded) return row;
    return GlassSurface(
      style: AppGlassStyle.regular,
      // 这一行是列表里的普通一项，背后只有页面底色——没有别的内容会从它背后
      // 经过，模糊一层纯色和直接混色逐像素相同。用 solidBehind 声明这一点，
      // 虚化档开到 100% 也不会为它多付一次全宽采样。
      backdrop: false,
      solidBehind: true,
      borderRadius: BorderRadius.circular(AppSpace.cardRadius),
      border: Border.fromBorderSide(AppGlass.hairline(context)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        child: row,
      ),
    );
  }
}
