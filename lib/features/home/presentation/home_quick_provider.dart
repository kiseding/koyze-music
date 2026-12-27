import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/state/buildless_notifier.dart';
import '../../../core/storage/storage_service.dart';
import '../../../core/logging/app_log.dart';

enum HomeQuickAction { sleepTimer, themeToggle, smartPlaylists }

class HomeQuickFeature {
  const HomeQuickFeature({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    this.route = '',
    this.action,
    this.enabledByDefault = false,
    this.enabledByDefaultInLandscape = false,
  });

  final String id;
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final String route;
  final HomeQuickAction? action;
  final bool enabledByDefault;
  final bool enabledByDefaultInLandscape;
}

const homeQuickFeatures = <HomeQuickFeature>[
  HomeQuickFeature(
    id: 'ai',
    title: 'AI 助手',
    subtitle: '一句话让它动手',
    icon: CupertinoIcons.sparkles,
    route: '/ai-assistant',
    color: Color(0xFF7C5CFC),
    enabledByDefault: true,
  ),
  HomeQuickFeature(
    id: 'recommend',
    title: '猜你喜欢',
    subtitle: '根据历史推荐',
    icon: CupertinoIcons.sparkles,
    route: '/recommend',
    color: Color(0xFFFF8F1F),
    enabledByDefault: true,
  ),
  HomeQuickFeature(
    id: 'local',
    title: '本地音乐',
    subtitle: '设备上的歌曲',
    icon: CupertinoIcons.music_albums_fill,
    route: 'localPlaylist',
    color: Color(0xFF9B51E0),
    enabledByDefault: true,
  ),
  HomeQuickFeature(
    id: 'subsonic',
    title: 'NAS 乐库',
    subtitle: 'Navidrome / Emby / Plex / 群晖',
    icon: CupertinoIcons.cloud,
    route: '/subsonic',
    color: Color(0xFFEC4899),
    enabledByDefault: true,
  ),
  HomeQuickFeature(
    id: 'downloads',
    title: '下载管理',
    subtitle: '任务与进度',
    icon: CupertinoIcons.arrow_down_to_line,
    route: '/download',
    color: Color(0xFF0A84FF),
    enabledByDefault: true,
  ),
  HomeQuickFeature(
    id: 'stats',
    title: '听歌统计',
    subtitle: '周月年排行',
    icon: CupertinoIcons.chart_bar_fill,
    route: '/stats',
    color: Color(0xFF28A745),
    enabledByDefault: true,
  ),
  HomeQuickFeature(
    id: 'sleep_timer',
    title: '睡眠定时',
    subtitle: '定时停止播放',
    icon: CupertinoIcons.moon,
    action: HomeQuickAction.sleepTimer,
    color: Color(0xFF5B7DB1),
    enabledByDefault: true,
  ),
  HomeQuickFeature(
    id: 'theme',
    title: '切换主题',
    subtitle: '深色 / 浅色',
    icon: CupertinoIcons.paintbrush,
    action: HomeQuickAction.themeToggle,
    color: Color(0xFF9E9E9E),
    enabledByDefault: true,
  ),
  HomeQuickFeature(
    id: 'equalizer',
    title: '均衡器',
    subtitle: '频响、交叉馈送与限幅',
    icon: CupertinoIcons.waveform,
    route: '/equalizer',
    color: Color(0xFF00838F),
    enabledByDefaultInLandscape: true,
  ),
  HomeQuickFeature(
    id: 'lyric_display',
    title: '歌词显示',
    subtitle: '模糊、字体与时间偏移',
    icon: CupertinoIcons.captions_bubble_fill,
    route: '/lyric-display',
    color: Color(0xFF6A1B9A),
  ),
  HomeQuickFeature(
    id: 'smart_playlists',
    title: '智能歌单',
    subtitle: '按规则自动整理',
    icon: CupertinoIcons.layers_alt,
    action: HomeQuickAction.smartPlaylists,
    color: Color(0xFF2E7D32),
  ),
  HomeQuickFeature(
    id: 'duplicates',
    title: '重复歌曲',
    subtitle: '找出并清理重复项',
    icon: CupertinoIcons.doc_on_doc,
    route: '/duplicates',
    color: Color(0xFF8D6E63),
  ),
  HomeQuickFeature(
    id: 'platform_apis',
    title: '平台接口',
    subtitle: '导入配置、替换 API',
    icon: CupertinoIcons.globe,
    route: '/platform-apis',
    color: Color(0xFFEF6C00),
  ),
  HomeQuickFeature(
    id: 'ai_schedules',
    title: 'AI 定时',
    subtitle: '到点让它自己动手',
    icon: CupertinoIcons.clock_fill,
    route: '/ai-schedules',
    color: Color(0xFF7C4DFF),
  ),
  HomeQuickFeature(
    id: 'local_file_manager',
    title: '文件管理',
    subtitle: '整理本地下载目录',
    icon: CupertinoIcons.folder_fill,
    route: '/local-file-manager',
    color: Color(0xFF455A64),
  ),
  HomeQuickFeature(
    id: 'favorites',
    title: '收藏列表',
    subtitle: '查看收藏歌曲',
    icon: CupertinoIcons.heart_fill,
    route: 'favoritesPlaylist',
    color: Color(0xFFE53935),
  ),
  HomeQuickFeature(
    id: 'recent',
    title: '最近播放',
    subtitle: '继续最近听过的歌',
    icon: CupertinoIcons.clock,
    route: 'recentPlaylist',
    color: Color(0xFF2196F3),
  ),
  HomeQuickFeature(
    id: 'leaderboard',
    title: '榜单',
    subtitle: '热门歌曲排行',
    icon: CupertinoIcons.chart_bar_fill,
    route: '/quick/leaderboard',
    color: Color(0xFF8E44AD),
  ),
  HomeQuickFeature(
    id: 'search',
    title: '搜索歌曲',
    subtitle: '快速查找音乐',
    icon: CupertinoIcons.search,
    route: '/search',
    color: Color(0xFF546E7A),
  ),
  HomeQuickFeature(
    id: 'playlists',
    title: '歌单管理',
    subtitle: '整理自定义歌单',
    icon: CupertinoIcons.music_albums_fill,
    route: '/quick/playlist',
    color: Color(0xFF7E57C2),
  ),
  HomeQuickFeature(
    id: 'settings',
    title: '应用设置',
    subtitle: '音质、下载与外观',
    icon: CupertinoIcons.gear_alt_fill,
    route: '/quick/settings',
    color: Color(0xFF607D8B),
  ),
  HomeQuickFeature(
    id: 'custom_source',
    title: 'LX音源',
    subtitle: '管理音乐数据源',
    icon: CupertinoIcons.cube_fill,
    route: '/custom-source',
    color: Color(0xFFEF6C00),
  ),
  HomeQuickFeature(
    id: 'sync',
    title: '云同步',
    subtitle: '同步收藏和歌单',
    icon: CupertinoIcons.arrow_2_circlepath_circle,
    route: '/sync',
    color: Color(0xFF039BE5),
  ),
  HomeQuickFeature(
    id: 'local_scan',
    title: '本地扫描',
    subtitle: '扫描设备音乐',
    icon: CupertinoIcons.folder_open,
    route: '/local-music',
    color: Color(0xFF8E24AA),
  ),
  HomeQuickFeature(
    id: 'leaderboard_settings',
    title: '榜单设置',
    subtitle: '调整榜单显示内容',
    // 与榜单页右上角同一枚图标：快捷方式与页面入口对得上。
    icon: CupertinoIcons.square_grid_2x2,
    route: '/leaderboard-settings',
    color: Color(0xFF6A1B9A),
  ),
  HomeQuickFeature(
    id: 'audio_quality',
    title: '播放音质',
    subtitle: '选择默认播放音质',
    icon: CupertinoIcons.hifispeaker_fill,
    route: '/quick/settings?action=audio-quality',
    color: Color(0xFF00897B),
  ),
  HomeQuickFeature(
    id: 'download_quality',
    title: '下载音质',
    subtitle: '选择默认下载音质',
    icon: CupertinoIcons.arrow_down_circle_fill,
    route: '/quick/settings?action=download-quality',
    color: Color(0xFF1E88E5),
  ),
  HomeQuickFeature(
    id: 'backup',
    title: '备份数据',
    subtitle: '导出歌单和设置',
    icon: CupertinoIcons.square_arrow_down,
    route: '/quick/settings?action=backup',
    color: Color(0xFF43A047),
  ),
  HomeQuickFeature(
    id: 'restore',
    title: '恢复数据',
    subtitle: '从备份文件恢复',
    icon: CupertinoIcons.arrow_counterclockwise,
    route: '/quick/settings?action=restore',
    color: Color(0xFFF4511E),
  ),
  HomeQuickFeature(
    id: 'clear_cache',
    title: '清除缓存',
    subtitle: '释放播放与封面缓存',
    icon: CupertinoIcons.trash,
    route: '/quick/settings?action=clear-cache',
    color: Color(0xFF6D4C41),
  ),
  HomeQuickFeature(
    id: 'diagnostic_log',
    title: '诊断日志',
    subtitle: '查看实时运行日志',
    icon: CupertinoIcons.waveform_path_ecg,
    route: '/quick/settings?action=diagnostic-log',
    color: Color(0xFF546E7A),
  ),
];

