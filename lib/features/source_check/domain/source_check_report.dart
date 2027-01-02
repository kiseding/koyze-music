// Copyright 2024 Koyze Contributors
// Licensed under the Apache License, Version 2.0

import 'package:flutter/foundation.dart';

/// 单次（脚本 × 平台 × 音质）检测的结论。
enum SourceCheckVerdict {
  /// 取到地址并且能读出音频内容。
  ok,

  /// 超时之类「不一定是脚本坏了」的失败：可能是冷启动。播放时排到最后，不跳过。
  softFail,

  /// 明确失败：脚本报错、没给地址、返回的不是音频、体积明显偏小。
  hardFail,
}

/// 把 [SourceCheckVerdict] 编成稳定的字符串，落盘后仍能读回。
String verdictToToken(SourceCheckVerdict verdict) => switch (verdict) {
  SourceCheckVerdict.ok => 'ok',
  SourceCheckVerdict.softFail => 'soft',
  SourceCheckVerdict.hardFail => 'hard',
};

SourceCheckVerdict verdictFromToken(String? token) => switch (token) {
  'ok' => SourceCheckVerdict.ok,
  'soft' => SourceCheckVerdict.softFail,
  _ => SourceCheckVerdict.hardFail,
};

/// 一条检测结果。
@immutable
class SourceCheckResult {
  const SourceCheckResult({
    required this.platform,
    required this.quality,
    required this.verdict,
    required this.latencyMs,
    this.sizeBytes,
    this.message = '',
    this.coldStart = false,
    this.extension,
  });

  final String platform;

  /// 脚本没有声明音质时为空串，界面上显示「默认音质」。
  final String quality;

  final SourceCheckVerdict verdict;
  final int latencyMs;
  final int? sizeBytes;
  final String message;

  /// 首次超时、放宽到 25 秒才成功，多半是冷启动。
  final bool coldStart;

  /// 从文件头嗅出来的扩展名，例如 `.flac`。
  final String? extension;

  static final _rateLimit = RegExp(
    r'(?:(?:http|status|code|err(?:or)?)\D{0,8}\b429\b|\b429\s+too\s+many|^429\b)|too many requests|rate[ -]?limit|限流|请求过速|(?:请求|操作|访问)(?:过于|太|过)?频繁',
    caseSensitive: false,
  );

  static bool isRateLimit(String message) => _rateLimit.hasMatch(message);
  bool get rateLimited => !ok && isRateLimit(message);
  bool get ok => verdict == SourceCheckVerdict.ok;

  double? get sizeMb =>
      sizeBytes == null ? null : sizeBytes! / (1024 * 1024);

  Map<String, dynamic> toJson() => {
    'platform': platform,
    'quality': quality,
    'verdict': verdictToToken(verdict),
    'latencyMs': latencyMs,
    if (sizeBytes != null) 'sizeBytes': sizeBytes,
    if (message.isNotEmpty) 'message': message,
    if (coldStart) 'coldStart': coldStart,
    if (extension != null) 'extension': extension,
  };

  factory SourceCheckResult.fromJson(Map<String, dynamic> json) {
    return SourceCheckResult(
      platform: json['platform']?.toString() ?? '',
      quality: json['quality']?.toString() ?? '',
      verdict: verdictFromToken(json['verdict']?.toString()),
      latencyMs: (json['latencyMs'] as num?)?.toInt() ?? 0,
      sizeBytes: (json['sizeBytes'] as num?)?.toInt(),
      message: json['message']?.toString() ?? '',
      coldStart: json['coldStart'] == true,
      extension: json['extension']?.toString(),
    );
  }
}

/// 一个脚本在某个平台上的全部音质结果。
@immutable
class SourceCheckPlatformReport {
  const SourceCheckPlatformReport({
    required this.platform,
    required this.qualities,
    required this.testedAt,
    this._alternates,
    this.vipResult,
  });

  final String platform;

  /// key 是音质标识，未声明音质时是空串。
  final Map<String, SourceCheckResult> qualities;

  final DateTime testedAt;

  /// 由平台配置 `vipCheckQuery` 触发的 VIP 曲目检测结果；平台未声明时为 null。
  final SourceCheckResult? vipResult;

  /// 换曲复测不覆盖首个样本的失败原因和耗时。
  final List<SourceCheckResult>? _alternates;
  List<SourceCheckResult> get alternates => _alternates ?? const [];

  Iterable<SourceCheckResult> get regularResults => qualities.values.followedBy(alternates);

  bool get tested => regularResults.isNotEmpty || vipResult != null;

  bool get vipTested => vipResult != null;

