import 'package:flutter/cupertino.dart';
import 'package:flutter_sficon/flutter_sficon.dart';

/// 将旧版 `CupertinoIcons` 映射为 Apple SF Symbols 27 矢量符号。
///
/// 命中映射表时返回对应 `SFIcons` 矢量图标；未收录或本身已是 `SFIcons` 的图标
/// 原样返回，由 [SFIcon] 自动按字体回退绘制。
IconData resolveSfIcon(IconData icon) => _cupertinoToSf[icon] ?? icon;

/// 统一渲染 iOS 26 / SF Symbols 27 风格矢量图标的组件。
class KoyzeIcon extends StatelessWidget {
  const KoyzeIcon(
    this.icon, {
    super.key,
    this.size,
    this.color,
    this.fontWeight = FontWeight.w500,
    this.semanticsLabel,
  });

  final IconData icon;
  final double? size;
  final Color? color;
  final FontWeight fontWeight;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    return SFIcon(
      resolveSfIcon(icon),
      fontSize: size ?? theme.size ?? 22,
      fontWeight: fontWeight,
      color: color ?? theme.color,
      semanticsLabel: semanticsLabel,
    );
  }
}

final Map<IconData, IconData> _cupertinoToSf = <IconData, IconData>{
  // 导航与基础操作
  CupertinoIcons.house: SFIcons.sf_house,
  CupertinoIcons.house_fill: SFIcons.sf_house_fill,
  CupertinoIcons.chart_bar: SFIcons.sf_chart_bar,
  CupertinoIcons.chart_bar_fill: SFIcons.sf_chart_bar_fill,
  CupertinoIcons.music_albums: SFIcons.sf_square_stack,
  CupertinoIcons.music_albums_fill: SFIcons.sf_square_stack_fill,
  CupertinoIcons.gear: SFIcons.sf_gearshape,
  CupertinoIcons.gear_alt_fill: SFIcons.sf_gearshape_fill,
  CupertinoIcons.search: SFIcons.sf_magnifyingglass,
  CupertinoIcons.back: SFIcons.sf_chevron_left,
  CupertinoIcons.chevron_left: SFIcons.sf_chevron_left,
  CupertinoIcons.chevron_right: SFIcons.sf_chevron_right,
  CupertinoIcons.chevron_down: SFIcons.sf_chevron_down,
  CupertinoIcons.ellipsis: SFIcons.sf_ellipsis,
  CupertinoIcons.xmark: SFIcons.sf_xmark,
  CupertinoIcons.add: SFIcons.sf_plus,
  CupertinoIcons.checkmark: SFIcons.sf_checkmark,
  CupertinoIcons.checkmark_circle: SFIcons.sf_checkmark_circle,
  CupertinoIcons.checkmark_circle_fill: SFIcons.sf_checkmark_circle_fill,
  CupertinoIcons.checkmark_square: SFIcons.sf_checkmark_square,
  CupertinoIcons.xmark_square: SFIcons.sf_xmark_square,

  // 播放与音频控制
  CupertinoIcons.play_fill: SFIcons.sf_play_fill,
  CupertinoIcons.pause_fill: SFIcons.sf_pause_fill,
  CupertinoIcons.play_circle: SFIcons.sf_play_circle,
  CupertinoIcons.play_circle_fill: SFIcons.sf_play_circle_fill,
  CupertinoIcons.backward_end_fill: SFIcons.sf_backward_end_fill,
  CupertinoIcons.forward_end_fill: SFIcons.sf_forward_end_fill,
  CupertinoIcons.forward_fill: SFIcons.sf_forward_fill,
  CupertinoIcons.heart: SFIcons.sf_heart,
  CupertinoIcons.heart_fill: SFIcons.sf_heart_fill,
  CupertinoIcons.repeat: SFIcons.sf_repeat,
  CupertinoIcons.repeat_1: SFIcons.sf_repeat_1,
  CupertinoIcons.shuffle: SFIcons.sf_shuffle,
  CupertinoIcons.volume_down: SFIcons.sf_speaker_wave_1,
  CupertinoIcons.volume_up: SFIcons.sf_speaker_wave_3,
  CupertinoIcons.speaker_2_fill: SFIcons.sf_speaker_wave_2_fill,
  CupertinoIcons.speaker_slash_fill: SFIcons.sf_speaker_slash_fill,
  CupertinoIcons.music_note: SFIcons.sf_music_note,
  CupertinoIcons.music_note_2: SFIcons.sf_music_quarternote_3,
  CupertinoIcons.music_note_list: SFIcons.sf_music_note_list,
  CupertinoIcons.waveform: SFIcons.sf_waveform,
  CupertinoIcons.headphones: SFIcons.sf_headphones,
  CupertinoIcons.hifispeaker_fill: SFIcons.sf_hifispeaker_fill,
  CupertinoIcons.slider_horizontal_3: SFIcons.sf_slider_horizontal_3,
  CupertinoIcons.list_bullet: SFIcons.sf_list_bullet,
  CupertinoIcons.list_number: SFIcons.sf_list_number,
  CupertinoIcons.speedometer: SFIcons.sf_gauge_with_needle,

  // 设置、云同步、本地、NAS、外观与系统
  CupertinoIcons.sparkles: SFIcons.sf_sparkles,
  CupertinoIcons.paintbrush: SFIcons.sf_paintbrush,
  CupertinoIcons.paintbrush_fill: SFIcons.sf_paintbrush_fill,
  CupertinoIcons.circle_lefthalf_fill: SFIcons.sf_circle_lefthalf_filled,
  CupertinoIcons.moon_fill: SFIcons.sf_moon_fill,
  CupertinoIcons.sun_max: SFIcons.sf_sun_max,
  CupertinoIcons.sun_max_fill: SFIcons.sf_sun_max_fill,
  CupertinoIcons.drop: SFIcons.sf_drop,
  CupertinoIcons.photo_fill: SFIcons.sf_photo_fill,
  CupertinoIcons.photo_on_rectangle: SFIcons.sf_photo_on_rectangle,
  CupertinoIcons.crop: SFIcons.sf_crop,
  CupertinoIcons.captions_bubble_fill: SFIcons.sf_captions_bubble_fill,
  CupertinoIcons.rectangle_on_rectangle: SFIcons.sf_rectangle_on_rectangle,
  CupertinoIcons.square_grid_2x2: SFIcons.sf_square_grid_2x2,
  CupertinoIcons.cube: SFIcons.sf_cube,
  CupertinoIcons.cube_fill: SFIcons.sf_cube_fill,
  CupertinoIcons.cloud: SFIcons.sf_cloud,
  CupertinoIcons.cloud_upload: SFIcons.sf_icloud_and_arrow_up,
  CupertinoIcons.arrow_2_circlepath:
      SFIcons.sf_arrow_trianglehead_2_clockwise_rotate_90,
  CupertinoIcons.arrow_counterclockwise: SFIcons.sf_arrow_counterclockwise,
  CupertinoIcons.refresh: SFIcons.sf_arrow_clockwise,
  CupertinoIcons.refresh_circled: SFIcons.sf_arrow_clockwise_circle,
  CupertinoIcons.arrow_down_circle: SFIcons.sf_arrow_down_circle,
  CupertinoIcons.arrow_down_circle_fill: SFIcons.sf_arrow_down_circle_fill,
  CupertinoIcons.arrow_down_to_line: SFIcons.sf_arrow_down_to_line,
  CupertinoIcons.folder: SFIcons.sf_folder,
  CupertinoIcons.folder_fill: SFIcons.sf_folder_fill,
  CupertinoIcons.folder_open: SFIcons.sf_folder_fill,
  CupertinoIcons.doc: SFIcons.sf_document,
  CupertinoIcons.doc_text: SFIcons.sf_text_document,
  CupertinoIcons.tray_2: SFIcons.sf_tray_2,
  CupertinoIcons.tray_2_fill: SFIcons.sf_tray_2_fill,
  CupertinoIcons.globe: SFIcons.sf_globe,
  CupertinoIcons.wifi: SFIcons.sf_wifi,
  CupertinoIcons.wifi_slash: SFIcons.sf_wifi_slash,
  CupertinoIcons.person: SFIcons.sf_person,
  CupertinoIcons.person_crop_circle: SFIcons.sf_person_crop_circle,
  CupertinoIcons.lock: SFIcons.sf_lock,
  CupertinoIcons.lock_shield_fill: SFIcons.sf_lock_shield_fill,
  CupertinoIcons.shield_lefthalf_fill: SFIcons.sf_shield_lefthalf_filled,
  CupertinoIcons.square_arrow_left:
      SFIcons.sf_rectangle_portrait_and_arrow_right,
  CupertinoIcons.info_circle: SFIcons.sf_info_circle,
  CupertinoIcons.exclamationmark_triangle:
      SFIcons.sf_exclamationmark_triangle,
  CupertinoIcons.bell: SFIcons.sf_bell,
  CupertinoIcons.clock: SFIcons.sf_clock,
  CupertinoIcons.timer: SFIcons.sf_timer,
  CupertinoIcons.bolt_fill: SFIcons.sf_bolt_fill,
  CupertinoIcons.ant_fill: SFIcons.sf_ant_fill,
  CupertinoIcons.car_fill: SFIcons.sf_car_fill,
  CupertinoIcons.desktopcomputer: SFIcons.sf_desktopcomputer,
  CupertinoIcons.device_laptop: SFIcons.sf_laptopcomputer,
  CupertinoIcons.device_phone_landscape: SFIcons.sf_iphone_landscape,
  CupertinoIcons.graph_square: SFIcons.sf_chart_bar,
  CupertinoIcons.trash: SFIcons.sf_trash,
  CupertinoIcons.pencil: SFIcons.sf_pencil,
  CupertinoIcons.link: SFIcons.sf_link,
  CupertinoIcons.star: SFIcons.sf_star,
  CupertinoIcons.star_fill: SFIcons.sf_star_fill,
};
