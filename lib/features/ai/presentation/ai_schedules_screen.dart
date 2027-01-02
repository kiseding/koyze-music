// Copyright 2024 Koyze Contributors
// Licensed under the Apache License, Version 2.0

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/cupertino_kit.dart';
import '../../../core/widgets/desktop_subpage_kit.dart';
import '../../../core/widgets/fx_icon_button.dart';
import '../../../core/widgets/fx_switch.dart';
import '../../../core/widgets/gradient_bar_backgrounds.dart';
import '../../../core/widgets/koyze_menu.dart';
import '../../../core/widgets/koyze_modal.dart';
import '../../../core/widgets/koyze_page_app_bar.dart';
import '../../../core/widgets/koyze_sheet.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../l10n/app_strings.dart';
import '../domain/ai_config.dart';
import '../domain/ai_schedule.dart';
import 'ai_failure_text.dart';
import 'ai_schedule_provider.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
/// AI 定时任务列表。
///
/// 一条任务就是「一句话 + 一个时间」：到点助手自己去执行那话，结果写回卡片
/// 和对话里。这里不放复杂的编排，任务之间互不依赖。
class AiSchedulesScreen extends ConsumerWidget {
  const AiSchedulesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final tasks = ref.watch(aiSchedulesProvider);
    final onSurface = AppColors.onScaffold(context);