  bool get vipOk => vipResult?.ok == true;

  bool get anyOk =>
      regularResults.any((r) => r.ok) || vipOk;

  /// VIP 单独展示，失败不影响普通音质；仅 VIP 成功也不能标为全档可用。
  bool get partiallyAvailable =>
      anyOk &&
      (qualities.isEmpty || qualities.values.any((result) => !result.ok));

  bool get rateLimited =>
      regularResults.any((r) => r.rateLimited) || vipResult?.rateLimited == true;

  bool get anySoft => rateLimited ||
      regularResults.any((r) => r.verdict == SourceCheckVerdict.softFail) ||
      vipResult?.verdict == SourceCheckVerdict.softFail;

  /// 样本均未通过，不代表平台上的其他歌曲也无法播放。
  bool get allHardFail => tested && !anyOk && !anySoft;

  /// 没有成功，但至少有一档只是超时 —— 排到最后而不是跳过。
  bool get hasSoftFail => tested && !anyOk && anySoft;

  /// 最快的可用音质延迟，用于在「都可用」时排序。
  int? get bestLatencyMs {
    final ok = regularResults
        .where((r) => r.verdict == SourceCheckVerdict.ok)
        .map((r) => r.latencyMs)
        .toList(growable: false);
    return ok.isEmpty ? null : (ok..sort()).first;
  }

  Map<String, dynamic> toJson() => {
    'platform': platform,
    'testedAt': testedAt.toIso8601String(),
    'qualities': qualities.map((key, value) => MapEntry(key, value.toJson())),
    if (alternates.isNotEmpty) 'alternates': [for (final r in alternates) r.toJson()],
    if (vipResult != null) 'vip': vipResult!.toJson(),
  };

  factory SourceCheckPlatformReport.fromJson(Map<String, dynamic> json) {
    final raw = json['qualities'];
    final qualities = <String, SourceCheckResult>{};
    if (raw is Map) {
      for (final entry in raw.entries) {
        if (entry.value is Map) {
          qualities[entry.key.toString()] = SourceCheckResult.fromJson(
            Map<String, dynamic>.from(entry.value as Map),
          );
        }
      }
    }
    final rawVip = json['vip'];
    final vipResult = rawVip is Map
        ? SourceCheckResult.fromJson(Map<String, dynamic>.from(rawVip))
        : null;
    return SourceCheckPlatformReport(
      platform: json['platform']?.toString() ?? '',
      qualities: qualities,
      testedAt:
          DateTime.tryParse(json['testedAt']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      alternates: [
        if (json['alternates'] case final List results)
          for (final result in results.whereType<Map<String, dynamic>>())
            SourceCheckResult.fromJson(result),
      ],
      vipResult: vipResult,
    );
  }
}

/// 一份脚本检测报告。
@immutable
class SourceCheckReport {
  const SourceCheckReport({
    required this.sourceId,
    required this.sourceName,
    required this.perPlatform,
    required this.testedAt,
    this.skippedPlatforms = const <String>[],
    this.scriptFailed = false,
  });

  final String sourceId;
  final String sourceName;
  final Map<String, SourceCheckPlatformReport> perPlatform;
  final DateTime testedAt;

  /// 脚本声明了、但没有样本曲因此没测的平台。
  final List<String> skippedPlatforms;

  /// 脚本本身没能加载（语法错误、缺少必要接口）。这种情况一个平台都测不了，
  /// 界面上要和「没样本曲」区分开，否则用户只会看到检测毫无反应。
  final bool scriptFailed;

  SourceCheckPlatformReport? forPlatform(String platform) =>
      perPlatform[platform];

  int get okPlatformCount =>
      perPlatform.values.where((report) => report.anyOk).length;

  int get vipOkPlatformCount =>
      perPlatform.values.where((report) => report.vipOk).length;

  int get vipTestedPlatformCount =>
      perPlatform.values.where((report) => report.vipTested).length;

  bool get anyVipOk => vipOkPlatformCount > 0;

  Map<String, dynamic> toJson() => {
    'sourceId': sourceId,
    'sourceName': sourceName,
    'testedAt': testedAt.toIso8601String(),
    if (skippedPlatforms.isNotEmpty) 'skippedPlatforms': skippedPlatforms,
    if (scriptFailed) 'scriptFailed': true,
    'perPlatform': perPlatform.map(
      (key, value) => MapEntry(key, value.toJson()),
    ),
  };

