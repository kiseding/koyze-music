import 'package:flutter/cupertino.dart';
import 'package:flutter_sficon/flutter_sficon.dart';

/// 播放队列专属 SF Symbols 27 图标（音符 + 三横线），与播放模式媒体控制风格统一。
const IconData kPlayQueueIcon = SFIcons.sf_music_note_list;

/// 将旧版 `CupertinoIcons` 映射为 Apple SF Symbols 27 矢量符号。
///
/// 命中映射表时返回对应 `SFIcons` 矢量图标；未收录或本身已是 `SFIcons` 的图标
/// 原样返回，由 [SFIcon] 自动按字体回退绘制。
IconData resolveSfIcon(IconData icon) => _cupertinoToSf[icon] ?? icon;

/// 为设置徽章等小尺寸彩色底块解析统一观感的图标：
/// - 若存在对应的实心 `_fill` SF Symbols 变体，自动升级为实心版，避免同组内空心与实心混用导致亮度落差；
/// - 若本身为无实心版的纯线条图标，返回 `isFilled: false`，由调用方适当加粗字重并做光学亮度补偿。
({IconData icon, bool isFilled}) resolveBadgeSfIcon(IconData icon) {
  final sf = resolveSfIcon(icon);
  final filled = _sfOutlineToFill[sf];
  if (filled != null) {
    return (icon: filled, isFilled: true);
  }
  final isSfVector =
      sf.fontFamilyFallback != null &&
      sf.fontFamilyFallback!.isNotEmpty &&
      sf.fontFamilyFallback!.first == 'sf2';
  if (!isSfVector || _sfFilledIcons.contains(sf)) {
    return (icon: sf, isFilled: true);
  }
  return (icon: sf, isFilled: false);
}

/// 为子页标题栏右侧操作胶囊统一提供与左侧返回键一致的图标字号、字重与槽位尺寸。
class KoyzeAppBarActionScope extends InheritedWidget {
  const KoyzeAppBarActionScope({
    super.key,
    required this.iconSize,
    required this.fontWeight,
    required this.buttonExtent,
    required super.child,
  });

  final double iconSize;
  final FontWeight fontWeight;
  final double buttonExtent;

  static KoyzeAppBarActionScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<KoyzeAppBarActionScope>();

  @override
  bool updateShouldNotify(KoyzeAppBarActionScope oldWidget) =>
      iconSize != oldWidget.iconSize ||
      fontWeight != oldWidget.fontWeight ||
      buttonExtent != oldWidget.buttonExtent;
}

/// 统一渲染 iOS 26 / SF Symbols 27 风格矢量图标的组件。
class KoyzeIcon extends StatelessWidget {
  const KoyzeIcon(
    this.icon, {
    super.key,
    this.size,
    this.color,
    this.fontWeight,
    this.shadows,
    this.textDirection,
    this.semanticsLabel,
    this.semanticLabel,
  });

  final IconData? icon;
  final double? size;
  final Color? color;
  final FontWeight? fontWeight;
  final List<Shadow>? shadows;
  final TextDirection? textDirection;
  final String? semanticsLabel;

