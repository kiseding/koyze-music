// Copyright 2024 Koyze Contributors
// Licensed under the Apache License, Version 2.0

import 'source_check_report.dart';

/// 把音源检测的结论喂给选源：样本失败只能降低优先级，不能禁用脚本。
///
/// 只在报告足够新的时候生效——脚本会失效、平台会改接口，一周前的结论不该继续
/// 左右播放。报告过期就当作没测过。
class SourceCheckPolicy {
  SourceCheckPolicy({
    this.book = SourceCheckBook.empty,
    this.maxAge = const Duration(days: 7),
  });

  /// 当前生效的报告。检测跑完由界面层调用 [update] 换掉。
  SourceCheckBook book;
  bool hydrated = false;
  final Duration maxAge;

  void update(SourceCheckBook next) {
    book = next;
  }

  /// 清掉指定音源的过期检测结论；有变动时返回 true。
  bool invalidateSources(Iterable<String> sourceIds) {
    final next = book.withoutSources(sourceIds);
    if (identical(next, book)) return false;
    book = next;
    return true;
  }

  /// 清掉指定平台的过期检测结论；有变动时返回 true。
  bool invalidatePlatforms(Iterable<String> platformIds) {
    final next = book.withoutPlatforms(platformIds);
    if (identical(next, book)) return false;
    book = next;
    return true;
  }

  bool isFresh(SourceCheckPlatformReport report, {DateTime? now}) {
    final age = (now ?? DateTime.now()).difference(report.testedAt);
    return age <= maxAge;
  }

  /// 本次所测的样本均未通过。
  bool isHardFail(String sourceId, String platform, {DateTime? now}) {
    final report = book.forSource(sourceId)?.forPlatform(platform);
    if (report == null || !report.tested) return false;
    if (!isFresh(report, now: now)) return false;
    return report.allHardFail;
  }

  /// 超时和限流都视为暂时性失败。
  bool isSoftFail(String sourceId, String platform, {DateTime? now}) {
    final report = book.forSource(sourceId)?.forPlatform(platform);
    if (report == null || !report.tested) return false;
    if (!isFresh(report, now: now)) return false;
    return report.hasSoftFail;
  }

  /// 样本曲的授权、元数据与当前歌曲可能不同，保留所有已启用的音源。
  List<String> order(List<String> sourceIds, String platform, {DateTime? now}) {
    if (book.isEmpty) return sourceIds;
    final usable = <String>[];
    final soft = <String>[];
    final failed = <String>[];
    for (final id in sourceIds) {
      if (isHardFail(id, platform, now: now)) {
        failed.add(id);
      } else if (isSoftFail(id, platform, now: now)) {
        soft.add(id);
      } else {
        usable.add(id);
      }
    }
    return [...usable, ...soft, ...failed];
  }
}