class HomeQuickSettings {
  const HomeQuickSettings({
    required this.order,
    required this.enabled,
    this.landscapeDisabled = const {},
  });

  final List<String> order;
  final Set<String> enabled;

  /// 用户在横屏下主动关闭的「仅横屏默认显示」项（例如均衡器），避免下次再自动打开。
  final Set<String> landscapeDisabled;

  static final Set<String> _landscapeDefaultIds = {
    for (final feature in homeQuickFeatures)
      if (feature.enabledByDefaultInLandscape) feature.id,
  };

  bool isEnabled(String id, {required bool landscape}) {
    if (enabled.contains(id)) return true;
    if (!landscape) return false;
    return _landscapeDefaultIds.contains(id) && !landscapeDisabled.contains(id);
  }

  List<String> visibleIds({required bool landscape}) => [
    for (final id in order)
      if (isEnabled(id, landscape: landscape)) id,
  ];
}

final homeQuickSettingsProvider =
    NotifierProvider<HomeQuickSettingsNotifier, HomeQuickSettings>(
      HomeQuickSettingsNotifier.new,
    );

class HomeQuickSettingsNotifier extends BuildlessNotifier<HomeQuickSettings> {
  HomeQuickSettingsNotifier({StorageLoader? storage})
    : _storage = storage ?? (() => StorageService.instance),
      super(
        HomeQuickSettings(
          order: _defaultOrder,
          enabled: {
            for (final feature in homeQuickFeatures)
              if (feature.enabledByDefault) feature.id,
          },
        ),
      ) {
    _load();
  }

