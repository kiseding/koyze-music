// Copyright 2024 Koyze Contributors
// Licensed under the Apache License, Version 2.0

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/music_source/platform/imported_platform_store.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/koyze_sheet.dart';
import '../../../l10n/app_strings.dart';
import '../domain/source_check_report.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
/// 统一的检测时间写法：`10/28 11:20`。卡片和详情弹窗共用，避免两处格式漂移。
String formatSourceCheckTime(DateTime time) {
  final local = time.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${local.month}/${local.day} ${two(local.hour)}:${two(local.minute)}';
}

String sourceCheckStatus(S s, SourceCheckReport report) {
  if (report.perPlatform.isNotEmpty) {
    return s.sourceCheckSummary(
      report.okPlatformCount,
      report.perPlatform.length,
      formatSourceCheckTime(report.testedAt),
    );
  }
  if (report.scriptFailed) return s.sourceCheckScriptFailed;
  if (report.skippedPlatforms.isEmpty) return s.sourceCheckNoDeclared;
  return s.sourceCheckSkipped(
    report.skippedPlatforms
        .map((id) => ImportedPlatformRegistry.displayName(id) ?? id)
        .join(s.en ? ', ' : '、'),
  );
}

/// 检测完成后的明细：每个平台、每一档音质实际跑出来的结果。
///
/// 卡片上只有一句「2/4 个平台有样本通过」，用户想知道到底哪一档慢了、报了什么错时，
/// 从右侧的问号点进来。内容全部来自 [SourceCheckReport]，不发新请求。
///
/// 和「快捷功能设置」同一套弹层：底部升起、`KoyzeSheetTitle` 大标题 + 圆形
/// 关闭键、内容超长时面板内滚动。检测明细本来就是一份可扫读的清单，用居中
/// 对话框会把长列表压进一个小盒子，平台一多就得在盒子里再滚一次。
Future<void> showSourceCheckDetails(
  BuildContext context, {
  required String sourceName,
  required SourceCheckReport report,
}) {
  final maxHeight = koyzeSheetMaxHeight(context);
  return showKoyzeSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) => ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          KoyzeSheetTitle(
            title: S.of(sheetContext).sourceCheckDetails,
            subtitle: sourceName,
            onClose: () => Navigator.pop(sheetContext),
            closeTooltip: S.of(sheetContext).close,
          ),
          Flexible(
            child: SourceCheckDetailsPanel(
              sourceName: sourceName,
              report: report,
            ),
          ),
        ],
      ),
    ),
  );
}

class SourceCheckDetailsPanel extends ConsumerWidget {
  const SourceCheckDetailsPanel({
    super.key,
    required this.sourceName,
    required this.report,
  });

