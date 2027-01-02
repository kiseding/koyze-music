import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/desktop_type.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/cupertino_kit.dart';
import '../../../core/widgets/koyze_icon.dart';
import '../../../core/widgets/loading_widget.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../l10n/app_strings.dart';
import '../../cloud/presentation/cloud_provider.dart';
import 'cloud_sync_provider.dart';

/// 桌面端专属「云同步」工作台：
/// - 顶部标题行 + 实时状态徽章 + 全局操作（服务器设置 / 立即同步 / 退出登录）
/// - 双栏 Bento 布局：左栏账号连接与登录/同步报告 + 管理员入口，右栏同步范围与说明卡
class DesktopSyncView extends ConsumerWidget {
  const DesktopSyncView({
    super.key,
    required this.session,
    required this.sync,
    required this.userController,
    required this.passController,
    required this.userFocus,
    required this.passFocus,
    required this.isLoginMode,
    required this.obscurePass,
    required this.busy,
    required this.message,
    required this.messageIsError,
    required this.onToggleLoginMode,
    required this.onToggleObscurePass,
    required this.onEditServerUrl,
    required this.onSubmitAuth,
    required this.onRunSync,
    required this.onLogout,
    required this.onOpenAdminUsers,
    required this.onDismissMessage,
    required this.formatTimestamp,
  });

  final CloudSessionState session;
  final CloudSyncState sync;
  final TextEditingController userController;
  final TextEditingController passController;
  final FocusNode userFocus;
  final FocusNode passFocus;
  final bool isLoginMode;
  final bool obscurePass;
  final bool busy;
  final String? message;
  final bool messageIsError;
  final ValueChanged<bool> onToggleLoginMode;
  final VoidCallback onToggleObscurePass;
  final VoidCallback onEditServerUrl;
  final VoidCallback onSubmitAuth;
  final VoidCallback onRunSync;
  final VoidCallback onLogout;
  final VoidCallback onOpenAdminUsers;
  final VoidCallback onDismissMessage;
  final String Function(DateTime) formatTimestamp;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final accent = AppColors.accentOf(context);
    final isDark = AppColors.isDark(context);
    final bottomInset = RootShellLayout.obscuredBottomOf(context);
    final isSyncing = sync.phase == CloudSyncPhase.syncing;
    final hasServer = (session.baseUrl ?? '').trim().isNotEmpty;

    final (String statusLabel, Color statusColor) = switch (sync.phase) {
      CloudSyncPhase.syncing => (s.syncing, accent),
      CloudSyncPhase.error ||
      CloudSyncPhase.conflict => ('同步异常', AppColors.error),
      CloudSyncPhase.retryScheduled => ('等待重试', AppColors.warning),
      CloudSyncPhase.idle =>
        session.loggedIn
            ? ('已连接', AppColors.success)
            : (s.notLoggedIn, AppColors.mutedText(context)),
    };