  static const _key = 'home_quick_features_v2';

  /// 上一版把「云同步」摆在默认八格里。换成 AI 助手是一次性的默认值调整：
  /// v1 → v2 迁移时把云同步摘掉、把 AI 放进去，之后用户怎么改都按 v2 走。
  static const _legacyKey = 'home_quick_features_v1';

  static final _defaultOrder = [
    for (final feature in homeQuickFeatures) feature.id,
  ];
  final StorageLoader _storage;
  int _generation = 0;

  Future<void> _load() async {
    try {
      final storage = await _storage();
      final raw =
          storage.getJson(_key) ?? _migrateLegacy(storage.getJson(_legacyKey));
      final order = raw?['order'];
      if (order is! List) return;
      final known = _defaultOrder.toSet();
      final loaded = <String>[
        for (final value in order)
          if (known.contains(value.toString())) value.toString(),
        for (final id in _defaultOrder)
          if (!order.map((value) => value.toString()).contains(id)) id,
      ];
      final enabled = raw?['enabled'];
      final enabledIds = enabled is List
          ? enabled.map((value) => value.toString()).toSet()
          : {
              for (final feature in homeQuickFeatures)
                if (feature.enabledByDefault) feature.id,
            };
      final rawLandscapeDisabled = raw?['landscapeDisabled'];
      final landscapeDisabledIds = rawLandscapeDisabled is List
          ? rawLandscapeDisabled.map((value) => value.toString()).toSet()
          : const <String>{};
      publish(
        HomeQuickSettings(
          order: loaded,
          enabled: enabledIds,
          landscapeDisabled: landscapeDisabledIds,
        ),
      );
    } catch (error) {
      AppLog.instance.record(
        'home.quick',
        'loading home quick settings failed: $error',
        level: AppLogLevel.info,
      );
    }
  }