  /// 与 Flutter [Icon.semanticLabel] 同义，便于全局平滑替换。
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final actionScope = KoyzeAppBarActionScope.maybeOf(context);
    final resolvedSize = size ?? theme.size ?? actionScope?.iconSize ?? 22;
    final resolvedWeight =
        fontWeight ?? actionScope?.fontWeight ?? FontWeight.w500;
    final data = icon;
    if (data == null) {
      return SizedBox.square(dimension: resolvedSize);
    }
    final resolvedColor =
        color ?? theme.color ?? CupertinoTheme.of(context).primaryColor;
    return MediaQuery.withNoTextScaling(
      child: Center(
        widthFactor: 1.0,
        heightFactor: 1.0,
        child: SFIcon(
          resolveSfIcon(data),
          fontSize: resolvedSize,
          fontWeight: resolvedWeight,
          color: resolvedColor,
          shadows: shadows,
          textDirection: textDirection,
          semanticsLabel: semanticsLabel ?? semanticLabel,
        ),
      ),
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
  CupertinoIcons.chevron_up: SFIcons.sf_chevron_up,
  CupertinoIcons.chevron_down: SFIcons.sf_chevron_down,
  CupertinoIcons.chevron_left_slash_chevron_right:
      SFIcons.sf_chevron_left_forwardslash_chevron_right,
  CupertinoIcons.ellipsis: SFIcons.sf_ellipsis,
  CupertinoIcons.xmark: SFIcons.sf_xmark,
  CupertinoIcons.add: SFIcons.sf_plus,
  CupertinoIcons.minus: SFIcons.sf_minus,
  CupertinoIcons.minus_circle: SFIcons.sf_minus_circle,
  CupertinoIcons.circle: SFIcons.sf_circle,
  CupertinoIcons.checkmark: SFIcons.sf_checkmark,
  CupertinoIcons.checkmark_alt: SFIcons.sf_checkmark,
  CupertinoIcons.checkmark_circle: SFIcons.sf_checkmark_circle,
  CupertinoIcons.checkmark_circle_fill: SFIcons.sf_checkmark_circle_fill,
  CupertinoIcons.checkmark_seal_fill: SFIcons.sf_checkmark_seal_fill,
  CupertinoIcons.checkmark_square: SFIcons.sf_checkmark_square,
  CupertinoIcons.xmark_square: SFIcons.sf_xmark_square,
  CupertinoIcons.arrow_right: SFIcons.sf_arrow_right,
  CupertinoIcons.arrow_up: SFIcons.sf_arrow_up,
  CupertinoIcons.arrow_up_right: SFIcons.sf_arrow_up_right,
  CupertinoIcons.arrow_right_arrow_left: SFIcons.sf_arrow_left_arrow_right,
  CupertinoIcons.arrow_up_arrow_down: SFIcons.sf_arrow_up_arrow_down,
  CupertinoIcons.arrow_right_square: SFIcons.sf_arrow_right_square,
  CupertinoIcons.arrow_up_doc: SFIcons.sf_arrow_up_document,
  CupertinoIcons.share: SFIcons.sf_square_and_arrow_up,
  CupertinoIcons.line_horizontal_3: SFIcons.sf_line_3_horizontal,
  CupertinoIcons.line_horizontal_3_decrease:
      SFIcons.sf_line_3_horizontal_decrease,
  CupertinoIcons.sort_down: SFIcons.sf_line_3_horizontal_decrease,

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
  // volume_off 与 speaker_slash_fill 为同一 codepoint，保留一份映射避免重复键。
  CupertinoIcons.volume_mute: SFIcons.sf_speaker,
  CupertinoIcons.volume_down: SFIcons.sf_speaker_wave_1,
  CupertinoIcons.volume_up: SFIcons.sf_speaker_wave_3,
  CupertinoIcons.speaker_2: SFIcons.sf_speaker_wave_2,
  CupertinoIcons.speaker_2_fill: SFIcons.sf_speaker_wave_2_fill,
  CupertinoIcons.speaker_slash_fill: SFIcons.sf_speaker_slash_fill,
  CupertinoIcons.music_note: SFIcons.sf_music_note,
  CupertinoIcons.music_note_2: SFIcons.sf_music_quarternote_3,
  CupertinoIcons.music_note_list: SFIcons.sf_music_note_list,
  CupertinoIcons.waveform: SFIcons.sf_waveform,
  CupertinoIcons.waveform_path_ecg: SFIcons.sf_waveform_path_ecg,
  CupertinoIcons.headphones: SFIcons.sf_headphones,
  CupertinoIcons.hifispeaker_fill: SFIcons.sf_hifispeaker_fill,
  CupertinoIcons.slider_horizontal_3: SFIcons.sf_slider_horizontal_3,
  CupertinoIcons.list_bullet: SFIcons.sf_list_bullet,
  CupertinoIcons.list_number: SFIcons.sf_list_number,
  CupertinoIcons.speedometer: SFIcons.sf_gauge_with_needle,
  CupertinoIcons.captions_bubble: SFIcons.sf_captions_bubble,
  CupertinoIcons.captions_bubble_fill: SFIcons.sf_captions_bubble_fill,
  CupertinoIcons.text_quote: SFIcons.sf_text_quote,
  CupertinoIcons.text_badge_plus: SFIcons.sf_text_badge_plus,
  CupertinoIcons.textformat: SFIcons.sf_textformat,

  // 设置、云同步、本地、NAS、外观与系统
  CupertinoIcons.sparkles: SFIcons.sf_sparkles,
  CupertinoIcons.wand_stars: SFIcons.sf_wand_and_sparkles,
  CupertinoIcons.flame: SFIcons.sf_flame,
  CupertinoIcons.flame_fill: SFIcons.sf_flame_fill,
  CupertinoIcons.paintbrush: SFIcons.sf_paintbrush,
  CupertinoIcons.paintbrush_fill: SFIcons.sf_paintbrush_fill,
  CupertinoIcons.circle_lefthalf_fill: SFIcons.sf_circle_lefthalf_filled,
  CupertinoIcons.moon: SFIcons.sf_moon,
  CupertinoIcons.moon_fill: SFIcons.sf_moon_fill,
  CupertinoIcons.sun_max: SFIcons.sf_sun_max,
  CupertinoIcons.sun_max_fill: SFIcons.sf_sun_max_fill,
  CupertinoIcons.drop: SFIcons.sf_drop,
  CupertinoIcons.photo: SFIcons.sf_photo,
  CupertinoIcons.photo_fill: SFIcons.sf_photo_fill,
  CupertinoIcons.photo_on_rectangle: SFIcons.sf_photo_on_rectangle,
  CupertinoIcons.film: SFIcons.sf_film,
  CupertinoIcons.crop: SFIcons.sf_crop,
  CupertinoIcons.rectangle_on_rectangle: SFIcons.sf_rectangle_on_rectangle,
  CupertinoIcons.square_grid_2x2: SFIcons.sf_square_grid_2x2,
  CupertinoIcons.square_stack_3d_up: SFIcons.sf_square_stack_3d_up,
  CupertinoIcons.layers_alt: SFIcons.sf_square_3_layers_3d,
  CupertinoIcons.cube: SFIcons.sf_cube,
  CupertinoIcons.cube_fill: SFIcons.sf_cube_fill,
  CupertinoIcons.cloud: SFIcons.sf_cloud,
  CupertinoIcons.cloud_upload: SFIcons.sf_icloud_and_arrow_up,
  CupertinoIcons.cloud_download: SFIcons.sf_icloud_and_arrow_down,
  CupertinoIcons.cloud_download_fill: SFIcons.sf_icloud_and_arrow_down_fill,
  CupertinoIcons.arrow_2_circlepath:
      SFIcons.sf_arrow_trianglehead_2_clockwise_rotate_90,
  CupertinoIcons.arrow_2_circlepath_circle:
      SFIcons.sf_arrow_trianglehead_2_clockwise_rotate_90_circle,
  CupertinoIcons.arrow_counterclockwise: SFIcons.sf_arrow_counterclockwise,
  CupertinoIcons.refresh: SFIcons.sf_arrow_clockwise,
  CupertinoIcons.refresh_circled: SFIcons.sf_arrow_clockwise_circle,
  CupertinoIcons.arrow_down_circle: SFIcons.sf_arrow_down_circle,
  CupertinoIcons.arrow_down_circle_fill: SFIcons.sf_arrow_down_circle_fill,
  CupertinoIcons.arrow_down_to_line: SFIcons.sf_arrow_down_to_line,
  CupertinoIcons.square_arrow_down: SFIcons.sf_square_and_arrow_down,
  CupertinoIcons.square_arrow_right:
      SFIcons.sf_rectangle_portrait_and_arrow_forward,
  CupertinoIcons.square_arrow_left:
      SFIcons.sf_rectangle_portrait_and_arrow_right,
  CupertinoIcons.folder: SFIcons.sf_folder,
  CupertinoIcons.folder_fill: SFIcons.sf_folder_fill,
  CupertinoIcons.folder_open: SFIcons.sf_folder_fill,
  CupertinoIcons.folder_badge_plus: SFIcons.sf_folder_badge_plus,
  CupertinoIcons.doc: SFIcons.sf_document,
  CupertinoIcons.doc_fill: SFIcons.sf_document_fill,
  CupertinoIcons.doc_text: SFIcons.sf_text_document,
  CupertinoIcons.doc_on_doc: SFIcons.sf_document_on_document,
  CupertinoIcons.doc_on_clipboard: SFIcons.sf_document_on_clipboard,
  CupertinoIcons.tray: SFIcons.sf_tray,
  CupertinoIcons.tray_full: SFIcons.sf_tray_full,
  CupertinoIcons.tray_full_fill: SFIcons.sf_tray_full_fill,
  CupertinoIcons.tray_2: SFIcons.sf_tray_2,
  CupertinoIcons.tray_2_fill: SFIcons.sf_tray_2_fill,
  CupertinoIcons.globe: SFIcons.sf_globe,
  CupertinoIcons.compass: SFIcons.sf_safari,
  CupertinoIcons.location: SFIcons.sf_location,
  CupertinoIcons.antenna_radiowaves_left_right:
      SFIcons.sf_antenna_radiowaves_left_and_right,
  CupertinoIcons.wifi: SFIcons.sf_wifi,
  CupertinoIcons.wifi_slash: SFIcons.sf_wifi_slash,
  CupertinoIcons.person: SFIcons.sf_person,
  CupertinoIcons.person_fill: SFIcons.sf_person_fill,
  CupertinoIcons.person_crop_circle: SFIcons.sf_person_crop_circle,
  CupertinoIcons.person_badge_plus: SFIcons.sf_person_badge_plus,
  CupertinoIcons.person_badge_plus_fill: SFIcons.sf_person_fill_badge_plus,
  CupertinoIcons.lock: SFIcons.sf_lock,
  CupertinoIcons.lock_shield_fill: SFIcons.sf_lock_shield_fill,
  CupertinoIcons.shield: SFIcons.sf_shield,
  CupertinoIcons.shield_lefthalf_fill: SFIcons.sf_shield_lefthalf_filled,
  CupertinoIcons.eye: SFIcons.sf_eye,
  CupertinoIcons.eye_fill: SFIcons.sf_eye_fill,
  CupertinoIcons.eye_slash: SFIcons.sf_eye_slash,
  CupertinoIcons.eye_slash_fill: SFIcons.sf_eye_slash_fill,
  CupertinoIcons.info_circle: SFIcons.sf_info_circle,
  CupertinoIcons.question_circle: SFIcons.sf_questionmark_circle,
  CupertinoIcons.exclamationmark_circle: SFIcons.sf_exclamationmark_circle,
  CupertinoIcons.exclamationmark_circle_fill:
      SFIcons.sf_exclamationmark_circle_fill,
  CupertinoIcons.exclamationmark_triangle:
      SFIcons.sf_exclamationmark_triangle,
  CupertinoIcons.exclamationmark_triangle_fill:
      SFIcons.sf_exclamationmark_triangle_fill,
  CupertinoIcons.nosign: SFIcons.sf_nosign,
  CupertinoIcons.bell: SFIcons.sf_bell,
  CupertinoIcons.chat_bubble_text: SFIcons.sf_text_bubble,
  CupertinoIcons.chat_bubble_2: SFIcons.sf_bubble_left_and_bubble_right,
  CupertinoIcons.chat_bubble_2_fill:
      SFIcons.sf_bubble_left_and_bubble_right_fill,
  CupertinoIcons.cloud_fill: SFIcons.sf_cloud_fill,
  CupertinoIcons.sidebar_left: SFIcons.sf_sidebar_left,
  CupertinoIcons.scope: SFIcons.sf_scope,
  CupertinoIcons.clear_circled_solid: SFIcons.sf_xmark_circle_fill,
  CupertinoIcons.clock: SFIcons.sf_clock,
  CupertinoIcons.clock_fill: SFIcons.sf_clock_fill,
  CupertinoIcons.alarm: SFIcons.sf_alarm,
  CupertinoIcons.timer: SFIcons.sf_timer,
  CupertinoIcons.hourglass: SFIcons.sf_hourglass,
  CupertinoIcons.bolt_fill: SFIcons.sf_bolt_fill,
  CupertinoIcons.power: SFIcons.sf_power,
  CupertinoIcons.ant: SFIcons.sf_ant,
  CupertinoIcons.ant_fill: SFIcons.sf_ant_fill,
  // car 与 car_fill 在 cupertino_icons 中为同一 codepoint。
  CupertinoIcons.car_fill: SFIcons.sf_car_fill,
  CupertinoIcons.tv: SFIcons.sf_tv,
  CupertinoIcons.device_phone_portrait: SFIcons.sf_iphone,
  CupertinoIcons.desktopcomputer: SFIcons.sf_desktopcomputer,
  CupertinoIcons.device_laptop: SFIcons.sf_laptopcomputer,
  CupertinoIcons.device_phone_landscape: SFIcons.sf_iphone_landscape,
  CupertinoIcons.graph_square: SFIcons.sf_chart_bar,
  CupertinoIcons.trash: SFIcons.sf_trash,
  CupertinoIcons.pencil: SFIcons.sf_pencil,
  CupertinoIcons.pencil_ellipsis_rectangle: SFIcons.sf_square_and_pencil,
  CupertinoIcons.link: SFIcons.sf_link,
  CupertinoIcons.tag: SFIcons.sf_tag,
  CupertinoIcons.star: SFIcons.sf_star,
  CupertinoIcons.star_fill: SFIcons.sf_star_fill,
  CupertinoIcons.hand_draw: SFIcons.sf_hand_draw,
  CupertinoIcons.hand_point_right: SFIcons.sf_hand_point_right,
  CupertinoIcons.hand_thumbsdown: SFIcons.sf_hand_thumbsdown,
};

/// 彩色徽章内自动将空心 SF Symbol 升级为对应实心 `_fill` 变体，对齐 iOS 设置页观感。
final Map<IconData, IconData> _sfOutlineToFill = <IconData, IconData>{
  SFIcons.sf_play_circle: SFIcons.sf_play_circle_fill,
  SFIcons.sf_paintbrush: SFIcons.sf_paintbrush_fill,
  SFIcons.sf_drop: SFIcons.sf_drop_fill,
  SFIcons.sf_lock: SFIcons.sf_lock_fill,
  SFIcons.sf_square_stack_3d_up: SFIcons.sf_square_stack_3d_up_fill,
  SFIcons.sf_rectangle_on_rectangle: SFIcons.sf_rectangle_fill_on_rectangle_fill,
  SFIcons.sf_photo_on_rectangle: SFIcons.sf_photo_fill_on_rectangle_fill,
  SFIcons.sf_person_crop_circle: SFIcons.sf_person_crop_circle_fill,
  SFIcons.sf_icloud_and_arrow_up: SFIcons.sf_icloud_and_arrow_up_fill,
  SFIcons.sf_icloud_and_arrow_down: SFIcons.sf_icloud_and_arrow_down_fill,
  SFIcons.sf_cloud: SFIcons.sf_cloud_fill,
  SFIcons.sf_text_document: SFIcons.sf_text_document_fill,
  SFIcons.sf_document: SFIcons.sf_document_fill,
  SFIcons.sf_document_on_document: SFIcons.sf_document_on_document_fill,
  SFIcons.sf_document_on_clipboard: SFIcons.sf_document_on_clipboard_fill,
  SFIcons.sf_trash: SFIcons.sf_trash_fill,
  SFIcons.sf_arrow_down_circle: SFIcons.sf_arrow_down_circle_fill,
  SFIcons.sf_arrow_clockwise_circle: SFIcons.sf_arrow_clockwise_circle_fill,
  SFIcons.sf_arrow_trianglehead_2_clockwise_rotate_90_circle:
      SFIcons.sf_arrow_trianglehead_2_clockwise_rotate_90_circle_fill,
  SFIcons.sf_chart_bar: SFIcons.sf_chart_bar_fill,
  SFIcons.sf_info_circle: SFIcons.sf_info_circle_fill,
  SFIcons.sf_bell: SFIcons.sf_bell_fill,
  SFIcons.sf_clock: SFIcons.sf_clock_fill,
  SFIcons.sf_folder: SFIcons.sf_folder_fill,
  SFIcons.sf_cube: SFIcons.sf_cube_fill,
  SFIcons.sf_tray: SFIcons.sf_tray_fill,
  SFIcons.sf_tray_full: SFIcons.sf_tray_full_fill,
  SFIcons.sf_tray_2: SFIcons.sf_tray_2_fill,
  SFIcons.sf_person: SFIcons.sf_person_fill,
  SFIcons.sf_moon: SFIcons.sf_moon_fill,
  SFIcons.sf_sun_max: SFIcons.sf_sun_max_fill,
  SFIcons.sf_photo: SFIcons.sf_photo_fill,
  SFIcons.sf_heart: SFIcons.sf_heart_fill,
  SFIcons.sf_star: SFIcons.sf_star_fill,
  SFIcons.sf_gearshape: SFIcons.sf_gearshape_fill,
  SFIcons.sf_captions_bubble: SFIcons.sf_captions_bubble_fill,
  SFIcons.sf_speaker_wave_2: SFIcons.sf_speaker_wave_2_fill,
  SFIcons.sf_shield: SFIcons.sf_shield_fill,
  SFIcons.sf_ant: SFIcons.sf_ant_fill,
  SFIcons.sf_flame: SFIcons.sf_flame_fill,
  SFIcons.sf_tag: SFIcons.sf_tag_fill,
  SFIcons.sf_tv: SFIcons.sf_tv_fill,
  SFIcons.sf_eye: SFIcons.sf_eye_fill,
  SFIcons.sf_eye_slash: SFIcons.sf_eye_slash_fill,
  SFIcons.sf_exclamationmark_circle: SFIcons.sf_exclamationmark_circle_fill,
  SFIcons.sf_exclamationmark_triangle: SFIcons.sf_exclamationmark_triangle_fill,
  SFIcons.sf_checkmark_circle: SFIcons.sf_checkmark_circle_fill,
  SFIcons.sf_questionmark_circle: SFIcons.sf_questionmark_circle_fill,
  SFIcons.sf_minus_circle: SFIcons.sf_minus_circle_fill,
  SFIcons.sf_house: SFIcons.sf_house_fill,
  SFIcons.sf_square_stack: SFIcons.sf_square_stack_fill,
  SFIcons.sf_square_grid_2x2: SFIcons.sf_square_grid_2x2_fill,
  SFIcons.sf_square_and_arrow_down: SFIcons.sf_square_and_arrow_down_fill,
  SFIcons.sf_square_and_arrow_up: SFIcons.sf_square_and_arrow_up_fill,
  SFIcons.sf_location: SFIcons.sf_location_fill,
  SFIcons.sf_text_bubble: SFIcons.sf_text_bubble_fill,
  SFIcons.sf_bubble_left_and_bubble_right:
      SFIcons.sf_bubble_left_and_bubble_right_fill,
  SFIcons.sf_hand_thumbsdown: SFIcons.sf_hand_thumbsdown_fill,
};

/// 已经是实心（或大面积填充）的 SF Symbols 集合，不需额外的纯线条亮度/字重补偿。
final Set<IconData> _sfFilledIcons = <IconData>{
  ..._sfOutlineToFill.values,
  SFIcons.sf_play_fill,
  SFIcons.sf_pause_fill,
  SFIcons.sf_backward_end_fill,
  SFIcons.sf_forward_end_fill,
  SFIcons.sf_forward_fill,
  SFIcons.sf_speaker_slash_fill,
  SFIcons.sf_hifispeaker_fill,
  SFIcons.sf_lock_shield_fill,
  SFIcons.sf_bolt_fill,
  SFIcons.sf_car_fill,
  SFIcons.sf_circle_lefthalf_filled,
  SFIcons.sf_shield_lefthalf_filled,
  SFIcons.sf_sparkles,
  SFIcons.sf_checkmark_seal_fill,
  SFIcons.sf_person_fill_badge_plus,
  SFIcons.sf_music_note,
  SFIcons.sf_music_quarternote_3,
};
