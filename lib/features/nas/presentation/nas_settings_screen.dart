import 'package:flutter/cupertino.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:koyze/l10n/app_strings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/desktop_subpage_kit.dart';
import '../../../core/widgets/gradient_bar_backgrounds.dart';
import '../../../core/widgets/koyze_page_app_bar.dart';
import '../../../core/widgets/auto_text_input.dart';
import '../../../core/widgets/fx_icon_button.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../domain/nas_config.dart';
import '../domain/nas_kind.dart';
import '../domain/nas_url.dart';
import 'nas_provider.dart';
import '../../../core/widgets/loading_widget.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
class NasSettingsScreen extends ConsumerStatefulWidget {
  const NasSettingsScreen({super.key, required this.kind});

  final NasKind kind;

  @override
  ConsumerState<NasSettingsScreen> createState() => _NasSettingsScreenState();
}

class _NasSettingsScreenState extends ConsumerState<NasSettingsScreen> {
  final _urlController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _rootPathController = TextEditingController();
  final _urlFocus = FocusNode();
  bool _obscurePassword = true;
  bool _busy = false;
  bool _hydrated = false;
  NasAuthMethod _authMethod = NasAuthMethod.basic;

  NasKind get _kind => widget.kind;

  bool get _isWebDav => _kind == NasKind.webdav;

  @override
  void dispose() {
    _urlController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _rootPathController.dispose();
    _urlFocus.dispose();
    super.dispose();
  }

  void _hydrate(NasConfig config) {
    if (_hydrated) return;
    _hydrated = true;
    _urlController.text = config.baseUrl;
    _usernameController.text = config.username;
    _rootPathController.text = config.rootPath;
    _authMethod = config.authMethod;
  }

