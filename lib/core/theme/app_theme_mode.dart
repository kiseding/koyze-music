/// 应用外观模式（替代 Material 的 `ThemeMode`，保持枚举名与顺序完全一致以兼容持久化存储与备份）。
enum ThemeMode {
  /// 跟随系统外观。
  system,

  /// 始终浅色。
  light,

  /// 始终深色。
  dark,
}
