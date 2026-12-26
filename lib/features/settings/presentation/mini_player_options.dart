import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/koyze_sheet.dart';
import '../../../l10n/app_strings.dart';
import 'settings_entry.dart';
import 'settings_provider.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
String _subtitleLabel(S s, MiniSubtitle mode) => switch (mode) {
  MiniSubtitle.artist => s.songInfoArtist,
  MiniSubtitle.lyrics => s.miniLiveLyrics,
  MiniSubtitle.album => s.songInfoAlbum,
  MiniSubtitle.alternate => s.miniAlternate,
};

String _controlLabel(S s, MiniControl button) => switch (button) {
  MiniControl.previous => s.previous,
  MiniControl.playPause => '${s.play} / ${s.pause}',
  MiniControl.next => s.next,
  MiniControl.favorite => s.favorite,
  MiniControl.queue => s.queue,
  MiniControl.mode => s.playMode,
};

List<SettingsEntry> miniPlayerOptions(
  BuildContext context,
  WidgetRef ref,
  MiniPlayerSettings settings,
  Color tone,
) {
  final s = S.of(context);
  Future<void> save(
    MiniPlayerSettings Function(MiniPlayerSettings) change,
  ) async {
    try {
      await ref.read(miniPlayerSettingsProvider.notifier).update(change);
    } catch (_) {
      if (context.mounted) {
        showAppNotification(s.saveFailed, type: AppNotificationType.error);
      }
    }
  }

  SettingsEntry toggle(
    String title,
    IconData icon,
    bool value,
    MiniPlayerSettings Function(MiniPlayerSettings, bool) change,
  ) => SettingsEntry(
    title: title,
    icon: icon,
    iconTone: tone,
    toggleValue: value,
    onToggle: (next) => save((current) => change(current, next)),
  );

  return [
    toggle(
      s.miniHideIdle,
      CupertinoIcons.eye_slash,
      settings.hideIdle,
      (p, v) => p.copyWith(hideIdle: v),
    ),
    toggle(
      s.miniProgress,
      CupertinoIcons.slider_horizontal_3,
      settings.progress,
      (p, v) => p.copyWith(progress: v),
    ),
    SettingsEntry(
      title: s.miniSubtitle,
      icon: CupertinoIcons.captions_bubble,
      iconTone: tone,
      keywords: [
        for (final mode in MiniSubtitle.values) _subtitleLabel(s, mode),
      ],
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.35,
            ),
            child: Text(
              _subtitleLabel(s, settings.subtitle),
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                color: AppColors.secondaryText(context),
              ),
            ),
          ),
          KoyzeIcon(
            CupertinoIcons.chevron_right,
            size: 20,
            color: AppColors.mutedText(context),
          ),
        ],
      ),
      onTap: () async {
        final next = await showKoyzeSheet<MiniSubtitle>(
          context: context,
          isScrollControlled: true,
          builder: (sheet) => ListView(
            shrinkWrap: true,
            children: [
              KoyzeSheetTitle(
                title: s.miniSubtitle,
                onClose: () => Navigator.pop(sheet),
              ),
              for (final mode in MiniSubtitle.values)
                CupertinoListTile(
                  title: Text(
                    _subtitleLabel(s, mode),
                    style: TextStyle(
                      color: settings.subtitle == mode
                          ? AppColors.accentOf(sheet)
                          : AppColors.onScaffold(sheet),
                      fontWeight: settings.subtitle == mode
                          ? FontWeight.w600
                          : FontWeight.w400,
                    ),
                  ),
                  trailing: settings.subtitle == mode
                      ? KoyzeIcon(
                          CupertinoIcons.checkmark,
                          color: AppColors.accentOf(sheet),
                        )
                      : null,
                  onTap: () => Navigator.pop(sheet, mode),
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
        if (next != null && context.mounted) {
          await save((p) => p.copyWith(subtitle: next));
        }
      },
    ),
    SettingsEntry(
      title: s.miniControls,
      icon: CupertinoIcons.slider_horizontal_3,
      iconTone: tone,
      keywords: [
        for (final button in MiniControl.values) _controlLabel(s, button),
      ],
      onTap: () async {
        final result = await showKoyzeSheet<MiniPlayerSettings>(
          context: context,
          isScrollControlled: true,
          builder: (_) => _ControlPicker(settings: settings),
        );
        if (context.mounted && result != null) {
          await save(
            (p) => p.copyWith(order: result.order, enabled: result.enabled),
          );
        }
      },
    ),
    toggle(
      s.miniSwipeTrack,
      CupertinoIcons.hand_draw,
      settings.swipeTrack,
      (p, v) => p.copyWith(swipeTrack: v),
    ),
    toggle(
      s.miniSwipeExpand,
      CupertinoIcons.chevron_up,
      settings.swipeExpand,
      (p, v) => p.copyWith(swipeExpand: v),
    ),
    toggle(
      s.miniHoldQueue,
      CupertinoIcons.hand_point_right,
      settings.holdQueue,
      (p, v) => p.copyWith(holdQueue: v),
    ),
  ];
}

class _ControlPicker extends StatefulWidget {
  const _ControlPicker({required this.settings});
  final MiniPlayerSettings settings;

  @override
  State<_ControlPicker> createState() => _ControlPickerState();
}

class _ControlPickerState extends State<_ControlPicker> {
  late final order = widget.settings.order.toList();
  late final enabled = widget.settings.enabled.toSet();

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        KoyzeSheetTitle(
          title: s.miniControls,
          onClose: () => Navigator.pop(context),
          action: CupertinoButton(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            minimumSize: const Size(0, 34),
            onPressed: () => Navigator.pop(
              context,
              widget.settings.copyWith(order: order, enabled: enabled),
            ),
            child: Text(s.save),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Text(
            s.miniControlHint,
            style: TextStyle(
              fontSize: 13,
              color: AppColors.secondaryText(context),
            ),
          ),
        ),
        Flexible(
          child: ReorderableList(
            shrinkWrap: true,
            itemCount: order.length,
            onReorderItem: (from, to) =>
                setState(() => order.insert(to, order.removeAt(from))),
            itemBuilder: (context, index) {
              final button = order[index];
              final isChecked = enabled.contains(button);
              void toggle(bool? checked) {
                setState(() {
                  if (checked == true) {
                    enabled.add(button);
                  } else {
                    enabled.remove(button);
                  }
                });
              }

              return CupertinoListTile(
                key: ValueKey(button),
                onTap: () => toggle(!isChecked),
                leading: CupertinoCheckbox(
                  value: isChecked,
                  activeColor: AppColors.accentOf(context),
                  onChanged: toggle,
                ),
                title: Text(
                  _controlLabel(s, button),
                  style: TextStyle(color: AppColors.onScaffold(context)),
                ),
                trailing: ReorderableDragStartListener(
                  index: index,
                  child: const SizedBox.square(
                    dimension: 44,
                    child: KoyzeIcon(CupertinoIcons.line_horizontal_3),
                  ),
                ),
              );
            },
          ),
        ),
        CupertinoButton(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          onPressed: () => setState(() {
            order
              ..clear()
              ..addAll(MiniControl.values);
            enabled
              ..clear()
              ..addAll(const MiniPlayerSettings().enabled);
          }),
          child: Text(s.resetToDefault),
        ),
      ],
    );
  }
}
