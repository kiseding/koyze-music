import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/motion/motion_tokens.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/artwork_image.dart';
import '../../../../core/widgets/koyze_sheet.dart';
import '../../../../l10n/app_strings.dart';
import '../../../settings/presentation/settings_provider.dart';
import 'cover_transition.dart';
import 'player_cover_frame.dart';
import 'player_cover_image.dart';

String coverTransitionLabel(S s, CoverTransition transition) =>
    switch (transition) {
      CoverTransition.zoom => s.coverTransitionZoom,
      CoverTransition.slide => s.coverTransitionSlide,
      CoverTransition.rise => s.coverTransitionRise,
      CoverTransition.iris => s.coverTransitionIris,
      CoverTransition.spin => s.coverTransitionSpin,
      CoverTransition.none => s.coverTransitionNone,
    };

Future<void> showCoverTransitionSheet(BuildContext context) =>
    showKoyzeSheet<void>(
      context: context,
      builder: (_) => const _CoverTransitionSheet(),
    );

class _CoverTransitionSheet extends ConsumerStatefulWidget {
  const _CoverTransitionSheet();

  @override
  ConsumerState<_CoverTransitionSheet> createState() =>
      _CoverTransitionSheetState();
}

class _CoverTransitionSheetState extends ConsumerState<_CoverTransitionSheet>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, value: 1);
  bool _showSample = false;
  CoverTransition? _previewEffect;

  void _preview(CoverTransition effect) {
    if ((_previewEffect ?? ref.read(coverTransitionProvider)) != effect) {
      ref.read(coverTransitionProvider.notifier).setTransition(effect);
    }
    final duration = motionDuration(
      context,
      CoverTransitionView.duration(effect),
    );
    setState(() {
      _previewEffect = effect;
      _showSample = !_showSample;
    });
    if (duration == Duration.zero) {
      _controller.value = 1;
    } else {
      _controller.duration = duration;
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final accent = AppColors.accentOf(context);
    final effect =
        _previewEffect ?? ref.watch<CoverTransition>(coverTransitionProvider);
    final url = ref.watch(playerArtworkUrlProvider);
    const fallback = _SampleArt(
      colors: [Color(0xFFF3AF86), Color(0xFFAE537F), Color(0xFF482561)],
      icon: Icons.wb_sunny_rounded,
    );
    const sample = _SampleArt(
      colors: [Color(0xFF7DD8CB), Color(0xFF416FAD), Color(0xFF251E50)],
      icon: Icons.nightlight_round,
    );
    final artwork = url == null || url.isEmpty
        ? fallback
        : ArtworkImage(
            url,
            cacheWidth: 480,
            placeholder: fallback,
            errorBuilder: (_, __, ___) => fallback,
          );
    final current = _showSample ? sample : artwork;
    final preview = GestureDetector(
      onTap: () => _preview(effect),
      child: PlayerCoverFrame(
        previewStyle: ref.watch(playerCoverStyleProvider),
        child: CoverTransitionView(
          animation: _controller,
          effect: effect,
          previous: _showSample ? artwork : sample,
          current: current,
        ),
      ),
    );
    final options = Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final item in CoverTransition.values)
          ChoiceChip(
            label: Text(coverTransitionLabel(s, item)),
            selected: effect == item,
            onSelected: (_) => _preview(item),
            showCheckmark: false,
            selectedColor: accent.withValues(alpha: 0.14),
            side: BorderSide(
              color: effect == item ? accent : AppColors.cardBorder(context),
            ),
            labelStyle: TextStyle(
              fontSize: 13,
              fontWeight: effect == item ? FontWeight.bold : FontWeight.w500,
              color: AppColors.onScaffold(context),
            ),
          ),
      ],
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KoyzeSheetTitle(
          title: s.coverTransition,
          subtitle: s.coverTransitionHint,
          onClose: () => Navigator.pop(context),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 20),
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth >= 490) {
                return Row(
                  children: [
                    SizedBox.square(dimension: 148, child: preview),
                    const SizedBox(width: 16),
                    Expanded(child: options),
                  ],
                );
              }
              return Column(
                children: [
                  SizedBox.square(
                    dimension: (MediaQuery.sizeOf(context).height * 0.26).clamp(
                      116,
                      200,
                    ),
                    child: preview,
                  ),
                  const SizedBox(height: 18),
                  options,
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _SampleArt extends StatelessWidget {
  const _SampleArt({required this.colors, required this.icon});

  final List<Color> colors;
  final IconData icon;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: colors,
      ),
    ),
    child: Icon(icon, size: 52, color: Colors.white),
  );
}
