import 'dart:convert';

import '../../../core/music_source/platform/imported_platform_store.dart';
import '../../../core/music_source/platform/platform_api_import_source.dart';
import '../../../core/music_source/platform/platform_api_install.dart';
import '../../custom_source/domain/custom_source_service.dart';
import '../../custom_source/domain/source_script_validation.dart';
import 'update_service.dart';

class SourceUpdate {
  const SourceUpdate(
    this.name,
    this.apply, {
    this.notes = '',
    this.needsDownload = false,
    this.fields = const [],
  });
  final String name;
  final String notes;
  final bool needsDownload;
  final List<String> fields;
  final Future<void> Function() apply;
}

// JSON 对象键顺序不影响请求，数组顺序可能影响接口执行顺序。
Object? _canonical(Object? value) {
  if (value is List) return value.map(_canonical).toList();
  if (value is Map) {
    return {
      for (final k in value.keys.cast<String>().toList()..sort())
        k: _canonical(value[k]),
    };
  }
  return value;
}

Future<List<SourceUpdate>> checkSourceUpdates(
  CustomSourceService sources,
  ImportedPlatformStore store,
  PlatformApiImportSource remote,
) async {
  Future<List<SourceUpdate>> scripts() async {
    await sources.init();
    final result = <SourceUpdate>[];
    for (final item in sources.sources) {
      if (item.sourceUrl?.isNotEmpty != true) continue;
      final script = await sources.fetchSourceScript(item);
      if (script == null ||
          script.replaceAll('\r\n', '\n') ==
              item.script.replaceAll('\r\n', '\n')) {
        continue;
      }
      final header = parseSourceScriptHeader(script)!;
      final version = header['version'];
      final numeric = RegExp(r'^\d+(\.\d+)*$');
      if (version != null &&
          numeric.hasMatch(item.version) &&
          numeric.hasMatch(version) &&
          UpdateService.compareVersions(version, item.version) < 0) {
        continue;
      }
      final changed = version != null && version != item.version;
      result.add(
        SourceUpdate(
          item.name,
          () => sources.applySourceScript(item, script),
          needsDownload: item.needsDownload,
          notes: [
            if (changed) '${item.version} → $version',
            header['changelog'] ?? header['description'] ?? '',
          ].join('\n').trim(),
        ),
      );
    }
    return result;
  }

  Future<List<SourceUpdate>> platforms() async {
    final result = <SourceUpdate>[];
    final groups = <String, List<ImportedPlatform>>{};
    for (final item in ImportedPlatformRegistry.platforms) {
      final url = item.url.isEmpty ? item.api.configUrl : item.url;
      if (url.isNotEmpty) (groups[url] ??= []).add(item);
    }
    for (final group in groups.entries) {
      try {
        final apps = parsePlatformApisForImport(await remote.fetch(group.key));
        for (final item in group.value) {
          final next = apps
              .where((api) => api.platformId == item.id)
              .firstOrNull;
          if (next == null) continue;
          final before = item.api.toJson();
          final after = next.toJson();
          final fields = [
            for (final k in {...before.keys, ...after.keys})
              if (jsonEncode(_canonical(before[k])) !=
                  jsonEncode(_canonical(after[k])))
                k,
          ];
          if (fields.isEmpty) continue;
          result.add(
            SourceUpdate(
              item.api.name,
              () => store.update(item, next),
              notes: next.notes.join('\n'),
              fields: fields,
            ),
          );
        }
      } catch (_) {
        // 单个链接超时、失效或返回了不合法的配置，不影响其他平台。
      }
    }
    return result;
  }

  final batches = await Future.wait([scripts(), platforms()]);
  return batches.expand((items) => items).toList();
}