    if (DesktopShellScope.isDesktopOf(context)) {
      final enabledCount = tasks.where((t) => t.enabled).length;
      return DesktopSubpageScaffold(
        title: s.aiSchedulesTitle,
        subtitle: s.aiSchedulesIntro,
        maxWidth: 1200,
        badge: DesktopStatusPill(
          label: s.en
              ? '$enabledCount / ${tasks.length} active'
              : '$enabledCount / ${tasks.length} 已启用',
          color: enabledCount > 0 ? AppColors.success : null,
          showDot: enabledCount > 0,
        ),
        actions: [
          DesktopActionButton(
            icon: CupertinoIcons.add,
            label: s.aiSchedulesNew,
            primary: true,
            onTap: () => showAiScheduleEditor(context),
          ),
        ],
        fixedBody: tasks.isEmpty
            ? Center(
                child: DesktopWorkbenchCard(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 460),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 54,
                          height: 54,
                          decoration: BoxDecoration(
                            color: AppColors.accentOf(
                              context,
                            ).withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: KoyzeIcon(
                            CupertinoIcons.alarm,
                            size: 26,
                            color: AppColors.accentOf(context),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          s.aiSchedulesEmpty,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: onSurface,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          s.aiSchedulesEmptyHint,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.5,
                            color: AppColors.mutedText(context),
                          ),
                        ),
                        const SizedBox(height: 18),
                        DesktopActionButton(
                          icon: CupertinoIcons.add,
                          label: s.aiSchedulesNew,
                          primary: true,
                          onTap: () => showAiScheduleEditor(context),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            : null,
        body: tasks.isEmpty
            ? null
            : LayoutBuilder(
                builder: (context, constraints) {
                  final twoCols = constraints.maxWidth >= 740;
                  if (!twoCols) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final task in tasks)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: _ScheduleCard(task: task),
                          ),
                      ],
                    );
                  }
                  final left = <AiScheduledTask>[];
                  final right = <AiScheduledTask>[];
                  for (var i = 0; i < tasks.length; i++) {
                    (i.isEven ? left : right).add(tasks[i]);
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final task in left)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: _ScheduleCard(task: task),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final task in right)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: _ScheduleCard(task: task),
                              ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
      );
    }

    return CupertinoPageScaffold(
      backgroundColor: AppColors.scaffold(context),
      navigationBar: KoyzePageAppBar(
        title: s.aiSchedulesTitle,
        actions: [
          FxIconButton(
            tooltip: s.aiSchedulesNew,
            icon: KoyzeIcon(CupertinoIcons.add, color: onSurface),
            onPressed: () => showAiScheduleEditor(context),
          ),
        ],
      ),
      child: ShellContentFrame(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final twoColumns = constraints.maxWidth >= 560;
            final compactLandscape =
                constraints.maxWidth >= 500 &&
                MediaQuery.sizeOf(context).height < 520;
            if (tasks.isEmpty) {
              return _emptyState(
                context,
                s,
                compactLandscape: compactLandscape,
              );
            }
            return ListView(
              padding: koyzeAppBarContentPadding(
                context,
                extra: compactLandscape ? 8 : 12,
                bottom: compactLandscape ? 18 : 28,
              ),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 2, 4, 12),
                  child: Text(
                    s.aiSchedulesIntro,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.5,
                      color: AppColors.mutedText(context),
                    ),
                  ),
                ),
                if (twoColumns)
                  for (var i = 0; i < tasks.length; i += 2)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: _ScheduleCard(task: tasks[i])),
                          const SizedBox(width: 10),
                          Expanded(
                            child: i + 1 < tasks.length
                                ? _ScheduleCard(task: tasks[i + 1])
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ),
                    )
                else
                  for (final task in tasks)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _ScheduleCard(task: task),
                    ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _emptyState(
    BuildContext context,
    S s, {
    bool compactLandscape = false,
  }) {
    final accent = AppColors.accentOf(context);
    if (compactLandscape) {
      return Center(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            24,
            koyzeAppBarExtent(context),
            24,
            20,
          ),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 460),
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: AppColors.cardSurface(context),
              borderRadius: BorderRadius.circular(20),
              border: Border.fromBorderSide(AppGlass.hairline(context)),
            ),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: KoyzeIcon(
                    CupertinoIcons.alarm,
                    size: 24,
                    color: accent,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.aiSchedulesEmpty,
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.onScaffold(context),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        s.aiSchedulesEmptyHint,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.45,
                          color: AppColors.mutedText(context),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                CupertinoButton.filled(
                  onPressed: () => showAiScheduleEditor(context),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  borderRadius: BorderRadius.circular(12),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const KoyzeIcon(CupertinoIcons.add, size: 16),
                      const SizedBox(width: 4),
                      Text(
                        s.aiSchedulesNew,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(18),
              ),
              child: KoyzeIcon(CupertinoIcons.alarm, size: 26, color: accent),
            ),
            const SizedBox(height: 16),
            Text(
              s.aiSchedulesEmpty,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: AppColors.onScaffold(context),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              s.aiSchedulesEmptyHint,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.6,
                color: AppColors.mutedText(context),
              ),
            ),
            const SizedBox(height: 20),
            CupertinoButton.filled(
              onPressed: () => showAiScheduleEditor(context),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const KoyzeIcon(CupertinoIcons.add, size: 18),
                  const SizedBox(width: 6),
                  Text(s.aiSchedulesNew),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ScheduleCard extends ConsumerStatefulWidget {
  const _ScheduleCard({required this.task});

  final AiScheduledTask task;

  @override
  ConsumerState<_ScheduleCard> createState() => _ScheduleCardState();
}

class _ScheduleCardState extends ConsumerState<_ScheduleCard> {
  bool _running = false;

  Future<void> _runNow() async {
    if (_running) return;
    setState(() => _running = true);
    final s = S.of(context);
    try {
      final result = await ref
          .read(aiScheduleRunnerProvider)
          .runNow(widget.task);
      if (!mounted || result.skipped) return;
      showAppNotification(
        result.ok
            ? s.aiScheduleRunDone(widget.task.title)
            : s.aiScheduleRunFailedToast(widget.task.title),
        type: result.ok
            ? AppNotificationType.success
            : AppNotificationType.error,
      );
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final task = widget.task;
    final accent = AppColors.accentOf(context);
    final muted = AppColors.mutedText(context);
    final onSurface = AppColors.onScaffold(context);
    final status = _statusLine(task, s, context);

    final card = GlassSurface(
      style: AppGlassStyle.regular,
      solidBehind: true,
      borderRadius: BorderRadius.circular(18),
      border: Border.fromBorderSide(AppGlass.hairline(context)),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => showAiScheduleEditor(context, task: task),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 时间是这条任务的主语，给足字号。
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        task.timeLabel,
                        style: TextStyle(
                          fontSize: 21,
                          height: 1.1,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.3,
                          color: task.enabled
                              ? onSurface
                              : muted.withValues(alpha: 0.6),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        _repeatLabel(task, s),
                        style: TextStyle(fontSize: 11.5, color: muted),
                      ),
                    ],
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          task.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            color: task.enabled
                                ? onSurface
                                : muted.withValues(alpha: 0.7),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          task.prompt,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.4,
                            color: muted,
                          ),
                        ),
                        if (status != null) ...[
                          const SizedBox(height: 5),
                          Row(
                            children: [
                              KoyzeIcon(
                                task.lastOk == false
                                    ? CupertinoIcons.exclamationmark_circle
                                    : CupertinoIcons.clock,
                                size: 11,
                                color: task.lastOk == false
                                    ? AppColors.error
                                    : muted,
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  status,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: task.lastOk == false
                                        ? AppColors.error
                                        : muted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: FxSwitch(
                      value: task.enabled,
                      accent: accent,
                      onChanged: (value) => ref
                          .read(aiSchedulesProvider.notifier)
                          .setEnabled(task.id, value),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  KoyzeIcon(CupertinoIcons.clock_fill, size: 12, color: muted),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      task.enabled ? _nextRunText(task, s) : s.aiSchedulePaused,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: muted),
                    ),
                  ),
                  if (_running)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CupertinoActivityIndicator(
                            radius: 7,
                            color: accent,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            s.aiScheduleRunning,
                            style: TextStyle(fontSize: 11, color: accent),
                          ),
                        ],
                      ),
                    )
                  else
                    FxIconButton(
                      tooltip: s.aiScheduleRunNow,
                      padding: const EdgeInsets.all(6),
                      constraints: const BoxConstraints(
                        minWidth: 34,
                        minHeight: 34,
                      ),
                      iconSize: 18,
                      color: accent,
                      onPressed: _runNow,
                      icon: const KoyzeIcon(CupertinoIcons.play_fill),
                    ),
                  KoyzePopupMenuButton<String>(
                    tooltip: '',
                    iconSize: 18,
                    color: AppColors.dialogBg(context),
                    icon: KoyzeIcon(CupertinoIcons.ellipsis, color: muted),
                    onSelected: (value) async {
                      switch (value) {
                        case 'edit':
                          await showAiScheduleEditor(context, task: task);
                        case 'delete':
                          await _confirmDelete(context, s);
                      }
                    },
                    itemBuilder: (context) => [
                      PopupMenuItem(
                        value: 'edit',
                        child: Text(
                          s.aiSchedulesEdit,
                          style: TextStyle(color: onSurface, fontSize: 13),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'delete',
                        child: Text(
                          s.aiScheduleDelete,
                          style: const TextStyle(
                            color: AppColors.error,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (!DesktopShellScope.isDesktopOf(context)) return card;
    return TvFocusable(
      semanticLabel: '${task.title} ${task.timeLabel}',
      borderRadius: BorderRadius.circular(18),
      onTap: () => showAiScheduleEditor(context, task: task),
      child: card,
    );
  }

  Future<void> _confirmDelete(BuildContext context, S s) async {
    final confirmed = await showKoyzeDialog<bool>(
      context: context,
      builder: (dialogContext) => KoyzeDialog(
        backgroundColor: AppColors.dialogBg(context),
        title: Text(
          s.aiScheduleDelete,
          style: TextStyle(color: AppColors.onScaffold(context)),
        ),
        content: Text(
          s.aiScheduleDeleteConfirm(widget.task.title),
          style: TextStyle(
            color: AppColors.secondaryText(context),
            fontSize: 13,
            height: 1.5,
          ),
        ),
        actions: [
          CupertinoButton(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(s.cancel),
          ),
          CupertinoButton(
            color: AppColors.error,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(
              s.delete,
              style: const TextStyle(color: CupertinoColors.white),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref.read(aiSchedulesProvider.notifier).remove(widget.task.id);
    if (!mounted) return;
    showAppNotification(s.aiScheduleDeleted);
  }

  static String _repeatLabel(AiScheduledTask task, S s) =>
      switch (task.cadence) {
        AiScheduleCadence.daily => s.aiScheduleDaily,
        AiScheduleCadence.weekdays => s.aiScheduleWeekdays,
        AiScheduleCadence.weekly =>
          '${s.aiScheduleWeekly} · ${s.weekdayName(task.weekday)}',
      };

  static String _two(int value) => value.toString().padLeft(2, '0');

  static String _clock(DateTime time) =>
      '${_two(time.hour)}:${_two(time.minute)}';

  String _nextRunText(AiScheduledTask task, S s) {
    final now = DateTime.now();
    final next = task.nextRunAfter(now);
    return s.aiScheduleNextRun(
      '${s.relativeDay(next, now: now)} ${_clock(next)}',
    );
  }

  /// 卡片上那行「上次…」。失败时把原因说清楚，否则只给结果的第一句。
  static String? _statusLine(AiScheduledTask task, S s, BuildContext context) {
    final last = task.lastRunAt;
    if (last == null) return s.aiScheduleNeverRun;
    final when = '${s.relativeDay(last)} ${_clock(last)}';
    if (task.lastOk == false) {
      final kind = AiFailureKind.values.firstWhere(
        (value) => value.name == task.lastFailure,
        orElse: () => AiFailureKind.network,
      );
      return s.aiScheduleRunFailed(aiFailureText(s, kind));
    }
    final result = (task.lastResult ?? '').trim();
    if (result.isEmpty) return s.aiScheduleLastRun(when);
    return result.replaceAll('\n', ' ');
  }
}

/// 新建 / 编辑面板。
Future<void> showAiScheduleEditor(
  BuildContext context, {
  AiScheduledTask? task,
}) {
  return showKoyzeSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _ScheduleEditor(task: task),
  );
}

class _ScheduleEditor extends ConsumerStatefulWidget {
  const _ScheduleEditor({this.task});

  final AiScheduledTask? task;

  @override
  ConsumerState<_ScheduleEditor> createState() => _ScheduleEditorState();
}

class _ScheduleEditorState extends ConsumerState<_ScheduleEditor> {
  late final TextEditingController _name;
  late final TextEditingController _prompt;
  late int _hour;
  late int _minute;
  late AiScheduleCadence _cadence;
  late int _weekday;

  bool get _isEditing => widget.task != null;

  @override
  void initState() {
    super.initState();
    final task = widget.task;
    _name = TextEditingController(text: task?.title ?? '');
    _prompt = TextEditingController(text: task?.prompt ?? '');
    _hour = task?.hour ?? 8;
    _minute = task?.minute ?? 0;
    _cadence = task?.cadence ?? AiScheduleCadence.daily;
    _weekday = task?.weekday ?? DateTime.monday;
  }

  @override
  void dispose() {
    _name.dispose();
    _prompt.dispose();
    super.dispose();
  }

  Future<void> _pickTime() async {
    var tempHour = _hour;
    var tempMinute = _minute;
    final s = S.of(context);
    final desktop = DesktopShellScope.isDesktopOf(context);
    Widget timePicker(BuildContext popupContext) => Container(
        height: 260,
        color: desktop ? null : AppColors.dialogBg(popupContext),
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  CupertinoButton(
                    onPressed: () => Navigator.pop(popupContext, false),
                    child: Text(s.cancel),
                  ),
                  CupertinoButton(
                    onPressed: () => Navigator.pop(popupContext, true),
                    child: Text(
                      s.save,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              Expanded(
                child: CupertinoDatePicker(
                  mode: CupertinoDatePickerMode.time,
                  use24hFormat: true,
                  initialDateTime: DateTime(2000, 1, 1, _hour, _minute),
                  onDateTimeChanged: (dt) {
                    tempHour = dt.hour;
                    tempMinute = dt.minute;
                  },
                ),
              ),
            ],
          ),
        ),
      );
    final confirmed = desktop
        ? await showKoyzeSheet<bool>(
            context: context, isScrollControlled: true, builder: timePicker,
          )
        : await showCupertinoModalPopup<bool>(
            context: context, builder: timePicker,
          );
    if (confirmed != true || !mounted) return;
    setState(() {
      _hour = tempHour;
      _minute = tempMinute;
    });
  }

  Future<void> _save() async {
    final s = S.of(context);
    final name = _name.text.trim();
    final prompt = _prompt.text.trim();
    if (name.isEmpty) {
      showAppNotification(
        s.aiScheduleNameRequired,
        type: AppNotificationType.error,
      );
      return;
    }
    if (prompt.isEmpty) {
      showAppNotification(
        s.aiSchedulePromptRequired,
        type: AppNotificationType.error,
      );
      return;
    }
    final minuteOfDay = _hour * 60 + _minute;
    final notifier = ref.read(aiSchedulesProvider.notifier);
    final task = widget.task;
    if (task == null) {
      await notifier.add(
        AiScheduledTask(
          id: AiSchedulesNotifier.newId(),
          title: name,
          prompt: prompt,
          minuteOfDay: minuteOfDay,
          cadence: _cadence,
          weekday: _weekday,
        ),
      );
    } else {
      await notifier.update(
        task.copyWith(
          title: name,
          prompt: prompt,
          minuteOfDay: minuteOfDay,
          cadence: _cadence,
          weekday: _weekday,
        ),
      );
    }
    if (!mounted) return;
    Navigator.pop(context);
    showAppNotification(s.aiScheduleSaved, type: AppNotificationType.success);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final muted = AppColors.mutedText(context);
    return Padding(
      // 键盘顶起来时保存按钮不能被挡住。
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const KoyzeSheetGrabber(),
            KoyzeSheetTitle(
              title: _isEditing ? s.aiSchedulesEdit : s.aiSchedulesNew,
              onClose: () => Navigator.pop(context),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      s.aiScheduleName,
                      style: TextStyle(fontSize: 12, color: muted),
                    ),
                    const SizedBox(height: 6),
                    CupertinoTextField(
                      controller: _name,
                      maxLength: AiScheduledTask.maxTitleLength,
                      textInputAction: TextInputAction.next,
                      placeholder: s.aiScheduleNameHint,
                      placeholderStyle: TextStyle(color: muted, fontSize: 14),
                      style: TextStyle(
                        color: AppColors.onScaffold(context),
                        fontSize: 14,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.fill(context),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: AppColors.hairline(context),
                          width: 0.8,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      s.aiSchedulePrompt,
                      style: TextStyle(fontSize: 12, color: muted),
                    ),
                    const SizedBox(height: 6),
                    CupertinoTextField(
                      controller: _prompt,
                      minLines: 3,
                      maxLines: 6,
                      maxLength: AiScheduledTask.maxPromptLength,
                      placeholder: s.aiSchedulePromptHint,
                      placeholderStyle: TextStyle(color: muted, fontSize: 14),
                      style: TextStyle(
                        color: AppColors.onScaffold(context),
                        fontSize: 14,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.fill(context),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: AppColors.hairline(context),
                          width: 0.8,
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      s.aiScheduleTime,
                      style: TextStyle(fontSize: 12, color: muted),
                    ),
                    const SizedBox(height: 6),
                    CupertinoButton(
                      padding: EdgeInsets.zero,
                      onPressed: _pickTime,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 14,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.fill(context),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: AppColors.hairline(context),
                            width: 0.8,
                          ),
                        ),
                        child: Row(
                          children: [
                            KoyzeIcon(
                              CupertinoIcons.clock_fill,
                              size: 18,
                              color: AppColors.accentOf(context),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${_hour.toString().padLeft(2, '0')}:'
                              '${_minute.toString().padLeft(2, '0')}',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: AppColors.onScaffold(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      s.aiScheduleRepeat,
                      style: TextStyle(fontSize: 12, color: muted),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _cadenceChip(
                          s.aiScheduleDaily,
                          AiScheduleCadence.daily,
                        ),
                        _cadenceChip(
                          s.aiScheduleWeekdays,
                          AiScheduleCadence.weekdays,
                        ),
                        _cadenceChip(
                          s.aiScheduleWeekly,
                          AiScheduleCadence.weekly,
                        ),
                      ],
                    ),
                    if (_cadence == AiScheduleCadence.weekly) ...[
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (var day = 1; day <= 7; day++)
                            _weekdayChip(s.weekdayName(day), day),
                        ],
                      ),
                    ],
                    const SizedBox(height: 22),
                    CupertinoButton.filled(
                      onPressed: _save,
                      child: Text(s.save),
                    ),
                    const SizedBox(height: 6),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _cadenceChip(String label, AiScheduleCadence value) {
    final selected = _cadence == value;
    return CupertinoPillChip(
      label: Text(label),
      selected: selected,
      onTap: () => setState(() => _cadence = value),
    );
  }

  Widget _weekdayChip(String label, int day) {
    final selected = _weekday == day;
    return CupertinoPillChip(
      label: Text(label),
      selected: selected,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      onTap: () => setState(() => _weekday = day),
    );
  }
}
