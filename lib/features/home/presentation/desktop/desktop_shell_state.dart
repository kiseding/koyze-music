import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 桌面右侧抽屉当前页签：实时歌词 / 待播队列。
enum DesktopRightDrawerTab { lyrics, queue }

/// 右侧抽屉是否展开的用户显式覆盖值。
///
/// 为 `null` 时按窗口宽度自适应（>= 1040dp 默认展开，较窄时默认收起）；
/// 一旦用户手动点击过开关，就严格尊重用户选择。
final desktopRightDrawerOverrideProvider = StateProvider<bool?>((ref) => null);

/// 计算右侧抽屉是否应当展开。
bool isDesktopRightDrawerOpen({
  required double windowWidth,
  required bool? userOverride,
}) {
  if (userOverride != null) return userOverride;
  return windowWidth >= 1040;
}

/// 左侧边栏是否收起为图标模式的用户显式覆盖值。
///
/// 为 `null` 时按窗口宽度自适应（< 1000dp 自动收起为图标栏，否则展开）；
/// 用户手动点击折叠按钮后严格尊重用户选择。
final desktopSidebarCollapsedOverrideProvider = StateProvider<bool?>(
  (ref) => null,
);

/// 计算左侧边栏是否处于图标模式。
bool isDesktopSidebarCollapsed({
  required double windowWidth,
  required bool? userOverride,
}) {
  if (userOverride != null) return userOverride;
  return windowWidth < 1000;
}

/// 桌面右侧抽屉激活页签。
final desktopRightDrawerTabProvider = StateProvider<DesktopRightDrawerTab>(
  (ref) => DesktopRightDrawerTab.lyrics,
);

/// 递增此计数以聚焦桌面顶部搜索框（例如按下 ⌘K / Ctrl+K）。
final desktopSearchFocusRequestProvider = StateProvider<int>((ref) => 0);

/// 轻量桌面导航历史栈，支撑顶部「后退 / 前进」按钮。
class DesktopNavHistory extends ChangeNotifier {
  DesktopNavHistory({String initialLocation = '/'})
    : _entries = [initialLocation];

  final List<String> _entries;
  int _index = 0;
  bool _navigatingProgrammatically = false;

  bool get canGoBack => _index > 0;
  bool get canGoForward => _index < _entries.length - 1;
  String get currentLocation => _entries[_index];

  void record(String location) {
    if (location.isEmpty || location.startsWith('/player')) return;
    if (_navigatingProgrammatically) {
      _navigatingProgrammatically = false;
      if (_entries[_index] == location) return;
    }
    if (_entries[_index] == location) return;
    if (_index < _entries.length - 1) {
      _entries.removeRange(_index + 1, _entries.length);
    }
    _entries.add(location);
    if (_entries.length > 60) {
      _entries.removeAt(0);
    }
    _index = _entries.length - 1;
    notifyListeners();
  }

  String? stepBack() {
    if (!canGoBack) return null;
    _index--;
    _navigatingProgrammatically = true;
    notifyListeners();
    return _entries[_index];
  }

  String? stepForward() {
    if (!canGoForward) return null;
    _index++;
    _navigatingProgrammatically = true;
    notifyListeners();
    return _entries[_index];
  }
}