  factory SourceCheckReport.fromJson(Map<String, dynamic> json) {
    final raw = json['perPlatform'];
    final perPlatform = <String, SourceCheckPlatformReport>{};
    if (raw is Map) {
      for (final entry in raw.entries) {
        if (entry.value is Map) {
          perPlatform[entry.key.toString()] = SourceCheckPlatformReport.fromJson(
            Map<String, dynamic>.from(entry.value as Map),
          );
        }
      }
    }
    final skipped = json['skippedPlatforms'];
    return SourceCheckReport(
      sourceId: json['sourceId']?.toString() ?? '',
      sourceName: json['sourceName']?.toString() ?? '',
      perPlatform: perPlatform,
      testedAt:
          DateTime.tryParse(json['testedAt']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      skippedPlatforms: skipped is List
          ? skipped.map((value) => value.toString()).toList(growable: false)
          : const <String>[],
      scriptFailed: json['scriptFailed'] == true,
    );
  }
}

/// 全部脚本的检测结果，按脚本 id 索引。
@immutable
class SourceCheckBook {
  const SourceCheckBook({this.bySource = const <String, SourceCheckReport>{}});

  final Map<String, SourceCheckReport> bySource;

  static const empty = SourceCheckBook();

  bool get isEmpty => bySource.isEmpty;

  bool get isNotEmpty => bySource.isNotEmpty;

  SourceCheckReport? forSource(String sourceId) => bySource[sourceId];

  SourceCheckBook withReport(SourceCheckReport report) => SourceCheckBook(
    bySource: {...bySource, report.sourceId: report},
  );

  /// 脚本被删除或重装后清掉旧结果，避免用过期结论选源。
  SourceCheckBook retainOnly(Iterable<String> sourceIds) {
    final keep = sourceIds.toSet();
    final next = <String, SourceCheckReport>{};
    for (final entry in bySource.entries) {
      if (keep.contains(entry.key)) next[entry.key] = entry.value;
    }
    return next.length == bySource.length
        ? this
        : SourceCheckBook(bySource: next);
  }

  /// 脚本内容更新或删除后清掉对应报告，避免旧的不可用结论继续拦截播放。
  SourceCheckBook withoutSources(Iterable<String> sourceIds) {
    final drop = sourceIds.toSet();
    if (drop.isEmpty || bySource.isEmpty) return this;
    final next = <String, SourceCheckReport>{};
    for (final entry in bySource.entries) {
      if (!drop.contains(entry.key)) next[entry.key] = entry.value;
    }
    return next.length == bySource.length
        ? this
        : SourceCheckBook(bySource: next);
  }

  /// 平台配置更新或删除后清掉该平台上的旧结论，保留其他平台的有效报告。
  SourceCheckBook withoutPlatforms(Iterable<String> platformIds) {
    final drop = platformIds.toSet();
    if (drop.isEmpty || bySource.isEmpty) return this;
    var changed = false;
    final next = <String, SourceCheckReport>{};
    for (final entry in bySource.entries) {
      final report = entry.value;
      final hasPlatform = report.perPlatform.keys.any(drop.contains);
      final hasSkipped = report.skippedPlatforms.any(drop.contains);
      if (!hasPlatform && !hasSkipped) {
        next[entry.key] = report;
        continue;
      }
      changed = true;
      final nextPlatforms = <String, SourceCheckPlatformReport>{
        for (final item in report.perPlatform.entries)
          if (!drop.contains(item.key)) item.key: item.value,
      };
      final nextSkipped = report.skippedPlatforms
          .where((id) => !drop.contains(id))
          .toList(growable: false);
      if (nextPlatforms.isNotEmpty ||
          nextSkipped.isNotEmpty ||
          report.scriptFailed) {
        next[entry.key] = SourceCheckReport(
          sourceId: report.sourceId,
          sourceName: report.sourceName,
          perPlatform: nextPlatforms,
          testedAt: report.testedAt,
          skippedPlatforms: nextSkipped,
          scriptFailed: report.scriptFailed,
        );
      }
    }
    return changed ? SourceCheckBook(bySource: next) : this;
  }

  Map<String, dynamic> toJson() => {
    'sources': bySource.map((key, value) => MapEntry(key, value.toJson())),
  };

  factory SourceCheckBook.fromJson(Map<String, dynamic> json) {
    final raw = json['sources'];
    final bySource = <String, SourceCheckReport>{};
    if (raw is Map) {
      for (final entry in raw.entries) {
        if (entry.value is Map) {
          bySource[entry.key.toString()] = SourceCheckReport.fromJson(
            Map<String, dynamic>.from(entry.value as Map),
          );
        }
      }
    }
    return SourceCheckBook(bySource: bySource);
  }
}