  Future<void> _connect() async {
    final url = _urlController.text.trim();
    final username = _usernameController.text.trim();
    final password = _passwordController.text;
    String? rootPath;
    try {
      validateNasServiceUrl(url);
      if (_isWebDav) {
        rootPath = normalizeNasRootPath(_rootPathController.text);
      }
    } catch (error) {
      showAppNotification(
        error is ArgumentError ? error.message ?? '$error' : '$error',
        type: AppNotificationType.error,
      );
      return;
    }
    final bearer = _isWebDav && _authMethod == NasAuthMethod.bearer;
    if (!bearer && _kind != NasKind.plex && username.isEmpty) {
      showAppNotification(
        S.of(context).enterUsername,
        type: AppNotificationType.error,
      );
      return;
    }
    if (bearer) {
      if (password.isEmpty) {
        showAppNotification(
          S.of(context).webDavTokenHint,
          type: AppNotificationType.error,
        );
        return;
      }
    } else if (password.isEmpty) {
      showAppNotification(
        _kind == NasKind.plex
            ? S.of(context).enterPasswordOrToken
            : S.of(context).enterPassword,
        type: AppNotificationType.error,
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final result = await ref
          .read(nasServiceProvider(_kind))
          .connect(
            baseUrl: url,
            username: username,
            password: password,
            rootPath: rootPath,
            authMethod: _isWebDav ? _authMethod : null,
          );
      if (!mounted) return;
      if (result.ok) {
        _passwordController.clear();
        final type = result.serverType ?? _kind.title;
        final version = result.serverVersion;
        showAppNotification(
          S.of(context).connectedType(type, version),
          type: AppNotificationType.success,
        );
      } else {
        showAppNotification(
          result.error ?? S.of(context).connectFailed,
          type: AppNotificationType.error,
        );
      }
    } catch (error) {
      if (!mounted) return;
      showAppNotification('$error', type: AppNotificationType.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnect() async {
    setState(() => _busy = true);
    try {
      await ref.read(nasServiceProvider(_kind)).disconnect();
      if (!mounted) return;
      _passwordController.clear();
      showAppNotification(
        S.of(context).disconnected(_kind.title),
        type: AppNotificationType.info,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(nasConfigProvider(_kind));
    final connected = ref.watch(nasConnectedProvider(_kind));
    _hydrate(config);
    final on = AppColors.onScaffold(context);
    final muted = AppColors.mutedText(context);

    if (DesktopShellScope.isDesktopOf(context)) {
      return _buildDesktopView(context, config, connected);
    }

    return CupertinoPageScaffold(
      backgroundColor: AppColors.scaffold(context),
      navigationBar: KoyzePageAppBar(title: _kind.settingsTitle),
      child: ListView(
        padding: koyzeAppBarContentPadding(context),
        children: [
          GlassSurface(
            style: AppGlassStyle.regular,
            borderRadius: BorderRadius.circular(18),
            border: Border.fromBorderSide(
              AppGlass.hairline(context, emphasized: false),
            ),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _kind.intro,
                  style: TextStyle(color: muted, fontSize: 13, height: 1.4),
                ),
                const SizedBox(height: 16),
                _field(
                  label: S.of(context).serverAddress,
                  child: CupertinoTextField(
                    controller: _urlController,
                    focusNode: _urlFocus,
                    enabled: !_busy,
                    keyboardType: desktopSafeKeyboardType(TextInputType.url),
                    autocorrect: false,
                    enableSuggestions: false,
                    style: TextStyle(color: on, fontSize: 14),
                    placeholder: _kind.urlHint,
                    placeholderStyle: TextStyle(color: muted, fontSize: 13),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: _fieldDecoration(),
                  ),
                ),
                const SizedBox(height: 12),
                if (_isWebDav) ...[
                  _field(
                    label: S.of(context).webDavRootPath,
                    child: CupertinoTextField(
                      controller: _rootPathController,
                      enabled: !_busy,
                      autocorrect: false,
                      enableSuggestions: false,
                      style: TextStyle(color: on, fontSize: 14),
                      placeholder: S.of(context).webDavRootPathHint,
                      placeholderStyle: TextStyle(color: muted, fontSize: 13),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: _fieldDecoration(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _field(
                    label: S.of(context).webDavAuthMethod,
                    child: SizedBox(
                      width: double.infinity,
                      child: GlassSegmentedControl(
                        useOwnLayer: true,
                        height: 34,
                        enabled: !_busy,
                        selectedIndex:
                            _authMethod == NasAuthMethod.basic ? 0 : 1,
                        selectedTextStyle: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: on,
                        ),
                        unselectedTextStyle: TextStyle(
                          fontSize: 12.5,
                          color: AppColors.secondaryText(context),
                        ),
                        segments: [
                          GlassSegment(label: S.of(context).webDavBasicAuth),
                          GlassSegment(label: S.of(context).webDavBearerAuth),
                        ],
                        onSegmentSelected: (index) {
                          if (_busy) return;
                          setState(
                            () => _authMethod = index == 0
                                ? NasAuthMethod.basic
                                : NasAuthMethod.bearer,
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (!_isWebDav || _authMethod == NasAuthMethod.basic) ...[
                  _field(
                    label: _kind == NasKind.plex
                        ? S.of(context).usernameOptional
                        : S.of(context).username,
                    child: CupertinoTextField(
                      controller: _usernameController,
                      enabled: !_busy,
                      autocorrect: false,
                      enableSuggestions: false,
                      style: TextStyle(color: on, fontSize: 14),
                      placeholder: _kind == NasKind.plex
                          ? S.of(context).plexAccountHint
                          : S.of(context).serverLoginName,
                      placeholderStyle: TextStyle(color: muted, fontSize: 13),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: _fieldDecoration(),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                _field(
                  label: _isWebDav && _authMethod == NasAuthMethod.bearer
                      ? S.of(context).webDavBearerAuth
                      : _kind == NasKind.plex
                      ? S.of(context).passwordOrToken
                      : S.of(context).password,
                  child: CupertinoTextField(
                    controller: _passwordController,
                    enabled: !_busy,
                    obscureText: _obscurePassword,
                    autocorrect: false,
                    enableSuggestions: false,
                    style: TextStyle(color: on, fontSize: 14),
                    placeholder: connected
                        ? S.of(context).passwordSaved
                        : _isWebDav && _authMethod == NasAuthMethod.bearer
                        ? S.of(context).webDavTokenHint
                        : _kind == NasKind.plex
                        ? S.of(context).passwordOrPlexToken
                        : S.of(context).serverPassword,
                    placeholderStyle: TextStyle(color: muted, fontSize: 13),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: _fieldDecoration(),
                    suffix: FxIconButton(
                      tooltip: _obscurePassword
                          ? S.of(context).showPassword
                          : S.of(context).hidePassword,
                      icon: KoyzeIcon(
                        _obscurePassword
                            ? CupertinoIcons.eye
                            : CupertinoIcons.eye_slash,
                        size: 18,
                        color: muted,
                      ),
                      onPressed: () =>
                          setState(() => _obscurePassword = !_obscurePassword),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                CupertinoButton.filled(
                  onPressed: _busy ? null : _connect,
                  child: _busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: AppLoadingIndicator(strokeWidth: 2),
                        )
                      : Text(
                          connected
                              ? S.of(context).reconnect
                              : S.of(context).connect,
                        ),
                ),
                if (connected) ...[
                  const SizedBox(height: 8),
                  CupertinoButton(
                    padding: EdgeInsets.zero,
                    onPressed: _busy ? null : _disconnect,
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: AppColors.cardBorder(context),
                        ),
                      ),
                      child: Text(
                        S.of(context).disconnect,
                        style: TextStyle(color: AppColors.accentOf(context)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    S
                        .of(context)
                        .currentConnection(
                          _kind.title,
                          config.hostLabel,
                          config.username.isEmpty ? null : config.username,
                        ),
                    style: TextStyle(color: muted, fontSize: 12),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopView(
    BuildContext context,
    NasConfig config,
    bool connected,
  ) {
    final s = S.of(context);
    final on = AppColors.onScaffold(context);
    final muted = AppColors.mutedText(context);

    return DesktopSubpageScaffold(
      title: _kind.settingsTitle,
      maxWidth: 1120,
      badge: DesktopStatusPill(
        label: connected
            ? (s.en ? 'Connected' : '已连接')
            : (s.en ? 'Not connected' : '未连接'),
        color: connected ? AppColors.success : null,
        showDot: true,
      ),
      actions: [
        if (connected)
          DesktopActionButton(
            icon: CupertinoIcons.wifi_slash,
            label: s.disconnect,
            tone: AppColors.error,
            onTap: _busy ? null : _disconnect,
          ),
        DesktopActionButton(
          icon: CupertinoIcons.link,
          label: connected ? s.reconnect : s.connect,
          primary: true,
          loading: _busy,
          onTap: _busy ? null : _connect,
        ),
      ],
      body: DesktopSplitWorkbench(
        breakpoint: 800,
        leftFlex: 7,
        rightFlex: 5,
        left: DesktopWorkbenchCard(
          title: s.en ? 'Server Credentials' : '服务器连接配置',
          icon: CupertinoIcons.tray_2,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _field(
                label: s.serverAddress,
                child: TvTextEntry(
                  builder: (field) => CupertinoTextField(
                    controller: _urlController,
                    focusNode: field,
                    enabled: !_busy,
                    keyboardType: desktopSafeKeyboardType(TextInputType.url),
                    autocorrect: false,
                    enableSuggestions: false,
                    style: TextStyle(color: on, fontSize: 13.5),
                    placeholder: _kind.urlHint,
                    placeholderStyle: TextStyle(color: muted, fontSize: 13),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: _fieldDecoration(),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (_isWebDav) ...[
                _field(
                  label: s.webDavRootPath,
                  child: TvTextEntry(
                    builder: (field) => CupertinoTextField(
                      controller: _rootPathController,
                      focusNode: field,
                      enabled: !_busy,
                      autocorrect: false,
                      enableSuggestions: false,
                      style: TextStyle(color: on, fontSize: 13.5),
                      placeholder: s.webDavRootPathHint,
                      placeholderStyle: TextStyle(color: muted, fontSize: 13),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: _fieldDecoration(),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                _field(
                  label: s.webDavAuthMethod,
                  child: DesktopFilterPillBar<NasAuthMethod>(
                    items: [
                      (
                        value: NasAuthMethod.basic,
                        label: s.webDavBasicAuth,
                        count: null,
                        icon: null,
                      ),
                      (
                        value: NasAuthMethod.bearer,
                        label: s.webDavBearerAuth,
                        count: null,
                        icon: null,
                      ),
                    ],
                    selected: _authMethod,
                    onSelected: (method) {
                      if (!_busy) setState(() => _authMethod = method);
                    },
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (!_isWebDav || _authMethod == NasAuthMethod.basic) ...[
                _field(
                  label: _kind == NasKind.plex
                      ? s.usernameOptional
                      : s.username,
                  child: TvTextEntry(
                    builder: (field) => CupertinoTextField(
                      controller: _usernameController,
                      focusNode: field,
                      enabled: !_busy,
                      autocorrect: false,
                      enableSuggestions: false,
                      style: TextStyle(color: on, fontSize: 13.5),
                      placeholder: _kind == NasKind.plex
                          ? s.plexAccountHint
                          : s.serverLoginName,
                      placeholderStyle: TextStyle(color: muted, fontSize: 13),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: _fieldDecoration(),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              _field(
                label: _isWebDav && _authMethod == NasAuthMethod.bearer
                    ? s.webDavBearerAuth
                    : _kind == NasKind.plex
                    ? s.passwordOrToken
                    : s.password,
                child: TvTextEntry(
                  builder: (field) => CupertinoTextField(
                    controller: _passwordController,
                    focusNode: field,
                    enabled: !_busy,
                    obscureText: _obscurePassword,
                    autocorrect: false,
                    enableSuggestions: false,
                    style: TextStyle(color: on, fontSize: 13.5),
                    placeholder: connected
                        ? s.passwordSaved
                        : _isWebDav && _authMethod == NasAuthMethod.bearer
                        ? s.webDavTokenHint
                        : _kind == NasKind.plex
                        ? s.passwordOrPlexToken
                        : s.serverPassword,
                    placeholderStyle: TextStyle(color: muted, fontSize: 13),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: _fieldDecoration(),
                    suffix: TvFocusable(
                      semanticLabel: _obscurePassword
                          ? s.showPassword
                          : s.hidePassword,
                      borderRadius: BorderRadius.circular(8),
                      onTap: () =>
                          setState(() => _obscurePassword = !_obscurePassword),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: KoyzeIcon(
                          _obscurePassword
                              ? CupertinoIcons.eye
                              : CupertinoIcons.eye_slash,
                          size: 16,
                          color: muted,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        right: DesktopWorkbenchCard(
          title: _kind.title,
          icon: CupertinoIcons.info_circle,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _kind.intro,
                style: TextStyle(color: muted, fontSize: 13, height: 1.5),
              ),
              if (connected) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.success.withValues(
                      alpha: AppColors.isDark(context) ? 0.14 : 0.08,
                    ),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(
                      color: AppColors.success.withValues(alpha: 0.30),
                      width: 0.7,
                    ),
                  ),
                  child: Row(
                    children: [
                      const KoyzeIcon(
                        CupertinoIcons.checkmark_circle_fill,
                        size: 16,
                        color: AppColors.success,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          s.currentConnection(
                            _kind.title,
                            config.hostLabel,
                            config.username.isEmpty ? null : config.username,
                          ),
                          style: TextStyle(
                            color: on,
                            fontSize: 12.5,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _field({required String label, required Widget child}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            color: AppColors.mutedText(context),
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        child,
      ],
    );
  }

  BoxDecoration _fieldDecoration() {
    return BoxDecoration(
      color: AppGlass.fill(context, style: AppGlassStyle.chrome),
      borderRadius: BorderRadius.circular(14),
      border: Border.fromBorderSide(
        AppGlass.hairline(context, emphasized: false),
      ),
    );
  }
}
