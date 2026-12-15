enum MiniSubtitle { artist, lyrics, album, alternate }

enum MiniControl { previous, playPause, next, favorite, queue, mode }

class MiniPlayerSettings {
  const MiniPlayerSettings({
    this.hideIdle = false,
    this.progress = true,
    this.subtitle = MiniSubtitle.lyrics,
    this.order = MiniControl.values,
    this.enabled = const {
      MiniControl.previous,
      MiniControl.playPause,
      MiniControl.next,
    },
    this.swipeTrack = true,
    this.swipeExpand = true,
    this.holdQueue = true,
  });

  final bool hideIdle, progress, swipeTrack, swipeExpand, holdQueue;
  final MiniSubtitle subtitle;
  final List<MiniControl> order;
  final Set<MiniControl> enabled;

  List<MiniControl> get controls => order.where(enabled.contains).toList();

  MiniPlayerSettings copyWith({
    bool? hideIdle,
    bool? progress,
    MiniSubtitle? subtitle,
    List<MiniControl>? order,
    Set<MiniControl>? enabled,
    bool? swipeTrack,
    bool? swipeExpand,
    bool? holdQueue,
  }) => MiniPlayerSettings(
    hideIdle: hideIdle ?? this.hideIdle,
    progress: progress ?? this.progress,
    subtitle: subtitle ?? this.subtitle,
    order: order == null ? this.order : List.unmodifiable(order),
    enabled: enabled == null ? this.enabled : Set.unmodifiable(enabled),
    swipeTrack: swipeTrack ?? this.swipeTrack,
    swipeExpand: swipeExpand ?? this.swipeExpand,
    holdQueue: holdQueue ?? this.holdQueue,
  );

  Map<String, dynamic> toJson() => {
    'hideIdle': hideIdle,
    'progress': progress,
    'subtitle': subtitle.name,
    'order': [for (final button in order) button.name],
    'enabled': [for (final button in controls) button.name],
    'swipeTrack': swipeTrack,
    'swipeExpand': swipeExpand,
    'holdQueue': holdQueue,
  };

  factory MiniPlayerSettings.fromJson(Map<String, dynamic> json) {
    const defaults = MiniPlayerSettings();
    final byName = MiniControl.values.asNameMap();
    Set<MiniControl> parse(List values) => {
      for (final value in values)
        if (byName[value] case final button?) button,
    };
    bool? flag(String key) => json[key] is bool ? json[key] as bool : null;
    final order = json['order'];
    final enabled = json['enabled'];
    return defaults.copyWith(
      hideIdle: flag('hideIdle'),
      progress: flag('progress'),
      subtitle: MiniSubtitle.values.asNameMap()[json['subtitle']],
      order: order is List
          ? ({...parse(order), ...MiniControl.values}).toList()
          : null,
      enabled: enabled is List ? parse(enabled) : null,
      swipeTrack: flag('swipeTrack'),
      swipeExpand: flag('swipeExpand'),
      holdQueue: flag('holdQueue'),
    );
  }
}
