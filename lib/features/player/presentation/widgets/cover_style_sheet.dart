import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/artwork_image.dart';
import '../../../../core/widgets/koyze_sheet.dart';
import '../../../../l10n/app_strings.dart';
import '../../../settings/presentation/settings_provider.dart';
import 'player_cover_frame.dart';
import 'player_cover_image.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
String coverStyleLabel(S s, PlayerCoverStyle style) => switch (style) {
  PlayerCoverStyle.floating => s.playerCoverFloating,
  PlayerCoverStyle.cdCase => s.playerCoverCdCase,
  PlayerCoverStyle.photoStack => s.playerCoverPhotoStack,
  PlayerCoverStyle.circle => s.playerCoverCircle,
  PlayerCoverStyle.framed => s.playerCoverFramed,
  PlayerCoverStyle.vinyl => s.playerCoverVinyl,
};

Future<void> showCoverStyleSheet(BuildContext context) => showKoyzeSheet<void>(
  context: context,
  builder: (_) => const _CoverStyleSheet(),
);

class _CoverStyleSheet extends ConsumerWidget {
  const _CoverStyleSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final current = ref.watch(playerCoverStyleProvider);
    final url = ref.watch(playerArtworkUrlProvider);
    const fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFEDB18C), Color(0xFF98668F), Color(0xFF364D78)],
        ),
      ),
      child: KoyzeIcon(CupertinoIcons.music_note, color: CupertinoColors.white, size: 28),
    );
    final artwork = url == null || url.isEmpty
        ? fallback
        : ArtworkImage(
            url,
            cacheWidth: 320,
            placeholder: fallback,
            errorBuilder: (_, __, ___) => fallback,
          );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KoyzeSheetTitle(
          title: s.playerCoverStyle,
          onClose: () => Navigator.pop(context),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          child: LayoutBuilder(
            builder: (context, constraints) {
              const gap = 10.0;
              final columns = constraints.maxWidth < 290 ? 2 : 3;
              final width =
                  (constraints.maxWidth - gap * (columns - 1)) / columns;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final style in PlayerCoverStyle.values)
                    SizedBox(
                      width: width,
                      child: _CoverOption(
                        label: coverStyleLabel(s, style),
                        selected: style == current,
                        preview: PlayerCoverFrame(
                          previewStyle: style,
                          child: artwork,
                        ),
                        onTap: () {
                          ref
                              .read(playerCoverStyleProvider.notifier)
                              .setStyle(style);
                          Navigator.pop(context);
                        },
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _CoverOption extends StatelessWidget {
  const _CoverOption({
    required this.label,
    required this.selected,
    required this.preview,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Widget preview;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    return Semantics(
      selected: selected,
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: selected
                ? accent.withValues(alpha: 0.09)
                : const Color(0x00000000),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected ? accent : AppColors.cardBorder(context),
            ),
          ),
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 14, 12, 10),
                child: Column(
                  children: [
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 108),
                        child: AspectRatio(aspectRatio: 1, child: preview),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      label,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppColors.onScaffold(context),
                        fontSize: 13,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              if (selected)
                PositionedDirectional(
                  top: 5,
                  end: 5,
                  child: KoyzeIcon(
                    CupertinoIcons.checkmark_circle_fill,
                    color: accent,
                    size: 18,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