  final String sourceName;
  final SourceCheckReport report;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final platforms = report.perPlatform.values.toList(growable: false);
    final skipped = report.skippedPlatforms;
    // 平台名来自平台自己的配置：检测报告里只存 id，名字在这里查。
    String nameOf(String id) => ImportedPlatformRegistry.displayName(id) ?? id;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(22, 2, 22, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  sourceCheckStatus(s, report),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.onScaffold(context),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            s.sourceCheckDetailsIntro,
            style: TextStyle(
              fontSize: 12,
              height: 1.45,
              color: AppColors.mutedText(context),
            ),
          ),
          if (platforms.isNotEmpty) const SizedBox(height: 14),
          for (final platform in platforms)
            _platformCard(context, platform, nameOf),
          if (platforms.isNotEmpty && skipped.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              s.sourceCheckSkipped(skipped.map(nameOf).join(s.en ? ', ' : '、')),
              style: TextStyle(
                fontSize: 11.5,
                height: 1.45,
                color: AppColors.mutedText(context),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _platformCard(
    BuildContext context,
    SourceCheckPlatformReport platform,
    String Function(String) nameOf,
  ) {
    final s = S.of(context);
    final results = platform.qualities.entries.toList(growable: false);
    final verdict = platform.anyOk
        ? SourceCheckVerdict.ok
        : platform.hasSoftFail
        ? SourceCheckVerdict.softFail
        : SourceCheckVerdict.hardFail;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: AppColors.fill(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.cardBorder(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  nameOf(platform.platform),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.onScaffold(context),
                  ),
                ),
              ),
              if (platform.vipOk) ...[
                const SizedBox(width: 6),
                const SourceCheckVipBadge(),
              ],
              const SizedBox(width: 8),
              _VerdictPill(verdict: verdict, partial: platform.partiallyAvailable, limited: platform.rateLimited),
            ],
          ),
          for (final entry in results)
            _qualityRow(context, entry.key, entry.value),
          for (final (index, result) in platform.alternates.indexed)
            _qualityRow(
              context, result.quality, result,
              labelOverride: '${s.sourceCheckAlternate} ${index + 1}',
            ),
          if (platform.vipResult case final vip?)
            _qualityRow(
              context,
              vip.quality,
              vip,
              labelOverride: 'VIP',
            ),
        ],
      ),
    );
  }

  Widget _qualityRow(
    BuildContext context,
    String quality,
    SourceCheckResult result, {
    String? labelOverride,
  }) {
    final s = S.of(context);
    final tone = _toneOf(result.verdict);

    final meta = <String>[
      if (labelOverride != null && quality.isNotEmpty) s.qualityText(quality),
      '${result.latencyMs} ms',
      if (result.sizeMb case final sizeMb?) '${_formatSize(sizeMb)} MB',
      if (result.extension case final extension? when extension.isNotEmpty)
        extension.startsWith('.') ? extension : '.$extension',
      if (result.coldStart) s.sourceCheckColdStart,
    ].join(' · ');

    return Padding(
      padding: const EdgeInsets.only(top: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: KoyzeIcon(_iconOf(result.verdict), size: 14, color: tone),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      labelOverride ??
                          (quality.isEmpty
                              ? s.sourceCheckDefaultQuality
                              : s.qualityText(quality)),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.secondaryText(context),
                      ),
                    ),
                    Text(
                      meta,
                      style: TextStyle(
                        fontSize: 11,
                        color: AppColors.mutedText(context),
                      ),
                    ),
                  ],
                ),
                if (result.message.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      result.message,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.4,
                        color: AppColors.mutedText(context),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _formatSize(double sizeMb) =>
      sizeMb >= 10 ? sizeMb.toStringAsFixed(0) : sizeMb.toStringAsFixed(1);

  static IconData _iconOf(SourceCheckVerdict verdict) => switch (verdict) {
    SourceCheckVerdict.ok => CupertinoIcons.checkmark_circle_fill,
    SourceCheckVerdict.softFail => CupertinoIcons.clock,
    SourceCheckVerdict.hardFail => CupertinoIcons.exclamationmark_circle_fill,
  };

  static Color _toneOf(SourceCheckVerdict verdict) => switch (verdict) {
    SourceCheckVerdict.ok => AppColors.success,
    SourceCheckVerdict.softFail => AppColors.warning,
    SourceCheckVerdict.hardFail => AppColors.error,
  };
}

/// VIP 可播认证徽章：用于音源检测栏与单平台明细标题行。
class SourceCheckVipBadge extends StatelessWidget {
  const SourceCheckVipBadge({super.key, this.label = 'VIP'});

  final String label;

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.isDark(context);
    final tone = isDark ? const Color(0xFFF5B731) : const Color(0xFFB4690E);
    return Semantics(
      label: label,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
        decoration: BoxDecoration(
          color: tone.withValues(alpha: isDark ? 0.18 : 0.13),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: tone.withValues(alpha: isDark ? 0.42 : 0.34),
            width: 0.7,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            KoyzeIcon(CupertinoIcons.sparkles, size: 10.5, color: tone),
            const SizedBox(width: 3),
            Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.15,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.2,
                color: tone,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VerdictPill extends StatelessWidget {
  const _VerdictPill({required this.verdict, required this.partial, required this.limited});

  final bool limited;

  final bool partial;

  final SourceCheckVerdict verdict;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final tone = partial ? AppColors.warning : SourceCheckDetailsPanel._toneOf(verdict);
    final label = limited && verdict != SourceCheckVerdict.ok ? s.sourceCheckLimited : partial ? s.sourceCheckVerdictPartial : switch (verdict) {
      SourceCheckVerdict.ok => s.sourceCheckVerdictOk,
      SourceCheckVerdict.softFail => s.sourceCheckVerdictSoft,
      SourceCheckVerdict.hardFail => s.sourceCheckVerdictHard,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: tone,
        ),
      ),
    );
  }
}
