import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Android TV / 电视盒子环境探测与编译期开关。
///
/// - 通过 `--dart-define=KOYZE_TV=true` 可在任意构建中强制启用 TV 模式；
/// - 在 Android 端启动时通过原生 `MainActivity` 检测 `UI_MODE_TYPE_TELEVISION`、
///   `FEATURE_LEANBACK`、`FEATURE_TELEVISION` 或无触摸屏设备自动开启。
class AndroidTvPlatform {
  AndroidTvPlatform._();

  static const MethodChannel _channel = MethodChannel(
    'koyze/android_file_access',
  );

  /// 编译期强制 TV 模式标志（`flutter build apk --dart-define=KOYZE_TV=true`）。
  static const bool compileTimeForced = bool.fromEnvironment(
    'KOYZE_TV',
    defaultValue: false,
  );

  static bool _detected = false;
  static bool _initialized = false;

  /// 当前设备是否为 Android TV（含编译期强制标志）。
  static bool get isTvDevice => compileTimeForced || _detected;

  /// 启动阶段探测 Android TV 硬件/系统特征（非 Android 平台零开销返回）。
  static Future<bool> detect() async {
    if (_initialized) return isTvDevice;
    _initialized = true;
    if (compileTimeForced) return true;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    try {
      final result = await _channel.invokeMethod<bool>('isAndroidTv');
      _detected = result ?? false;
    } catch (_) {
      _detected = false;
    }
    return isTvDevice;
  }

  @visibleForTesting
  static void debugSetDetected(bool value) {
    _detected = value;
    _initialized = true;
  }
}
