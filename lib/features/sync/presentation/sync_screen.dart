import 'package:flutter/cupertino.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:flutter/services.dart';
import 'package:koyze/l10n/app_strings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/cupertino_kit.dart';
import '../../../core/widgets/gradient_bar_backgrounds.dart';
import '../../../core/widgets/koyze_page_app_bar.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../cloud/presentation/cloud_provider.dart';
import '../../cloud/domain/cloud_api_client.dart';
import '../../settings/presentation/settings_section_card.dart';
import 'admin_users_sheet.dart';
import 'cloud_sync_provider.dart';
import 'desktop_sync_view.dart';
import 'sync_server_field.dart';
import '../../../core/widgets/fx_icon_button.dart';
import '../../../core/widgets/koyze_sheet.dart';
import '../../../core/widgets/loading_widget.dart';
import 'package:koyze/core/widgets/koyze_modal.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
/// 同步页：管理同步服务和登录状态。
class SyncScreen extends ConsumerStatefulWidget {
  const SyncScreen({super.key});

  @override
  ConsumerState<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends ConsumerState<SyncScreen> {
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _userFocus = FocusNode();
  final _passFocus = FocusNode();
  bool _isLoginMode = true;
  bool _obscurePass = true;
  bool _busy = false;
  String? _message;
  bool _messageIsError = false;

  @override
  void dispose() {
    _userCtrl.dispose();
    _passCtrl.dispose();
    _userFocus.dispose();
    _passFocus.dispose();
    super.dispose();
  }

  CloudApiClient get _api => ref.read(cloudApiProvider);

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(cloudSessionProvider);
    if (DesktopShellScope.isDesktopOf(context)) {
      final sync = ref.watch(cloudSyncProvider);
      return DesktopSyncView(
        session: session,
        sync: sync,
        userController: _userCtrl,
        passController: _passCtrl,
        userFocus: _userFocus,
        passFocus: _passFocus,
        isLoginMode: _isLoginMode,
        obscurePass: _obscurePass,
        busy: _busy,
        message: _message,
        messageIsError: _messageIsError,
        onToggleLoginMode: (login) {
          if (_isLoginMode != login) setState(() => _isLoginMode = login);
        },
        onToggleObscurePass: () => setState(() => _obscurePass = !_obscurePass),
        onEditServerUrl: _editServerUrl,
        onSubmitAuth: _submitAuth,
        onRunSync: _runSync,
        onLogout: _logout,
        onOpenAdminUsers: _openAdminUsers,
        onDismissMessage: () => setState(() => _message = null),
        formatTimestamp: _fmtTimestamp,
      );
    }
    return CupertinoPageScaffold(
      backgroundColor: AppColors.scaffold(context),
      navigationBar: KoyzePageAppBar(title: S.of(context).syncTitle),
      child: ShellContentFrame(
        child: ListView(
          padding: koyzeAppBarContentPadding(
            context,
            extra: 12,
            bottom: 32 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            _card(
              child: Column(
                children: [
                  CupertinoListTile(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    leading: const SettingsRowIconBadge(
                      icon: CupertinoIcons.tray_2,
                    ),
                    title: Text(
                      S.of(context).workersServer,
                      style: TextStyle(
                        color: AppColors.onScaffold(context),
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      session.baseUrl ?? S.of(context).workersUnset,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: session.baseUrl != null
                            ? AppColors.mutedText(context)
                            : AppColors.error,
                        fontSize: 12,
                      ),
                    ),
                    trailing: KoyzeIcon(
                      CupertinoIcons.pencil,
                      color: AppColors.mutedText(context),
                      size: 18,
                    ),
                    onTap: _editServerUrl,
                  ),
                  CupertinoDivider(
                    height: 1,
                    thickness: 0.6,
                    indent: 58,
                    endIndent: 16,
                    color: AppColors.hairline(context),
                  ),
                  CupertinoListTile(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    leading: SettingsRowIconBadge(
                      icon: session.loggedIn
                          ? CupertinoIcons.cloud
                          : CupertinoIcons.wifi_slash,
                      tone: session.loggedIn
                          ? AppColors.success
                          : AppColors.mutedText(context),
                    ),
                    title: Text(
                      session.loggedIn
                          ? S.of(context).loggedInAs(session.username ?? '')
                          : S.of(context).notLoggedIn,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppColors.onScaffold(context),
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      session.loggedIn
                          ? S.of(context).roleLine(session.role ?? 'user')
                          : S.of(context).loginToSync,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppColors.mutedText(context),
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (_message != null) ...[
              const SizedBox(height: 10),
              GlassSurface(
                style: AppGlassStyle.regular,
                solidBehind: true,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: (_messageIsError
                          ? AppColors.error
                          : AppColors.accentOf(context))
                      .withValues(alpha: 0.32),
                  width: 0.8,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: KoyzeIcon(
                        _messageIsError
                            ? CupertinoIcons.exclamationmark_circle
                            : CupertinoIcons.info_circle,
                        size: 16,
                        color: _messageIsError
                            ? AppColors.error
                            : AppColors.accentTextOf(context),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _message!,
                        style: TextStyle(
                          color: _messageIsError
                              ? AppColors.error
                              : AppColors.onScaffold(context),
                          fontSize: 12.5,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (ref.watch(cloudSyncProvider).phase ==
                CloudSyncPhase.syncing) ...[
              const SizedBox(height: 12),
              GlassSurface(
                style: AppGlassStyle.regular,
                solidBehind: true,
                borderRadius: BorderRadius.circular(16),
                border: Border.fromBorderSide(
                  AppGlass.hairline(context, emphasized: false),
                ),
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const SizedBox(
                          width: 16,
                          height: 16,
                          child: AppLoadingIndicator(strokeWidth: 2.2),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            ref.watch(cloudSyncProvider).message ??
                                S.of(context).syncing,
                            style: TextStyle(
                              color: AppColors.onScaffold(context),
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    CupertinoLinearProgress(
                      minHeight: 4,
                      backgroundColor: AppColors.fill2(context),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            if (!session.loggedIn) _buildAuth(),
            if (session.loggedIn) ...[
              _buildLoggedInActions(session),
              if (session.role == 'admin') ...[
                const SizedBox(height: 16),
                _buildAdminSection(),
              ],
            ],
            const SizedBox(height: 20),
            if (session.loggedIn) ...[
              _buildLogout(),
              const SizedBox(height: 16),
            ],
            _buildScope(),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                S.of(context).syncExplainer,
                style: TextStyle(
                  color: AppColors.mutedText(context),
                  fontSize: 12,
                  height: 1.45,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _card({required Widget child}) {
    return GlassSurface(
      style: AppGlassStyle.regular,
      solidBehind: true,
      borderRadius: BorderRadius.circular(18),
      border: Border.fromBorderSide(
        AppGlass.hairline(context, emphasized: false),
      ),
      child: child,
    );
  }

  /// 同步范围说明。
  ///
  /// 用户最关心的是「我在 A 设备上改的东西 B 设备会不会跟着变」。清单来自
  /// `kSyncableSettings` / `kLocalOnlySettingKeys`，所以新增设置项时这里不用
  /// 同步维护一份手写文案。
  Widget _buildScope() {
    final s = S.of(context);
    final muted = AppColors.mutedText(context);
    final body = TextStyle(color: AppColors.secondaryText(context), fontSize: 12);

    Widget row(IconData icon, String text, Color color) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: KoyzeIcon(icon, size: 13, color: color),
            ),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: body)),
          ],
        ),
      );
    }

    return _card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              s.syncScopeTitle,
              style: TextStyle(
                color: AppColors.onScaffold(context),
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            row(
              CupertinoIcons.cloud,
              s.syncScopeIncluded,
              AppColors.accentOf(context),
            ),
            row(CupertinoIcons.device_phone_portrait, s.syncScopeLocalOnly, muted),
          ],
        ),
      ),
    );
  }

  Widget _buildAuth() {
    return _card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 账号图标 + 模式切换（分段控件更贴近系统设置风格）
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AppColors.accentOf(context).withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: KoyzeIcon(
                    CupertinoIcons.person_crop_circle,
                    color: AppColors.accentOf(context),
                    size: 26,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: GlassSegmentedControl(
                    useOwnLayer: true,
                    height: 36,
                    selectedIndex: _isLoginMode ? 0 : 1,
                    selectedTextStyle: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.onScaffold(context),
                    ),
                    unselectedTextStyle: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: AppColors.secondaryText(context),
                    ),
                    segments: [
                      GlassSegment(label: S.of(context).login),
                      GlassSegment(label: S.of(context).register),
                    ],
                    onSegmentSelected: (index) {
                      HapticFeedback.selectionClick();
                      setState(() => _isLoginMode = index == 0);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            CupertinoTextField(
              controller: _userCtrl,
              focusNode: _userFocus,
              textInputAction: TextInputAction.next,
              onSubmitted: (_) => _passFocus.requestFocus(),
              enableInteractiveSelection: true,
              contextMenuBuilder: (context, state) =>
                  CupertinoAdaptiveTextSelectionToolbar.editableText(
                    editableTextState: state,
                  ),
              style: TextStyle(
                color: AppColors.onScaffold(context),
                fontSize: 14,
              ),
              placeholder: S.of(context).username,
              placeholderStyle: TextStyle(
                color: AppColors.mutedText(context),
                fontSize: 14,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
              decoration: BoxDecoration(
                color: AppColors.fill(context),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.hairline(context)),
              ),
              prefix: Padding(
                padding: const EdgeInsets.only(left: 12),
                child: KoyzeIcon(
                  CupertinoIcons.person,
                  color: AppColors.mutedText(context),
                  size: 18,
                ),
              ),
            ),
            const SizedBox(height: 12),
            CupertinoTextField(
              controller: _passCtrl,
              focusNode: _passFocus,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) {
                if (!_busy) _submitAuth();
              },
              obscureText: _obscurePass,
              enableInteractiveSelection: true,
              contextMenuBuilder: (context, state) =>
                  CupertinoAdaptiveTextSelectionToolbar.editableText(
                    editableTextState: state,
                  ),
              style: TextStyle(
                color: AppColors.onScaffold(context),
                fontSize: 14,
              ),
              placeholder: S.of(context).password,
              placeholderStyle: TextStyle(
                color: AppColors.mutedText(context),
                fontSize: 14,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
              decoration: BoxDecoration(
                color: AppColors.fill(context),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.hairline(context)),
              ),
              prefix: Padding(
                padding: const EdgeInsets.only(left: 12),
                child: KoyzeIcon(
                  CupertinoIcons.lock,
                  color: AppColors.mutedText(context),
                  size: 18,
                ),
              ),
              suffix: FxIconButton(
                tooltip: _obscurePass
                    ? S.of(context).showPassword
                    : S.of(context).hidePassword,
                icon: KoyzeIcon(
                  _obscurePass
                      ? CupertinoIcons.eye
                      : CupertinoIcons.eye_slash,
                  size: 19,
                  color: AppColors.mutedText(context),
                ),
                onPressed: () => setState(() => _obscurePass = !_obscurePass),
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 46,
              child: CupertinoButton.filled(
                borderRadius: BorderRadius.circular(14),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                onPressed: _busy ? null : _submitAuth,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (_busy)
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: AppLoadingIndicator(
                          strokeWidth: 2,
                          color: AppColors.onAccentOf(context),
                        ),
                      )
                    else
                      KoyzeIcon(
                        _isLoginMode
                            ? CupertinoIcons.square_arrow_right
                            : CupertinoIcons.person_badge_plus_fill,
                        size: 18,
                      ),
                    const SizedBox(width: 8),
                    Text(
                      _busy
                          ? S.of(context).pleaseWait
                          : (_isLoginMode
                                ? S.of(context).login
                                : S.of(context).register),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoggedInActions(CloudSessionState session) {
    final sync = ref.watch(cloudSyncProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KoyzeSectionHeader(
          title: S.of(context).eventSync,
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
        ),
        _card(
          child: CupertinoListTile(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            leading: const SettingsRowIconBadge(icon: CupertinoIcons.arrow_2_circlepath),
            title: Text(
              S.of(context).syncNow,
              style: TextStyle(
                color: AppColors.onScaffold(context),
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            subtitle: Text(
              sync.phase == CloudSyncPhase.syncing
                  ? S.of(context).mergingEvents
                  : S.of(context).syncDoesNotOverwrite,
              style: TextStyle(
                color: AppColors.mutedText(context),
                fontSize: 12,
              ),
            ),
            trailing: KoyzeIcon(
              CupertinoIcons.chevron_right,
              color: AppColors.mutedText(context),
            ),
            onTap: _busy ? null : _runSync,
          ),
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            sync.message ?? S.of(context).offlineUntilNetwork,
            style: TextStyle(color: AppColors.mutedText(context), fontSize: 12),
          ),
        ),
        if (sync.report case final report?) ...[
          const SizedBox(height: 10),
          _card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    S.of(context).deviceLine(report.deviceId),
                    style: TextStyle(
                      color: AppColors.secondaryText(context),
                      fontSize: 12,
                      fontFeatures: AppText.tabular,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    S.of(context).timeLine(_fmtTimestamp(report.completedAt)),
                    style: TextStyle(
                      color: AppColors.mutedText(context),
                      fontSize: 11.5,
                      fontFeatures: AppText.tabular,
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
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.fill(context),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.fromBorderSide(
                                AppGlass.hairline(context),
                              ),
                            ),
                            child: Text(
                              '${entry.key} ${entry.value}',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: AppColors.onScaffold(context),
                                fontFeatures: AppText.tabular,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  String _fmtTimestamp(DateTime dt) {
    final l = dt.toLocal();
    final y = l.year.toString().padLeft(4, '0');
    final m = l.month.toString().padLeft(2, '0');
    final d = l.day.toString().padLeft(2, '0');
    final h = l.hour.toString().padLeft(2, '0');
    final min = l.minute.toString().padLeft(2, '0');
    final sec = l.second.toString().padLeft(2, '0');
    return '$y-$m-$d $h:$min:$sec';
  }

  Widget _buildLogout() {
    return _card(
      child: CupertinoListTile(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        leading: const SettingsRowIconBadge(
          icon: CupertinoIcons.square_arrow_left,
          tone: AppColors.error,
        ),
        title: Text(
          S.of(context).logOut,
          style: const TextStyle(
            color: AppColors.error,
            fontSize: 14.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: Text(
          S.of(context).logOutHint,
          style: TextStyle(color: AppColors.mutedText(context), fontSize: 12),
        ),
        onTap: _busy ? null : _logout,
      ),
    );
  }

  Future<void> _logout() async {
    await ref.read(cloudSessionProvider.notifier).logout();
    if (!mounted) return;
    setState(() {
      _message = S.of(context).loggedOut;
      _messageIsError = false;
    });
  }

  Widget _buildAdminSection() {
    return _card(
      child: CupertinoListTile(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        leading: const SettingsRowIconBadge(
          icon: CupertinoIcons.shield_lefthalf_fill,
        ),
        title: Text(
          S.of(context).userAdmin,
          style: TextStyle(
            color: AppColors.onScaffold(context),
            fontSize: 14.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: Text(
          S.of(context).userAdminHint,
          style: TextStyle(color: AppColors.mutedText(context), fontSize: 12),
        ),
        trailing: KoyzeIcon(
          CupertinoIcons.chevron_right,
          color: AppColors.mutedText(context),
        ),
        onTap: _busy ? null : _openAdminUsers,
      ),
    );
  }

  Future<void> _editServerUrl() async {
    var address = ref.read(cloudSessionProvider).baseUrl ?? '';
    final url = await showKoyzeDialog<String>(
      context: context,
      builder: (ctx) {
        return KoyzeDialog(
          backgroundColor: AppColors.dialogBg(context),
          title: Text(
            S.of(context).workersAddress,
            style: TextStyle(color: AppColors.onScaffold(context)),
          ),
          content: SingleChildScrollView(
            child: SyncServerField(
              initialAddress: address,
              onChanged: (value) => address = value,
              onSubmitted: () => Navigator.pop(ctx, address),
            ),
          ),
          actions: [
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              onPressed: () => Navigator.pop(ctx),
              child: Text(S.of(context).cancel),
            ),
            CupertinoButton.filled(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              onPressed: () => Navigator.pop(ctx, address),
              child: Text(S.of(context).save),
            ),
          ],
        );
      },
    );
    if (url != null && mounted) {
      try {
        await ref.read(cloudSessionProvider.notifier).setBaseUrl(url);
        final alive = await _api.ping();
        if (!mounted) return;
        setState(() {
          _message = alive
              ? S.of(context).serverReachable
              : S.of(context).savedHealthFailed;
          _messageIsError = !alive;
        });
      } on ArgumentError {
        if (!mounted) return;
        setState(() {
          _message = S.of(context).httpsRequired;
          _messageIsError = true;
        });
      }
    }
  }

  Future<void> _submitAuth() async {
    if ((ref.read(cloudSessionProvider).baseUrl ?? '').isEmpty) {
      setState(() {
        _message = S.of(context).enterServerFirst;
        _messageIsError = true;
      });
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
      _messageIsError = false;
    });
    final user = _userCtrl.text.trim();
    final pass = _passCtrl.text;
    final ok = _isLoginMode
        ? await ref.read(cloudSessionProvider.notifier).login(user, pass)
        : await ref.read(cloudSessionProvider.notifier).register(user, pass);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = ok
          ? S.of(context).loginSucceeded
          : (ref.read(cloudSessionProvider).error ?? S.of(context).failed);
      _messageIsError = !ok;
    });
  }

  Future<void> _runSync() async {
    setState(() {
      _busy = true;
      _message = null;
      _messageIsError = false;
    });
    try {
      await ref.read(cloudSyncProvider.notifier).sync();
      if (!mounted) return;
      final sync = ref.read(cloudSyncProvider);
      setState(() {
        _message = sync.message ?? S.of(context).syncFinished;
        _messageIsError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _message = S.of(context).syncFailed(e);
        _messageIsError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openAdminUsers() async {
    setState(() => _busy = true);
    try {
      final api = _api;
      final users = await api.adminListUsers();
      if (!mounted) return;
      final message = await showKoyzeSheet<String>(
        context: context,
        isScrollControlled: true,
        builder: (_) => AdminUsersSheet(
          users: users,
          onCreate: api.adminCreateUser,
          onDelete: api.adminDeleteUser,
        ),
      );
      if (!mounted || message == null) return;
      setState(() {
        _message = message;
        _messageIsError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _message = S.of(context).usersLoadFailed(e);
        _messageIsError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
