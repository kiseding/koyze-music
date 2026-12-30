// 文件说明：歌词设置的实时预览。
//
// 这个组件必须用和 [LyricView] 完全一样的公式（模糊半径、字号层级、间距、
// 逐字特效与单行入场），否则设置页调完进播放页会发现「不是刚才那样」。

import 'package:flutter/cupertino.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/koyze_icon.dart';
import '../../settings/presentation/settings_provider.dart'
    show LyricWordEffect, LyricWordMode;
import '../domain/lyric.dart';
import 'estimated_word_timing.dart';
import 'lyric_effects.dart';
import 'lyric_text_align.dart';
import 'lyric_view.dart' show KtvLyricLine;

class LyricPreview extends StatefulWidget {
  const LyricPreview({
    super.key,
    required this.scale,
    required this.blur,
    required this.showTranslation,
    this.wordMode = LyricWordMode.timed,
    this.wordEffect = LyricWordEffect.softSweep,
    this.entrance = LyricEntranceStyle.fade,
    this.fontFamily,
    this.textAlign = 0,
  });

  final double scale;

  /// 0~1 的模糊档位，和设置里那根滑杆是同一个值。
  final double blur;
  final bool showTranslation;
  final LyricWordMode wordMode;
  final LyricWordEffect wordEffect;
  final LyricEntranceStyle entrance;
  final String? fontFamily;

  /// 水平对齐：0 靠左 / 1 居中 / 2 靠右。
  final int textAlign;

  @override
  State<LyricPreview> createState() => _LyricPreviewState();
}

class _LyricPreviewState extends State<LyricPreview> {
  /// 预览里「当前行」固定在第 2 行（0 基），上下各有两行。
  static const int _currentIndex = 2;

  static const List<(String, String?)> _lines = [
    ('夜に駆ける', null),
    ('沈むように溶けてゆくように', '像要沉下去一般'),
    ('揺れた恋と愛の渦の中', '在摇晃的恋与爱的漩涡中'),
    ('思い出だけが邪魔をする', '只有回忆在碍事'),
    ('このまま忘れてしまえたら', '若能就这样忘掉'),
  ];

  static final _sample = withEstimatedWordTiming(
    Lyrics(
      raw: '',
      lines: [LyricLine(time: Duration.zero, text: _lines[_currentIndex].$1)],
    ),
    trackDuration: const Duration(milliseconds: 2800),
  );

  /// 换入场样式 / 换字体 / 手动重播时让预览重放一次整体与焦点行入场。
  int _playKey = 0;

  /// 换逐字特效 / 逐字模式 / 手动重播时重建 KtvLyricLine，从头完整演一遍扫字。
  int _wordReplayToken = 0;

  /// 焦点行入场重播计数。
  int _lineReplayToken = 0;

  /// 首次挂载不播整体入场：设置页本身有页面转场，预览再淡入一遍会像卡了一下。
  bool _playedOnce = false;

  void _replayAll() {
    setState(() {
      _playKey++;
      _lineReplayToken++;
      _wordReplayToken++;
    });
  }

