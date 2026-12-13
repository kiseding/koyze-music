import 'dart:io';

import 'package:flutter/services.dart';

class SecurityScopedDirectory {
  static const _channel = MethodChannel('koyze/security_scoped_directory');

  static Future<String?> select() async {
    if (!Platform.isIOS) return null;
    return _channel.invokeMethod<String>('selectDirectory');
  }

  /// iOS 系统选择器返回临时副本，无需为单个文件保存目录书签。
  static Future<List<String>?> selectAudioFiles(Set<String> extensions) =>
      _channel.invokeListMethod<String>(
        'selectAudioFiles',
        extensions.toList(),
      );

  static Future<List<String>> restore() async {
    if (!Platform.isIOS) return const [];
    final paths = await _channel.invokeMethod<List<dynamic>>(
      'restoreDirectories',
    );
    return paths?.whereType<String>().toList(growable: false) ?? const [];
  }
}