    return Container(
      color: AppColors.scaffold(context),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxW = constraints.maxWidth;
          final hPad = maxW >= 1040 ? 32.0 : (maxW >= 680 ? 24.0 : 16.0);
          final contentW = (maxW.clamp(0.0, 1140.0) - hPad * 2).clamp(
            0.0,
            1140.0,
          );
          final twoColumn = contentW >= 740;

          final primaryColumn = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildAccountAndServerCard(
                context,
                s: s,
                accent: accent,
                isDark: isDark,
                hasServer: hasServer,
                statusColor: statusColor,
                isSyncing: isSyncing,
              ),
              if (session.loggedIn) ...[
                const SizedBox(height: 14),
                _buildSyncStatusAndReportCard(
                  context,
                  s: s,
                  accent: accent,
                  isSyncing: isSyncing,
                ),
                if (session.role == 'admin') ...[
                  const SizedBox(height: 14),
                  _buildAdminCard(context, s),
                ],
              ],
            ],
          );

          final secondaryColumn = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildScopeCard(context, s, accent, isDark),
              const SizedBox(height: 14),
              _buildExplainerCard(context, s),
            ],
          );

          return ScrollConfiguration(
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: false),
            child: CustomScrollView(
              slivers: [
                // 顶部标题与全局操作栏
                SliverToBoxAdapter(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1140),
                      child: SizedBox(
                        width: double.infinity,
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(hPad, 22, hPad, 18),
                          child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 14,
                          runSpacing: 12,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  s.syncTitle,
                                  style: DesktopType.pageTitle(
                                    context,
                                    TextStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.4,
                                      color: AppColors.onScaffold(context),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: statusColor.withValues(
                                      alpha: isDark ? 0.18 : 0.12,
                                    ),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 6,
                                        height: 6,
                                        decoration: BoxDecoration(
                                          color: statusColor,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        statusLabel,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: statusColor,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                _SyncActionButton(
                                  icon: CupertinoIcons.tray_2,
                                  label: hasServer ? '服务器设置' : '配置服务器',
                                  tone: hasServer ? null : AppColors.warning,
                                  onTap: onEditServerUrl,
                                ),
                                if (session.loggedIn) ...[
                                  _SyncActionButton(
                                    icon: CupertinoIcons.arrow_2_circlepath,
                                    label: isSyncing ? s.syncing : s.syncNow,
                                    primary: true,
                                    loading: isSyncing || busy,
                                    onTap: (busy || isSyncing)
                                        ? null
                                        : onRunSync,
                                  ),
                                  _SyncActionButton(
                                    icon: CupertinoIcons.square_arrow_left,
                                    label: s.logOut,
                                    tone: AppColors.error,
                                    onTap: busy ? null : onLogout,
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),

                // 实时同步进度条或反馈消息条
                if (isSyncing || message != null)
                  SliverToBoxAdapter(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1140),
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (isSyncing) ...[
                                _buildSyncingBanner(context, s, accent),
                                if (message != null) const SizedBox(height: 10),
                              ],
                              if (message != null)
                                _buildMessageBanner(context, accent),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),

                // 主内容双栏 Bento
                SliverToBoxAdapter(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1140),
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          hPad,
                          0,
                          hPad,
                          bottomInset + 28,
                        ),
                        child: twoColumn
                            ? Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(flex: 7, child: primaryColumn),
                                  const SizedBox(width: 18),
                                  Expanded(flex: 5, child: secondaryColumn),
                                ],
                              )
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  primaryColumn,
                                  const SizedBox(height: 14),
                                  secondaryColumn,
                                ],
                              ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _panel(
    BuildContext context, {
    required Widget child,
    EdgeInsetsGeometry padding = const EdgeInsets.all(18),
  }) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: AppColors.card(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppColors.hairline(context).withValues(alpha: 0.78),
          width: 0.75,
        ),
      ),
      child: child,
    );
  }

  Widget _buildSyncingBanner(BuildContext context, S s, Color accent) {
    return _panel(
      context,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SizedBox(
                width: 15,
                height: 15,
                child: AppLoadingIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  sync.message ?? s.mergingEvents,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.onScaffold(context),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          CupertinoLinearProgress(
            minHeight: 4,
            backgroundColor: AppColors.fill2(context),
            color: accent,
            borderRadius: BorderRadius.circular(3),
          ),
        ],
      ),
    );
  }

  Widget _buildMessageBanner(BuildContext context, Color accent) {
    final tone = messageIsError ? AppColors.error : accent;
    final isDark = AppColors.isDark(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 11, 10, 11),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: isDark ? 0.14 : 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: tone.withValues(alpha: 0.30), width: 0.75),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          KoyzeIcon(
            messageIsError
                ? CupertinoIcons.exclamationmark_circle_fill
                : CupertinoIcons.checkmark_circle_fill,
            size: 16,
            color: tone,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              message!,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.4,
                fontWeight: FontWeight.w500,
                color: messageIsError
                    ? AppColors.error
                    : AppColors.onScaffold(context),
              ),
            ),
          ),
          const SizedBox(width: 6),
          TvFocusable(
            onTap: onDismissMessage,
            isCircle: true,
            semanticLabel: '关闭提示',
            builder: (context, focused, hovered) => Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: (focused || hovered)
                    ? AppColors.fill(context)
                    : const Color(0x00000000),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: KoyzeIcon(
                CupertinoIcons.xmark,
                size: 12.5,
                color: AppColors.mutedText(context),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAccountAndServerCard(
    BuildContext context, {
    required S s,
    required Color accent,
    required bool isDark,
    required bool hasServer,
    required Color statusColor,
    required bool isSyncing,
  }) {
    final username = session.username?.trim() ?? '';
    return _panel(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 账号与连接头
          Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color:
                          (session.loggedIn
                                  ? accent
                                  : AppColors.mutedText(context))
                              .withValues(alpha: isDark ? 0.20 : 0.13),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: KoyzeIcon(
                      session.loggedIn
                          ? CupertinoIcons.cloud_fill
                          : CupertinoIcons.person_crop_circle,
                      size: 22,
                      color: session.loggedIn
                          ? accent
                          : AppColors.secondaryText(context),
                    ),
                  ),
                  Positioned(
                    right: -1,
                    bottom: -1,
                    child: Container(
                      width: 11,
                      height: 11,
                      decoration: BoxDecoration(
                        color: statusColor,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: AppColors.card(context),
                          width: 2,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            session.loggedIn
                                ? (username.isNotEmpty
                                      ? username
                                      : s.loggedInAs(''))
                                : s.notLoggedIn,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: AppColors.onScaffold(context),
                            ),
                          ),
                        ),
                        if (session.loggedIn) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: accent.withValues(
                                alpha: isDark ? 0.18 : 0.12,
                              ),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              (session.role ?? 'user').toUpperCase(),
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: AppColors.accentTextOf(context),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      session.loggedIn
                          ? (isSyncing
                                ? s.mergingEvents
                                : s.syncDoesNotOverwrite)
                          : s.loginToSync,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.mutedText(context),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // 同步服务器地址条
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.scaffold(context),
              borderRadius: BorderRadius.circular(11),
              border: Border.all(
                color: AppColors.hairline(context).withValues(alpha: 0.72),
                width: 0.7,
              ),
            ),
            child: Row(
              children: [
                KoyzeIcon(
                  CupertinoIcons.globe,
                  size: 15,
                  color: hasServer
                      ? AppColors.secondaryText(context)
                      : AppColors.error,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.workersServer,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppColors.mutedText(context),
                        ),
                      ),
                      const SizedBox(height: 1.5),
                      Text(
                        hasServer ? session.baseUrl! : s.workersUnset,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: hasServer
                              ? AppColors.onScaffold(context)
                              : AppColors.error,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                TvFocusable(
                  onTap: onEditServerUrl,
                  borderRadius: BorderRadius.circular(7),
                  builder: (context, focused, hovered) => Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: (focused || hovered)
                          ? AppColors.fill(context)
                          : AppColors.card(context),
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(
                        color: AppColors.hairline(context),
                        width: 0.7,
                      ),
                    ),
                    child: Text(
                      hasServer ? '修改' : '配置',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.onScaffold(context),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // 未登录时直接内嵌精致桌面登录/注册表单
          if (!session.loggedIn) ...[
            const SizedBox(height: 18),
            SizedBox(
              height: 0.6,
              child: ColoredBox(
                color: AppColors.hairline(context).withValues(alpha: 0.7),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                _AuthModeTabs(
                  isLoginMode: isLoginMode,
                  loginLabel: s.login,
                  registerLabel: s.register,
                  onSelect: onToggleLoginMode,
                ),
              ],
            ),
            const SizedBox(height: 14),
            TvTextEntry(
              focusNode: userFocus,
              builder: (field) => CupertinoTextField(
                focusNode: field,
                controller: userController,

                textInputAction: TextInputAction.next,
                onSubmitted: (_) => passFocus.requestFocus(),
                enableInteractiveSelection: true,
                style: TextStyle(
                  color: AppColors.onScaffold(context),
                  fontSize: 13.5,
                ),
                placeholder: s.username,
                placeholderStyle: TextStyle(
                  color: AppColors.mutedText(context),
                  fontSize: 13.5,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: AppColors.scaffold(context),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppColors.hairline(context).withValues(alpha: 0.85),
                    width: 0.8,
                  ),
                ),
                prefix: Padding(
                  padding: const EdgeInsets.only(left: 11),
                  child: KoyzeIcon(
                    CupertinoIcons.person,
                    color: AppColors.mutedText(context),
                    size: 16,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            TvTextEntry(
              focusNode: passFocus,
              builder: (field) => CupertinoTextField(
                focusNode: field,
                controller: passController,

                textInputAction: TextInputAction.done,
                onSubmitted: (_) {
                  if (!busy) onSubmitAuth();
                },
                obscureText: obscurePass,
                enableInteractiveSelection: true,
                style: TextStyle(
                  color: AppColors.onScaffold(context),
                  fontSize: 13.5,
                ),
                placeholder: s.password,
                placeholderStyle: TextStyle(
                  color: AppColors.mutedText(context),
                  fontSize: 13.5,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: AppColors.scaffold(context),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppColors.hairline(context).withValues(alpha: 0.85),
                    width: 0.8,
                  ),
                ),
                prefix: Padding(
                  padding: const EdgeInsets.only(left: 11),
                  child: KoyzeIcon(
                    CupertinoIcons.lock,
                    color: AppColors.mutedText(context),
                    size: 16,
                  ),
                ),
                suffix: Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: TvFocusable(
                    onTap: onToggleObscurePass,
                    isCircle: true,
                    semanticLabel: obscurePass
                        ? s.showPassword
                        : s.hidePassword,
                    builder: (context, focused, hovered) => Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: (focused || hovered)
                            ? AppColors.fill(context)
                            : const Color(0x00000000),
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: KoyzeIcon(
                        obscurePass
                            ? CupertinoIcons.eye
                            : CupertinoIcons.eye_slash,
                        size: 16,
                        color: AppColors.mutedText(context),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 38,
              child: CupertinoButton.filled(
                borderRadius: BorderRadius.circular(10),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                onPressed: busy ? null : onSubmitAuth,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (busy)
                      SizedBox(
                        width: 14,
                        height: 14,
                        child: AppLoadingIndicator(
                          strokeWidth: 2,
                          color: AppColors.onAccentOf(context),
                        ),
                      )
                    else
                      KoyzeIcon(
                        isLoginMode
                            ? CupertinoIcons.square_arrow_right
                            : CupertinoIcons.person_badge_plus_fill,
                        size: 15.5,
                      ),
                    const SizedBox(width: 7),
                    Text(
                      busy
                          ? s.pleaseWait
                          : (isLoginMode ? s.login : s.register),
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSyncStatusAndReportCard(
    BuildContext context, {
    required S s,
    required Color accent,
    required bool isSyncing,
  }) {
    final report = sync.report;
    return _panel(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              KoyzeIcon(
                CupertinoIcons.arrow_2_circlepath,
                size: 15,
                color: accent,
              ),
              const SizedBox(width: 7),
              Text(
                s.eventSync,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: AppColors.onScaffold(context),
                ),
              ),
              const Spacer(),
              if (report != null)
                Text(
                  formatTimestamp(report.completedAt),
                  style: TextStyle(
                    fontSize: 11.5,
                    fontFeatures: AppText.tabular,
                    color: AppColors.mutedText(context),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            sync.message ?? s.offlineUntilNetwork,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.45,
              color: AppColors.secondaryText(context),
            ),
          ),
          if (report != null) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.scaffold(context),
                borderRadius: BorderRadius.circular(11),
                border: Border.all(
                  color: AppColors.hairline(context).withValues(alpha: 0.7),
                  width: 0.7,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s.deviceLine(report.deviceId),
                    style: TextStyle(
                      fontSize: 12,
                      fontFeatures: AppText.tabular,
                      color: AppColors.secondaryText(context),
                    ),
                  ),
                  if (report.counts.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final entry in report.counts.entries)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4.5,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.card(context),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: AppColors.hairline(
                                  context,
                                ).withValues(alpha: 0.8),
                                width: 0.7,
                              ),
                            ),
                            child: Text(
                              '${entry.key} ${entry.value}',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                fontFeatures: AppText.tabular,
                                color: AppColors.onScaffold(context),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAdminCard(BuildContext context, S s) {
    final accent = AppColors.accentOf(context);
    return TvFocusable(
      onTap: busy ? null : onOpenAdminUsers,
      borderRadius: BorderRadius.circular(16),
      builder: (context, focused, hovered) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: (focused || hovered)
              ? AppColors.fill(context)
              : AppColors.card(context),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: AppColors.hairline(context).withValues(alpha: 0.78),
            width: 0.75,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
              ),
              alignment: Alignment.center,
              child: KoyzeIcon(
                CupertinoIcons.shield_lefthalf_fill,
                size: 17,
                color: accent,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s.userAdmin,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.onScaffold(context),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    s.userAdminHint,
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.mutedText(context),
                    ),
                  ),
                ],
              ),
            ),
            KoyzeIcon(
              CupertinoIcons.chevron_right,
              size: 14,
              color: AppColors.mutedText(context),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScopeCard(BuildContext context, S s, Color accent, bool isDark) {
    Widget scopeBlock({
      required IconData icon,
      required Color color,
      required String title,
      required String body,
    }) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.scaffold(context),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: AppColors.hairline(context).withValues(alpha: 0.7),
            width: 0.7,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: color.withValues(alpha: isDark ? 0.18 : 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              alignment: Alignment.center,
              child: KoyzeIcon(icon, size: 13.5, color: color),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppColors.onScaffold(context),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    body,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.45,
                      color: AppColors.secondaryText(context),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return _panel(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            s.syncScopeTitle,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: AppColors.onScaffold(context),
            ),
          ),
          const SizedBox(height: 12),
          scopeBlock(
            icon: CupertinoIcons.cloud_fill,
            color: accent,
            title: '跨设备同步',
            body: s.syncScopeIncluded,
          ),
          const SizedBox(height: 10),
          scopeBlock(
            icon: CupertinoIcons.desktopcomputer,
            color: AppColors.mutedText(context),
            title: '仅保留在本机',
            body: s.syncScopeLocalOnly,
          ),
        ],
      ),
    );
  }

  Widget _buildExplainerCard(BuildContext context, S s) {
    return _panel(
      context,
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: KoyzeIcon(
              CupertinoIcons.info_circle,
              size: 15,
              color: AppColors.mutedText(context),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              s.syncExplainer,
              style: TextStyle(
                fontSize: 12,
                height: 1.55,
                color: AppColors.mutedText(context),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AuthModeTabs extends StatelessWidget {
  const _AuthModeTabs({
    required this.isLoginMode,
    required this.loginLabel,
    required this.registerLabel,
    required this.onSelect,
  });

  final bool isLoginMode;
  final String loginLabel;
  final String registerLabel;
  final ValueChanged<bool> onSelect;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    final isDark = AppColors.isDark(context);
    Widget tab(String label, bool selected, VoidCallback onTap) {
      return TvFocusable(
        onTap: onTap,
        selected: selected,
        borderRadius: BorderRadius.circular(7),
        builder: (context, focused, hovered) => AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: selected
                ? accent.withValues(alpha: isDark ? 0.22 : 0.14)
                : ((focused || hovered)
                      ? AppColors.fill(context)
                      : const Color(0x00000000)),
            borderRadius: BorderRadius.circular(7),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected
                  ? (isDark ? AppColors.white : accent)
                  : AppColors.secondaryText(context),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppColors.scaffold(context),
        borderRadius: BorderRadius.circular(9.5),
        border: Border.all(
          color: AppColors.hairline(context).withValues(alpha: 0.78),
          width: 0.75,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          tab(loginLabel, isLoginMode, () => onSelect(true)),
          tab(registerLabel, !isLoginMode, () => onSelect(false)),
        ],
      ),
    );
  }
}

class _SyncActionButton extends StatelessWidget {
  const _SyncActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.primary = false,
    this.loading = false,
    this.tone,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool primary;
  final bool loading;
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final accent = tone ?? AppColors.accentOf(context);
    final isDark = AppColors.isDark(context);
    final disabled = onTap == null;

    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      builder: (context, focused, hovered) {
        final active = (focused || hovered) && !disabled;
        final bg = primary
            ? accent.withValues(alpha: disabled ? 0.55 : (active ? 0.90 : 1.0))
            : (tone != null
                  ? tone!.withValues(alpha: active ? 0.18 : 0.11)
                  : (active
                        ? AppColors.fill(context)
                        : AppColors.card(context)));
        final fg = primary
            ? CupertinoColors.white
            : (tone ?? AppColors.onScaffold(context));

        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(9),
            border: primary
                ? null
                : Border.all(
                    color: tone != null
                        ? tone!.withValues(alpha: 0.30)
                        : AppColors.hairline(
                            context,
                          ).withValues(alpha: isDark ? 0.8 : 0.95),
                    width: 0.75,
                  ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (loading)
                SizedBox(
                  width: 13,
                  height: 13,
                  child: AppLoadingIndicator(strokeWidth: 1.8, color: fg),
                )
              else
                KoyzeIcon(icon, size: 13.5, color: fg),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