  @override
  void didUpdateWidget(covariant LyricPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entrance != widget.entrance ||
        oldWidget.fontFamily != widget.fontFamily) {
      _playKey++;
      _lineReplayToken++;
    }
    if (oldWidget.wordEffect != widget.wordEffect ||
        oldWidget.wordMode != widget.wordMode) {
      _wordReplayToken++;
    }
  }

  @override
  Widget build(BuildContext context) {
    final baseStyle = TextStyle(fontFamily: widget.fontFamily);
    final playOnMount = _playedOnce;
    _playedOnce = true;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _replayAll,
      child: GlassSurface(
        style: AppGlassStyle.regular,
        backdrop: false,
        solidBehind: true,
        borderRadius: BorderRadius.circular(AppSpace.cardRadius),
        border: Border.fromBorderSide(AppGlass.hairline(context)),
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Stack(
          children: [
            // 中间一条淡淡的参考线，说明「当前行」在哪。
            Positioned.fill(
              child: CustomPaint(
                painter: _CenterGuidePainter(color: AppColors.hairline(context)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: LyricEntrance(
                style: widget.entrance,
                playKey: _playKey,
                playOnMount: playOnMount,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < _lines.length; i++)
                      _PreviewLine(
                        text: _lines[i].$1,
                        translation: _lines[i].$2,
                        distance: (i - _currentIndex).abs(),
                        sample:
                            i == _currentIndex &&
                                widget.wordMode != LyricWordMode.off
                            ? _sample
                            : null,
                        mode: widget.wordMode,
                        effect: widget.wordEffect,
                        entrance: widget.entrance,
                        lineReplayToken: _lineReplayToken,
                        wordReplayToken: _wordReplayToken,
                        scale: widget.scale,
                        blur: widget.blur,
                        showTranslation: widget.showTranslation,
                        baseStyle: baseStyle,
                        textAlign: widget.textAlign,
                      ),
                  ],
                ),
              ),
            ),
            // 右上角极简重播胶囊，随时回看逐字与入场效果。
            Positioned(
              top: 0,
              right: 12,
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _replayAll,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.fill(context),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: AppColors.hairline(context),
                        width: 0.6,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        KoyzeIcon(
                          CupertinoIcons.refresh,
                          size: 11.5,
                          color: AppColors.secondaryText(context),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '重播',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppColors.secondaryText(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PreviewLine extends StatelessWidget {
  const _PreviewLine({
    required this.text,
    required this.translation,
    required this.distance,
    required this.sample,
    required this.mode,
    required this.effect,
    required this.entrance,
    required this.lineReplayToken,
    required this.wordReplayToken,
    required this.scale,
    required this.blur,
    required this.showTranslation,
    required this.baseStyle,
    required this.textAlign,
  });

  final String text;
  final String? translation;
  final int distance;
  final Lyrics? sample;
  final LyricWordMode mode;
  final LyricWordEffect effect;
  final LyricEntranceStyle entrance;
  final int lineReplayToken;
  final int wordReplayToken;
  final double scale;
  final double blur;
  final bool showTranslation;
  final TextStyle baseStyle;
  final int textAlign;

  @override
  Widget build(BuildContext context) {
    final isCurrent = distance == 0;
    final accent = AppColors.accentTextOf(context);
    final primary = AppColors.onScaffold(context);
    final secondary = AppColors.secondaryText(context);
    final alignment = switch (textAlign) {
      0 => Alignment.centerLeft,
      2 => Alignment.centerRight,
      _ => Alignment.center,
    };

    final fade = isCurrent ? 1.0 : (1.0 - (distance - 1) * 0.2).clamp(0.2, 1.0);
    final color = (isCurrent ? accent : primary.withValues(alpha: 0.35))
        .withValues(alpha: (isCurrent ? 1.0 : 0.35) * fade);
    final fontSize = (isCurrent ? 20.0 : 16.0) * scale;
    final sigma = lyricBlurSigmaFor(distance: distance, amount: blur);

    return Padding(
      padding: EdgeInsets.symmetric(vertical: (isCurrent ? 7 : 4) * scale),
      child: lyricBlurred(
        LyricLineEntrance(
          active: isCurrent,
          style: entrance,
          replayToken: lineReplayToken,
          alignment: alignment,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (sample != null)
                DefaultTextStyle(
                  style: baseStyle.copyWith(
                    fontSize: fontSize,
                    fontWeight: FontWeight.bold,
                    height: 1.15,
                  ),
                  child: KtvLyricLine(
                    key: ValueKey((mode, effect, wordReplayToken)),
                    line: sample!.lines.first,
                    lineIndex: 0,
                    lyrics: sample!,
                    position: Duration.zero,
                    activeColor: accent,
                    dimColor: AppColors.isDark(context)
                        ? primary.withValues(alpha: 0.36)
                        : primary.withValues(alpha: 0.32),
                    playing: true,
                    textAlign: textAlign,
                    effect: effect,
                  ),
                )
              else
                Text(
                  text,
                  textAlign: lyricTextAlignOf(textAlign),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: baseStyle.copyWith(
                    color: color,
                    fontSize: fontSize,
                    fontWeight: isCurrent ? FontWeight.bold : FontWeight.normal,
                    height: 1.15,
                  ),
                ),
              if (showTranslation && translation != null)
                Text(
                  translation!,
                  textAlign: lyricTextAlignOf(textAlign),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: baseStyle.copyWith(
                    color:
                        (isCurrent
                                ? secondary
                                : secondary.withValues(alpha: 0.55))
                            .withValues(alpha: fade),
                    fontSize: (isCurrent ? 13.0 : 11.0) * scale,
                    fontWeight: FontWeight.normal,
                    height: 1.15,
                  ),
                ),
            ],
          ),
        ),
        sigma,
      ),
    );
  }
}

/// 当前行位置的虚线参考。
class _CenterGuidePainter extends CustomPainter {
  const _CenterGuidePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..strokeWidth = 0.8
      ..color = color;
    final y = size.height / 2;
    const dash = 4.0;
    const gap = 5.0;
    var x = 12.0;
    while (x < size.width - 12) {
      canvas.drawLine(Offset(x, y), Offset(x + dash, y), paint);
      x += dash + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _CenterGuidePainter oldDelegate) =>
      oldDelegate.color != color;
}