  void setEnabled(String id, bool enabled, {bool landscape = false}) {
    final next = {...value.enabled};
    final nextLandscapeDisabled = {...value.landscapeDisabled};
    if (enabled) {
      next.add(id);
      nextLandscapeDisabled.remove(id);
    } else {
      next.remove(id);
      if (landscape && HomeQuickSettings._landscapeDefaultIds.contains(id)) {
        nextLandscapeDisabled.add(id);
      }
    }
    // 开关只改变显隐，不改变完整顺序；重新启用时回到用户之前排好的位置。
    publish(
      HomeQuickSettings(
        order: value.order,
        enabled: next,
        landscapeDisabled: nextLandscapeDisabled,
      ),
    );
    _persist();
  }

  /// [ReorderableListView.onReorderItem]：newIndex 已按"移除旧项后"
  /// 修正，直接使用（旧 onReorder 需手动 -1，双重修正会插错位置）。
  void reorder(int oldIndex, int newIndex) {
    if (oldIndex == newIndex) return;
    final next = [...value.order];
    if (newIndex < 0 || newIndex > next.length) return;
    if (oldIndex < 0 || oldIndex >= next.length) return;
    next.insert(newIndex, next.removeAt(oldIndex));
    publish(
      HomeQuickSettings(
        order: next,
        enabled: value.enabled,
        landscapeDisabled: value.landscapeDisabled,
      ),
    );
    _persist();
  }

  List<String> get _completeOrder => [
    ...value.order,
    for (final feature in homeQuickFeatures)
      if (!value.order.contains(feature.id)) feature.id,
  ];

  /// 应用云端配置（跨设备同步）。
  ///
  /// 顺序与显隐都要校验：远端可能来自还没加过某个功能的旧版本，也可能
  /// 含本地已经不存在的 id。未知 id 丢掉、缺失的补到末尾，和本地读取时
  /// 的收敛规则一致，这样两台设备来回同步不会互相抖动。
  Future<void> applyRemote({
    required List<String> order,
    required Set<String> enabled,
  }) async {
    if (order.isEmpty) return;
    final known = _defaultOrder.toSet();
    final loaded = <String>[
      for (final id in order)
        if (known.contains(id)) id,
      for (final id in _defaultOrder)
        if (!order.contains(id)) id,
    ];
    publish(
      HomeQuickSettings(
        order: loaded,
        enabled: {
          for (final id in enabled)
            if (known.contains(id)) id,
        },
      ),
    );
    await _persist();
  }

  /// 把 v1 配置翻译成 v2 的默认值：
  /// * 顺序沿用用户排过的，「AI 助手」插到最前面（它是这次换上的主角）；
  /// * 云同步从已启用里去掉——不是删功能，只是默认不显示，用户随时能在
  ///   「快捷功能」面板里重新打开。
  static Map<String, dynamic>? _migrateLegacy(Map<String, dynamic>? legacy) {
    if (legacy == null) return null;
    final storedOrder = legacy['order'];
    final order = <String>[
      'ai',
      if (storedOrder is List)
        for (final value in storedOrder)
          if (value.toString() != 'ai') value.toString(),
    ];
    final storedEnabled = legacy['enabled'];
    final enabled = storedEnabled is List
        ? {
            for (final value in storedEnabled)
              if (value.toString() != 'sync') value.toString(),
            'ai',
          }
        : <String>{
            for (final feature in homeQuickFeatures)
              if (feature.enabledByDefault) feature.id,
          };
    return {'order': order, 'enabled': enabled.toList(growable: false)};
  }

  Future<void> _persist() async {
    final generation = ++_generation;
    try {
      final storage = await _storage();
      if (generation != _generation) return;
      await storage.setJson(_key, {
        'order': _completeOrder,
        'enabled': value.enabled.toList(growable: false),
        if (value.landscapeDisabled.isNotEmpty)
          'landscapeDisabled': value.landscapeDisabled.toList(growable: false),
      });
    } catch (error) {
      AppLog.instance.record(
        'home.quick',
        'saving home quick settings failed: $error',
        level: AppLogLevel.info,
      );
    }
  }
}
