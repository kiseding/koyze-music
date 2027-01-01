import 'dart:math' as math;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/lyric/presentation/lyric_effects.dart';
import '../../features/settings/presentation/settings_provider.dart';
import '../theme/cover_palette_provider.dart';

typedef LyricVisuals = ({
  Color accent,
  LyricWordEffect effect,
  LyricEntranceStyle entrance,
  bool reduced,
});

final desktopLyricVisualsProvider = Provider<LyricVisuals>(
  (ref) => (
    accent: ref.watch(effectiveAccentProvider),
    effect: ref.watch(lyricWordEffectProvider),
    entrance:
        LyricEntranceStyle.values[ref.watch(lyricEntranceProvider).clamp(0, 3)],
    reduced: ref.watch(simplifyEffectsProvider),
  ),
);

/// 平台只按字形宽度裁剪。颜色用 RGB，比例统一以千分数传给原生窗口。
Map<String, int> lyricVisualFrame(LyricVisuals visual, int fill, double raw) {
  final effect = visual.effect;
  final t = fill / 1000;
  final wave = visual.reduced || fill == 1000 ? 0.0 : math.sin(t * math.pi);
  final (offset, scale) = lyricWordTransform(effect, t);
  final glow = switch (effect) {
    LyricWordEffect.neonBloom => 1.0,
    LyricWordEffect.auroraGlow => .68,
    LyricWordEffect.mistFocus => 0.0,
    _ => .24,
  };
  final edge = effect == LyricWordEffect.auroraGlow && !visual.reduced
      ? lyricAuroraColor(visual.accent)
      : visual.accent;
  final progress = Curves.easeOutCubic.transform(raw);
  final remaining = 1 - progress;
  final entrance = visual.entrance;
  final minimum = switch (entrance) {
    LyricEntranceStyle.fade => .14,
    LyricEntranceStyle.slideUp => .28,
    LyricEntranceStyle.zoom => .26,
    LyricEntranceStyle.blur => .24,
  };
  return {
    'accent': visual.accent.toARGB32() & 0xffffff,
    'edgeColor': edge.toARGB32() & 0xffffff,
    'lift': visual.reduced ? 0 : (-offset * 1000).round(),
    'scale': visual.reduced || fill == 0 ? 1000 : (scale * 1000).round(),
    'glow': (glow * wave * 1000).round(),
    'mist': effect == LyricWordEffect.mistFocus && !visual.reduced ? 1 : 0,
    'lineAlpha': ((minimum + (1 - minimum) * progress) * 1000).round(),
    'lineOffset': entrance == LyricEntranceStyle.slideUp
        ? (remaining * 12).round()
        : 0,
    'lineScale': entrance == LyricEntranceStyle.zoom
        ? (840 + 160 * Curves.easeOutBack.transform(raw).clamp(0, 1.08)).round()
        : 1000,
    'lineBlur': entrance == LyricEntranceStyle.blur
        ? (remaining * 6).round()
        : 0,
  };
}
